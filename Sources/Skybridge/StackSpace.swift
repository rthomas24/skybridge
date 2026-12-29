import AppKit
import SkybridgeCore

/// Gives the Stack its own section on the right by keeping other windows to its left.
///
/// macOS lets only the menu bar and the Dock reserve part of a display. Everyone else has
/// to move windows that are in the way, so that is what this does, through Accessibility:
/// a window that reaches into the section is shifted left, and made narrower only when it
/// is wider than the space. It is looked at again after the person or its app moves it,
/// never during a drag, and gets its old place back when the Stack is turned off.
enum StackLayout {
    static let gap: CGFloat = 12
    static let width: CGFloat = 300
    static let minimumWidth: CGFloat = 200

    /// The section, in the same coordinates as `area`. The person can change its width.
    static func column(in area: CGRect, width: CGFloat) -> CGRect {
        let wide = min(max(width, minimumWidth), max(minimumWidth, (area.width * 0.4).rounded()))
        return CGRect(x: area.maxX - wide - gap, y: area.minY + SourceStack.margin,
                      width: wide, height: max(SourceStack.minimumSize.height, area.height - SourceStack.margin * 2))
    }

    /// Everything left of the section.
    static func remainder(of area: CGRect, column: CGRect) -> CGRect {
        CGRect(x: area.minX, y: area.minY, width: max(0, column.minX - gap - area.minX), height: area.height)
    }

    /// Where a window has to go, or nil when it is fine where it is or on another display.
    /// Only the horizontal place and the width ever change.
    static func fit(_ window: CGRect, in space: CGRect, display: CGRect) -> CGRect? {
        guard display.contains(CGPoint(x: window.midX, y: window.midY)),
              // Over the menu bar too: a slide show, a game or an overlay, not a desktop window.
              !window.contains(display),
              window.maxX > space.maxX + 1, space.width > 0 else { return nil }
        let width = min(window.width, space.width)
        return CGRect(x: max(space.minX, space.maxX - width).rounded(), y: window.minY,
                      width: width.rounded(.down), height: window.height)
    }

    /// AppKit measures from the lower left, Accessibility from the upper left.
    static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// One moved window. Kept on disk while the Stack is on, so that windows can go back even
/// after a crash. It holds numbers only: no titles and no app names.
struct StackMove: Codable, Equatable {
    var processID: Int32
    var windowID: UInt32
    var original: CGRect
    var fitted: CGRect
    var binding: WindowBinding { WindowBinding(processID: processID, windowID: windowID) }

    /// The file can be written by anything that runs as this person, so only places a window
    /// can really have had are taken from it, and no more than a desktop could hold.
    static func plausible(_ moves: [StackMove], displays: [CGRect]) -> [StackMove] {
        moves.prefix(200).filter { move in
            let place = move.original
            return [place.minX, place.minY, place.width, place.height].allSatisfy(\.isFinite)
                && displays.contains { display in
                    let shown = display.intersection(place)
                    return shown.width >= 40 && shown.height >= 40
                        && place.width <= display.width * 2 && place.height <= display.height * 2
                }
        }
    }

    /// True if the window should go back. One that was made narrower gets its size back.
    /// One that was only shifted stays if the person has moved it since.
    func shouldRestore(from current: CGRect) -> Bool {
        let near = abs(current.width - fitted.width) <= 1 && abs(current.height - fitted.height) <= 1
        guard near else { return false }
        return abs(original.width - fitted.width) > 1 || TileGrid.matches(current, fitted)
    }

    /// The place to remember when a window already moved once is in the way again. A plain
    /// drag keeps the first place; a new size, such as after a zoom, is the person's own.
    func remembering(_ current: CGRect) -> CGRect {
        abs(current.width - fitted.width) <= 1 && abs(current.height - fitted.height) <= 1 ? original : current
    }
}

struct StackNeighbor: Equatable {
    var binding: WindowBinding
    var frame: CGRect
}

@MainActor
protocol StackSpaceSystem: AnyObject {
    var isTrusted: Bool { get }
    /// Every display, in Accessibility coordinates.
    var displays: [CGRect] { get }
    /// True during a drag or resize, when nothing may be moved.
    var pointerIsDown: Bool { get }
    /// Ordinary windows of other apps on the current Space, in Accessibility coordinates.
    func neighbors() -> [StackNeighbor]
    func handle(for binding: WindowBinding, avoiding: [any SiloHandle]) -> (any SiloHandle)?
}

@MainActor
final class StackSpace {
    private struct Moved {
        let handle: any SiloHandle
        var move: StackMove
    }

    private let system: any StackSpaceSystem
    private let load: () -> [StackMove]
    private let save: ([StackMove]) -> Void
    private var moved: [WindowBinding: Moved] = [:]
    /// Where each window was at the last look. It is moved only once it stands still.
    private var seen: [WindowBinding: CGRect] = [:]
    /// Windows that would not move, and where they were. Left alone until that changes.
    private var refused: [WindowBinding: CGRect] = [:]
    /// Moves without a break. An app that keeps putting its window back wins.
    private var insisted: [WindowBinding: Int] = [:]
    static let patience = 4
    /// When each window was last moved. For a moment the window list can still show it part
    /// way, which must not be taken for a size the person chose.
    private var placed: [WindowBinding: TimeInterval] = [:]
    static let rest: TimeInterval = 0.5
    private let now: () -> TimeInterval
    /// Windows just put back, and where they belong. See `confirm`.
    private var returned: [(handle: any SiloHandle, frame: CGRect)] = []

    init(system: (any StackSpaceSystem)? = nil, load: @escaping () -> [StackMove] = StackSpace.readFile,
         save: @escaping ([StackMove]) -> Void = StackSpace.writeFile,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
        self.system = system ?? LiveSiloSystem()
        self.load = load
        self.save = save
    }

    var isTrusted: Bool { system.isTrusted }
    var isHolding: Bool { !moved.isEmpty }

    /// One look at the windows. `space` and `display` are in Accessibility coordinates.
    /// Moves at most one window, so a slow app cannot hold up Skybridge for long.
    /// Returns true if another look right away is worthwhile.
    @discardableResult func look(space: CGRect, display: CGRect, settled: Bool = false) -> Bool {
        returned = []
        guard system.isTrusted, !system.pointerIsDown else { return false }
        let windows = system.neighbors()
        let before = seen
        seen = Dictionary(windows.map { ($0.binding, $0.frame) }, uniquingKeysWith: { first, _ in first })
        let time = now()
        for window in windows where time - placed[window.binding, default: -.infinity] >= Self.rest {
            guard let target = StackLayout.fit(window.frame, in: space, display: display) else {
                if before[window.binding] == window.frame { insisted[window.binding] = nil }
                continue
            }
            guard refused[window.binding] != window.frame, insisted[window.binding, default: 0] < Self.patience,
                  settled || before[window.binding] == window.frame else { continue }
            put(window, to: target)
            return true
        }
        return false
    }

    private func put(_ window: StackNeighbor, to target: CGRect) {
        let id = window.binding
        let known = moved[id].flatMap { $0.handle.isGone ? nil : $0 }
        guard let handle = known?.handle ?? system.handle(for: id, avoiding: moved.values.map(\.handle)) else {
            refused[id] = window.frame
            return
        }
        let original = known?.move.remembering(window.frame) ?? window.frame
        // On disk before the window moves, so a crash in between still leaves a way back.
        moved[id] = Moved(handle: handle, move: StackMove(processID: id.processID, windowID: id.windowID,
                                                          original: original, fitted: target))
        write()
        handle.place(target)
        placed[id] = now()
        insisted[id, default: 0] += 1
        guard let actual = handle.frame else { return }
        if TileGrid.matches(actual, window.frame) {
            // It did not move at all, so there is nothing to put back.
            refused[id] = window.frame
            if known == nil { moved[id] = nil }
        } else {
            moved[id]?.move.fitted = actual
            // As narrow as it gets, or in steps. Asking again would change nothing.
            if !TileGrid.matches(actual, target) { refused[id] = actual }
        }
        seen[id] = actual
        write()
    }

    /// Puts windows back. Call `confirm` a moment later.
    func release() {
        for item in moved.values {
            guard !item.handle.isGone, let current = item.handle.frame, item.move.shouldRestore(from: current) else { continue }
            item.handle.place(item.move.original)
            returned.append((item.handle, item.move.original))
        }
        moved = [:]
        seen = [:]
        refused = [:]
        insisted = [:]
        placed = [:]
        write()
    }

    /// Some apps, Electron ones for example, finish a resize late and put the window back
    /// where it was when the resize began. This moves such a window once more, and returns
    /// how many are still not where they belong.
    @discardableResult func confirm() -> Int {
        returned.filter { item in
            guard !item.handle.isGone, let now = item.handle.frame, !TileGrid.matches(now, item.frame) else { return false }
            item.handle.place(item.frame)
            return item.handle.frame.map { TileGrid.matches($0, item.frame) } != true
        }.count
    }
    static let settling: Duration = .milliseconds(200)

    /// At launch: puts back what an earlier run could not, because it crashed or was
    /// forced to quit. A window or process number that now belongs to something else does
    /// not have the frame that was left behind, so it is not touched.
    func recover() {
        let left = load()
        guard !left.isEmpty, system.isTrusted else { return }
        for move in StackMove.plausible(left, displays: system.displays) {
            guard let handle = system.handle(for: move.binding, avoiding: []), let current = handle.frame,
                  move.shouldRestore(from: current) else { continue }
            handle.place(move.original)
            returned.append((handle, move.original))
        }
        save([])
    }

    private func write() { save(moved.values.map(\.move)) }

    // MARK: Disk

    nonisolated private static var file: URL {
        JSONWorkspaceStore.defaultURL().deletingLastPathComponent().appendingPathComponent("stack-windows.json")
    }
    nonisolated static func readFile() -> [StackMove] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([StackMove].self, from: $0) } ?? []
    }
    nonisolated static func writeFile(_ moves: [StackMove]) {
        guard !moves.isEmpty else { try? FileManager.default.removeItem(at: file); return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(moves).write(to: file, options: .atomic)
    }
}
