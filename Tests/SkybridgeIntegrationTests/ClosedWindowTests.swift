import CoreGraphics
import Foundation
import SkybridgeCore
import SkybridgeMap
import Testing
@testable import Skybridge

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

/// A window closed in its own app leaves the Stack and the grid without being dismissed.
@MainActor @Suite struct ClosedWindowTests {
    private func window(_ id: UInt32, _ title: String, onScreen: Bool = true) -> DiscoveredWindow {
        DiscoveredWindow(binding: WindowBinding(processID: 9_100_000, windowID: id), appName: "Finder",
                         bundleID: "test.finder", title: UntrustedText(title), isOnScreen: onScreen)
    }

    private func setUp(_ windows: [DiscoveredWindow]) -> (WorkspaceStore, MapModel) {
        let store = WorkspaceStore()
        let map = MapFeature.install(into: store, backend: NoCapture(), discovery: NoDiscovery())
        map.applyDiscovered(windows)
        for source in store.sources { store.updateSource(source.id) { $0.pixelConsent = .pixelsAllowed } }
        return (store, map)
    }

    private func stack(_ store: WorkspaceStore, _ map: MapModel, wholeDesk: Bool = true) -> SourceStack {
        SourceStack(store: store, map: map, sources: store.sources, current: store.sources.last?.id,
                    includesNewWindows: wholeDesk, open: { _ in }, back: {})
    }

    @Test func aClosedWindowLeavesTheStack() {
        let recents = window(1, "Recents"), blender = window(2, "Blender")
        for wholeDesk in [true, false] {
            let (store, map) = setUp([recents, blender])
            let open = stack(store, map, wholeDesk: wholeDesk)
            #expect(open.members.count == 2)
            map.applyDiscovered([recents])
            #expect(open.members.map(\.binding) == [recents.binding])
            map.applyDiscovered([])
            #expect(open.members.isEmpty)
        }
    }

    @Test func aMinimizedOrHiddenWindowStays() {
        let (store, map) = setUp([window(1, "Recents"), window(2, "Blender")])
        let open = stack(store, map)
        map.applyDiscovered([window(1, "Recents"), window(2, "Blender", onScreen: false)])
        #expect(open.members.count == 2)
    }

    @Test func aClosedWindowIsNotReportedAsUnconfirmed() {
        #expect(OpenResult(confirmed: false, stillOpen: false) == .closed)
        #expect(OpenResult(confirmed: true, stillOpen: false) == .closed)
        #expect(OpenResult(confirmed: false, stillOpen: true) == .unconfirmed)
        #expect(OpenResult(confirmed: true, stillOpen: true) == .inFront)
    }

    // MARK: macOS keeps listing closed windows, off screen

    private func raw(_ id: UInt32, _ title: String, x: CGFloat = 0, onScreen: Bool = true) -> RawWindowInfo {
        RawWindowInfo(windowID: id, processID: 7, bounds: CGRect(x: x, y: 0, width: 800, height: 600),
                      isOnScreen: onScreen, title: title)
    }

    /// Window 2 was on screen and now is not. Returns what is left in the list.
    private func afterLeaving(app: [ClosedWindows.AppWindow]?, spaceChanged: Bool = false,
                              others: [RawWindowInfo]? = nil) -> [UInt32] {
        var closed = ClosedWindows()
        let first = raw(1, "Recents")
        _ = closed.removeClosed(from: [first, raw(2, "Blender", x: 50)], spaceChanged: false) { _ in nil }
        return closed.removeClosed(from: (others ?? [first]) + [raw(2, "Blender", x: 50, onScreen: false)],
                                   spaceChanged: spaceChanged) { _ in app }.map(\.windowID)
    }

    @Test func aWindowItsAppNoLongerHasIsClosed() {
        let recents = ClosedWindows.AppWindow(title: "Recents", frame: raw(1, "").bounds)
        let minimized = ClosedWindows.AppWindow(title: "Blender", frame: raw(2, "", x: 50).bounds)
        #expect(afterLeaving(app: [recents]) == [1])
        #expect(afterLeaving(app: []) == [1])
        #expect(afterLeaving(app: [recents, minimized]) == [1, 2])
        #expect(afterLeaving(app: nil) == [1, 2], "a hidden app, or no Accessibility")
        #expect(afterLeaving(app: [recents], spaceChanged: true) == [1, 2])
        #expect(afterLeaving(app: [recents], others: [raw(1, "Recents"), raw(3, "New tab", x: 50)]) == [1, 3, 2])
    }

    @Test func aClosedWindowOfTwoWithTheSameNameAndPlaceIsStillFound() {
        var closed = ClosedWindows()
        _ = closed.removeClosed(from: [raw(1, "Untitled"), raw(2, "Untitled")], spaceChanged: false) { _ in nil }
        let left = closed.removeClosed(from: [raw(1, "Untitled"), raw(2, "Untitled", onScreen: false)],
                                       spaceChanged: false) { _ in [.init(title: "Untitled", frame: self.raw(1, "").bounds)] }
        #expect(left.map(\.windowID) == [1])
    }

    @Test func aClosedWindowStaysGoneUntilItIsBackOnScreen() {
        var closed = ClosedWindows()
        let gone = raw(2, "Blender", onScreen: false)
        _ = closed.removeClosed(from: [raw(2, "Blender")], spaceChanged: false) { _ in [] }
        for _ in 0..<2 { #expect(closed.removeClosed(from: [gone], spaceChanged: false) { _ in [] }.isEmpty) }
        #expect(closed.removeClosed(from: [gone], spaceChanged: true) { _ in nil }.isEmpty)
        #expect(closed.removeClosed(from: [raw(2, "Blender")], spaceChanged: false) { _ in [] }.count == 1)
    }

    @Test func aDialogIsNotAWindowOfItsOwn() {
        let parent = raw(1, "Plan"), dialog = raw(2, ""), elsewhere = raw(3, "", x: 5000)
        var dialogs = AttachedDialogs()
        let left = dialogs.remove(from: [parent, dialog, elsewhere]) { _ in [dialog.bounds] }
        #expect(left.map(\.windowID) == [1, 3])
        // Known from then on, without asking again.
        #expect(dialogs.remove(from: [parent, dialog]) { _ in nil }.map(\.windowID) == [1])
    }

    @Test func anUntitledWindowThatIsNotADialogStays() {
        let list = [raw(1, "Plan"), raw(2, "")]
        var dialogs = AttachedDialogs(), asked = 0
        for _ in 0..<6 {
            #expect(dialogs.remove(from: list) { _ in asked += 1; return [] }.count == 2)
        }
        #expect(asked == AttachedDialogs.tries)
        #expect(dialogs.remove(from: [raw(1, "Plan"), raw(4, "Notes")]) { _ in [self.raw(4, "").bounds] }.count == 2)
    }

    /// Set SKYBRIDGE_LIVE_CLOSE to a window ID that something else closes while this runs.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKYBRIDGE_LIVE_CLOSE"] != nil))
    func aRealWindowLeavesTheListWhenItCloses() async throws {
        let id = try #require(ProcessInfo.processInfo.environment["SKYBRIDGE_LIVE_CLOSE"].flatMap(UInt32.init))
        let discovery = OpenWindowDiscovery()
        #expect(try await discovery.discoverWindows().contains { $0.binding.windowID == id })
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(250))
            if try await !discovery.discoverWindows().contains(where: { $0.binding.windowID == id }) {
                print("LIVE gone; macOS still lists it:",
                      QuartzWindowListProvider().windowList().contains { $0.windowID == id })
                return
            }
        }
        Issue.record("The closed window is still listed")
    }
}
