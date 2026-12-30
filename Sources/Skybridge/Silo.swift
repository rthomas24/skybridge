import AppKit
import ApplicationServices
import SkybridgeCore
import SwiftUI

/// Working inside Skybridge: the real window of the chosen app, alone on a Skybridge
/// backdrop, with the other windows one click away in a switcher beside it.
///
/// The window is never drawn or driven by Skybridge. It is the app's own window, so
/// typing, clicking and menus go straight to the app. Skybridge only moves it onto the
/// stage, raises it, and keeps an opaque backdrop directly beneath it so nothing else on
/// that display shows. Every window goes back to its old place when the person returns.
///
/// A window dragged from the switcher onto the stage splits it, for up to four windows. The
/// split is remembered: opening another window shows that one alone, and choosing any window
/// of the split brings all of it back.

/// One ordinary window on screen, front to back.
struct SiloRow: Equatable {
    let binding: WindowBinding
    /// Where the window list has it. Right at once, also while the person drags the window.
    var frame: CGRect?
    var id: UInt32 { binding.windowID }
}

extension WindowBinding {
    /// The window alone. The display is left out because the stage can change it.
    var window: WindowBinding { WindowBinding(processID: processID, windowID: windowID) }
}

/// The app's own window, held by reference so a second window of the same size and place
/// can never be mistaken for it later.
@MainActor
protocol SiloHandle: AnyObject {
    /// Nil once the window has closed or its app does not answer.
    var frame: CGRect? { get }
    var isGone: Bool { get }
    /// Moves, and resizes if the window allows it. The app may settle on another size.
    /// `quick` does not wait long for an app that takes its time.
    func place(_ frame: CGRect, quick: Bool)
    /// Makes this the app's front window and the app the front app.
    func raise()
    /// Brings the window up without giving its app the keyboard.
    func lift()
}

extension SiloHandle {
    func place(_ frame: CGRect) { place(frame, quick: false) }
}

@MainActor
protocol SiloSystem: AnyObject {
    var isTrusted: Bool { get }
    var frontPID: Int32? { get }
    func rows() -> [SiloRow]
    var pointerIsDown: Bool { get }
    /// In Accessibility coordinates. Nil if it is not known.
    var pointer: CGPoint? { get }
    func resolve(_ source: Source, avoiding: [any SiloHandle]) throws -> any SiloHandle
}

/// The backdrop and the switcher beside it.
@MainActor
protocol SiloSurface: AnyObject {
    var backdropID: UInt32 { get }
    /// False while the person is on another Space, where the silo leaves things alone.
    var isOnActiveSpace: Bool { get }
    /// Shows the backdrop over everything, and the place of the switcher.
    func open(on screen: NSScreen, visible: CGRect)
    /// Draws what is on them. Takes longer, so it comes after the window has been called.
    func furnish()
    func hideSwitcher()
    func cover(below window: UInt32)
    func coverEverything()
    /// Shows where a dragged window would land, over everything.
    func showDrop(_ shows: Bool)
    func close()
}

enum SiloLayout {
    static let railWidth: CGFloat = 236
    static let margin: CGFloat = 14

    /// The switcher, in AppKit coordinates.
    static func rail(in visible: CGRect) -> CGRect {
        CGRect(x: visible.minX + margin, y: visible.minY + margin,
               width: railWidth, height: visible.height - margin * 2)
    }

    /// Where the window goes, in Accessibility coordinates (upper left of the main display).
    static func stage(in visible: CGRect, primaryHeight: CGFloat) -> CGRect {
        let left = railWidth + margin * 2
        return CGRect(x: visible.minX + left, y: primaryHeight - visible.maxY + margin,
                      width: visible.width - left - margin, height: visible.height - margin * 2)
    }

    /// Centred at its own size, made smaller only when it does not fit. A window that
    /// cannot get small enough keeps its title bar and left edge on the stage.
    static func place(_ size: CGSize, on stage: CGRect) -> CGRect {
        let fitted = CGSize(width: min(size.width, stage.width), height: min(size.height, stage.height))
        return CGRect(x: (stage.midX - fitted.width / 2).rounded(), y: (stage.midY - fitted.height / 2).rounded(),
                      width: fitted.width.rounded(.down), height: fitted.height.rounded(.down))
    }

    static func origin(_ size: CGSize, on stage: CGRect) -> CGPoint {
        CGPoint(x: max(stage.minX, (stage.midX - size.width / 2).rounded()),
                y: max(stage.minY, (stage.midY - size.height / 2).rounded()))
    }
}

/// What to do about the current window order. Pure, so every case can be tested.
enum SiloStep: Equatable {
    case nothing
    /// Something that was there before shows between the windows and the backdrop.
    case cover
    /// Something that was there before is in front of these windows of the split.
    case lift([WindowBinding])
    /// The person went to another window of the split.
    case focus(WindowBinding)
    /// The person brought another window of the group forward themselves, for example
    /// with Command-Tab, a link or the app's Window menu.
    case follow(WindowBinding)
    /// These windows of the split closed, were minimized or went to another Space.
    case lost([WindowBinding])
    /// The same, for everything on the stage.
    case empty

    /// - Parameters:
    ///   - panes: the windows on the stage, one or a split.
    ///   - known: windows that were on screen when the current one was shown. Anything the
    ///     app opens afterwards, such as a dialog or a palette, belongs on the stage.
    ///   - previousTop: the front app's front window at the last look. Following only a
    ///     change means a new window is not moved while someone is typing in it.
    static func next(rows: [SiloRow], panes: [WindowBinding], current: WindowBinding?, backdrop: UInt32,
                     top: WindowBinding?, previousTop: WindowBinding?,
                     members: Set<WindowBinding>, known: Set<UInt32>) -> SiloStep {
        if let top, top != current {
            if panes.contains(top) { return .focus(top) }
            if top != previousTop, members.contains(top) { return .follow(top) }
        }
        guard !panes.isEmpty else { return .nothing }
        let places = panes.map { pane in rows.firstIndex { $0.binding == pane } }
        let lost = zip(panes, places).filter { $0.1 == nil }.map(\.0)
        if lost.count == panes.count { return .empty }
        if !lost.isEmpty { return .lost(lost) }
        guard let first = places.compactMap({ $0 }).min(), let last = places.compactMap({ $0 }).max() else { return .empty }
        let covered = covered(panes, in: Array(rows[first...]), backdrop: backdrop, known: known)
        if !covered.isEmpty { return .lift(covered) }
        guard let sheet = rows.firstIndex(where: { $0.id == backdrop }), sheet > last else { return .cover }
        return rows[(last + 1)..<sheet].contains { known.contains($0.id) } ? .cover : .nothing
    }

    /// The windows of a split that are beneath the backdrop or a window from before.
    static func covered(_ panes: [WindowBinding], in rows: [SiloRow], backdrop: UInt32, known: Set<UInt32>) -> [WindowBinding] {
        guard let stranger = rows.firstIndex(where: { $0.id == backdrop || known.contains($0.id) }) else { return [] }
        return rows[stranger...].map(\.binding).filter(panes.contains)
    }

    /// The order to expect once `windows` have been lifted, the last one first. The window
    /// list trails that on a busy Mac. macOS puts a lifted window directly beneath the front
    /// app's window, or at the very front if it belongs to that app.
    static func lifting(_ windows: [WindowBinding], in rows: [SiloRow], frontPID: Int32?) -> [SiloRow] {
        var rows = rows
        for window in windows.reversed() {
            guard let from = rows.firstIndex(where: { $0.binding == window }) else { continue }
            let row = rows.remove(at: from)
            let front = window.processID == frontPID ? nil : rows.firstIndex { $0.binding.processID == frontPID }
            rows.insert(row, at: front.map { $0 + 1 } ?? 0)
        }
        return rows
    }

    /// The front window of the front app.
    static func top(_ rows: [SiloRow], frontPID: Int32?) -> WindowBinding? {
        rows.first { $0.binding.processID == frontPID }?.binding
    }
}

@MainActor @Observable
final class Silo {
    private struct Staged {
        let handle: any SiloHandle
        let original: CGRect
        /// The place it was last given: the stage, or its part of a split.
        var cell: CGRect?
        /// Where it came to rest there. Off this, it is locked in again.
        var rest: CGRect?
        /// The smallest and largest size it was seen to keep to.
        var least = CGSize.zero
        var most = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
        /// The size it kept when it was last asked for another one while an edge was pulled.
        var refused: (size: CGSize, times: Int)?
        /// This many times is a limit. Fewer can be an app that is slow to draw itself.
        static let enough = 6
        /// Before the person gives it another size: what it accepts is seen again then.
        mutating func forgetLimits() {
            refused = nil
            least = .zero
            most = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
        }
    }

    private(set) var active = false
    /// The window the person works in. Nil while the stage is empty.
    private(set) var current: WindowBinding?
    /// Two to four windows side by side, or none. It waits while another window is alone.
    private(set) var split = SplitLayout()
    var showsSplit: Bool { split.contains(current) }
    /// What is on the stage now.
    private var layout: SplitLayout { showsSplit ? split : current.map(SplitLayout.init) ?? SplitLayout() }
    /// The card being dragged onto the stage.
    private(set) var drag: SiloDrag?
    /// Something to know about the split, for the switcher.
    private(set) var notice: String?
    /// Looks left to wait for the chosen window to come to the front. The window list trails
    /// a switch by a moment, and that must not read as the person going back.
    private var arriving = 0
    static let patience = 14
    /// False from a click until its window is in front. An activation of Skybridge after
    /// that is the person coming back.
    var settled: Bool { active && arriving == 0 }
    private(set) var message: String?

    @ObservationIgnored private let system: any SiloSystem
    @ObservationIgnored var surface: (any SiloSurface)?
    @ObservationIgnored private var staged: [WindowBinding: Staged] = [:]
    @ObservationIgnored private var members: () -> [Source] = { [] }
    @ObservationIgnored private var stage = CGRect.zero
    @ObservationIgnored private var known: Set<UInt32> = []
    @ObservationIgnored private var previousTop: WindowBinding?
    /// The windows on screen at the last look, and how many more looks to spend on putting the
    /// current window back on the stage. A dialog can hold its window still, and when one
    /// closes macOS can return the window to where it was before, a moment later.
    @ObservationIgnored private var seen: Set<UInt32> = []
    @ObservationIgnored private var placing = 0
    /// Tries spent on bringing the split above other windows, the order the last one was made
    /// in, and how many more looks the list gets to show what came of it.
    @ObservationIgnored private var lifts = 0
    @ObservationIgnored private var liftWait = 0
    private static let liftLooks = 3
    /// The order at the last look, and for how many looks it has been the same. Only a change
    /// after a calm moment is somebody else's and worth new tries: each try changes the order.
    @ObservationIgnored private var order: [UInt32] = []
    @ObservationIgnored private var calm = 0
    private static let calmLooks = 8
    /// A window that the person drags by its title bar, and the split when that began.
    private struct Grab { let window: WindowBinding, base: SplitLayout }
    @ObservationIgnored private var grab: Grab?
    /// A window of the split that the person makes larger or smaller by an edge next to
    /// another one, with the split and its own place when that began.
    private struct Stretch { let window: WindowBinding, base: SplitLayout, rest: CGRect, least: [WindowBinding: CGSize] }
    @ObservationIgnored private var stretch: Stretch?
    /// The space between the windows, while the person has hold of that and not of an edge.
    @ObservationIgnored private var grip: SplitLayout.Grip?
    /// Where windows were at the last look with the pointer down.
    @ObservationIgnored private var pulled: [WindowBinding: CGRect] = [:]
    /// Windows seen out of their place, where, and for how many looks they have been there.
    @ObservationIgnored private var strays: [WindowBinding: (frame: CGRect, looks: Int)] = [:]
    /// Times a window was locked in again since the pointer was last used. An app that keeps
    /// moving its window is not fought for ever.
    @ObservationIgnored private var locks: [WindowBinding: Int] = [:]
    private static let mostLocks = 3
    @ObservationIgnored private var paused = false
    /// Quick looks left after a change of a split. An app that comes forward brings its other
    /// windows along a moment later, and they should not stay in view.
    @ObservationIgnored private var brisk = 0
    /// The windows on the stage when it was last put in order.
    @ObservationIgnored private var shown: [WindowBinding] = []
    @ObservationIgnored private var lifted: [UInt32] = []
    /// Looks in a row in which a window of the split was missing from the list.
    @ObservationIgnored private var missing = 0
    private static let missingLooks = 3
    @ObservationIgnored private var primaryHeight: CGFloat = 0
    private static let placingLooks = 10
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(system: (any SiloSystem)? = nil) { self.system = system ?? LiveSiloSystem() }

    var isTrusted: Bool { system.isTrusted }

    /// Shows `source` on the stage. Throws, with nothing moved, if its window cannot be
    /// matched with certainty.
    func enter(_ source: Source, on screen: NSScreen, visible: CGRect, surface: any SiloSurface,
               members: @escaping () -> [Source]) throws {
        let handle = try PerfBench.time("silo.resolve") { try self.handle(for: source) }
        let primary = NSScreen.screens.first?.frame.height ?? screen.frame.height
        primaryHeight = primary
        begin(stage: SiloLayout.stage(in: visible, primaryHeight: primary),
              surface: surface, members: members)
        PerfBench.time("silo.surface") { surface.open(on: screen, visible: visible) }
        present(source, handle)
        PerfBench.time("silo.furnish") { surface.furnish() }
        watch()
    }

    /// Before the grid comes back over the stage.
    func hideSwitcher() { surface?.hideSwitcher() }

    /// Everything but the display and the timer, so tests can drive it by hand.
    func begin(stage: CGRect, surface: any SiloSurface, members: @escaping () -> [Source]) {
        self.surface?.close()
        self.stage = stage
        self.surface = surface
        self.members = members
        active = true
        paused = false
        arriving = 0
        current = nil
        split = SplitLayout()
        shown = []
        drag = nil
        notice = nil
        previousTop = nil
        placing = 0
        message = nil
        release()
    }

    /// Switches to another window without leaving.
    func select(_ source: Source) {
        guard active else { return }
        notice = nil
        do {
            present(source, try PerfBench.time("silo.resolve") { try self.handle(for: source) })
            // Start looking again now rather than at the end of a slow pause.
            if watcher != nil { watch() }
        } catch {
            message = error.localizedDescription
            current = nil
            arriving = 0
            surface?.coverEverything()
            // Whatever is in front now stays covered until the person picks something else.
            previousTop = SiloStep.top(system.rows(), frontPID: system.frontPID)
        }
    }

    private func handle(for source: Source) throws -> any SiloHandle {
        guard let binding = source.binding?.window else { throw TileFailure("That window is no longer available.") }
        if let known = staged[binding] {
            if !known.handle.isGone { return known.handle }
            staged[binding] = nil
        }
        return try system.resolve(source, avoiding: staged.values.map(\.handle))
    }

    private func present(_ source: Source, _ handle: any SiloHandle) {
        guard let binding = source.binding?.window else { return }
        hold(binding, handle)
        show(binding)
    }

    /// Remembers where the window was, once, before anything moves it.
    private func hold(_ binding: WindowBinding, _ handle: any SiloHandle) {
        if staged[binding] == nil, let original = handle.frame {
            staged[binding] = Staged(handle: handle, original: original)
        }
    }

    /// Puts the window on the stage, with the rest of the split if it belongs to one.
    private func show(_ binding: WindowBinding) {
        let before = shown
        message = nil
        for window in split.windows where window != binding && staged[window]?.handle.isGone != false {
            split = split.removing(window)
        }
        if split.count < 2 { split = SplitLayout() }
        current = binding
        let panes = layout.windows
        shown = panes
        PerfBench.time("silo.place") { arrange() }
        // One read of the window order serves both.
        let rows = PerfBench.time("silo.rows") { Set(system.rows().map(\.id)) }
        seen = rows
        placing = 0
        missing = 0
        lifts = 0
        lifted = []
        if max(before.count, panes.count) > 1, !Set(before).isDisjoint(with: panes) {
            // Partly the same windows. A dialog that opened over one of them stays with it.
            known = known.union(before.map(\.windowID)).subtracting(panes.map(\.windowID))
        } else {
            known = rows.subtracting(panes.map(\.windowID))
        }
        previousTop = binding
        previousTop = binding
        brisk = panes.count > 1 ? 25 : 0
        arriving = Self.patience
PerfBench.time("silo.raise") { staged[binding]?.handle.raise() }
        guard panes.count > 1, let surface else {
            PerfBench.time("silo.cover") { surface?.cover(below: binding.windowID) }
            return
        }
        // Only those that something covers: one that is up already keeps its dialogs above it.
        let now = system.rows()
        let front = now.filter { $0.binding == binding } + now.filter { $0.binding != binding }
        let covered = SiloStep.covered(panes, in: front, backdrop: surface.backdropID, known: known).filter { $0 != binding }
        for window in covered.reversed() { staged[window]?.handle.lift() }
        if overlaps { staged[binding]?.handle.lift() }
        cover(SiloStep.lifting(covered, in: front, frontPID: binding.processID))
    }

    /// The backdrop goes directly beneath the lowest window on the stage.
    private func cover(_ rows: [SiloRow]) {
        let panes = layout.windows
        let lowest = panes.count > 1 ? rows.last { panes.contains($0.binding) }?.binding : nil
        if let window = lowest ?? current { surface?.cover(below: window.windowID) }
    }

    /// Moves every window on the stage that does not have its present place yet.
    /// All but the one the person holds, if there is one.
    /// `learns` is off while an edge is pulled: an app that is a moment late with a new size
    /// must not be taken for one that cannot have it. One that keeps its size
    /// again and again is.
    private func arrange(except held: WindowBinding? = nil, learns: Bool = true) {
        guard showsSplit else {
            if let current, let item = staged[current], item.cell != stage { putOnStage(current) }
            return
        }
        // Once more after learning that a window cannot get small enough, so that the
        // others make room for it.
        for _ in 0..<2 {
            let least = self.least
            for (window, cell) in split.frames(in: stage, least: least) where window != held && staged[window]?.cell != cell {
                put(window, in: cell, learns: learns)
            }
            if self.least == least { break }
        }
    }

    private var least: [WindowBinding: CGSize] { staged.mapValues(\.least) }

    private func putOnStage(_ window: WindowBinding, size: CGSize? = nil) {
        guard let item = staged[window] else { return }
        defer { staged[window]?.rest = item.handle.frame }
        staged[window]?.cell = stage
        let target = SiloLayout.place(size ?? item.original.size, on: stage)
        item.handle.place(target)
        // An app may keep a larger size or snap to its own steps. Centre what it chose.
        if let actual = item.handle.frame, actual.size != target.size {
            item.handle.place(CGRect(origin: SiloLayout.origin(actual.size, on: stage), size: actual.size))
        }
    }

    /// Fills its part of the split, as far as the window allows.
    private func put(_ window: WindowBinding, in cell: CGRect, learns: Bool = true) {
        guard let item = staged[window] else { return }
        defer { staged[window]?.rest = item.handle.frame }
        staged[window]?.cell = cell
        let size = CGSize(width: max(item.least.width, min(item.most.width, cell.width)),
                          height: max(item.least.height, min(item.most.height, cell.height)))
        let target = CGRect(origin: SplitLayout.origin(size, in: cell, stage: stage), size: size)
        item.handle.place(target, quick: !learns)
        guard let actual = item.handle.frame, actual.size != size else {
            staged[window]?.refused = nil
            return
        }
        // Perhaps only late, and there is another look in a moment.
        if !learns {
            let times = item.refused?.size == actual.size ? (item.refused?.times ?? 0) + 1 : 1
            staged[window]?.refused = (actual.size, times)
            guard times >= Staged.enough else { return }
        }
        let final = SplitLayout.origin(actual.size, in: cell, stage: stage)
        if actual.origin != final { item.handle.place(CGRect(origin: final, size: actual.size)) }
        // A window held still by a dialog says nothing about the sizes it can have.
        guard let settled = item.handle.frame, abs(settled.minX - final.x) <= 1, abs(settled.minY - final.y) <= 1 else { return }
        // A few points are the steps in which a Terminal window grows, not a limit.
        for side in [\CGSize.width, \CGSize.height] {
            if actual.size[keyPath: side] > size[keyPath: side] + SplitLayout.gap { staged[window]?.least[keyPath: side] = actual.size[keyPath: side] }
            if actual.size[keyPath: side] < size[keyPath: side] - SplitLayout.gap * 3 { staged[window]?.most[keyPath: side] = actual.size[keyPath: side] }
        }
    }

    /// True if the window is still exactly where it was, and that is not on the stage.
    private func isBackInPlace(_ binding: WindowBinding) -> Bool {
        guard let item = staged[binding], let frame = item.handle.frame else { return false }
        let place = (item.cell ?? stage).insetBy(dx: -1, dy: -1)
        return TileGrid.matches(frame, item.original) && !place.contains(frame)
    }

    /// True if two windows of the split had to be put partly on top of each other.
    private var overlaps: Bool {
        guard showsSplit else { return false }
        let frames = split.frames(in: stage, least: least)
        return frames.contains { window, cell in
            guard let least = staged[window]?.least else { return false }
            return least.width > cell.width + 1 || least.height > cell.height + 1
        }
    }

    // MARK: Windows moved by the person

    private func release() { grab = nil; stretch = nil; grip = nil; pulled = [:]; strays = [:]; locks = [:] }

    /// True while something is out of place, which is worth looking at more often.
    private var moving: Bool { grab != nil || stretch != nil || grip != nil || !strays.isEmpty || !pulled.isEmpty }

    /// Keeps the windows in their places. While one of a split is dragged the others move
    /// aside for it, and when it is let go it locks in. While one is resized by an edge that
    /// it shares, the windows on the other side of that line give or take the room. Changes
    /// no window's order.
    private func keepPlaces(_ rows: [SiloRow]) {
        // A card on its way from the switcher moves no window.
        guard drag == nil else { return }
        // Skybridge moves every window itself then, so a look at where they are says nothing.
        if grip != nil { return system.pointerIsDown ? () : letGoOfLine() }
        let panes = layout.windows
        if let held = grab?.window, !panes.contains(held) { grab = nil }
        if let held = stretch?.window, !panes.contains(held) || !showsSplit { stretch = nil }
        strays = strays.filter { panes.contains($0.key) }
        let frames = Dictionary(rows.compactMap { row in row.frame.map { (row.binding, $0) } }, uniquingKeysWith: { first, _ in first })
        guard system.pointerIsDown else {
            // An edge pulled so quickly that no look saw it on its way.
            if grab == nil, stretch == nil, !pulled.isEmpty { stretch = stretched(panes, frames) }
            pulled = [:]
            return settle(panes, frames)
        }
        strays = [:]
        locks = [:]
        if grab == nil, stretch == nil, let pointer = system.pointer {
            // Moved without another size: a drag of an edge is not a drag of the window. Seen on
            // its way twice: a list that trails a window just placed shows its old place once.
            grab = panes.first { window in
                guard let frame = frames[window], let rest = staged[window]?.rest, frame.insetBy(dx: -40, dy: -40).contains(pointer) else { return false }
                guard Self.moved(frame, from: rest, by: 4), Self.sameSize(frame, rest), let last = pulled[window] else { return false }
                return Self.moved(last, from: rest, by: 0) && Self.moved(last, from: frame, by: 0)
            }.map { Grab(window: $0, base: split) }
            if grab == nil, let found = stretched(panes, frames), let last = pulled[found.window],
               !Self.sameSize(last, found.rest), !TileGrid.matches(last, frames[found.window] ?? last) { stretch = found }
            pulled = frames
        }
        if let stretch, let frame = frames[stretch.window] {
            let next = stretch.base.stretching(stretch.window, from: stretch.rest, to: frame, in: stage, least: stretch.least)
            guard next != split else { return }
            // What the apps accept is seen anew each time, from the first move on.
            if split == stretch.base { panes.forEach { staged[$0]?.forgetLimits() } }
            split = next
            return arrange(except: stretch.window, learns: false)
        }
        guard let grab, showsSplit, let frame = frames[grab.window] else { return }
        let next = grab.base.moving(grab.window, center: CGPoint(x: frame.midX, y: frame.midY), in: stage, least: least, present: split)
        guard next != split else { return }
        split = next
        arrange(except: grab.window)
    }

    /// Which lines the pointer could take hold of where it is.
    var lineUnderPointer: SplitLayout.Grip? {
        guard active, showsSplit, drag == nil, let pointer = system.pointer else { return nil }
        return split.grip(at: pointer, in: stage, least: least)
    }

    /// The pointer went down in the space between two windows, which is Skybridge's own.
    func takeLine() -> Bool {
        guard let found = lineUnderPointer else { return false }
        release()
        grip = found
        return true
    }

    func pullLine() {
        guard let grip, showsSplit, let pointer = system.pointer else { return }
        let next = split.pulling(grip, to: pointer, in: stage)
        guard next != split else { return }
        // What the apps accept is seen anew each time.
        layout.windows.forEach { staged[$0]?.forgetLimits() }
        split = next
        arrange(learns: false)
    }

    func letGoOfLine() {
        guard grip != nil else { return }
        grip = nil
        guard showsSplit else { return }
        fillPlaces()
    }

    /// The window of the split whose edge the person has hold of: it has another size, and the
    /// pointer is at the edge that moved. A window that an app or macOS resizes is not.
    private func stretched(_ panes: [WindowBinding], _ frames: [WindowBinding: CGRect]) -> Stretch? {
        guard showsSplit, let pointer = system.pointer else { return nil }
        let reach: CGFloat = 60
        for window in panes {
            guard let frame = frames[window], let rest = staged[window]?.rest, !Self.sameSize(frame, rest) else { continue }
            let beside = (frame.minY - reach...frame.maxY + reach).contains(pointer.y)
            let above = (frame.minX - reach...frame.maxX + reach).contains(pointer.x)
            func held(_ now: CGFloat, _ then: CGFloat, _ at: CGFloat) -> Bool { abs(now - then) > 1 && abs(now - at) <= reach }
            guard beside && (held(frame.minX, rest.minX, pointer.x) || held(frame.maxX, rest.maxX, pointer.x))
                || above && (held(frame.minY, rest.minY, pointer.y) || held(frame.maxY, rest.maxY, pointer.y)) else { continue }
            let next = split.stretching(window, from: rest, to: frame, in: stage, least: least)
            if next != split { return Stretch(window: window, base: split, rest: rest, least: least) }
        }
        return nil
    }

    /// The pointer is up after an edge was pulled. The line stays where it was let go, or as
    /// near as the other windows allow, and every window fills its place again.
    private func finish(_ stretch: Stretch, at frame: CGRect) {
        self.stretch = nil
        split = stretch.base.stretching(stretch.window, from: stretch.rest, to: frame, in: stage, least: stretch.least)
        fillPlaces()
    }

    private func fillPlaces() {
        for window in split.windows {
            staged[window]?.forgetLimits()
            staged[window]?.cell = nil
        }
        arrange()
        split = split.settled(in: stage, least: least)
    }

    /// The pointer is up. Locks in what is out of place once it has stopped moving.
    private func settle(_ panes: [WindowBinding], _ frames: [WindowBinding: CGRect]) {
        for window in panes {
            guard let frame = frames[window], let rest = staged[window]?.rest else { continue }
            let held = grab?.window == window
            let pulled = stretch?.window == window
            guard held || pulled || Self.moved(frame, from: rest, by: 1) || !Self.sameSize(frame, rest) else { strays[window] = nil; continue }
            let looks = strays[window].map { TileGrid.matches($0.frame, frame) ? $0.looks + 1 : 1 } ?? 1
            strays[window] = (frame, looks)
            guard looks >= 2 else { continue }
            strays[window] = nil
            if held { grab = nil }
            // The list can trail a window that Skybridge has just placed.
            guard let real = staged[window]?.handle.frame else { if pulled { stretch = nil }; continue }
            if pulled, let stretch { return finish(stretch, at: real) }
            let resized = !Self.sameSize(real, rest)
            guard held || resized || Self.moved(real, from: rest, by: 1) else { continue }
            // Alone on the stage a window may have any size the person gives it.
            guard locks[window, default: 0] < Self.mostLocks, showsSplit || held || !resized else {
                staged[window]?.rest = real
                continue
            }
            locks[window, default: 0] += 1
            if showsSplit {
                staged[window]?.cell = nil
                arrange()
            } else {
                putOnStage(window, size: real.size)
            }
        }
    }

    private static func moved(_ frame: CGRect, from rest: CGRect, by points: CGFloat) -> Bool {
        abs(frame.minX - rest.minX) > points || abs(frame.minY - rest.minY) > points
    }
    private static func sameSize(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    // MARK: Splitting

    /// Follows a card dragged out of the switcher. True while it is over the stage, or past
    /// it on another display. Over the switcher the drag is about the order there.
    func carry(_ window: WindowBinding, title: String, icon: NSImage?, picture: CGImage?,
               pointer: CGPoint, name: (WindowBinding) -> String) -> Bool {
        let point = CGPoint(x: pointer.x, y: primaryHeight - pointer.y)
        guard active, point.x >= stage.minX - SiloLayout.margin / 2 else { cancelDrag(); return false }
        // The edge of the stage is not the edge of the display. Let go anywhere past it.
        let drop = stage.insetBy(dx: -SiloLayout.margin, dy: -100).contains(point) ? self.drop(of: window, at: point) : nil
        drag = SiloDrag(window: window, title: title, icon: icon, picture: picture, pointer: point,
                        drop: drop, replaced: drop?.replaces.map(name))
        surface?.showDrop(true)
        return true
    }

    func cancelDrag() {
        guard drag != nil else { return }
        drag = nil
        surface?.showDrop(false)
    }

    /// Nil where letting go would change nothing.
    func drop(of window: WindowBinding, at point: CGPoint) -> SplitDrop? {
        guard layout.windows != [window] else { return nil }
        let drop = layout.dropping(window, at: point, in: stage, least: least)
        return drop?.layout == layout ? nil : drop
    }

    /// Where a window added without a drag would be let go.
    func nextPlace(for window: WindowBinding) -> CGPoint? {
        layout.adding(window, in: stage, least: least).map { CGPoint(x: $0.region.midX, y: $0.region.midY) }
    }

    /// While a browser moves a tab between its windows they come forward one after another.
    /// None of that is the person going somewhere.
    func pause() { paused = true }

    func unpause() { paused = false }

    /// Back to the window in use.
    func resume() {
        guard paused else { return }
        paused = false
        guard active, let current else { return }
        show(current)
    }

    func say(_ text: String) { notice = text }

    var canAdd: Bool { current != nil && layout.count < SplitLayout.most }

    /// Adds a window in the next free place, for a click or VoiceOver instead of a drag.
    func add(_ source: Source) {
        guard let window = source.binding?.window, let drop = layout.adding(window, in: stage, least: least) else { return }
        self.split(with: source, drop)
    }

    /// Lets go of a window on the stage. If it cannot be reached or moved, everything stays
    /// as it was and the switcher says why.
    func split(with source: Source, _ drop: SplitDrop) {
        guard active, let window = source.binding?.window, drop.layout.contains(window) else { return }
        notice = nil
        let before = split, last = current
        do { hold(window, try handle(for: source)) } catch {
            notice = error.localizedDescription
            return
        }
        guard staged[window] != nil else { notice = "\(source.appName)’s window did not answer."; return }
        split = drop.layout.count > 1 ? drop.layout : SplitLayout()
        show(window)
        if showsSplit, isBackInPlace(window) {
            split = before
            notice = "\(source.appName)’s window can’t be moved now, so it was left out. If it has a dialog open, close it and try again."
            show(last ?? window)
        } else if overlaps {
            notice = "Not every window gets small enough, so some overlap. Click one to bring it to the front."
        }
        if watcher != nil { watch() }
    }

    /// Takes a window out of the split. It goes back behind the backdrop, and to its old
    /// place when the person leaves.
    func takeOut(_ window: WindowBinding) {
        guard active, split.contains(window) else { return }
        notice = nil
        let shows = showsSplit
        // Work goes on in the window that was in use, or in the one used before it.
        let rest = split.removing(window)
        let used = system.rows().map(\.binding).first(where: rest.contains) ?? rest.windows.first
        let next = current == window ? used : current
        split = rest.count > 1 ? rest : SplitLayout()
        guard shows, let next else { return }
        show(next)
        if watcher != nil { watch() }
    }

    /// Brings windows of the split above others that came between them, for example when
    /// Command-Tab brings all windows of an app forward.
    private func lift(_ windows: [WindowBinding], _ rows: [SiloRow]) {
        let order = rows.map(\.id)
        // The list may not show the last try yet. Asking again would mix up the order.
        if order == lifted, liftWait > 0 { liftWait -= 1; return }
        lifted = order
        liftWait = Self.liftLooks
        lifts += 1
        switch lifts {
        case 1, 2:
            for window in windows.reversed() { staged[window]?.handle.lift() }
            // Where windows overlap, the one in use stays on top.
            if overlaps, let current { staged[current]?.handle.lift() }
            // Not read again: a list from before the lift would put the backdrop above
            // windows of the split.
            cover(SiloStep.lifting(windows, in: rows, frontPID: system.frontPID))
        case 3:
            // An app that does not come up unless it is asked to be in front.
            let others = windows.filter { $0 != current }
            for window in others.reversed() { staged[window]?.handle.raise() }
            if let current { staged[current]?.handle.raise(); arriving = Self.patience }
            cover(SiloStep.lifting([current].compactMap { $0 } + others, in: rows, frontPID: nil))
        default: cover(rows)
        }
    }

    /// One look at the window order. Runs a few times a second and on every app switch.
    func check() {
        guard active, !paused, let surface, surface.isOnActiveSpace else { return }
        let rows = system.rows()
        let ids = Set(rows.map(\.id))
        if rows.map(\.id) == order {
            calm += 1
        } else {
            if calm >= Self.calmLooks { lifts = 0 }
            order = rows.map(\.id)
            calm = 0
        }
        if ids != seen {
            seen = ids
            placing = Self.placingLooks
        }
        keepPlaces(rows)
        if placing > 0, grab == nil, stretch == nil, grip == nil, let current {
            placing -= 1
            for window in layout.windows where isBackInPlace(window) {
                if showsSplit, let cell = staged[window]?.cell { put(window, in: cell) } else { putOnStage(current) }
            }
        }
        let top = SiloStep.top(rows, frontPID: system.frontPID)
        if arriving > 0, let current, rows.contains(where: { $0.binding == current }) {
            if top == current {
                arriving = 0
            } else {
                arriving -= 1
                // An app coming forward can put its previous window back on top. Ask once more.
                if arriving == Self.patience / 2 || (showsSplit && arriving == Self.patience - 3) { staged[current]?.handle.raise() }
                let covered = showsSplit ? SiloStep.covered(layout.windows, in: rows, backdrop: surface.backdropID, known: known) : []
                if covered.isEmpty { cover(rows) } else { lift(covered, rows) }
                previousTop = top
                return
            }
        }
        let group = members()
        let step = SiloStep.next(rows: rows, panes: layout.windows, current: current, backdrop: surface.backdropID, top: top,
                                 previousTop: previousTop, members: Set(group.compactMap(\.binding?.window)), known: known)
        previousTop = top ?? previousTop
        if case .lost = step {} else { missing = 0 }
        switch step {
        case .nothing: lifts = 0; liftWait = 0
        case .cover: cover(rows)
        case .lift(let windows): lift(windows, rows)
        case .focus(let window): current = window
        case .lost(let windows):
            // The list can miss a window for a moment while it changes size.
            missing += 1
            guard missing >= Self.missingLooks || windows.allSatisfy({ staged[$0]?.handle.isGone != false }) else { return }
            for window in windows { takeOut(window) }
        case .follow(let binding):
            guard let source = group.first(where: { $0.binding?.window == binding }) else { return }
            select(source)
        case .empty:
            current = nil
            arriving = 0
            message = "That window was closed or minimized. Choose another one, or go back to the grid."
            surface.coverEverything()
        }
    }

    /// The time to the next look: short while the person moves an edge or a window, or an
    /// app still comes forward. A button pressed over a split ends a long one early.
    private func pause() async {
        if grab != nil || stretch != nil { return (try? await Task.sleep(for: .milliseconds(16))) ?? () }
        if !settled || brisk > 0 || moving { return (try? await Task.sleep(for: .milliseconds(40))) ?? () }
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(40))
            if showsSplit, system.pointerIsDown { return }
        }
    }

    private func watch() {
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                // Look quickly while an app is still coming forward.
                await self?.pause()
                guard !Task.isCancelled, let self else { return }
                if self.brisk > 0 { self.brisk -= 1 }
                self.check()
            }
        }
        if observer == nil {
            observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        }
    }

    /// Puts every window back where it was. Returns a message if one could not be moved;
    /// that window is remembered and tried again next time.
    @discardableResult func end() -> String? {
        guard active || !staged.isEmpty else { return nil }
        active = false
        release()
        watcher?.cancel()
        watcher = nil
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        for (binding, item) in staged {
            if item.handle.isGone { staged[binding] = nil; continue }
            if item.handle.frame.map({ TileGrid.matches($0, item.original) }) != true {
                item.handle.place(item.original)
            }
            if item.handle.frame.map({ TileGrid.matches($0, item.original) }) == true { staged[binding] = nil }
            else { staged[binding]?.cell = nil }
        }
        surface?.close()
        surface = nil
        split = SplitLayout()
        drag = nil
        notice = nil
        current = nil
        message = nil
        members = { [] }
        guard !staged.isEmpty else { return nil }
        return staged.count == 1 ? "One window could not be put back in its old place."
            : "\(staged.count) windows could not be put back in their old places."
    }
}

// MARK: macOS

@MainActor
final class LiveSiloSystem: SiloSystem {
    var isTrusted: Bool { AXIsProcessTrusted() }
    var frontPID: Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var pointer: CGPoint? { CGEvent(source: nil)?.location }

    func rows() -> [SiloRow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { item in
            guard item[kCGWindowLayer as String] as? Int == 0,
                  let rect = Self.bounds(item), rect.width >= 100, rect.height >= 60,
                  let binding = Self.binding(item) else { return nil }
            return SiloRow(binding: binding, frame: rect)
        }
    }

    func resolve(_ source: Source, avoiding: [any SiloHandle]) throws -> any SiloHandle {
        try resolve(source, avoiding: avoiding, attempts: 4)
    }

    /// Accessibility can add the app's name to a title that the window list gives without it,
    /// as Chrome does: "News - Google Chrome".
    nonisolated static func same(_ accessible: String?, _ listed: String) -> Bool {
        guard let accessible else { return false }
        return accessible == listed || (!listed.isEmpty && accessible.hasPrefix(listed + " - "))
    }

    /// `attempts` above one waits for a window list that trails a window that just moved.
    func resolve(_ source: Source, avoiding: [any SiloHandle], attempts: Int) throws -> any SiloHandle {
        guard let binding = source.binding?.window, let app = NSRunningApplication(processIdentifier: binding.processID),
              app.bundleIdentifier == source.bundleID
        else { throw TileFailure("That window is no longer available.") }
        return try resolve(binding, app: app, name: source.appName, avoiding: avoiding, attempts: attempts)
    }

    private func resolve(_ binding: WindowBinding, app: NSRunningApplication, name: String,
                         avoiding: [any SiloHandle], attempts: Int = 4) throws -> any SiloHandle {
        guard let info = Self.info(binding) else { throw TileFailure("That window is no longer available.") }
        guard info[kCGWindowIsOnscreen as String] as? Bool == true else {
            throw TileFailure("\(name)’s window is minimized, hidden or on another Space.")
        }
        let application = AXUIElementCreateApplication(binding.processID)
        AXUIElementSetMessagingTimeout(application, 0.5)
        let taken = avoiding.compactMap { ($0 as? LiveSiloHandle)?.element }
        var matches: [AXUIElement] = []
        // The window list can trail a window that has just moved. Look again before giving up.
        for attempt in 0..<attempts where matches.isEmpty {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.05) }
            guard let info = Self.info(binding), let rect = Self.bounds(info) else { break }
            matches = (axElements(AX.copy(application, kAXWindowsAttribute)) ?? []).filter { element in
                guard let frame = AX.frame(element), TileGrid.matches(frame, rect) else { return false }
                return !taken.contains { CFEqual($0, element) }
            }
            if matches.count > 1, let title = info[kCGWindowName as String] as? String {
                matches = matches.filter { Self.same(AX.copy($0, kAXTitleAttribute) as? String, title) }
            }
        }
        guard matches.count == 1, let element = matches.first else {
            throw TileFailure(matches.isEmpty
                ? "\(name) did not let Skybridge reach that window."
                : "\(name) has windows that Skybridge can’t tell apart. Move one of them and try again.")
        }
        if AX.copy(element, "AXFullScreen") as? Bool == true {
            throw TileFailure("\(name) is in full screen. Leave full screen to work on it here.")
        }
        AXUIElementSetMessagingTimeout(element, 0.5)
        return LiveSiloHandle(app: app, element: element)
    }

    /// Raises one window where it is, without staging it. False when Accessibility is off
    /// or the window cannot be matched with certainty; the caller then asks macOS instead.
    static func bringForward(_ source: Source) -> Bool {
        let system = LiveSiloSystem()
        // The window has not been moved, so one look is enough: a click never waits here.
        guard system.isTrusted, let handle = try? system.resolve(source, avoiding: [], attempts: 1) else { return false }
        handle.raise()
        return true
    }

    static func title(_ binding: WindowBinding) -> String? { info(binding)?[kCGWindowName as String] as? String }

    private static func info(_ binding: WindowBinding) -> [String: Any]? {
        (CGWindowListCopyWindowInfo([.optionIncludingWindow], binding.windowID) as? [[String: Any]])?
            .first { Self.binding($0) == binding }
    }

    private static func binding(_ item: [String: Any]) -> WindowBinding? {
        guard let id = (item[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
              let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { return nil }
        return WindowBinding(processID: pid, windowID: id)
    }

    private static func bounds(_ item: [String: Any]) -> CGRect? {
        (item[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
    }
}

private enum AX {
    static func copy(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        // An app that hangs must not hold Skybridge up. The limit belongs to one element.
        AXUIElementSetMessagingTimeout(element, 0.5)
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let position = copy(element, kAXPositionAttribute), let extent = copy(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeBitCast(extent, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    static func settable(_ element: AXUIElement, _ key: String) -> Bool {
        var value: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, key as CFString, &value) == .success && value.boolValue
    }
}

@MainActor
final class LiveSiloHandle: SiloHandle {
    let element: AXUIElement
    private let app: NSRunningApplication

    init(app: NSRunningApplication, element: AXUIElement) {
        self.app = app
        self.element = element
    }

    var frame: CGRect? { AX.frame(element) }

    var isGone: Bool {
        if app.isTerminated { return true }
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }

    func place(_ target: CGRect, quick: Bool) {
        var size = target.size
        var point = target.origin
        guard let extent = AXValueCreate(.cgSize, &size), let origin = AXValueCreate(.cgPoint, &point) else { return }
        // Position again after the size: a resize can first clamp to the old display's edge.
        if frame?.size != target.size, AX.settable(element, kAXSizeAttribute) {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, origin)
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, extent)
        }
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, origin)
        // Setters can return before the app commits the frame. Wait briefly, reads only.
        try? TileGrid.verify(target, label: "", patience: quick ? 0.035 : 0.23) { AX.frame(element) }
    }

    func lift() { AXUIElementPerformAction(element, kAXRaiseAction as CFString) }

    func raise() {
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        Foreground.bring(app)
    }
}

/// Makes another app, or Skybridge itself, the front app.
@MainActor
enum Foreground {
    /// Seen live on macOS 26.5: without a Dock icon, plain `NSApp.activate()` is declined at
    /// launch, after a click on the menu bar icon, and when Skydive opens Skybridge. Then the
    /// grid shows with the Dock over it and no keyboard. This older request is granted.
    static func bringSkybridge() { NSApp.activate(ignoringOtherApps: true) }

    /// The Stack and the switcher never make Skybridge the active app, and macOS declines a
    /// cooperative request from an app that is not. So the app itself is asked first.
    static func bring(_ app: NSRunningApplication) {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5)
        if AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue) != .success {
            NSApp?.yieldActivation(to: app)
            app.activate()
        }
    }

    /// Waits for an app to be in front, and asks once more half way. False if it never is,
    /// or if `wanted` says that the person has moved on.
    static func arrives(looks: Int = 40, wanted: () -> Bool, isFront: () -> Bool, again: () -> Void,
                        pause: () async -> Void = { try? await Task.sleep(for: .milliseconds(25)) }) async -> Bool {
        for look in 0..<looks {
            guard wanted() else { return false }
            if isFront() { return true }
            if look == looks / 2 { again() }
            await pause()
        }
        return wanted() && isFront()
    }
}

// MARK: Beside the Stack

extension LiveSiloSystem: StackSpaceSystem {
    var pointerIsDown: Bool { NSEvent.pressedMouseButtons != 0 }
    var displays: [CGRect] {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.map { StackLayout.flip($0.frame, primaryHeight: height) }
    }

    func neighbors() -> [StackNeighbor] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        let own = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { item in
            guard item[kCGWindowLayer as String] as? Int == 0,
                  (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
                  let rect = Self.bounds(item), rect.width >= 100, rect.height >= 60,
                  let binding = Self.binding(item), binding.processID != own else { return nil }
            return StackNeighbor(binding: binding, frame: rect)
        }
    }

    func handle(for binding: WindowBinding, avoiding: [any SiloHandle]) -> (any SiloHandle)? {
        guard let app = NSRunningApplication(processIdentifier: binding.processID),
              app.activationPolicy == .regular else { return nil }
        return try? resolve(binding, app: app, name: app.localizedName ?? "", avoiding: avoiding)
    }
}

// MARK: Backdrop and switcher

/// A panel that never takes keyboard focus and never rises over the app when clicked.
private final class SiloPanel: NSPanel {
    var clicked: () -> Void = {}
    /// Has the space between split windows, on the backdrop.
    weak var lines: Silo?
    private var pulls = false
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(_ frame: CGRect, level: NSWindow.Level) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = level != .normal
        self.level = level
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isRestorable = false
        animationBehavior = .none
        backgroundColor = .clear
        isOpaque = false
        collectionBehavior = [.fullScreenNone, .ignoresCycle]
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where lines?.takeLine() == true:
            pulls = true
            return NSApp.preventWindowOrdering()
        case .leftMouseDragged where pulls: return lines?.pullLine() ?? ()
        case .leftMouseUp where pulls:
            pulls = false
            return lines?.letGoOfLine() ?? ()
        case .mouseMoved:
            if let line = lines?.lineUnderPointer {
                (line.x == nil ? NSCursor.resizeUpDown : line.y == nil ? .resizeLeftRight : .crosshair).set()
            }
        default: break
        }
        super.sendEvent(event)
        if event.type == .leftMouseDown || event.type == .rightMouseDown { clicked() }
    }
}

private final class SiloHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        NSApp.preventWindowOrdering()
        super.mouseDown(with: event)
    }
}

@MainActor
final class SiloPanels: SiloSurface {
    private let backdrop = SiloPanel(.zero, level: .normal)
    private let rail = SiloPanel(.zero, level: .floating)
    /// Over the windows during a drag. Clicks go through it.
    private let hint = SiloPanel(.zero, level: NSWindow.Level(NSWindow.Level.floating.rawValue + 1))
    private weak var silo: Silo?
    private var curtain: DockCurtain?
    var backdropID: UInt32 { UInt32(max(0, backdrop.windowNumber)) }
    var isOnActiveSpace: Bool { backdrop.isOnActiveSpace }

    init<Rail: View>(silo: Silo, @ViewBuilder rail content: @escaping () -> Rail) {
        self.silo = silo
        hint.ignoresMouseEvents = true
        backdrop.backgroundColor = .black
        backdrop.isOpaque = true
        backdrop.clicked = { [weak silo] in silo?.check() }
        backdrop.lines = silo
        backdrop.acceptsMouseMovedEvents = true
        fill = { [backdrop, rail, weak silo] in
            guard let silo else { return }
            backdrop.contentView = SiloHostingView(rootView: SiloStage(silo: silo))
            rail.contentView = SiloHostingView(rootView: SiloRail(content: content))
        }
    }
    private var fill: (() -> Void)?

    func furnish() {
        fill?()
        fill = nil
    }

    func open(on screen: NSScreen, visible: CGRect) {
        backdrop.setFrame(screen.frame, display: false)
        rail.setFrame(SiloLayout.rail(in: visible), display: false)
        hint.setFrame(screen.frame, display: false)
        let primary = NSScreen.screens.first?.frame.height ?? screen.frame.height
        corner = CGPoint(x: screen.frame.minX, y: primary - screen.frame.maxY)
        backdrop.orderFrontRegardless()
        rail.orderFrontRegardless()
        curtain?.close()
        curtain = DockChoice.shared.alwaysShows ? nil : DockCurtain(display: screen.frame, visible: visible)
    }

    func cover(below window: UInt32) { backdrop.order(.below, relativeTo: Int(window)) }
    func coverEverything() { backdrop.orderFrontRegardless() }
    private var corner = CGPoint.zero
    func hideSwitcher() { rail.orderOut(nil) }
    func showDrop(_ shows: Bool) {
        // Made for the first drag. Most visits to the stage have none.
        if shows, let silo, !(hint.contentView is NSHostingView<SplitDropView>) {
            hint.contentView = NSHostingView(rootView: SplitDropView(silo: silo, origin: corner))
        }
        if !shows { hint.orderOut(nil) } else if !hint.isVisible { hint.orderFrontRegardless() }
    }
    func close() { curtain?.close(); curtain = nil; hint.close(); rail.close(); backdrop.close() }
}

/// Rebuilds the switcher whenever what it reads changes, such as the current window.
private struct SiloRail<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

private struct SiloStage: View {
    let silo: Silo
    var body: some View {
        ZStack {
            GlassDesktop()
            if let message = silo.message {
                Label(message, systemImage: "macwindow")
                    .font(.title3).foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(20).desktopGlass(RoundedRectangle(cornerRadius: 18))
                    .frame(maxWidth: 520).padding(.leading, SiloLayout.railWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
    }
}
