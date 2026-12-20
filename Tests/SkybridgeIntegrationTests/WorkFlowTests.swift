import AppKit
import SkybridgeCore
import SkybridgeLenses
import SkybridgeMap
import SkybridgeNavigation
import Testing
@testable import Skybridge

@MainActor @Suite struct WorkFlowTests {
    @Test func compareToDraftAndInterrupt() async throws {
        _ = NSApplication.shared
        let store = WorkspaceStore()
        MapFeature.install(into: store)
        LensesFeature.install(into: store)
        NavigationFeature.install(into: store)
        let map = try #require(MapFeature.model(for: store))
        let task = try #require(map.createTask(named: "Launch"))
        map.applyDiscovered(["Plan", "Revision", "Internal"].enumerated().map { index, name in
            DiscoveredWindow(binding: WindowBinding(processID: 999999, windowID: UInt32(index + 1)),
                             appName: "Fixture", bundleID: "dev.skybridge.fixture",
                             title: UntrustedText(name), isOnScreen: true)
        })
        let sources = store.sources
        try #require(sources.count == 3)
        for source in sources {
            map.setMembership(of: source.id, in: task.id, isMember: true)
        }
        await store.submit(CommandFieldText(typed: "compare \(sources[0].callsign) \(sources[1].callsign)"))
        #expect(store.comparedSourceIDs == sources.prefix(2).map(\.id))
        await map.activate(task.callsign)
        #expect(store.selectedView == .work)
        await store.submit(CommandFieldText(typed: "target \(sources[2].callsign)"))
        #expect(store.currentTask?.targetSourceID == sources[2].id)
        #expect(store.status?.kind == .intendedTargetFocusUnknown)
        let panel = WorkPanel(store: store, screen: nil)
        defer { panel.close() }
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(!panel.hidesOnDeactivate && panel.level == .floating)
        #expect(panel.contentView != nil)
        store.stopCaptureAndPurge()
        #expect(store.sourcesHidden)
        #expect(map.capture.isStopped)
        #expect(store.services.imageHolders.count >= 2)
    }
}
