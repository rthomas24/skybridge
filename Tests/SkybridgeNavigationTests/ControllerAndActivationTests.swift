import CoreGraphics
import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeNavigation

@MainActor
@Suite struct StatusControllerTests {
    @Test func installRegistersTheThreeServicesAndAsksForNothing() {
        let rig = Rig()
        #expect(rig.store.services.activator is CallsignActivator)
        #expect(rig.store.services.focusEvidence is LiveFocusEvidenceProvider)
        #expect(rig.store.services.status is LiveStatusController)
        #expect(rig.store.status == nil)
        #expect(rig.desktop.promptCount == 0)
        #expect(rig.desktop.readCount == 0)
        #expect(rig.store.privacy.usesAccessibilityForFocusEvidence == false)
    }

    @Test func choosingATargetStartsAtFocusUnknownAndClearingRemovesTheStrip() async {
        let rig = Rig(accessibility: true)
        await rig.chooseTarget()
        #expect(rig.kind == .intendedTargetFocusUnknown)
        #expect(rig.store.status?.target.alias == "Launch — Internal")
        #expect(rig.desktop.observedPID == Fixture.targetPID)

        rig.store.removeSource(rig.source.id)
        #expect(rig.store.status == nil)
        #expect(rig.desktop.observedPID == nil)
        await rig.controller.tick()
        #expect(rig.store.status == nil)
    }

    @Test func recheckCommandWithoutAccessibilityIsHonestlyUnknown() async {
        let rig = Rig()
        await rig.chooseTarget()
        rig.desktop.frontPID = Fixture.targetPID
        let feedback = await rig.recheck()
        #expect(feedback == .done("INTENDED TARGET · FOCUS UNKNOWN"))
        guard case .activeEditTarget = rig.store.status else { return }
        Issue.record("active without Accessibility")
    }

    @Test func theCheckProtocolReturnsWindowListEvidenceWithoutAccessibility() async {
        let rig = Rig()
        await rig.chooseTarget()
        rig.desktop.frontPID = Fixture.targetPID
        let evidence = await rig.store.services.focusEvidence!.checkFocus(for: rig.store.status!.target)
        #expect(evidence.method == .windowList)
        #expect(evidence.facts == [.appInstance, .window, .windowFrontmost])
        #expect(!evidence.supportsActive(now: rig.desktop.clock))
    }

    @Test func aRecheckPressedInSkybridgeWaitsForTheTargetToComeForward() async {
        let rig = Rig(accessibility: true)
        await rig.chooseTarget()
        // The button press makes Skybridge the front app.
        rig.desktop.frontPID = Fixture.ownPID
        await rig.recheck()
        #expect(rig.kind == .intendedTargetFocusUnknown)
        #expect(rig.controller.recheckArmedUntil != nil)

        // Some other app comes forward first: still waiting, still not active.
        rig.desktop.advance(1)
        rig.desktop.switchToOtherApp()
        await rig.settle()
        #expect(rig.kind == .needsRecheck)
        #expect(rig.controller.recheckArmedUntil != nil)

        // The person clicks into the document. The held check runs once, after the event.
        rig.desktop.advance(1)
        rig.desktop.bringTargetToFront()
        await rig.settle()
        guard case .activeEditTarget(let target, let evidence) = rig.store.status else {
            Issue.record("expected active, got \(String(describing: rig.store.status))"); return
        }
        #expect(evidence.checkedAt >= rig.desktop.clock.addingTimeInterval(-0.001))
        #expect(target.selection == UntrustedText("240 seats"))
        #expect(rig.controller.recheckArmedUntil == nil)

        // It was a single use: the next focus change needs a new explicit recheck.
        rig.desktop.advance(1)
        rig.desktop.switchToOtherApp()
        await rig.settle()
        rig.desktop.advance(1)
        rig.desktop.bringTargetToFront()
        await rig.settle()
        #expect(rig.kind == .needsRecheck)
    }

    @Test func aHeldRecheckExpiresAndIsCancelledByANewTarget() async {
        let rig = Rig(accessibility: true)
        await rig.chooseTarget()
        rig.desktop.frontPID = Fixture.ownPID
        await rig.recheck()
        rig.desktop.advance(LiveStatusController.armDuration + 1)
        rig.desktop.bringTargetToFront()
        await rig.settle()
        #expect(rig.kind == .needsRecheck)

        rig.desktop.frontPID = Fixture.ownPID
        rig.desktop.advance(1)
        await rig.recheck()
        #expect(rig.controller.recheckArmedUntil != nil)
        await rig.chooseTarget()
        #expect(rig.controller.recheckArmedUntil == nil)
    }

    @Test func comingForwardWithoutAnExplicitRecheckNeverMakesItActive() async {
        let rig = Rig(accessibility: true)
        await rig.chooseTarget()
        rig.desktop.bringTargetToFront()
        await rig.settle()
        #expect(rig.kind == .needsRecheck)
        #expect(rig.desktop.readCount == 0)
    }

    @Test func optingInIsExplicitAndPromptsOnlyThen() async {
        let rig = Rig()
        await rig.chooseTarget()
        #expect(rig.controller.accessibilityState == .optedOut)
        for _ in 0..<3 { await rig.controller.tick() }
        await rig.recheck()
        #expect(rig.desktop.promptCount == 0)

        rig.desktop.advance(1)
        rig.controller.optInToAccessibility()
        #expect(rig.desktop.promptCount == 1)
        #expect(rig.store.privacy.usesAccessibilityForFocusEvidence)
        #expect(rig.controller.accessibilityState == .notGranted)
        #expect(rig.kind == .needsRecheck)

        // The user grants it in System Settings; the next pass notices.
        rig.desktop.trusted = true
        rig.desktop.advance(1)
        await rig.controller.tick()
        #expect(rig.controller.accessibilityState == .available)
        #expect(rig.desktop.observedPID == Fixture.targetPID)
        #expect(rig.kind == .needsRecheck)
        await rig.recheckWithTargetInFront()
        #expect(rig.kind == .activeEditTarget)

        rig.desktop.advance(0.5)
        rig.controller.optOutOfAccessibility()
        #expect(rig.kind == .needsRecheck)
        #expect(rig.desktop.observedPID == nil)
        #expect(rig.desktop.promptCount == 1)
    }

    @Test func anExcludedTargetIsNeverInspected() async {
        let rig = Rig(accessibility: true)
        await rig.chooseTarget()
        // The app is added to the exclusion list after it was chosen.
        rig.store.privacy.excludedBundleIDs.insert("com.apple.TextEdit")
        await rig.recheckWithTargetInFront()
        #expect(rig.desktop.readCount == 0)
        #expect(rig.controller.lastShortfall == .excludedSource)
        #expect(rig.kind != .activeEditTarget)

        let refused = Rig(accessibility: true, bundleID: "com.1password.1password")
        let feedback = await refused.chooseTarget()
        guard case .refused = feedback else { Issue.record("excluded target accepted"); return }
        #expect(refused.store.status == nil)
    }

    @Test func theStripFollowsTheCurrentTaskAndARestoredTargetStartsUnknown() async {
        let rig = Rig(accessibility: true)
        await rig.chooseTarget()
        await rig.recheckWithTargetInFront()
        #expect(rig.kind == .activeEditTarget)

        // Switching to a task with no target clears the strip.
        let other = rig.store.addTask(name: "Budget")
        rig.store.currentTaskID = other.id
        rig.controller.syncWithCurrentTask()
        #expect(rig.store.status == nil)

        // Coming back shows the saved target again, as unknown: nothing about focus carries over.
        rig.store.currentTaskID = rig.task.id
        rig.controller.syncWithCurrentTask()
        guard case .intendedTargetFocusUnknown(let target, let note) = rig.store.status else {
            Issue.record("expected focus unknown"); return
        }
        #expect(target.sourceID == rig.source.id)
        #expect(note?.contains("Focus has not been checked") == true)

        // A relaunch: the store is restored, the strip is cleared, then re-derived.
        let snapshot = rig.store.snapshot()
        await rig.recheckWithTargetInFront()
        rig.store.restore(snapshot)
        #expect(rig.store.status == nil)
        await rig.controller.tick()
        #expect(rig.kind == .intendedTargetFocusUnknown)
        // The restored source has no live window, so a check establishes nothing.
        rig.desktop.advance(0.5)
        await rig.controller.recheck()
        #expect(rig.controller.lastShortfall == .noLiveWindow)
        #expect(rig.kind == .intendedTargetFocusUnknown)
    }

    @Test func aForgedActiveStateInTheStoreIsOverwritten() async {
        let rig = Rig()
        await rig.chooseTarget()
        let target = rig.store.status!.target
        rig.store.status = .activeEditTarget(
            target: target, evidence: Fixture.evidence(at: rig.desktop.clock))
        await rig.controller.tick()
        #expect(rig.kind == .intendedTargetFocusUnknown)
    }

    @Test func workspaceSignalsBecomeInvalidationsWithUntrustedOrWithheldDetail() {
        func event(_ signal: WorkspaceSignal, watched: Int32? = Fixture.targetPID) -> InvalidationEvent? {
            LiveFocusEvidenceProvider.event(
                for: signal, now: t0, ownPID: Fixture.ownPID, watchedPID: watched,
                isExcluded: { PrivacyPolicy.default.isExcluded(bundleID: $0) })
        }
        let finder = event(.appActivated(pid: 200, name: "Finder", bundleID: "com.apple.finder"))
        #expect(finder == InvalidationEvent(reason: .focusChanged, at: t0, detail: UntrustedText("Finder")))
        // An excluded app's name is not carried, and neither is an unknown app's.
        #expect(event(.appActivated(pid: 300, name: "1Password", bundleID: "com.1password.1password"))?.detail == nil)
        #expect(event(.appActivated(pid: 300, name: "Mystery", bundleID: nil))?.detail == nil)
        // Skybridge itself coming forward is a focus change like any other.
        #expect(event(.appActivated(pid: Fixture.ownPID, name: "Skybridge", bundleID: "x.skybridge"))
            == InvalidationEvent(reason: .focusChanged, at: t0))
        #expect(event(.appHidden(pid: Fixture.targetPID))?.reason == .focusChanged)
        #expect(event(.appHidden(pid: 300)) == nil)
        #expect(event(.appTerminated(pid: Fixture.targetPID), watched: nil) == nil)
        #expect(event(.spaceChanged)?.reason == .spaceChanged)
        #expect(event(.screenParametersChanged)?.reason == .displayChanged)
        for signal in [WorkspaceSignal.willSleep, .didWake, .screensSlept, .sessionResigned, .sessionBecameActive] {
            #expect(event(signal)?.reason == .systemSleptOrLocked)
        }
    }

    @Test func accessibilityNotificationNamesMapToReasons() {
        let expected: [(String, InvalidationReason)] = [
            ("AXFocusedWindowChanged", .focusChanged), ("AXMainWindowChanged", .focusChanged),
            ("AXFocusedUIElementChanged", .focusChanged), ("AXSelectedTextChanged", .selectionChanged),
            ("AXSheetCreated", .modalAppeared), ("AXWindowCreated", .focusChanged),
            ("AXTitleChanged", .documentChanged), ("AXUIElementDestroyed", .targetWindowClosed),
            ("AXApplicationDeactivated", .focusChanged),
        ]
        for (name, reason) in expected {
            #expect(AXSignal(notificationName: name)?.reason == reason, "\(name)")
        }
        #expect(AXSignal(notificationName: "AXValueChanged") == nil)
    }
}

@MainActor
@Suite struct CallsignActivationTests {
    func go(_ rig: Rig, _ source: Source? = nil) async -> ActivationResult {
        let command = try! CommandGate.authorize(
            .go((source ?? rig.source).callsign), origin: .chrome(control: "test")).get()
        let current = rig.store.source((source ?? rig.source).id) ?? source ?? rig.source
        return await rig.store.services.activator!.activate(current, authorizedBy: command)
    }

    @Test func desktopOpenUsesExistingTrustOnlyForRaise() async {
        for allowed in [true, false] {
            let rig = Rig()
            rig.desktop.trusted = allowed
            let feedback = await rig.store.perform(.go(rig.source.callsign), origin: .chrome(control: "desktop.open"))
            guard case .done = feedback else { Issue.record("Activation failed"); return }
            #expect(rig.desktop.activationRequests == [Fixture.targetPID])
            #expect(rig.desktop.raiseCount == (allowed ? 1 : 0))
            #expect(rig.desktop.readCount == 0)
            #expect(rig.desktop.promptCount == 0)
            #expect(!rig.store.privacy.usesAccessibilityForFocusEvidence)
        }
    }

    @Test func aWindowThatArrivesQuicklyIsConfirmedQuickly() async {
        let rig = Rig()
        rig.desktop.trusted = true
        rig.desktop.activationBehaviour = .refuses
        let start = rig.desktop.clock
        rig.desktop.settleAfter = start.addingTimeInterval(0.04)
        let result = await rig.store.perform(.go(rig.source.callsign), origin: .chrome(control: "desktop.open"))
        guard case .done = result else { Issue.record("Missed the activation"); return }
        // Noticed at the first look after it arrived, not a tenth of a second later.
        #expect(rig.desktop.clock.timeIntervalSince(start) <= 0.0501)
    }

    @Test func aWindowThatNeverArrivesIsGivenUpOnAfterTheSameWaitAsBefore() async {
        let rig = Rig()
        rig.desktop.trusted = true
        rig.desktop.activationBehaviour = .refuses
        let start = rig.desktop.clock
        let result = await rig.store.perform(.go(rig.source.callsign), origin: .chrome(control: "desktop.open"))
        guard case .needsAttention = result else { Issue.record("Reported a window that never came forward"); return }
        let waited = rig.desktop.clock.timeIntervalSince(start)
        #expect(waited > 1.4 && waited <= 1.5001)
    }

    @Test func lateRaiseIsVerifiedEvenIfTheAppDeclinesRedundantActivation() async {
        let rig = Rig()
        rig.desktop.trusted = true
        rig.desktop.activationBehaviour = .refuses
        rig.desktop.settleAfter = rig.desktop.clock.addingTimeInterval(1.0)
        let result = await rig.store.perform(.go(rig.source.callsign), origin: .chrome(control: "desktop.open"))
        guard case .done = result else { Issue.record("Missed the delayed activation"); return }
        #expect(rig.desktop.raiseCount == 1)
        #expect(rig.desktop.activationRequests.count == 1)
    }

    @Test func raisesAgainWhenTheAppPutsItsOwnWindowBack() async {
        let rig = Rig()
        rig.desktop.trusted = true
        rig.desktop.activationBehaviour = .appOnlyNotWindow
        rig.desktop.raisesUndone = 1
        let result = await rig.store.perform(.go(rig.source.callsign), origin: .chrome(control: "desktop.open"))
        guard case .done = result else { Issue.record("Gave up after one raise"); return }
        #expect(rig.desktop.raiseCount == 2)
    }

    @Test func activatesAndConfirmsWithoutAccessibility() async {
        let rig = Rig()
        #expect(await go(rig) == .activated)
        #expect(rig.desktop.activationRequests == [Fixture.targetPID])
        #expect(rig.desktop.raiseCount == 0)
        #expect(rig.desktop.readCount == 0)
    }

    @Test func activationNeverGoesStraightToActive() async {
        let rig = Rig(accessibility: true)
        await rig.chooseTarget()
        await rig.recheckWithTargetInFront()
        #expect(rig.kind == .activeEditTarget)
        rig.desktop.frontPID = Fixture.ownPID
        rig.desktop.advance(1)
        let feedback = await rig.store.perform(.go(rig.source.callsign), origin: .chrome(control: "work.bringTargetForward"))
        guard case .done = feedback else { Issue.record("expected done, got \(feedback)"); return }
        await rig.settle()
        // In front, confirmed, and exactly for that reason: needs recheck.
        #expect(rig.kind == .needsRecheck)
        #expect(rig.store.status?.target.sourceID == rig.source.id)
        #expect(rig.desktop.raiseCount == 1)

        // From focus unknown it stays short of active as well.
        let fresh = Rig(accessibility: true)
        await fresh.chooseTarget()
        _ = await fresh.store.perform(.go(fresh.source.callsign), origin: .chrome(control: "test"))
        await fresh.settle()
        #expect(fresh.kind == .needsRecheck)
    }

    @Test func reportsUnconfirmedWhenTheAppDoesNotComeForward() async {
        let rig = Rig()
        rig.desktop.activationBehaviour = .ignores
        #expect(await go(rig) == .requestedUnconfirmed)
    }

    @Test func asksForAManualRevealWhenItCannotRaiseTheWindow() async {
        // App in front, but a different window of it, and no Accessibility to raise ours.
        let rig = Rig()
        rig.desktop.activationBehaviour = .appOnlyNotWindow
        guard case .manualRevealNeeded(let reason) = await go(rig) else {
            Issue.record("expected manual reveal"); return
        }
        #expect(reason.contains("without Accessibility"))

        let refused = Rig()
        refused.desktop.activationBehaviour = .refuses
        guard case .manualRevealNeeded = await go(refused) else {
            Issue.record("expected manual reveal"); return
        }

        // With Accessibility, but the window cannot be singled out to raise.
        let ambiguous = Rig(accessibility: true)
        ambiguous.desktop.raiseSucceeds = false
        ambiguous.desktop.accessibility?.focusedWindow = Fixture.window(frame: Fixture.otherFrame)
        guard case .manualRevealNeeded = await go(ambiguous) else {
            Issue.record("expected manual reveal"); return
        }
    }

    @Test func withAccessibilityItRaisesThenVerifiesTheFocusedWindow() async {
        let rig = Rig(accessibility: true)
        #expect(await go(rig) == .activated)
        #expect(rig.desktop.raiseCount == 1)

        // Raised and in front, but the app reports another window focused: not confirmed.
        let wrong = Rig(accessibility: true)
        wrong.desktop.accessibility?.focusedWindow = Fixture.window(frame: Fixture.otherFrame)
        #expect(await go(wrong) == .requestedUnconfirmed)
    }

    @Test func frameAloneCannotConfirmActivation() async {
        let other = Rig(accessibility: true)
        other.desktop.accessibility?.focusedApplicationPID = Fixture.otherPID
        #expect(await go(other) == .requestedUnconfirmed)
        let stale = Rig(accessibility: true)
        stale.desktop.accessibility?.windows = []
        #expect(await go(stale) == .requestedUnconfirmed)
        let behind = Rig(accessibility: true)
        behind.desktop.activationBehaviour = .appOnlyNotWindow
        #expect(await go(behind) == .requestedUnconfirmed)
    }

    @Test func unavailableUnboundAndExcludedSourcesAreNotActivated() async {
        let rig = Rig()
        rig.desktop.windowExists = false
        #expect(await go(rig) == .sourceUnavailable)
        rig.desktop.windowExists = true
        rig.desktop.running.remove(Fixture.targetPID)
        #expect(await go(rig) == .sourceUnavailable)
        rig.desktop.running.insert(Fixture.targetPID)
        rig.store.updateSource(rig.source.id) { $0.availability = .disconnected }
        #expect(await go(rig) == .sourceUnavailable)

        // A source with no live window behind it.
        rig.store.updateSource(rig.source.id) { $0.availability = .nameOnly; $0.binding = nil }
        guard case .manualRevealNeeded(let reason) = await go(rig) else {
            Issue.record("expected manual reveal"); return
        }
        #expect(reason.contains("No live window"))

        // A link source has no bundle identifier, so the privacy policy fails closed.
        let link = rig.store.addLinkSource(alias: "Signed plan", appName: "Preview", in: rig.task.id)
        guard case .manualRevealNeeded = await go(rig, link) else {
            Issue.record("expected manual reveal"); return
        }

        let excluded = Rig(accessibility: true, bundleID: "com.1password.1password")
        guard case .manualRevealNeeded(let why) = await go(excluded) else {
            Issue.record("expected manual reveal"); return
        }
        #expect(why.contains("Excluded"))

        for desktop in [rig.desktop, excluded.desktop] {
            #expect(desktop.activationRequests.isEmpty)
            #expect(desktop.raiseCount == 0)
        }
    }

    @Test func sourceContentCannotBringAWindowForward() async {
        let rig = Rig()
        let feedback = await rig.store.perform(.go(rig.source.callsign), origin: .sourceContent)
        guard case .refused = feedback else { Issue.record("not refused"); return }
        #expect(rig.desktop.activationRequests.isEmpty)
    }
}
