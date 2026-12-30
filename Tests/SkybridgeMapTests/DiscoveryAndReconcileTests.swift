import CoreGraphics
import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeMap

@Suite struct WindowFilterTests {
    let filter = WindowFilter(ownProcessID: 999)

    @Test func onlyASolidWindowFurtherFrontCovers() {
        func info(_ id: UInt32, _ frame: CGRect, alpha: Double = 1, on: Bool = true) -> RawWindowInfo {
            RawWindowInfo(windowID: id, processID: Int32(id), bounds: frame, alpha: alpha, isOnScreen: on)
        }
        let small = CGRect(x: 100, y: 100, width: 300, height: 200), large = CGRect(x: 0, y: 0, width: 900, height: 700)
        #expect(WindowFilter.covered(in: [info(1, large), info(2, small)]) == [2])
        #expect(WindowFilter.covered(in: [info(2, small), info(1, large)]).isEmpty)
        #expect(WindowFilter.covered(in: [info(1, large.offsetBy(dx: 150, dy: 0)), info(2, small)]).isEmpty)
        #expect(WindowFilter.covered(in: [info(1, large, alpha: 0.999), info(2, small)]).isEmpty)
        #expect(WindowFilter.covered(in: [info(1, large, on: false), info(2, small)]).isEmpty)
    }

    @Test func keepsOrdinaryWindowsOfRegularApps() {
        let kept = filter.discoveredWindows(from: [
            RawWindowInfo(windowID: 7, processID: 10, title: "Budget", appName: "Numbers",
                          bundleID: "com.apple.iWork.Numbers"),
        ])
        #expect(kept.count == 1)
        #expect(kept[0].binding == WindowBinding(processID: 10, windowID: 7))
        #expect(kept[0].appName == "Numbers")
        #expect(kept[0].title == UntrustedText("Budget"))
        #expect(kept[0].isOnScreen == true)
        // The public window list cannot say whether a window is minimised.
        #expect(kept[0].isMinimized == nil)
    }

    @Test func dropsOwnWindowsOtherLayersHelpersAndGhosts() {
        let rejected: [RawWindowInfo] = [
            RawWindowInfo(windowID: 1, processID: 999, title: "Skybridge"),
            RawWindowInfo(windowID: 2, processID: 10, layer: 25, title: "Menu bar item"),
            RawWindowInfo(windowID: 3, processID: 10, title: "Helper", isRegularApp: false),
            RawWindowInfo(windowID: 4, processID: 10, alpha: 0, title: "Invisible"),
            RawWindowInfo(windowID: 5, processID: 10,
                          bounds: CGRect(x: 0, y: 0, width: 64, height: 64), title: "Tiny"),
            RawWindowInfo(windowID: 6, processID: 10,
                          bounds: CGRect(x: 0, y: 0, width: 1920, height: 30), title: "Strip"),
            RawWindowInfo(windowID: 7, processID: 10,
                          bounds: CGRect(x: 0, y: 0, width: 500, height: 500),
                          isOnScreen: false, title: ""),
        ]
        for info in rejected { #expect(!filter.accepts(info), "window \(info.windowID)") }
        #expect(filter.discoveredWindows(from: rejected).isEmpty)
    }

    @Test func keepsOffScreenWindowsAndReportsThemHonestly() {
        let kept = filter.discoveredWindows(from: [
            RawWindowInfo(windowID: 8, processID: 10, isOnScreen: false, title: "Plan.pdf"),
            // Title withheld by the system (no Screen Recording): unknown, not "untitled".
            RawWindowInfo(windowID: 9, processID: 10, isOnScreen: false, title: nil),
            RawWindowInfo(windowID: 10, processID: 10, isOnScreen: true, title: ""),
        ])
        #expect(kept.map(\.binding.windowID) == [8, 9, 10])
        #expect(kept[0].isOnScreen == false)
        #expect(kept[1].title == nil)
        #expect(kept[2].title == nil)
    }

    @Test func orderIsByWindowIDAndDuplicatesCollapse() {
        let kept = filter.discoveredWindows(from: [
            RawWindowInfo(windowID: 30, processID: 1), RawWindowInfo(windowID: 10, processID: 1),
            RawWindowInfo(windowID: 30, processID: 1), RawWindowInfo(windowID: 20, processID: 1),
        ])
        #expect(kept.map(\.binding.windowID) == [10, 20, 30])
    }

    @Test func discoveryUsesTheProvider() async throws {
        struct Provider: WindowListProviding {
            func windowList() -> [RawWindowInfo] {
                [RawWindowInfo(windowID: 1, processID: 5, appName: "Notes", bundleID: "com.apple.Notes"),
                 RawWindowInfo(windowID: 2, processID: 999)]
            }
        }
        let discovery = SystemWindowDiscovery(provider: Provider(), filter: WindowFilter(ownProcessID: 999))
        #expect(try await discovery.discoverWindows().map(\.binding.windowID) == [1])
    }
}

@MainActor @Suite struct ReconcilerTests {
    let policy = PrivacyPolicy.default

    private func apply(_ windows: [DiscoveredWindow], to store: WorkspaceStore,
                       ignoring: Set<UInt32> = []) {
        let plan = WindowReconciler(policy: store.privacy, ignoredWindowIDs: ignoring)
            .plan(sources: store.sources, discovered: windows)
        WindowReconciler.apply(plan, to: store)
    }

    @Test func newWindowsBecomeSourcesOnceAndOnlyOnce() {
        let store = WorkspaceStore()
        let windows = [window(1, title: "A"), window(2, onScreen: false), window(3, app: "Notes", bundle: "com.apple.Notes")]
        apply(windows, to: store)
        #expect(store.sources.count == 3)
        let before = store.sources
        for _ in 0..<5 { apply(windows, to: store) }
        #expect(store.sources == before)
        #expect(store.sources.map(\.availability) == [.available, .notOnScreen, .available])
        // The alias is the app name, never the title.
        #expect(store.sources[0].alias == "TextEdit")
    }

    @Test func aSecondPlanForTheSameListIsEmpty() {
        let store = WorkspaceStore()
        let windows = [window(1), window(2)]
        apply(windows, to: store)
        let plan = WindowReconciler(policy: policy).plan(sources: store.sources, discovered: windows)
        #expect(plan == ReconciliationPlan())
    }

    @Test func aWindowThatGoesAwayIsDisconnectedNotRemoved() {
        let store = WorkspaceStore()
        apply([window(1), window(2)], to: store)
        let callsigns = store.sources.map(\.callsign)
        apply([window(2)], to: store)
        #expect(store.sources.count == 2)
        #expect(store.sources[0].availability == .disconnected)
        #expect(store.sources[0].binding == nil)
        #expect(store.sources[1].availability == .available)
        #expect(store.sources.map(\.callsign) == callsigns)
    }

    @Test func callsignsNeverChangeAcrossChurn() {
        let store = WorkspaceStore()
        var generator = SeededGenerator(seed: 11)
        var issued: [SourceID: Callsign] = [:]
        for _ in 0..<60 {
            let live = (1...12).filter { _ in Bool.random(using: &generator) }.map { window(UInt32($0)) }
            apply(live, to: store)
            for source in store.sources {
                if let earlier = issued[source.id] { #expect(earlier == source.callsign) }
                issued[source.id] = source.callsign
            }
            #expect(Set(store.sources.map(\.callsign)).count == store.sources.count)
            let bound = store.sources.compactMap(\.binding?.windowID)
            #expect(Set(bound).count == bound.count)
        }
    }

    @Test func stateChangesAreTracked() {
        let store = WorkspaceStore()
        apply([window(1, title: "One")], to: store)
        apply([window(1, title: "Two", onScreen: false)], to: store)
        #expect(store.sources[0].availability == .notOnScreen)
        #expect(store.sources[0].windowTitle == UntrustedText("Two"))
        apply([window(1, title: "Two", onScreen: false, minimized: true)], to: store)
        #expect(store.sources[0].availability == .paused)
        apply([window(1, onScreen: nil)], to: store)
        #expect(store.sources[0].availability == .nameOnly)
    }

    @Test func aRestoredSourceRebindsWhenTheMatchIsUnambiguous() {
        let store = WorkspaceStore()
        apply([window(1, title: "Plan"), window(2, title: "Notes")], to: store)
        store.updateSource(store.sources[0].id) { $0.alias = "Signed plan" }
        let saved = store.snapshot()

        let relaunched = WorkspaceStore()
        relaunched.restore(saved)
        #expect(relaunched.sources.allSatisfy { $0.binding == nil && $0.availability == .disconnected })
        // New window IDs after relaunch, same titles.
        apply([window(51, pid: 7, title: "Notes"), window(52, pid: 7, title: "Plan")], to: relaunched)
        #expect(relaunched.sources.count == 2)
        #expect(relaunched.sources[0].alias == "Signed plan")
        #expect(relaunched.sources[0].binding?.windowID == 52)
        #expect(relaunched.sources[1].binding?.windowID == 51)
    }

    @Test func anAmbiguousRebindIsRefused() {
        let store = WorkspaceStore()
        apply([window(1, title: "Draft"), window(2, title: "Draft")], to: store)
        store.updateSource(store.sources[0].id) { $0.alias = "Internal" }
        let relaunched = WorkspaceStore()
        relaunched.restore(store.snapshot())
        apply([window(8, title: "Draft"), window(9, title: "Draft")], to: relaunched)
        // The aliased sources stay disconnected; the windows come in as new sources.
        #expect(relaunched.sources.count == 4)
        #expect(relaunched.sources[0].alias == "Internal")
        #expect(relaunched.sources[0].availability == .disconnected)
        #expect(relaunched.sources[1].availability == .disconnected)
    }

    @Test func aDifferentDocumentIsNotBoundToAnOldAlias() {
        let store = WorkspaceStore()
        apply([window(1, title: "Signed plan.pdf")], to: store)
        let relaunched = WorkspaceStore()
        relaunched.restore(store.snapshot())
        apply([window(9, title: "Something else.pdf")], to: relaunched)
        #expect(relaunched.sources.count == 2)
        #expect(relaunched.sources[0].availability == .disconnected)
    }

    @Test func aSoleWindowRebindsWhenTitlesAreWithheld() {
        let store = WorkspaceStore()
        apply([window(1, title: "Plan")], to: store)
        let relaunched = WorkspaceStore()
        relaunched.restore(store.snapshot())
        apply([window(9, title: nil)], to: relaunched)
        #expect(relaunched.sources.count == 1)
        #expect(relaunched.sources[0].binding?.windowID == 9)
    }

    @Test func aDialogDoesNotBringBackAClosedWindow() {
        let store = WorkspaceStore()
        apply([window(1, title: "Closed.txt"), window(2, title: "Open.txt")], to: store)
        apply([window(2, title: "Open.txt")], to: store)
        // Page Setup in Open.txt: a window of the same app without a title.
        apply([window(2, title: "Open.txt"), window(3, title: nil)], to: store)
        #expect(store.sources[0].binding == nil)
        #expect(store.sources[0].availability == .disconnected)
    }

    @Test func excludedAppsGetOneAliasOnlySourceWithNoTitleOrBinding() {
        let store = WorkspaceStore()
        let windows = [
            window(1, app: "Messages", bundle: "com.apple.MobileSMS", title: "Private chat"),
            window(2, app: "Messages", bundle: "com.apple.MobileSMS", title: "Another chat"),
            window(3, app: "Mystery", bundle: nil, title: "No bundle"),
        ]
        for _ in 0..<3 { apply(windows, to: store) }
        #expect(store.sources.count == 2)
        for source in store.sources {
            #expect(source.availability == .excluded)
            #expect(source.windowTitle == nil)
            #expect(source.binding == nil)
        }
    }

    @Test func anAppExcludedLaterLosesItsBindingAndTitle() {
        let store = WorkspaceStore()
        apply([window(1, title: "Secret")], to: store)
        store.privacy.excludedBundleIDs.insert("com.apple.TextEdit")
        let plan = WindowReconciler(policy: store.privacy)
            .plan(sources: store.sources, discovered: [window(1, title: "Secret")])
        #expect(plan.updates.first?.endsCapture == true)
        WindowReconciler.apply(plan, to: store)
        #expect(store.sources.count == 1)
        #expect(store.sources[0].availability == .excluded)
        #expect(store.sources[0].windowTitle == nil)
        #expect(store.sources[0].binding == nil)
    }

    @Test func ignoredWindowsAreNotAddedAndLinkSourcesAreLeftAlone() {
        let store = WorkspaceStore()
        let link = store.addLinkSource(alias: "Closed doc", appName: "Preview")
        apply([window(1), window(2)], to: store, ignoring: [2])
        #expect(store.sources.count == 2)
        #expect(store.source(link.id)?.availability == .nameOnly)
        #expect(store.sources.compactMap(\.binding?.windowID) == [1])
    }

    @Test func reusedWindowIDFromAnotherProcessIsANewSource() {
        let store = WorkspaceStore()
        apply([window(1, pid: 100)], to: store)
        apply([window(1, pid: 200, app: "Notes", bundle: "com.apple.Notes")], to: store)
        #expect(store.sources.count == 2)
        #expect(store.sources[0].availability == .disconnected)
        #expect(store.sources[1].appName == "Notes")
    }
}
