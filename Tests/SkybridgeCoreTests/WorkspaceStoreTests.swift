import CoreGraphics
import Foundation
import Testing
@testable import SkybridgeCore

@MainActor
final class SpyServices: CaptureControlling, EphemeralImageHolding, WindowActivating, StatusControlling {
    var mode: CaptureMode = .curated
    var authorization: CaptureAuthorization = .notDetermined
    var stoppedAll = 0
    var stopped: [SourceID] = []
    var purgedAll = 0
    var purged: [SourceID] = []
    var activated: [Callsign] = []
    var activationResult: ActivationResult = .activated
    var targets: [TargetDescriptor?] = []
    var rechecks = 0

    func pickWindow() async throws -> DiscoveredWindow? { nil }
    func requestFullMapAccess() async -> CaptureAuthorization { .denied }
    func thumbnails(for source: Source) -> AsyncStream<ThumbnailFrame> { AsyncStream { $0.finish() } }
    func captureStill(of source: Source) async throws -> ThumbnailFrame { throw CancellationError() }
    func stopCapture(of sourceID: SourceID) { stopped.append(sourceID) }
    func stopAllCapture() { stoppedAll += 1 }
    func purgeAll() { purgedAll += 1 }
    func purge(sourceID: SourceID) { purged.append(sourceID) }
    func activate(_ source: Source, authorizedBy command: AuthorizedCommand) async -> ActivationResult {
        activated.append(source.callsign)
        return activationResult
    }
    func setIntendedTarget(_ target: TargetDescriptor?) { targets.append(target) }
    func recheck() async { rechecks += 1 }
}

@MainActor
@Suite struct WorkspaceStoreTests {
    func window(_ id: UInt32, app: String, bundle: String?, title: String = "Untitled",
                onScreen: Bool? = true, minimized: Bool? = false) -> DiscoveredWindow {
        DiscoveredWindow(
            binding: WindowBinding(processID: 10, windowID: id), appName: app, bundleID: bundle,
            title: UntrustedText(title), isOnScreen: onScreen, isMinimized: minimized)
    }

    func makeStore() -> (WorkspaceStore, SpyServices) {
        let store = WorkspaceStore()
        let spy = SpyServices()
        store.services.capture = spy
        store.services.imageHolders = [spy]
        store.services.activator = spy
        store.services.status = spy
        return (store, spy)
    }

    @Test func aliasesByDefaultAndPixelsOnlyOnExplicitConsent() {
        let (store, _) = makeStore()
        let source = store.addSource(
            from: window(1, app: "Preview", bundle: "com.apple.Preview", title: "Secret merger.pdf"))
        #expect(source.alias == "Preview")
        #expect(source.pixelConsent == .aliasOnly)
        #expect(!store.privacy.mayShowPixels(of: source))
        #expect(!store.privacy.mayShowWindowTitle(of: source))
        #expect(store.privacy.displayName(for: source) == "Preview")

        store.setPixelConsent(.pixelsAllowed, for: source.id)
        store.updateSource(source.id) { $0.availability = .available }
        #expect(store.privacy.mayShowPixels(of: store.source(source.id)!))
    }

    @Test func sensitiveAndUnknownAppsAreExcludedAndCannotBeOptedIn() {
        let (store, _) = makeStore()
        let vault = store.addSource(
            from: window(2, app: "1Password", bundle: "com.1password.1password", title: "Bank login"))
        #expect(vault.availability == .excluded)
        #expect(vault.windowTitle == nil)
        #expect(vault.binding == nil)
        store.setPixelConsent(.pixelsAllowed, for: vault.id)
        #expect(store.source(vault.id)?.pixelConsent == .aliasOnly)
        #expect(!store.privacy.mayShowPixels(of: store.source(vault.id)!))

        let unknown = store.addSource(from: window(3, app: "Mystery", bundle: nil))
        #expect(unknown.availability == .excluded)
        #expect(PrivacyPolicy.default.isExcluded(bundleID: "COM.APPLE.PASSWORDS"))
    }

    @Test func defaultsMatchTheAgreedBoundary() {
        let policy = PrivacyPolicy.default
        #expect(policy.captureMode == .curated)
        #expect(!policy.retainsImagery)
        #expect(!policy.synthesizesInput)
        #expect(!policy.usesAccessibilityForFocusEvidence)
        #expect(!policy.showsWindowTitles)
    }

    @Test func availabilityReflectsWhatDiscoveryKnows() {
        let (store, _) = makeStore()
        let hidden = store.addSource(
            from: window(4, app: "Numbers", bundle: "com.apple.Numbers", onScreen: false))
        let minimized = store.addSource(
            from: window(5, app: "Notes", bundle: "com.apple.Notes", minimized: true))
        #expect(hidden.availability == .notOnScreen)
        #expect(minimized.availability == .paused)
    }

    @Test func callsignsSurviveRemovalAndRestore() throws {
        let (store, spy) = makeStore()
        let task = store.addTask(name: "Launch")
        let plan = store.addSource(
            from: window(6, app: "Preview", bundle: "com.apple.Preview"), alias: "Plan", in: task.id)
        let revision = store.addSource(
            from: window(7, app: "Numbers", bundle: "com.apple.Numbers"), alias: "Revision", in: task.id)
        #expect(task.callsign.rawValue == "L")
        #expect(plan.callsign.rawValue == "LP")
        #expect(revision.callsign.rawValue == "LR")

        store.removeSource(plan.id)
        #expect(spy.purged == [plan.id])
        #expect(spy.stopped == [plan.id])
        #expect(store.source(for: revision.callsign)?.id == revision.id)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("skybridge-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let persistence = JSONWorkspaceStore(fileURL: url)
        try persistence.save(store.snapshot())

        let (restored, _) = makeStore()
        restored.restore(try #require(try persistence.load()))
        #expect(restored.source(for: revision.callsign)?.id == revision.id)
        #expect(restored.source(revision.id)?.binding == nil)
        #expect(restored.source(revision.id)?.availability == .disconnected)
        #expect(restored.status == nil)
        // The retired LP is still reserved after a relaunch.
        let again = restored.addSource(
            from: window(8, app: "Preview", bundle: "com.apple.Preview"), alias: "Plan", in: task.id)
        #expect(again.callsign != plan.callsign)
    }

    @Test func unreadableOrNewerWorkspaceSurvivesAutosaveAndQuit() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = WorkspaceStore()
        store.services.persistence = JSONWorkspaceStore(fileURL: url)
        try store.loadSaved()
        let future = try JSONEncoder().encode(WorkspaceSnapshot(version: 999))
        for bytes in [Data("truncated".utf8), future] {
            try bytes.write(to: url)
            #expect(throws: (any Error).self) { try store.loadSaved() }
            store.addTask(name: "Temporary")
            #expect(throws: (any Error).self) { try store.save() }
            #expect(store.persistenceWarning != nil)
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test func sessionSecretsDoNotSurviveRelaunch() throws {
        let (store, _) = makeStore()
        let source = store.addSource(from: window(1, app: "Editor", bundle: "dev.editor", title: "Private title"))
        store.setPixelConsent(.pixelsAllowed, for: source.id)
        store.addExcerpt(Excerpt(sourceID: source.id, locator: SourceLocator(region: .full),
                                 capturedAt: Date(), text: UntrustedText("Private text")))
        let data = try JSONEncoder().encode(store.snapshot())
        #expect(!String(decoding: data, as: UTF8.self).contains("Private"))
        let restored = WorkspaceStore()
        restored.restore(try JSONDecoder().decode(WorkspaceSnapshot.self, from: data))
        #expect(restored.sources.first?.titleKey == source.windowTitle?.comparisonKey)
        #expect(restored.sources.first?.pixelConsent == .aliasOnly)
        #expect(restored.excerpts.first?.text == nil)
        #expect(store.sources.first?.pixelConsent == .pixelsAllowed)
    }

    @Test func switchingTasksDropsUnrelatedReferencesAndFocus() async {
        let (store, _) = makeStore()
        let first = store.addTask(name: "First")
        let second = store.addTask(name: "Second")
        let source = store.addSource(from: window(1, app: "Editor", bundle: "dev.editor"), in: first.id)
        await store.perform(.setTarget(source.callsign), origin: .commandField)
        await store.perform(.enlarge(source.callsign), origin: .commandField)
        await store.perform(.go(second.callsign), origin: .commandField)
        #expect(store.status == nil)
        #expect(store.comparedSourceIDs.isEmpty)
        #expect(store.enlargedSourceID == nil)
        #expect(store.task(first.id)?.targetSourceID == source.id)
    }

    @Test func viewCommandsCannotUndoHide() async {
        let (store, _) = makeStore()
        let source = store.addSource(from: window(1, app: "Editor", bundle: "dev.editor"))
        await store.perform(.hideSources, origin: .commandField)
        for command in [Command.compare([source.callsign]), .enlarge(source.callsign)] {
            await store.perform(command, origin: .commandField)
            #expect(store.sourcesHidden)
        }
    }

    @Test func savedFileHoldsNoImageryOrLiveHandles() throws {
        let (store, _) = makeStore()
        store.addSource(from: window(9, app: "Safari", bundle: "com.apple.Safari"))
        let json = String(decoding: try JSONEncoder().encode(store.snapshot()), as: UTF8.self)
        #expect(!json.contains("binding"))
        #expect(!json.contains("windowID"))
        #expect(!json.contains("processID"))
        #expect(!json.lowercased().contains("image"))
    }

    @Test func goActivatesThroughTheActivatorAndReportsHonestly() async {
        let (store, spy) = makeStore()
        let task = store.addTask(name: "Launch")
        let draft = store.addSource(
            from: window(10, app: "TextEdit", bundle: "com.apple.TextEdit"), alias: "Draft", in: task.id)

        var feedback = await store.submit(CommandFieldText(typed: "go \(draft.callsign)"))
        #expect(spy.activated == [draft.callsign])
        guard case .done = feedback else { Issue.record("expected done"); return }

        spy.activationResult = .requestedUnconfirmed
        feedback = await store.submit(CommandFieldText(typed: draft.callsign.rawValue.lowercased()))
        guard case .needsAttention = feedback else { Issue.record("expected attention"); return }

        feedback = await store.submit(CommandFieldText(typed: "go ZZ"))
        guard case .refused = feedback else { Issue.record("expected refusal"); return }

        feedback = await store.submit(CommandFieldText(typed: "go \(task.callsign)"))
        #expect(store.selectedView == .work)
        #expect(spy.activated.count == 2)
        _ = feedback
    }

    @Test func settingATargetNeverClaimsFocus() async {
        let (store, spy) = makeStore()
        let task = store.addTask(name: "Launch")
        let draft = store.addSource(
            from: window(11, app: "TextEdit", bundle: "com.apple.TextEdit"), alias: "Draft", in: task.id)
        await store.perform(.setTarget(draft.callsign), origin: .chrome(control: "test"))
        #expect(store.status?.kind == .intendedTargetFocusUnknown)
        #expect(store.currentTask?.targetSourceID == draft.id)
        #expect(spy.targets.last??.sourceID == draft.id)

        await store.perform(.recheckTarget, origin: .commandField)
        #expect(spy.rechecks == 1)

        store.removeSource(draft.id)
        #expect(store.status == nil)
        #expect(store.currentTask?.targetSourceID == nil)
    }

    @Test func compareBackHideAndStop() async {
        let (store, spy) = makeStore()
        let task = store.addTask(name: "Launch")
        let a = store.addSource(
            from: window(12, app: "Preview", bundle: "com.apple.Preview"), alias: "Plan", in: task.id)
        let b = store.addSource(
            from: window(13, app: "Numbers", bundle: "com.apple.Numbers"), alias: "Revision", in: task.id)

        await store.submit(CommandFieldText(typed: "compare \(a.callsign) \(b.callsign)"))
        #expect(store.selectedView == .compare)
        #expect(store.comparedSourceIDs == [a.id, b.id])

        await store.submit(CommandFieldText(typed: "enlarge \(b.callsign)"))
        #expect(store.enlargedSourceID == b.id)

        await store.submit(CommandFieldText(typed: "back"))
        #expect(store.selectedView == .map)

        await store.submit(CommandFieldText(typed: "hide"))
        #expect(store.sourcesHidden)
        #expect(spy.stoppedAll == 0)

        await store.submit(CommandFieldText(typed: "stop"))
        #expect(spy.stoppedAll == 1)
        #expect(spy.purgedAll == 1)
    }

    @Test func sourcesCanBelongToSeveralTasksWithoutMoving() {
        let (store, _) = makeStore()
        let launch = store.addTask(name: "Launch")
        let deck = store.addTask(name: "Deck")
        let plan = store.addSource(
            from: window(14, app: "Preview", bundle: "com.apple.Preview"), alias: "Plan", in: launch.id)
        store.assign(plan.id, to: deck.id)
        store.assign(plan.id, to: deck.id)
        #expect(store.tasks(containing: plan.id).map(\.id) == [launch.id, deck.id])
        #expect(store.task(deck.id)?.sourceIDs == [plan.id])
        #expect(store.source(plan.id)?.callsign == plan.callsign)
    }
}
