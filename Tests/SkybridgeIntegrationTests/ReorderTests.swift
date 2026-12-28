import CoreGraphics
import Foundation
import SkybridgeCore
import SkybridgeMap
import Testing
@testable import Skybridge

@MainActor @Suite struct ReorderTests {
    @Test func anItemMovesUpAndDown() {
        #expect(Reorder.move(["a", "b", "c", "d"], "d", to: 0) == ["d", "a", "b", "c"])
        #expect(Reorder.move(["a", "b", "c", "d"], "a", to: 2) == ["b", "c", "a", "d"])
        #expect(Reorder.move(["a", "b"], "a", to: 9) == ["b", "a"])
        #expect(Reorder.move(["a", "b"], "a", to: -1) == ["a", "b"])
        #expect(Reorder.move(["a", "b"], "x", to: 0) == ["a", "b"])
    }

    @Test func itemsNotOnShowKeepTheirPlaces() {
        #expect(Reorder.refill(["a", "x", "b", "c"], with: ["c", "a", "b"]) == ["c", "x", "a", "b"])
        #expect(Reorder.refill([], with: ["b", "a"]) == ["b", "a"])
        #expect(Reorder.refill(["a"], with: ["b", "a"]) == ["b", "a"])
    }

    @Test func newItemsFollowTheOnesInOrder() {
        #expect(Reorder.sort(["a", "b", "c", "d"], by: ["c", "gone", "a"]) { $0 } == ["c", "a", "b", "d"])
        #expect(Reorder.sort(["a", "b"], by: []) { $0 } == ["a", "b"])
    }

    @Test func thePlaceUnderThePointerIsFound() {
        let frames = BrowserTabStrip.frames(count: 3, width: 200)
        #expect(Reorder.place(at: CGPoint(x: 50, y: 40), in: frames) == 1)
        // Dragged past either end, or to the side.
        #expect(Reorder.place(at: CGPoint(x: 50, y: -80), in: frames) == 0)
        #expect(Reorder.place(at: CGPoint(x: 900, y: 500), in: frames) == 2)
        #expect(Reorder.place(at: .zero, in: []) == nil)
        // A wide Stack has more than one column.
        let grid = SourceStack.cells(count: 4, in: CGSize(width: 900, height: 500)).frames
        for (index, frame) in grid.enumerated() {
            #expect(Reorder.place(at: CGPoint(x: frame.midX, y: frame.midY), in: grid) == index)
        }
    }

    @Test func aCardReachesEveryPlaceFromEveryPlaceWhereverItIsHeld() {
        let size = CGSize(width: 1400, height: 800)
        for focus in [false, true] {
            for count in 2...11 {
                let frames = DesktopLayout.frames(count: count, in: size, focus: focus)
                for box in frames {
                    for held in [CGPoint(x: 0.02, y: 0.02), CGPoint(x: 0.98, y: 0.03), CGPoint(x: 0.5, y: 0.98)] {
                        let start = CGPoint(x: box.minX + held.x * box.width, y: box.minY + held.y * box.height)
                        for (place, frame) in frames.enumerated() {
                            // Some spot inside the grid gives this place.
                            let reached = stride(from: 0.05, to: 1, by: 0.1).contains { x in
                                stride(from: 0.05, to: 1, by: 0.1).contains { y in
                                    let pointer = CGPoint(x: frame.minX + x * frame.width, y: frame.minY + y * frame.height)
                                    let middle = Reorder.middle(of: box, takenAt: start, pointer: pointer, in: frames)
                                    return Reorder.place(at: middle, in: frames) == place
                                }
                            }
                            #expect(reached, "\(count) cards, focus \(focus), to \(place)")
                        }
                    }
                }
            }
        }
    }

    @Test func theMiddleOfTheCardDecidesNotThePointer() {
        let frames = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 110, y: 0, width: 100, height: 100)]
        // Held at its left edge: more than half way over, though the pointer is still at home.
        let middle = Reorder.middle(of: frames[0], takenAt: CGPoint(x: 5, y: 5), pointer: CGPoint(x: 85, y: 5), in: frames)
        #expect(middle == CGPoint(x: 130, y: 50))
        #expect(Reorder.place(at: middle, in: frames, current: 0) == 1)
    }

    @Test func aPlaceIsNotLeftForASmallMoveOverItsEdge() {
        let frames = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 110, y: 0, width: 100, height: 100)]
        let edge = CGPoint(x: 107, y: 50)
        #expect(Reorder.place(at: edge, in: frames, current: 0) == 0)
        #expect(Reorder.place(at: edge, in: frames, current: 1) == 1)
        #expect(Reorder.place(at: CGPoint(x: 125, y: 50), in: frames, current: 0) == 1)
    }

    @Test func movingAcrossRowsShiftsTheCardsBetween() {
        // Two rows of three: the first card to the end of the second row, and back.
        let away = Reorder.move(["a", "b", "c", "d", "e", "f"], "a", to: 4)
        #expect(away == ["b", "c", "d", "e", "a", "f"])
        #expect(Reorder.move(away, "a", to: 0) == ["a", "b", "c", "d", "e", "f"])
    }

    @Test func aDragDoesNotOpenButAClickDoes() {
        var time: TimeInterval = 100, opened = 0
        let clicks = ReorderClicks(now: { time })
        clicks.click { opened += 1 }
        #expect(opened == 1)
        clicks.began()
        clicks.click { opened += 1 }
        clicks.finished()
        clicks.click { opened += 1 }
        #expect(opened == 1)
        time += 1
        clicks.finished()
        clicks.click { opened += 1 }
        #expect(opened == 2)
    }
}

private struct NoDiscovery: WindowDiscovering {
    func discoverWindows() async throws -> [DiscoveredWindow] { [] }
}

@MainActor private final class NoCapture: CaptureBackend {
    func preflightAuthorization() -> CaptureAuthorization { .notDetermined }
    func requestBroadAccess() async -> CaptureAuthorization { .denied }
    func presentPicker(excludedBundleIDs: [String]) async throws -> DiscoveredWindow? { nil }
    func cancelPicker() {}
    func hasPickedContent(windowID: UInt32) -> Bool { false }
    func forgetPickedContent(windowID: UInt32) {}
    func startStream(for target: CaptureTarget, mode: CaptureMode, settings: ThumbnailSettings,
                     onEvent: @escaping @MainActor (CaptureEvent) -> Void) async throws {}
    func stopStream(sourceID: SourceID) {}
    func stopAll() {}
    func captureStill(of target: CaptureTarget, mode: CaptureMode, maxPixelSize: CGSize) async throws -> CGImage {
        throw CancellationError()
    }
}

@MainActor @Suite struct StackOrderTests {
    private func window(_ id: UInt32, _ title: String, onScreen: Bool = true) -> DiscoveredWindow {
        DiscoveredWindow(binding: WindowBinding(processID: 9_200_000, windowID: id), appName: "Finder",
                         bundleID: "test.finder", title: UntrustedText(title), isOnScreen: onScreen)
    }

    @Test func theStackKeepsThePersonsOrderWhileWindowsChange() {
        let store = WorkspaceStore()
        let map = MapFeature.install(into: store, backend: NoCapture(), discovery: NoDiscovery())
        func apply(_ windows: [DiscoveredWindow]) {
            map.applyDiscovered(windows)
            for source in store.sources { store.updateSource(source.id) { $0.pixelConsent = .pixelsAllowed } }
        }
        apply([window(1, "One"), window(2, "Two"), window(3, "Three")])
        var order: [String] = []
        let stack = SourceStack(store: store, map: map, sources: store.sources, current: nil,
                                order: { order }, reorder: { order = Reorder.refill(order, with: $0) }, open: { _ in }, back: {})
        func numbers() -> [UInt32] { stack.members.compactMap { $0.binding?.windowID } }
        let before = numbers()
        stack.reorder(Reorder.move(stack.members.map(\.id.description), stack.members[2].id.description, to: 0))
        #expect(numbers() == [before[2], before[0], before[1]])
        // Minimized, retitled, and one more opened.
        apply([window(1, "One again"), window(2, "Two", onScreen: false), window(3, "Three"), window(4, "Four")])
        #expect(numbers() == [before[2], before[0], before[1], 4])
        apply([window(1, "One"), window(3, "Three"), window(4, "Four")])
        #expect(numbers() == [before[2], before[0], before[1], 4].filter { $0 != 2 })
    }
}

@Suite struct TabOrderTests {
    private func tabs(_ windows: [[String]], pid: Int32 = 5) -> [BrowserTab] {
        windows.enumerated().flatMap { window, titles in
            titles.enumerated().map { index, title in
                BrowserTab(processID: pid, appName: "Browser", window: window, index: index, title: title, isSelected: index == 0)
            }
        }
    }

    /// An order with the given titles dragged to the top, the first one highest.
    private func dragged(_ first: [String], in windows: [[String]]) -> TabOrder {
        var order = TabOrder()
        let rows = order.follow(tabs(windows))
        let top = first.compactMap { title in rows.first { $0.tab.title == title }?.id }
        order.arrange(top + rows.map(\.id).filter { !top.contains($0) })
        return order
    }

    private func titles(_ order: inout TabOrder, _ windows: [[String]]) -> [String] {
        order.follow(tabs(windows)).map(\.tab.title)
    }

    @Test func untilADragTheListIsTheBrowsers() {
        var order = TabOrder()
        #expect(titles(&order, [["A", "B"], ["C"]]) == ["A", "B", "C"])
        #expect(titles(&order, [["C"], ["B", "A"]]) == ["C", "B", "A"])
    }

    @Test func aTabKeepsItsNumberWhenItsWindowComesForward() {
        var order = TabOrder()
        let before = order.follow(tabs([["A", "B"], ["C"]]))
        let after = order.follow(tabs([["C"], ["A", "B"]]))
        for row in before { #expect(after.first { $0.tab.title == row.tab.title }?.id == row.id) }
    }

    @Test func theOrderStaysWhenAnotherWindowComesForward() {
        var order = dragged(["C", "B"], in: [["A", "B"], ["C", "D"]])
        #expect(titles(&order, [["A", "B"], ["C", "D"]]) == ["C", "B", "A", "D"])
        #expect(titles(&order, [["C", "D"], ["A", "B"]]) == ["C", "B", "A", "D"])
    }

    @Test func aTabThatLoadsAnotherPageKeepsItsPlace() {
        var order = dragged(["C"], in: [["A", "B", "C"]])
        #expect(titles(&order, [["A", "B", "New page"]]) == ["New page", "A", "B"])
        #expect(titles(&order, [["X", "B", "New page"]]) == ["New page", "X", "B"])
    }

    @Test func closedTabsLeaveAndNewOnesFollowTheirNeighbor() {
        var order = dragged(["C"], in: [["A", "B", "C"]])
        #expect(titles(&order, [["A", "C"]]) == ["C", "A"])
        #expect(titles(&order, [["A", "New", "C"]]) == ["C", "A", "New"])
        #expect(titles(&order, [["A", "New", "C"], ["Z"]]) == ["C", "A", "New", "Z"])
    }

    @Test func tabsOfAWindowOutOfSightComeBackToTheirPlaces() {
        var order = dragged(["C", "B"], in: [["A", "B"], ["C", "D"]])
        #expect(titles(&order, [["A", "B"]]) == ["B", "A"])
        #expect(titles(&order, []) == [])
        #expect(titles(&order, [["C", "D"], ["A", "B"]]) == ["C", "B", "A", "D"])
    }

    @Test func tabsWithTheSameTitleAreAllShown() {
        var order = dragged(["B"], in: [["Same", "Same", "B"], ["Same"]])
        let rows = order.follow(tabs([["Same"], ["Same", "Same", "B"]]))
        #expect(rows.count == 4 && Set(rows.map(\.id)).count == 4)
        #expect(rows.first?.tab.title == "B")
    }

    @Test func twoBrowsersAreKeptApart() {
        var order = TabOrder()
        let all = tabs([["A"]], pid: 5) + tabs([["A"]], pid: 6)
        let rows = order.follow(all)
        order.arrange(rows.reversed().map(\.id))
        #expect(order.follow(all).map(\.tab.processID) == [6, 5])
    }
}
