import AppKit
import SkybridgeCore
import SwiftUI
import Testing
@testable import Skybridge

/// A small desktop with a real window order, so a test can ask what the person would see.
@MainActor
private final class FakeDesktop: SiloSystem, SiloSurface {
    final class Window: SiloHandle {
        unowned let desktop: FakeDesktop
        let binding: WindowBinding
        var rect: CGRect
        var minimum = CGSize.zero
        var maximum = CGSize(width: 9999, height: 9999)
        var gone = false
        var stuck = false
        init(_ desktop: FakeDesktop, _ binding: WindowBinding, _ rect: CGRect) {
            self.desktop = desktop; self.binding = binding; self.rect = rect
        }
        var frame: CGRect? { gone ? nil : rect }
        var isGone: Bool { gone }
        func place(_ frame: CGRect, quick: Bool) {
            guard !stuck else { return }
            rect = CGRect(x: frame.minX, y: frame.minY,
                          width: min(maximum.width, max(minimum.width, frame.width)),
                          height: min(maximum.height, max(minimum.height, frame.height)))
        }
        func raise() { desktop.front(self) }
        func lift() {
            desktop.lifts += 1
            guard !desktop.refusesToLift else { return }
            // As macOS does: beneath the front app's window, unless it is that app's own.
            let front = desktop.order.filter { $0 != binding.windowID }.firstIndex { id in
                desktop.windows.contains { $0.binding.windowID == id && $0.binding.processID == desktop.frontPID }
            }
            let place = desktop.frontPID == binding.processID ? 0 : front.map { $0 + 1 } ?? 0
            desktop.move(binding.windowID, to: place)
        }
    }

    static let backdrop: UInt32 = 999
    var windows: [Window] = []
    var order: [UInt32] = [] { didSet { if listed != nil, order != oldValue { late.append(order) } } }
    var isTrusted = true
    var pointerIsDown = false
    /// Windows that the list still has in an old place.
    var trailing: [UInt32: CGRect] = [:]
    var pointer: CGPoint?
    var frontPID: Int32?
    var isOnActiveSpace = true
    var backdropID: UInt32 { Self.backdrop }
    var refuses: Set<UInt32> = []
    var isClosed = false
    var refusesToLift = false
    var lifts = 0
    var showsDrop = false
    /// What the window list still says while the Mac is busy. Nil when it keeps up.
    var listed: [UInt32]?
    /// The orders that the list has yet to show.
    private var late: [[UInt32]] = []
    func trail() { listed = order; late = [] }
    func catchUp(_ steps: Int) {
        for _ in 0..<min(steps, late.count) { listed = late.removeFirst() }
    }
    func showDrop(_ shows: Bool) { showsDrop = shows }

    func add(_ pid: Int32, _ id: UInt32, _ rect: CGRect = CGRect(x: 10, y: 40, width: 600, height: 400)) -> Window {
        let window = Window(self, WindowBinding(processID: pid, windowID: id), rect)
        windows.append(window)
        order.insert(id, at: 0)
        return window
    }
    /// In one step: a window that moves is never missing from the list.
    func move(_ id: UInt32, to place: Int) {
        var next = order.filter { $0 != id }
        next.insert(id, at: place)
        order = next
    }
    func front(_ window: Window) {
        move(window.binding.windowID, to: 0)
        frontPID = window.binding.processID
    }
    func close(_ window: Window) {
        window.gone = true
        order.removeAll { $0 == window.binding.windowID }
    }
    /// The windows not hidden behind the backdrop.
    var showing: [UInt32] { Array(order.prefix { $0 != Self.backdrop }) }

    func rows() -> [SiloRow] {
        (listed ?? order).map { id in
            SiloRow(binding: windows.first { $0.binding.windowID == id }?.binding
                ?? WindowBinding(processID: 1, windowID: id), frame: trailing[id] ?? windows.first { $0.binding.windowID == id }?.rect)
        }
    }
    func resolve(_ source: Source, avoiding: [any SiloHandle]) throws -> any SiloHandle {
        guard let window = windows.first(where: { $0.binding == source.binding?.window }), !window.gone,
              !refuses.contains(window.binding.windowID) else { throw TileFailure("cannot match") }
        return window
    }
    func open(on screen: NSScreen, visible: CGRect) { coverEverything() }
    var showsSwitcher = true
    func furnish() {}
    func hideSwitcher() { showsSwitcher = false }
    func cover(below window: UInt32) {
        let others = order.filter { $0 != Self.backdrop }
        move(Self.backdrop, to: others.firstIndex(of: window).map { $0 + 1 } ?? 0)
    }
    func coverEverything() {
        order.removeAll { $0 == Self.backdrop }
        order.insert(Self.backdrop, at: 0)
    }
    func close() { order.removeAll { $0 == Self.backdrop }; isClosed = true }
}

@MainActor @Suite struct SiloTests {
    private let stage = CGRect(x: 264, y: 44, width: 1400, height: 900)

    private func source(_ window: FakeDesktop.Window) -> Source {
        var source = Source(callsign: Callsign("SF")!, alias: "Fixture", kind: .window, appName: "Fixture")
        // Discovery records the display too, and it changes when a window moves.
        source.binding = window.binding
        source.binding?.displayID = 7
        return source
    }
    private func start(_ desktop: FakeDesktop, _ windows: [FakeDesktop.Window]) -> (Silo, [Source]) {
        let silo = Silo(system: desktop)
        let sources = windows.map(source)
        desktop.coverEverything()
        silo.begin(stage: stage, surface: desktop, members: { sources })
        silo.select(sources[0])
        silo.check()
        return (silo, sources)
    }

    @Test func onlyTheChosenWindowShowsAndSwitchingReplacesIt() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11), sibling = desktop.add(1, 12), b = desktop.add(2, 21)
        _ = desktop.add(3, 31)
        let (silo, sources) = start(desktop, [a, sibling, b])
        #expect(desktop.showing == [11] && silo.current == a.binding && silo.settled)
        for (window, item) in zip([sibling, b, a], [sources[1], sources[2], sources[0]]) {
            silo.select(item)
            silo.check()
            #expect(desktop.showing == [window.binding.windowID])
            #expect(desktop.frontPID == window.binding.processID)
            #expect(stage.contains(window.rect))
        }
    }

    @Test func leavingPutsEveryWindowBackAndRemovesTheBackdrop() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11, CGRect(x: 5, y: 30, width: 1900, height: 1000))
        let b = desktop.add(2, 21, CGRect(x: -900, y: 80, width: 500, height: 300))
        let untouched = desktop.add(3, 31)
        let before = [a.rect, b.rect, untouched.rect]
        let (silo, sources) = start(desktop, [a, b])
        #expect(a.rect.width == stage.width)
        silo.select(sources[1])
        #expect(b.rect.size == before[1].size)
        #expect(silo.end() == nil)
        #expect([a.rect, b.rect, untouched.rect] == before)
        #expect(!silo.active && desktop.isClosed)
    }

    @Test func aWindowThatCannotBePutBackIsReportedAndTriedAgain() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11)
        let original = a.rect
        let (silo, _) = start(desktop, [a])
        a.stuck = true
        #expect(silo.end() != nil)
        a.stuck = false
        #expect(silo.end() == nil)
        #expect(a.rect == original)
    }

    @Test func aWindowHeldByADialogMovesToTheStageWhenItCloses() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11)
        let original = a.rect
        a.stuck = true
        desktop.order.insert(50, at: 0)
        let (silo, _) = start(desktop, [a])
        for _ in 0..<3 { silo.check() }
        #expect(a.rect == original)
        a.stuck = false
        desktop.order.removeAll { $0 == 50 }
        silo.check()
        #expect(stage.contains(a.rect))
        // From then on it is the person's to move.
        a.rect.origin = CGPoint(x: 0, y: 0)
        desktop.order.append(60)
        silo.check()
        #expect(a.rect.origin == .zero)
        silo.end()
        #expect(a.rect == original)
    }

    /// Seen live with a print dialog that was open before its window came on stage: closing it
    /// put the window back in its old place, partly under the switcher.
    @Test func aWindowMovedBackByAClosingDialogReturnsToTheStage() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11)
        let original = a.rect
        desktop.order.insert(50, at: 0)
        let (silo, _) = start(desktop, [a])
        silo.check()
        #expect(stage.contains(a.rect))
        desktop.order.removeAll { $0 == 50 }
        silo.check()
        // macOS moves it only after the dialog has gone.
        a.rect = original
        silo.check()
        #expect(stage.contains(a.rect))
        silo.end()
        #expect(a.rect == original)
    }

    @Test func dialogsStayOnTheStageButOldWindowsDoNot() {
        let desktop = FakeDesktop()
        let sibling = desktop.add(1, 12), a = desktop.add(1, 11)
        let (silo, _) = start(desktop, [a])
        let dialog = desktop.add(1, 13)
        silo.check()
        #expect(desktop.showing == [13, 11] && silo.current == a.binding)
        // Clicking back into the document must not hide the dialog.
        desktop.front(a)
        silo.check()
        #expect(desktop.showing == [11, 13])
        desktop.close(dialog)
        // The app brings its other window up behind the current one.
        desktop.front(sibling)
        desktop.front(a)
        silo.check()
        #expect(desktop.showing == [11])
    }

    @Test func commandTabToAGroupWindowFollowsIt() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11), other = desktop.add(2, 22), b = desktop.add(2, 21)
        let (silo, _) = start(desktop, [a, b])
        desktop.front(other)
        desktop.front(b)
        silo.check()
        #expect(silo.current == b.binding && desktop.showing == [21] && stage.contains(b.rect))
    }

    /// Seen with real windows: right after a switch, the list still had the old window on top.
    @Test func aLateWindowListDoesNotUndoASwitch() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11), b = desktop.add(1, 12)
        let (silo, sources) = start(desktop, [a, b])
        silo.select(sources[1])
        let real = desktop.order
        desktop.order = [11, FakeDesktop.backdrop, 12]
        silo.check()
        #expect(silo.current == b.binding && !silo.settled)
        desktop.order = real
        silo.check()
        #expect(silo.current == b.binding && silo.settled && desktop.showing == [12])
        // From here on, the same change is the person's own.
        desktop.front(a)
        silo.check()
        #expect(silo.current == a.binding)
    }

    @Test func aNewWindowIsNotMovedWhenItJoinsTheGroup() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11)
        let silo = Silo(system: desktop)
        var group = [source(a)]
        silo.begin(stage: stage, surface: desktop, members: { group })
        silo.select(group[0])
        silo.check()
        let fresh = desktop.add(1, 14)
        let place = fresh.rect
        silo.check()
        group.append(source(fresh))
        silo.check()
        #expect(silo.current == a.binding && fresh.rect == place && desktop.showing == [14, 11])
    }

    @Test func closingTheWindowEmptiesTheStageWithoutShowingTheDesktop() {
        let desktop = FakeDesktop()
        let b = desktop.add(2, 21), a = desktop.add(1, 11)
        let (silo, sources) = start(desktop, [a, b])
        desktop.close(a)
        silo.check()
        #expect(silo.current == nil && silo.message != nil && desktop.showing.isEmpty)
        silo.select(sources[1])
        silo.check()
        #expect(desktop.showing == [21] && silo.message == nil && b.binding == silo.current)
    }

    @Test func anUnmatchedWindowIsNeverMoved() {
        let desktop = FakeDesktop()
        let b = desktop.add(2, 21), a = desktop.add(1, 11)
        let (silo, sources) = start(desktop, [a, b])
        desktop.refuses = [21]
        let place = b.rect
        silo.select(sources[1])
        silo.check()
        #expect(b.rect == place && silo.current == nil && silo.message == "cannot match" && desktop.showing.isEmpty)
    }

    @Test func anotherSpaceIsLeftAlone() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11)
        let (silo, _) = start(desktop, [a])
        desktop.isOnActiveSpace = false
        desktop.order = [31]
        silo.check()
        #expect(silo.current == a.binding && desktop.order == [31])
    }

    @Test func aWindowWithALargeMinimumKeepsItsTitleBarOnTheStage() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11, CGRect(x: 0, y: 30, width: 1900, height: 1000))
        a.minimum = CGSize(width: 1600, height: 950)
        _ = start(desktop, [a])
        #expect(a.rect.origin == stage.origin)
    }

    // MARK: Splitting

    private func frames(_ windows: [FakeDesktop.Window]) -> [CGRect] { windows.map(\.rect) }

    /// Drops at a point given as a part of the stage.
    private func drop(_ silo: Silo, _ source: Source, _ x: CGFloat, _ y: CGFloat) {
        let point = CGPoint(x: stage.minX + stage.width * x, y: stage.minY + stage.height * y)
        if let drop = silo.drop(of: source.binding!.window, at: point) { silo.split(with: source, drop) }
        for _ in 0..<3 { silo.check() }
    }

    private func four(_ desktop: FakeDesktop) -> (Silo, [FakeDesktop.Window], [Source]) {
        let windows = (1...5).map { desktop.add(Int32($0), UInt32($0 * 10 + 1)) }
        let (silo, sources) = start(desktop, windows)
        drop(silo, sources[1], 0.9, 0.5)
        drop(silo, sources[2], 0.9, 0.9)
        drop(silo, sources[3], 0.1, 0.9)
        return (silo, windows, sources)
    }

    @Test func droppingWindowsBuildsAGridOfFourAndLeavingPutsThemBack() {
        let desktop = FakeDesktop()
        let (silo, windows, _) = four(desktop)
        let shown = Array(windows.prefix(4))
        #expect(silo.showsSplit && silo.split.count == 4)
        #expect(Set(desktop.showing) == [11, 21, 31, 41] && desktop.frontPID == 4)
        // Reading order: first top left, second top right, fourth bottom left, third bottom right.
        #expect(silo.split.windows.map(\.windowID) == [11, 21, 41, 31])
        for window in shown {
            #expect(stage.contains(window.rect))
            #expect(shown.allSatisfy { $0 === window || !$0.rect.intersects(window.rect) })
        }
        #expect(silo.end() == nil)
        #expect(windows.allSatisfy { $0.rect == CGRect(x: 10, y: 40, width: 600, height: 400) })
        #expect(!silo.showsSplit && silo.split.count == 0)
    }

    @Test func aFifthWindowReplacesTheOneItIsDroppedOn() {
        let desktop = FakeDesktop()
        let (silo, windows, sources) = four(desktop)
        let place = windows[1].rect
        #expect(silo.drop(of: windows[4].binding, at: CGPoint(x: place.midX, y: place.midY))?.replaces == windows[1].binding)
        drop(silo, sources[4], 0.9, 0.1)
        #expect(silo.split.windows.map(\.windowID) == [11, 51, 41, 31] && windows[4].rect == place)
        #expect(Set(desktop.showing) == [11, 51, 41, 31])
        // One that is there already changes places instead.
        drop(silo, sources[0], 0.9, 0.9)
        #expect(silo.split.windows.map(\.windowID) == [31, 51, 41, 11])
    }

    @Test func anotherWindowOpensAloneAndTheSplitComesBack() {
        let desktop = FakeDesktop()
        let (silo, windows, sources) = four(desktop)
        let before = frames(Array(windows.prefix(4)))
        silo.select(sources[4])
        silo.check()
        #expect(desktop.showing == [51] && !silo.showsSplit && silo.split.count == 4)
        silo.select(sources[2])
        silo.check()
        #expect(silo.showsSplit && silo.current == windows[2].binding)
        #expect(Set(desktop.showing) == [11, 21, 31, 41] && frames(Array(windows.prefix(4))) == before)
    }

    @Test func takingWindowsOutGivesTheirRoomToTheOthers() {
        let desktop = FakeDesktop()
        let (silo, windows, _) = four(desktop)
        silo.takeOut(windows[3].binding)
        silo.check()
        #expect(Set(desktop.showing) == [11, 21, 31])
        #expect(windows[0].rect.height == stage.height)
        silo.takeOut(windows[0].binding)
        silo.takeOut(windows[1].binding)
        silo.check()
        #expect(desktop.showing == [31] && !silo.showsSplit && silo.split.count == 0)
        // Alone again, at its own size.
        #expect(windows[2].rect.size == CGSize(width: 600, height: 400) && stage.contains(windows[2].rect))
    }

    @Test func aClosedWindowLeavesTheSplitAndTheOthersFillIt() {
        let desktop = FakeDesktop()
        let (silo, windows, _) = four(desktop)
        desktop.close(windows[1])
        silo.check()
        #expect(silo.split.count == 3 && silo.message == nil)
        #expect(windows[2].rect.height == stage.height)
        // A window that is only missing from the list for a moment stays.
        desktop.order.removeAll { $0 == 11 }
        silo.check()
        #expect(silo.split.count == 3)
        desktop.order.append(11)
        for _ in 0..<3 { silo.check() }
        #expect(silo.split.count == 3 && Set(desktop.showing) == [11, 31, 41])
        for window in windows { desktop.close(window) }
        silo.check()
        #expect(silo.current == nil && silo.message != nil && desktop.showing.isEmpty)
    }

    @Test func clickingAnotherWindowOfTheSplitOnlyMovesTheMark() {
        let desktop = FakeDesktop()
        let (silo, windows, _) = four(desktop)
        let before = frames(windows)
        desktop.front(windows[0])
        silo.check()
        #expect(silo.current == windows[0].binding && silo.showsSplit && frames(windows) == before)
    }

    /// Drags a window by its title bar, as the person does: the app moves, nothing else.
    private func pull(_ desktop: FakeDesktop, _ silo: Silo, _ window: FakeDesktop.Window, to x: CGFloat, _ y: CGFloat, steps: Int = 10) {
        let from = window.rect.origin
        desktop.pointerIsDown = true
        for step in 1...steps {
            let part = CGFloat(step) / CGFloat(steps)
            window.rect.origin = CGPoint(x: from.x + (x - from.x) * part, y: from.y + (y - from.y) * part)
            desktop.pointer = CGPoint(x: window.rect.midX, y: window.rect.minY + 10)
            let held = window.rect
            silo.check()
            // Never taken out of the person's hand.
            #expect(window.rect == held)
        }
    }
    private func letGo(_ desktop: FakeDesktop, _ silo: Silo) {
        desktop.pointerIsDown = false
        for _ in 0..<4 { silo.check() }
    }
    private func expectLocked(_ silo: Silo, _ windows: [FakeDesktop.Window]) {
        for window in windows {
            #expect(stage.contains(window.rect))
            #expect(windows.allSatisfy { $0 === window || !$0.rect.intersects(window.rect) })
        }
        #expect(windows.map { $0.rect.width * $0.rect.height }.reduce(0, +) > stage.width * stage.height * 0.95)
    }

    /// Seen live: a window dragged by its title bar stayed lying over its neighbor.
    @Test func aWindowDraggedOverItsNeighborChangesPlacesWithIt() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11), b = desktop.add(2, 21)
        let (silo, sources) = start(desktop, [a, b])
        drop(silo, sources[1], 0.9, 0.5)
        let left = a.rect, right = b.rect, order = desktop.order
        // Not far enough to change places: it goes back.
        pull(desktop, silo, b, to: right.minX - 200, right.minY + 30)
        #expect(a.rect == left)
        letGo(desktop, silo)
        #expect(a.rect == left && b.rect == right)
        // Far enough: the other one moves aside during the drag, and back again.
        pull(desktop, silo, b, to: left.minX + 60, left.minY + 40)
        #expect(a.rect == right)
        pull(desktop, silo, b, to: right.minX, right.minY)
        #expect(a.rect == left)
        pull(desktop, silo, b, to: left.minX + 60, left.minY + 40)
        letGo(desktop, silo)
        #expect(a.rect == right && b.rect == left)
        #expect(desktop.order == order)
        #expect(silo.end() == nil && a.rect.width == 600 && b.rect.width == 600)
    }

    /// Pressing the pointer in a window just placed, while the list still has its old place.
    @Test func aLateWindowListIsNotTakenForADrag() {
        let desktop = FakeDesktop()
        let (silo, all, _) = four(desktop)
        let windows = Array(all.prefix(4)), before = frames(windows)
        desktop.pointerIsDown = true
        desktop.pointer = CGPoint(x: before[1].minX - 5, y: before[1].midY)
        silo.check()
        desktop.trailing = [21: before[0]]
        silo.check(); silo.check()
        desktop.trailing = [:]
        silo.check()
        letGo(desktop, silo)
        #expect(frames(windows) == before)
    }

    @Test func windowsOfThreeAndFourMakeRoomForADraggedOne() {
        for count in [3, 4] {
            for index in 0..<count {
                for (x, y) in [(0.0, 0.0), (0.5, 0.0), (0.0, 0.5), (0.5, 0.5), (0.3, 0.2), (-0.4, 0.9)] {
                    let desktop = FakeDesktop()
                    let (silo, all, _) = four(desktop)
                    if count == 3 { silo.takeOut(all[3].binding); silo.check() }
                    let windows = Array(all.prefix(count)), order = desktop.order
                    pull(desktop, silo, windows[index], to: stage.minX + stage.width * x, stage.minY + stage.height * y)
                    let others = windows.filter { $0 !== windows[index] }.map(\.rect)
                    letGo(desktop, silo)
                    expectLocked(silo, windows)
                    // Letting go moves only the window that was dragged.
                    #expect(windows.filter { $0 !== windows[index] }.map(\.rect) == others)
                    #expect(desktop.order == order && silo.split.count == count)
                }
            }
        }
    }

    /// Pulls an edge of a window, as the person does: only that window changes by itself.
    private enum Edge { case left, right, top, bottom, corner }
    private func stretch(_ desktop: FakeDesktop, _ silo: Silo, _ window: FakeDesktop.Window, _ edge: Edge, by amount: CGFloat,
                         steps: Int = 10, each: () -> Void = {}) {
        let from = window.rect
        desktop.pointerIsDown = true
        for step in 1...steps {
            let part = amount * CGFloat(step) / CGFloat(steps)
            switch edge {
            case .left: window.rect = CGRect(x: from.minX + part, y: from.minY, width: from.width - part, height: from.height)
            case .right: window.rect.size.width = from.width + part
            case .top: window.rect = CGRect(x: from.minX, y: from.minY + part, width: from.width, height: from.height - part)
            case .bottom: window.rect.size.height = from.height + part
            case .corner: window.rect.size = CGSize(width: from.width + part, height: from.height + part)
            }
            let now = window.rect
            desktop.pointer = switch edge {
            case .left: CGPoint(x: now.minX, y: now.midY)
            case .right: CGPoint(x: now.maxX, y: now.midY)
            case .top: CGPoint(x: now.midX, y: now.minY)
            case .bottom: CGPoint(x: now.midX, y: now.maxY)
            case .corner: CGPoint(x: now.maxX, y: now.maxY)
            }
            silo.check()
            // Never taken out of the person's hand.
            #expect(window.rect == now)
            each()
        }
    }

    /// Ryan's report: the right window grew over the left one, which kept its size, and
    /// everything went back on release.
    @Test func pullingTheLineBetweenTwoWindowsMakesOneLargerAndTheOtherSmaller() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11), b = desktop.add(2, 21)
        let (silo, sources) = start(desktop, [a, b])
        drop(silo, sources[1], 0.9, 0.5)
        let left = a.rect, right = b.rect, order = desktop.order
        var widths: [CGFloat] = []
        stretch(desktop, silo, b, .left, by: -300) { widths.append(a.rect.width) }
        // The neighbor follows during the drag, not only at the end.
        #expect(Set(widths).count > 5 && a.rect.width == left.width - 300 && b.rect.minX - a.rect.maxX == SplitLayout.gap)
        letGo(desktop, silo)
        #expect(a.rect.width == left.width - 300 && b.rect.width == right.width + 300)
        expectLocked(silo, [a, b])
        let kept = frames([a, b])
        for _ in 0..<30 { silo.check() }
        #expect(frames([a, b]) == kept && desktop.order == order)
        // The same line, from the other window, and back.
        stretch(desktop, silo, a, .right, by: 300)
        letGo(desktop, silo)
        #expect(frames([a, b]) == [left, right])
        #expect(silo.end() == nil && a.rect.width == 600 && b.rect.width == 600)
    }

    /// A person aims at the space between the windows as often as at an edge. That space is
    /// Skybridge's own, and a drag there used to do nothing.
    @Test func theSpaceBetweenTheWindowsIsAHandleToo() {
        let desktop = FakeDesktop()
        let (silo, all, _) = four(desktop)
        let windows = Array(all.prefix(4)), before = frames(windows), order = desktop.order
        func pull(from: CGPoint, by move: CGSize) {
            let start = windows[0].rect
            desktop.pointer = from
            desktop.pointerIsDown = true
            #expect(silo.takeLine())
            for step in 1...10 {
                desktop.pointer = CGPoint(x: from.x + move.width * CGFloat(step) / 10, y: from.y + move.height * CGFloat(step) / 10)
                silo.pullLine()
                silo.check()
            }
            // Follows during the drag, before the button is up.
            #expect(windows[0].rect.size == CGSize(width: start.width + move.width, height: start.height + move.height))
            desktop.pointerIsDown = false
            silo.letGoOfLine()
            for _ in 0..<30 { silo.check() }
        }
        let box = before[0]
        pull(from: CGPoint(x: box.maxX + 5, y: box.midY), by: CGSize(width: -120, height: 0))
        #expect(zip(windows, before).map { $0.rect.width - $1.width } == [-120, 120, 120, -120])
        pull(from: CGPoint(x: box.minX + 50, y: box.maxY + 5), by: CGSize(width: 0, height: 90))
        #expect(zip(windows, before).map { $0.rect.height - $1.height } == [90, 90, -90, -90])
        // Where they cross, both.
        pull(from: CGPoint(x: box.maxX - 115, y: box.maxY + 95), by: CGSize(width: 40, height: -30))
        expectLocked(silo, windows)
        #expect(desktop.order == order)
        // A window, the edge of the stage and a window alone have no line.
        desktop.pointer = CGPoint(x: box.midX, y: box.midY)
        #expect(!silo.takeLine())
        desktop.pointer = CGPoint(x: box.minX - 5, y: box.midY)
        #expect(!silo.takeLine())
    }

    /// The button can come up over another window, which then gets the event.
    @Test func aLineStopsAtTheSmallestSizeAndIsLetGoWithoutTheEvent() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11), b = desktop.add(2, 21)
        a.minimum = CGSize(width: 500, height: 300)
        let (silo, sources) = start(desktop, [a, b])
        drop(silo, sources[1], 0.9, 0.5)
        desktop.pointer = CGPoint(x: a.rect.maxX + 5, y: a.rect.midY)
        desktop.pointerIsDown = true
        #expect(silo.takeLine())
        for _ in 0..<40 { desktop.pointer?.x -= 10; silo.pullLine(); silo.check() }
        desktop.pointerIsDown = false
        for _ in 0..<30 { silo.check() }
        #expect(a.rect.width == 500 && b.rect.minX == a.rect.maxX + SplitLayout.gap)
        expectLocked(silo, [a, b])
        let kept = frames([a, b])
        desktop.pointer?.x -= 100
        silo.pullLine()
        #expect(frames([a, b]) == kept)
    }

    @Test func aLineMovesEveryWindowBesideItAndACornerMovesBoth() {
        let desktop = FakeDesktop()
        let (silo, all, _) = four(desktop)
        let windows = Array(all.prefix(4)), before = frames(windows)
        // Reading order: 0 and 1 above, 3 and 2 below.
        stretch(desktop, silo, windows[0], .right, by: 160)
        letGo(desktop, silo)
        #expect(zip(windows, before).map { $0.rect.width - $1.width } == [160, -160, -160, 160])
        stretch(desktop, silo, windows[2], .top, by: -120)
        letGo(desktop, silo)
        #expect(zip(windows, before).map { $0.rect.height - $1.height } == [-120, -120, 120, 120])
        stretch(desktop, silo, windows[0], .corner, by: 60)
        letGo(desktop, silo)
        #expect(windows[0].rect.width == before[0].width + 220 && windows[0].rect.height == before[0].height - 60)
        expectLocked(silo, windows)
        // Three windows: one tall, two beside it.
        silo.takeOut(windows[3].binding); silo.check()
        let tall = windows[0].rect
        stretch(desktop, silo, windows[1], .left, by: -100)
        letGo(desktop, silo)
        #expect(windows[0].rect.width == tall.width - 100 && windows[1].rect.width == windows[2].rect.width)
        expectLocked(silo, Array(windows.prefix(3)))
    }

    @Test func theLineStopsAtTheSmallestSizeAnAppAccepts() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11), b = desktop.add(2, 21)
        a.minimum = CGSize(width: 500, height: 300)
        let (silo, sources) = start(desktop, [a, b])
        drop(silo, sources[1], 0.9, 0.5)
        stretch(desktop, silo, b, .left, by: -400)
        letGo(desktop, silo)
        #expect(a.rect.width == 500 && b.rect.minX == a.rect.maxX + SplitLayout.gap)
        expectLocked(silo, [a, b])
        // It is not remembered as a wish for less: from here the line moves right away.
        stretch(desktop, silo, b, .left, by: 100)
        letGo(desktop, silo)
        #expect(a.rect.width == 600)
        expectLocked(silo, [a, b])
    }

    /// Before, one late answer made Skybridge think that the app could not get smaller.
    @Test func anAppThatWasOnceLateIsNotTakenForOneThatCannotShrink() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11), b = desktop.add(2, 21)
        let (silo, sources) = start(desktop, [a, b])
        drop(silo, sources[1], 0.9, 0.5)
        var step = 0
        stretch(desktop, silo, b, .left, by: -300) { step += 1; a.stuck = (3...6).contains(step) || step == 9 }
        a.stuck = false
        letGo(desktop, silo)
        #expect(a.rect.width == 395)
        expectLocked(silo, [a, b])
    }

    @Test func theLineIsStillThereAfterAnotherWindowWasOpen() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11), b = desktop.add(2, 21), c = desktop.add(3, 31)
        let (silo, sources) = start(desktop, [a, b, c])
        drop(silo, sources[1], 0.9, 0.5)
        stretch(desktop, silo, b, .left, by: -200)
        letGo(desktop, silo)
        let kept = frames([a, b])
        silo.select(sources[2]); silo.check()
        silo.select(sources[0]); for _ in 0..<3 { silo.check() }
        #expect(silo.showsSplit && frames([a, b]) == kept)
        // Changing places by the title bar still works.
        pull(desktop, silo, b, to: a.rect.minX, a.rect.minY + 5)
        letGo(desktop, silo)
        #expect(b.rect.minX == stage.minX && silo.split.windows == [b.binding, a.binding])
        expectLocked(silo, [a, b])
    }

    /// The switcher floats over every window, so it goes before the grid comes back.
    @Test func theSwitcherLeavesBeforeTheGridReturns() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11)
        let (silo, _) = start(desktop, [a])
        silo.hideSwitcher()
        #expect(!desktop.showsSwitcher && silo.active)
        #expect(silo.end() == nil)
    }

    /// An outer edge has no neighbor, and a size that an app or macOS chose is not a drag.
    @Test func onlyAnEdgeInThePersonsHandMovesALine() {
        let desktop = FakeDesktop()
        let (silo, all, _) = four(desktop)
        let windows = Array(all.prefix(4)), before = frames(windows)
        stretch(desktop, silo, windows[0], .left, by: 150)
        letGo(desktop, silo)
        #expect(frames(windows) == before)
        // By itself, with the pointer up.
        windows[0].rect.size.width += 200
        for _ in 0..<4 { silo.check() }
        #expect(frames(windows) == before)
        // The zoom button, or a double click on the title bar.
        desktop.pointerIsDown = true
        desktop.pointer = CGPoint(x: before[0].minX + 60, y: before[0].minY + 10)
        silo.check()
        windows[0].rect = stage
        silo.check(); silo.check()
        letGo(desktop, silo)
        #expect(frames(windows) == before)
    }

    @Test func aQuickDragAndAResizeInASplitLockInToo() {
        let desktop = FakeDesktop()
        let (silo, all, _) = four(desktop)
        let windows = Array(all.prefix(4)), before = frames(windows)
        // Over before Skybridge looked.
        windows[1].rect.origin.x -= 300
        for _ in 0..<4 { silo.check() }
        #expect(frames(windows) == before)
        // An edge pulled before Skybridge saw it on its way.
        desktop.pointerIsDown = true
        desktop.pointer = CGPoint(x: windows[0].rect.maxX, y: windows[0].rect.midY)
        silo.check()
        windows[0].rect.size.width += 200
        desktop.pointer?.x += 200
        letGo(desktop, silo)
        #expect(zip(windows, before).map { $0.rect.width - $1.width } == [200, -200, -200, 200])
        expectLocked(silo, windows)
    }

    @Test func aWindowAloneReturnsToItsPlaceButKeepsTheSizeItWasGiven() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11)
        let (silo, _) = start(desktop, [a])
        let before = a.rect
        pull(desktop, silo, a, to: 20, 500)
        letGo(desktop, silo)
        #expect(a.rect == before)
        a.rect.size = CGSize(width: 900, height: 700)
        let resized = a.rect
        for _ in 0..<4 { silo.check() }
        #expect(a.rect == resized)
        pull(desktop, silo, a, to: 20, 500)
        letGo(desktop, silo)
        #expect(a.rect.size == resized.size && abs(a.rect.midX - stage.midX) <= 1 && abs(a.rect.midY - stage.midY) <= 1)
    }

    /// An app that keeps moving its own window is left alone after a few tries.
    @Test func aWindowThatMovesItselfIsNotFoughtForEver() {
        let desktop = FakeDesktop()
        let (silo, windows, _) = four(desktop)
        var returned = 0
        for _ in 0..<60 {
            if windows[1].rect.minX != 300 { windows[1].rect.origin.x = 300; returned += 1 }
            silo.check()
        }
        #expect(returned <= 5)
        // Dragging it is a new start.
        pull(desktop, silo, windows[1], to: 900, 60)
        letGo(desktop, silo)
        expectLocked(silo, Array(windows.prefix(4)))
    }

    @Test func otherWindowsOfAnAppDoNotComeBetweenTheSplit() {
        let desktop = FakeDesktop()
        let (silo, windows, _) = four(desktop)
        let sibling = desktop.add(1, 12)
        // Known from before the split: show it, then return.
        silo.select(source(sibling)); silo.check()
        silo.select(source(windows[1])); silo.check()
        // Command-Tab brings both windows of the app forward.
        desktop.front(sibling)
        desktop.front(windows[0])
        for _ in 0..<3 { silo.check() }
        #expect(Set(desktop.showing) == [11, 21, 31, 41] && silo.current == windows[0].binding)
    }

    /// On a busy Mac the window list trails what Skybridge has just done. The backdrop was
    /// then put above windows of the split, a different one at every look, for seconds.
    @Test(arguments: [3, 4]) func aLateWindowListDoesNotMakeTheSplitFlicker(count: Int) {
        let desktop = FakeDesktop()
        let (silo, windows, _) = four(desktop)
        if count == 3 { silo.takeOut(windows[1].binding); silo.check() }
        let panes = Set(silo.split.windows.map(\.windowID))
        #expect(panes.count == count)
        // Seen live: one window of the split was left beneath the backdrop.
        desktop.order = (count == 4 ? [41, 11, 21] : [41, 11]) + [FakeDesktop.backdrop, 31, 51] + (count == 3 ? [21] : [])
        var orders = [desktop.order]
        for _ in 0..<40 {
            desktop.listed = desktop.order
            silo.check()
            orders.append(desktop.order)
        }
        #expect(orders.dropFirst(2).allSatisfy { Set($0.prefix(count)) == panes && $0[count] == FakeDesktop.backdrop })
        #expect(zip(orders, orders.dropFirst()).filter { $0 != $1 }.count <= 2)
    }

    /// The list catches up a part of the way, by chance, while windows are dropped in.
    @Test func windowsDroppedInOnABusyMacSettle() {
        for seed in 1...300 {
            var random = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15
            func chance(_ count: Int) -> Int {
                random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Int((random >> 33) % UInt64(count))
            }
            let desktop = FakeDesktop()
            let windows = (1...5).map { desktop.add(Int32($0), UInt32($0 * 10 + 1)) }
            let (silo, sources) = start(desktop, windows)
            desktop.trail()
            for (index, x, y) in [(1, 0.9, 0.5), (2, 0.9, 0.9), (3, 0.1, 0.9)] {
                let point = CGPoint(x: stage.minX + stage.width * x, y: stage.minY + stage.height * y)
                silo.split(with: sources[index], silo.drop(of: windows[index].binding, at: point)!)
                var orders: [[UInt32]] = []
                for _ in 0..<50 { desktop.catchUp(chance(5)); silo.check(); orders.append(desktop.order) }
                let panes = windows.prefix(index + 1).map(\.binding.windowID)
                #expect(silo.split.count == index + 1 && silo.current == windows[index].binding, "seed \(seed)")
                #expect(Set(desktop.showing) == Set(panes), "seed \(seed)")
                #expect(Set(orders.dropFirst(20)).count == 1, "seed \(seed), \(index + 1) windows")
            }
        }
    }

    /// Another app that keeps coming between must not be fought for ever, but once it has
    /// been calm the split is put in order again.
    @Test func theSplitStopsTryingAndTriesAgainAfterACalmMoment() {
        let desktop = FakeDesktop()
        let (silo, _, _) = four(desktop)
        desktop.lifts = 0
        for look in 0..<60 {
            desktop.order = look % 2 == 0 ? [41, 51, 11, 21, 31, FakeDesktop.backdrop] : [41, 51, 21, 11, 31, FakeDesktop.backdrop]
            silo.check()
        }
        #expect(desktop.lifts <= 6)
        for _ in 0..<12 { silo.check() }
        desktop.order = [41, 11, 51, 21, 31, FakeDesktop.backdrop]
        for _ in 0..<6 { silo.check() }
        #expect(Set(desktop.showing) == [11, 21, 31, 41])
    }

    @Test func anAppThatOnlyComesUpInFrontIsStillShown() {
        let desktop = FakeDesktop()
        let a = desktop.add(1, 11), other = desktop.add(3, 31), b = desktop.add(2, 21)
        let (silo, sources) = start(desktop, [a, b])
        drop(silo, sources[1], 0.9, 0.5)
        desktop.refusesToLift = true
        desktop.order = [21, other.binding.windowID, 11, FakeDesktop.backdrop]
        for _ in 0..<12 { silo.check() }
        #expect(Set(desktop.showing) == [11, 21] && desktop.frontPID == 2 && silo.current == b.binding)
    }

    @Test func aDialogStaysWhileTheSplitChanges() {
        let desktop = FakeDesktop()
        let b = desktop.add(2, 21), a = desktop.add(1, 11)
        let (silo, sources) = start(desktop, [a, b])
        _ = desktop.add(1, 13)
        silo.check()
        drop(silo, sources[1], 0.9, 0.5)
        #expect(Set(desktop.showing) == [11, 21, 13])
    }

    @Test func theOthersMakeRoomForAWindowThatStaysWide() {
        let desktop = FakeDesktop()
        let b = desktop.add(2, 21), a = desktop.add(1, 11)
        b.minimum.width = 900
        let (silo, sources) = start(desktop, [a, b])
        drop(silo, sources[1], 0.9, 0.5)
        #expect(b.rect.width == 900 && b.rect.maxX == stage.maxX && silo.notice == nil)
        #expect(a.rect.maxX < b.rect.minX && a.rect.minX == stage.minX)
    }

    @Test func windowsThatCannotFitOverlapOnTheStageAndSaySo() {
        let desktop = FakeDesktop()
        let b = desktop.add(2, 21), a = desktop.add(1, 11)
        a.minimum.width = 900; b.minimum.width = 900
        let (silo, sources) = start(desktop, [a, b])
        drop(silo, sources[1], 0.9, 0.5)
        #expect(stage.contains(a.rect) && stage.contains(b.rect) && silo.notice != nil)
        #expect(silo.showsSplit && desktop.showing.first == 21)
    }

    @Test func aSmallFixedWindowIsCentredInItsPlace() {
        let desktop = FakeDesktop()
        let b = desktop.add(2, 21), a = desktop.add(1, 11)
        b.maximum = CGSize(width: 230, height: 400)
        let (silo, sources) = start(desktop, [a, b])
        drop(silo, sources[1], 0.9, 0.5)
        #expect(b.rect.size == b.maximum && silo.notice == nil)
        #expect(abs(b.rect.midX - (stage.midX + stage.maxX + 5) / 2) <= 2 && abs(b.rect.midY - stage.midY) <= 1)
    }

    @Test func aWindowThatCannotBeMovedIsLeftOutAndNothingChanges() {
        let desktop = FakeDesktop()
        let c = desktop.add(3, 31), b = desktop.add(2, 21), a = desktop.add(1, 11)
        let (silo, sources) = start(desktop, [a, b, c])
        drop(silo, sources[1], 0.9, 0.5)
        let before = frames([a, b])
        c.stuck = true
        drop(silo, sources[2], 0.9, 0.9)
        #expect(silo.split.count == 2 && frames([a, b]) == before && silo.notice != nil)
        #expect(Set(desktop.showing) == [11, 21])
        desktop.refuses = [31]
        c.stuck = false
        silo.end()
        let (again, more) = start(desktop, [a, b, c])
        drop(again, more[2], 0.9, 0.5)
        #expect(!again.showsSplit && again.notice == "cannot match" && desktop.showing == [11])
    }

    @Test func aDragShowsWhereTheWindowLandsOnlyOverTheStage() {
        let desktop = FakeDesktop()
        let b = desktop.add(2, 21), a = desktop.add(1, 11)
        let (silo, _) = start(desktop, [a, b])
        func carry(_ window: FakeDesktop.Window, _ x: CGFloat, _ y: CGFloat) -> Bool {
            // Without a display the height of the main one counts as zero.
            silo.carry(window.binding, title: "", icon: nil, picture: nil, pointer: CGPoint(x: x, y: -y), name: { _ in "" })
        }
        #expect(!carry(b, 100, 300) && silo.drag == nil && !desktop.showsDrop)
        #expect(carry(b, stage.maxX - 20, stage.midY) && desktop.showsDrop)
        #expect(silo.drag?.drop?.region.minX ?? 0 > stage.midX)
        #expect(carry(b, stage.maxX + 500, stage.midY) && silo.drag?.drop == nil)
        // The window that is alone on the stage has nowhere else to go.
        #expect(carry(a, stage.maxX - 20, stage.midY) && silo.drag?.drop == nil)
        #expect(!carry(b, 100, 300) && silo.drag == nil && !desktop.showsDrop)
    }

    /// A browser brings its windows forward one after another while it moves a tab.
    @Test func nothingIsFollowedWhileATabMoves() {
        let desktop = FakeDesktop()
        let c = desktop.add(3, 31), b = desktop.add(2, 21), a = desktop.add(1, 11)
        let (silo, sources) = start(desktop, [a, b, c])
        drop(silo, sources[1], 0.9, 0.5)
        silo.pause()
        desktop.front(c)
        for _ in 0..<3 { silo.check() }
        #expect(silo.current == b.binding && silo.showsSplit)
        silo.resume()
        for _ in 0..<3 { silo.check() }
        #expect(Set(desktop.showing) == [11, 21] && desktop.frontPID == 2)
    }

    @Test func addingWithoutADragFillsTheNextPlace() {
        let desktop = FakeDesktop()
        let windows = (1...5).map { desktop.add(Int32($0), UInt32($0 * 10 + 1)) }
        let (silo, sources) = start(desktop, windows)
        for source in sources.dropFirst() { silo.add(source); silo.check() }
        #expect(silo.split.count == 4 && !silo.canAdd && !silo.split.contains(windows[4].binding))
        #expect(windows[0].rect.origin == stage.origin)
    }

    @Test func theStackComesBackOnlyOutsideSkybridge() {
        func applies(on: Bool = true, grid: Bool = true, busy: Bool = false, us: Bool = false, app: Bool = true) -> Bool {
            StackReturn.applies(on: on, onGrid: grid, busy: busy, skybridgeInFront: us, ordinaryAppInFront: app)
        }
        #expect(applies())
        #expect(!applies(on: false) && !applies(grid: false) && !applies(busy: true) && !applies(us: true))
        // A password or permission prompt is not another app the person went to.
        #expect(!applies(app: false))
    }

    @Test func theWayBackIsOnlyOfferedOutsideSkybridge() throws {
        let screen = try #require(NSScreen.main)
        let desktop = FakeDesktop()
        let session = DesktopSession()
        session.silo.begin(stage: stage, surface: desktop, members: { [] })
        session.offerReturn(on: screen)
        #expect(!session.offeringReturn)
        session.silo.end()
        session.offerReturn(on: screen)
        #expect(session.offeringReturn)
        session.show()
        #expect(!session.offeringReturn)
    }

    @Test func theStageAndTheSwitcherDoNotOverlap() {
        for visible in [CGRect(x: 0, y: 70, width: 1920, height: 980), CGRect(x: -1440, y: 34, width: 1440, height: 840)] {
            let rail = SiloLayout.rail(in: visible), stage = SiloLayout.stage(in: visible, primaryHeight: 1080)
            #expect(rail.maxX < stage.minX && stage.maxX <= visible.maxX)
            #expect(stage.height == rail.height && stage.minY == 1080 - rail.maxY)
        }
    }
}

/// Real windows, run by hand with SKYBRIDGE_LIVE_SILO=<pid of SkybridgeFixtures>. It takes
/// over the display for a few seconds and needs Accessibility for the shell that runs it.
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["SKYBRIDGE_LIVE_SILO"] != nil))
struct SiloLiveTests {
    @Test func realWindowsAreSiloedSwitchedAndPutBack() async throws {
        let pid = Int32(ProcessInfo.processInfo.environment["SKYBRIDGE_LIVE_SILO"]!)!
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let system = LiveSiloSystem()
        let rows = system.rows().filter { $0.binding.processID == pid }
        try #require(rows.count >= 3)
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        let sources = rows.map { row in
            var source = Source(callsign: Callsign("SF")!, alias: "Fixture", kind: .window, appName: "Fixtures", bundleID: bundle)
            source.binding = row.binding
            return source
        }
        let before = try sources.map { try system.resolve($0, avoiding: []).frame }
        let silo = Silo(system: system)
        let panels = SiloPanels(silo: silo) { Text("Switcher").frame(maxWidth: .infinity, maxHeight: .infinity) }
        let screen = try #require(NSScreen.main)
        try silo.enter(sources[0], on: screen, visible: screen.visibleFrame, surface: panels, members: { sources })
        for source in sources + sources.reversed() {
            silo.select(source)
            let start = ContinuousClock.now
            var alone = false
            for _ in 0..<50 where !alone {
                try await Task.sleep(for: .milliseconds(20))
                let now = system.rows()
                alone = now.first?.binding == source.binding && now.dropFirst().first?.id == panels.backdropID
                    && system.frontPID == pid
            }
            print("alone after", start.duration(to: .now))
            if !alone {
                print("wanted", source.binding!.windowID, "on stage", silo.current?.windowID ?? 0, "backdrop", panels.backdropID,
                      "front", NSWorkspace.shared.frontmostApplication?.localizedName ?? "none", "app", pid,
                      system.rows().prefix(6).map { "\($0.binding.processID):\($0.id)" })
            }
            #expect(alone && silo.current == source.binding)
        }
        if let shot = ProcessInfo.processInfo.environment["SKYBRIDGE_LIVE_SHOT"] {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = ["-x", shot]
            try task.run()
            task.waitUntilExit()
        }
        #expect(silo.end() == nil)
        let after = try sources.map { try system.resolve($0, avoiding: []).frame }
        #expect(before == after)
    }
}

/// macOS, but with a pointer that the test moves: Skybridge never moves the real one.
@MainActor private final class LiveDesktopWithTestPointer: SiloSystem {
    let live = LiveSiloSystem()
    var pointerIsDown = false
    var pointer: CGPoint?
    var isTrusted: Bool { live.isTrusted }
    var frontPID: Int32? { live.frontPID }
    func rows() -> [SiloRow] { live.rows() }
    func resolve(_ source: Source, avoiding: [any SiloHandle]) throws -> any SiloHandle { try live.resolve(source, avoiding: avoiding) }
}

/// Real windows of two apps, run by hand with SKYBRIDGE_LIVE_SPLIT=<pid>,<pid>. The first
/// app's window should refuse to get narrower than some 400 or 500 points. It takes over the display for
/// a few seconds. The windows are resized through Accessibility, not with the mouse.
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["SKYBRIDGE_LIVE_SPLIT"] != nil))
struct SplitLiveTests {
    @Test func realWindowsShareTheLineBetweenThem() async throws {
        let pids = ProcessInfo.processInfo.environment["SKYBRIDGE_LIVE_SPLIT"]!.split(separator: ",").compactMap { Int32($0) }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let system = LiveDesktopWithTestPointer()
        let sources = try pids.map { pid in
            var source = Source(callsign: Callsign("SF")!, alias: "Fixture", kind: .window, appName: "Fixture \(pid)",
                                bundleID: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier)
            source.binding = try #require(system.rows().first { $0.binding.processID == pid }).binding
            return source
        }
        let handles = try sources.map { try system.resolve($0, avoiding: []) }, before = handles.map(\.frame)
        let silo = Silo(system: system)
        let panels = SiloPanels(silo: silo) { Text("Switcher").frame(maxWidth: .infinity, maxHeight: .infinity) }
        let screen = try #require(NSScreen.main)
        try silo.enter(sources[0], on: screen, visible: screen.visibleFrame, surface: panels, members: { sources })
        defer { silo.end() }
        try await Task.sleep(for: .milliseconds(600))
        silo.add(sources[1])
        try await Task.sleep(for: .milliseconds(1500))
        let left = try #require(handles[0].frame), right = try #require(handles[1].frame)
        #expect(silo.showsSplit && right.minX - left.maxX == SplitLayout.gap)

        var slowest = Duration.zero
        /// Pulls the left edge of the right window to `x`.
        func pull(to x: CGFloat) async throws {
            let from = try #require(handles[1].frame)
            system.pointer = CGPoint(x: from.minX, y: from.midY)
            system.pointerIsDown = true
            try await Task.sleep(for: .milliseconds(250))
            for step in 1...25 {
                let edge = (from.minX + (x - from.minX) * CGFloat(step) / 25).rounded()
                handles[1].place(CGRect(x: edge, y: from.minY, width: from.maxX - edge, height: from.height))
                system.pointer = CGPoint(x: edge, y: from.midY)
                slowest = max(slowest, ContinuousClock().measure { silo.check() })
                try await Task.sleep(for: .milliseconds(16))
            }
        }
        func rest() async throws -> (CGRect, CGRect) {
            system.pointerIsDown = false
            try await Task.sleep(for: .milliseconds(1500))
            return (try #require(handles[0].frame), try #require(handles[1].frame))
        }
        // Left: the neighbor gives the room, already during the drag.
        try await pull(to: right.minX - 200)
        let during = try #require(handles[0].frame)
        #expect(abs(during.width - (left.width - 200)) <= 20)
        var now = try await rest()
        print("LIVE start", left, right, "\nLIVE during", during, "\nLIVE after -200", now, "slowest look", slowest)
        #expect(abs(now.0.width - (left.width - 200)) <= 1 && abs(now.1.width - (right.width + 200)) <= 1)
        #expect(now.1.minX - now.0.maxX == SplitLayout.gap)
        // Past the smallest size of the left one.
        slowest = .zero
        try await pull(to: stage(left, right).minX + 250)
        now = try await rest()
        print("LIVE past the limit", now, "slowest look", slowest)
        #expect(now.0.width >= 300 && now.0.width < left.width - 250 && now.1.minX - now.0.maxX == SplitLayout.gap)
        // And back the other way.
        try await pull(to: right.minX + 150)
        now = try await rest()
        print("LIVE after +150", now)
        #expect(abs(now.0.width - (left.width + 150)) <= 1 && now.1.minX - now.0.maxX == SplitLayout.gap)
        // The space between them, through the window that macOS gives the mouse there.
        let from = CGPoint(x: now.0.maxX + 5, y: now.0.midY), top = NSScreen.screens[0].frame.height
        let hit = NSWindow.windowNumber(at: CGPoint(x: from.x, y: top - from.y), belowWindowWithWindowNumber: 0)
        #expect(hit == Int(panels.backdropID))
        let backdrop = try #require(NSApp.window(withWindowNumber: hit))
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws {
            system.pointer = point
            system.pointerIsDown = type != .leftMouseUp
            let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: top - point.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: hit, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            slowest = max(slowest, ContinuousClock().measure { backdrop.sendEvent(event) })
        }
        slowest = .zero
        try mouse(.leftMouseDown, from)
        for step in 1...25 {
            try mouse(.leftMouseDragged, CGPoint(x: from.x - CGFloat(step) * 10, y: from.y))
            try await Task.sleep(for: .milliseconds(16))
        }
        let halfway = (try #require(handles[0].frame), try #require(handles[1].frame)), wide = now
        try mouse(.leftMouseUp, CGPoint(x: from.x - 250, y: from.y))
        now = try await rest()
        print("LIVE space, held", halfway, "\nLIVE space, let go", now, "slowest", slowest)
        #expect(abs(halfway.0.width - (wide.0.width - 250)) <= 20 && abs(halfway.1.width - (wide.1.width + 250)) <= 20)
        #expect(now.0.width == wide.0.width - 250 && now.1.width == wide.1.width + 250 && now.1.minX - now.0.maxX == SplitLayout.gap)
        // Still in front of the backdrop, which must not come up when it is clicked.
        let order = system.rows().map { Int($0.id) }
        #expect(order.last { id in id == hit || sources.contains { Int($0.binding!.window.windowID) == id } } == hit)
        #expect(silo.end() == nil)
        #expect(handles.map(\.frame) == before)
    }
    private func stage(_ left: CGRect, _ right: CGRect) -> CGRect { left.union(right) }
}
