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
        #expect(!OpenResult.exists(WindowBinding(processID: 9_100_000, windowID: 4_000_000_000)))
    }
}
