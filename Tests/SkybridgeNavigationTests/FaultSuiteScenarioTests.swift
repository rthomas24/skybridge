import CoreGraphics
import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeNavigation

/// The named fault cases from the trial plan (Focus, Interruption, Action uncertainty,
/// Displays), run through the installed feature against a scripted desktop. Each one ends
/// by checking the same thing: the strip is not saying "active edit target".
@MainActor
@Suite struct FaultSuiteScenarioTests {
    /// Chooses the target and reaches a genuine active state with Accessibility on.
    func activeRig() async -> Rig {
        let rig = Rig(accessibility: true)
        await rig.chooseTarget()
        await rig.recheckWithTargetInFront()
        #expect(rig.kind == .activeEditTarget)
        return rig
    }

    func expectNotActive(_ rig: Rig, _ comment: Comment? = nil, line: Int = #line) {
        #expect(rig.kind != .activeEditTarget, comment, sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: line, column: 1))
        #expect(rig.isHonest)
    }

    // MARK: Focus

    @Test func sameTitleDocuments() async {
        let rig = Rig(accessibility: true)
        let first = Fixture.window(title: "Untitled", document: nil)
        let second = Fixture.window(frame: Fixture.otherFrame, title: "Untitled", document: nil)
        rig.desktop.accessibility = AccessibilityReading(
            focusedApplicationPID: Fixture.targetPID, windows: [first, second],
            focusedWindow: first, focusedElement: Fixture.body())
        await rig.chooseTarget()
        await rig.recheckWithTargetInFront()
        expectNotActive(rig)
        #expect(rig.kind == .intendedTargetFocusUnknown)
        #expect(rig.controller.lastShortfall == .documentAmbiguous)
    }

    @Test func focusMovedToASearchField() async {
        let rig = await activeRig()
        let target = rig.store.status!.target

        // The Find field takes focus in the same window: the app tells us.
        rig.desktop.advance(1)
        rig.desktop.accessibility?.focusedElement = Fixture.body(role: "AXTextField", subrole: "AXSearchField")
        rig.desktop.send(AXSignal.focusedElementChanged)
        await rig.settle()
        guard case .needsRecheck(let kept, let event) = rig.store.status else {
            Issue.record("expected needs recheck, got \(String(describing: rig.kind))"); return
        }
        #expect(kept == target)
        #expect(event.reason == .focusChanged)

        // Rechecking does not help while focus is still in the Find field.
        rig.desktop.advance(0.5)
        await rig.controller.recheck()
        expectNotActive(rig)
        #expect(rig.controller.lastShortfall == .searchField)
        #expect(rig.store.status?.target.sourceID == target.sourceID)
    }

    @Test func aSheetHiddenBehindOrAttachedToTheWindow() async {
        let rig = await activeRig()
        rig.desktop.advance(1)
        // A sheet opens. The body still reports keyboard focus; the window says it has a sheet.
        let withSheet = Fixture.window(hasSheet: true)
        rig.desktop.accessibility?.windows = [withSheet]
        rig.desktop.accessibility?.focusedWindow = withSheet
        rig.desktop.send(AXSignal.sheetAppeared)
        await rig.settle()
        guard case .needsRecheck(_, let event) = rig.store.status else {
            Issue.record("expected needs recheck"); return
        }
        #expect(event.reason == .modalAppeared)
        rig.desktop.advance(0.5)
        await rig.controller.recheck()
        expectNotActive(rig)
        #expect(rig.controller.lastShortfall == .modalPresent)

        // Even with no notification at all, the periodic re-check catches it.
        let quiet = await activeRig()
        quiet.desktop.accessibility?.windows = [withSheet]
        quiet.desktop.accessibility?.focusedWindow = withSheet
        quiet.desktop.advance(3)
        await quiet.controller.tick()
        guard case .needsRecheck(_, let found) = quiet.store.status else {
            Issue.record("expected needs recheck"); return
        }
        #expect(found.reason == .modalAppeared)
    }

    @Test func accessibilityUnavailable() async {
        // Off by default: nothing is ever asked of the app.
        let optedOut = Rig()
        await optedOut.chooseTarget()
        await optedOut.recheckWithTargetInFront()
        expectNotActive(optedOut)
        #expect(optedOut.desktop.readCount == 0)
        #expect(optedOut.desktop.promptCount == 0)
        #expect(optedOut.desktop.observedPID == nil)
        guard case .intendedTargetFocusUnknown(_, let note) = optedOut.store.status else {
            Issue.record("expected focus unknown"); return
        }
        #expect(note == "Field and selection cannot be checked without Accessibility")

        // Opted in, but macOS has not granted it.
        let notGranted = Rig()
        notGranted.store.privacy.usesAccessibilityForFocusEvidence = true
        await notGranted.chooseTarget()
        await notGranted.recheckWithTargetInFront()
        expectNotActive(notGranted)
        #expect(notGranted.desktop.readCount == 0)
        #expect(notGranted.controller.lastShortfall == .accessibilityNotGranted)

        // Granted, but the app does not answer (unsupported or hung).
        let silent = Rig(accessibility: true)
        silent.desktop.accessibility = nil
        await silent.chooseTarget()
        await silent.recheckWithTargetInFront()
        expectNotActive(silent)
        #expect(silent.controller.lastShortfall == .accessibilityReadFailed)

        // Permission taken away while active.
        let revoked = await activeRig()
        revoked.desktop.trusted = false
        revoked.desktop.advance(0.5)
        await revoked.controller.tick()
        guard case .needsRecheck(_, let event) = revoked.store.status else {
            Issue.record("expected needs recheck"); return
        }
        #expect(event.reason == .permissionChanged)
        revoked.desktop.advance(0.5)
        await revoked.controller.recheck()
        expectNotActive(revoked)
    }

    @Test func secureField() async {
        let rig = Rig(accessibility: true)
        rig.desktop.accessibility?.focusedElement = AXElementReading(
            role: "AXTextField", subrole: "AXSecureTextField")
        await rig.chooseTarget()
        await rig.recheckWithTargetInFront()
        expectNotActive(rig)
        #expect(rig.controller.lastShortfall == .secureField)
        #expect(rig.store.status?.target.field == nil)
        #expect(rig.store.status?.target.selection == nil)
    }

    @Test func appIgnoresActivation() async {
        let rig = await activeRig()
        rig.desktop.frontPID = Fixture.ownPID
        rig.desktop.activationBehaviour = .ignores
        rig.desktop.advance(1)
        let feedback = await rig.store.perform(.go(rig.source.callsign), origin: .chrome(control: "test"))
        guard case .needsAttention(let text) = feedback else {
            Issue.record("expected needs attention, got \(feedback)"); return
        }
        #expect(text.contains("not confirmed"))
        #expect(rig.kind == .needsRecheck)
        expectNotActive(rig)
    }

    @Test func focusInAnotherAppsComposerOrSkybridgeItself() async {
        let rig = Rig(accessibility: true)
        await rig.chooseTarget()
        // Pressing "Recheck target" puts Skybridge in front.
        rig.desktop.frontPID = Fixture.ownPID
        await rig.recheck()
        expectNotActive(rig)
        #expect(rig.controller.lastShortfall == .skybridgeInFront)
        // Nothing was read from the target app while it was not in front.
        #expect(rig.desktop.readCount == 0)

        rig.desktop.frontPID = Fixture.otherPID
        rig.desktop.advance(0.2)
        await rig.controller.recheck()
        expectNotActive(rig)
        #expect(rig.controller.lastShortfall == .otherAppInFront)
    }

    // MARK: Interruption

    @Test func humanSwitchBeforeDispatch() async {
        let rig = await activeRig()
        let target = rig.store.status!.target
        rig.desktop.advance(1)
        // A check is taken while everything still agrees...
        let stale = await rig.controller.provider.assess(target)
        #expect(stale.shortfall == nil)
        // ...then the person switches apps before anything is dispatched.
        rig.desktop.advance(0.2)
        rig.desktop.switchToOtherApp()
        await rig.settle()
        guard case .needsRecheck(let kept, let event) = rig.store.status else {
            Issue.record("expected needs recheck"); return
        }
        #expect(kept == target)
        #expect(event.reason == .focusChanged)
        #expect(event.detail == UntrustedText("Finder"))

        // The earlier check arrives late and is ignored.
        rig.desktop.advance(0.2)
        #expect(rig.controller.applyForTesting(stale, for: target) == .ignoredLate)
        #expect(rig.kind == .needsRecheck)
        expectNotActive(rig)
    }

    @Test func humanSwitchDuringAnOperation() async {
        let rig = await activeRig()
        let target = rig.store.status!.target
        rig.desktop.advance(0.5)
        rig.controller.recordAttempt()
        #expect(rig.kind == .checkResult)
        rig.desktop.advance(0.2)
        rig.desktop.switchToOtherApp()
        await rig.settle()
        #expect(rig.kind == .needsRecheck)
        #expect(rig.store.status?.target == target)
        #expect(rig.controller.unresolvedAttemptAt != nil)

        // Back in the target, with everything agreeing again: still not active, because
        // nobody has looked at what the interrupted edit did.
        await rig.recheckWithTargetInFront()
        expectNotActive(rig)
        #expect(rig.kind == .needsRecheck)

        rig.desktop.advance(0.5)
        rig.controller.recordOutcome(.mismatch(detail: "only half the text changed"))
        #expect(rig.kind == .needsRecheck)
        #expect(rig.controller.unresolvedAttemptAt == nil)
        rig.desktop.advance(0.5)
        await rig.controller.recheck()
        #expect(rig.kind == .activeEditTarget)
    }

    @Test func humanSwitchBeforeReadback() async {
        let rig = await activeRig()
        let target = rig.store.status!.target
        rig.desktop.advance(0.5)
        rig.controller.recordAttempt()
        // A focus check taken after the edit but before anyone read the result back.
        rig.desktop.advance(0.2)
        let early = await rig.controller.provider.assess(target)
        rig.desktop.advance(0.2)
        rig.desktop.switchToOtherApp()
        await rig.settle()
        #expect(rig.kind == .needsRecheck)

        rig.desktop.advance(0.5)
        let result = VerifiedResult(summary: "216 seats shown", method: .visuallyReviewed(by: "Ryan"), at: rig.desktop.clock)
        rig.controller.recordOutcome(.verified(result))
        // Verified, and still "needs recheck": the result is not permission to continue.
        #expect(rig.kind == .needsRecheck)
        rig.desktop.advance(0.1)
        #expect(rig.controller.applyForTesting(early, for: target) == .ignoredLate)
        expectNotActive(rig)
    }

    @Test func lateEvidenceAfterInvalidation() async {
        let rig = await activeRig()
        let target = rig.store.status!.target
        rig.desktop.advance(1)
        let before = await rig.controller.provider.assess(target)
        // Stamped at the same instant as the event: not after it, so not accepted.
        rig.controller.invalidate(InvalidationEvent(reason: .selectionChanged, at: rig.desktop.clock))
        #expect(rig.controller.applyForTesting(before, for: target) == .ignoredLate)
        rig.desktop.advance(2)
        #expect(rig.controller.applyForTesting(before, for: target) == .ignoredLate)
        #expect(rig.kind == .needsRecheck)

        // Evidence for a target that is no longer the intended one is ignored too.
        let fresh = await rig.controller.provider.assess(target)
        #expect(rig.controller.applyForTesting(fresh, for: Fixture.target()) == .ignoredOtherTarget)
        #expect(rig.kind == .needsRecheck)
        #expect(rig.controller.applyForTesting(fresh, for: target) == .active)
    }

    // MARK: Displays, Spaces, sleep

    @Test func displayUnplugSpaceChangeAndSleepWake() async {
        let cases: [(WorkspaceSignal, InvalidationReason)] = [
            (.screenParametersChanged, .displayChanged), (.spaceChanged, .spaceChanged),
            (.willSleep, .systemSleptOrLocked), (.didWake, .systemSleptOrLocked),
            (.screensSlept, .systemSleptOrLocked), (.sessionResigned, .systemSleptOrLocked),
            (.sessionBecameActive, .systemSleptOrLocked),
        ]
        for (signal, reason) in cases {
            let rig = await activeRig()
            let target = rig.store.status!.target
            rig.desktop.advance(1)
            let before = await rig.controller.provider.assess(target)
            rig.desktop.advance(0.1)
            rig.desktop.send(signal)
            await rig.settle()
            guard case .needsRecheck(let kept, let event) = rig.store.status else {
                Issue.record("\(signal): expected needs recheck"); continue
            }
            #expect(kept == target)
            #expect(event.reason == reason)
            // It stays that way: time alone, and the check from before, change nothing.
            rig.desktop.advance(0.5)
            await rig.controller.tick()
            #expect(rig.controller.applyForTesting(before, for: target) == .ignoredLate)
            #expect(rig.kind == .needsRecheck, "\(signal)")
            expectNotActive(rig)
        }
    }

    @Test func targetWindowClosed() async {
        let rig = await activeRig()
        let target = rig.store.status!.target
        rig.desktop.advance(0.5)
        rig.desktop.windowExists = false
        await rig.controller.tick()
        guard case .needsRecheck(let kept, let event) = rig.store.status else {
            Issue.record("expected needs recheck"); return
        }
        #expect(kept == target)
        #expect(event.reason == .targetWindowClosed)
        rig.desktop.advance(0.5)
        await rig.controller.recheck()
        expectNotActive(rig)
        #expect(rig.controller.lastShortfall == .targetWindowGone)

        // The app quitting is reported at once, without waiting for the periodic pass.
        let quit = await activeRig()
        quit.desktop.advance(0.5)
        quit.desktop.running.remove(Fixture.targetPID)
        quit.desktop.send(.appTerminated(pid: Fixture.targetPID))
        await quit.settle()
        guard case .needsRecheck(_, let quitEvent) = quit.store.status else {
            Issue.record("expected needs recheck"); return
        }
        #expect(quitEvent.reason == .targetWindowClosed)

        // Another app quitting is not this target's business.
        let other = await activeRig()
        other.desktop.send(.appTerminated(pid: Fixture.otherPID))
        await other.settle()
        #expect(other.kind == .activeEditTarget)
    }

    // MARK: Action uncertainty

    @Test func timeoutAfterAnEffect() async {
        let rig = await activeRig()
        rig.desktop.advance(0.5)
        rig.controller.recordAttempt()
        rig.desktop.advance(31)
        await rig.controller.tick()
        guard case .checkResult(_, let outcome, _) = rig.store.status else {
            Issue.record("expected check result"); return
        }
        #expect(outcome == .timedOut)
        // The effect may well have landed. A timeout is not an inspection, so even a
        // perfect focus check does not make the target look ready for the same edit again.
        rig.desktop.advance(0.5)
        await rig.controller.recheck()
        #expect(rig.kind == .checkResult)
        expectNotActive(rig)
        let content = StatusStripContent.make(
            status: rig.store.status!, now: rig.desktop.clock, context: StripContext())
        #expect(content.plainText.contains("effect unknown"))
        #expect(content.plainText.contains("do not repeat it blind"))
    }

    @Test func anAlreadyEditedTargetIsNotOfferedForTheSameEditAgain() async {
        let rig = await activeRig()
        let actions = PlanCardActions(store: rig.store, now: { rig.desktop.clock })
        actions.addStep("Replace 240 seats with 216 in Internal draft only")
        actions.addStep("Read back and review")
        let step = rig.store.currentTask!.plan.steps[0]

        rig.desktop.advance(0.5)
        actions.setState(.attempted, for: step.id)
        #expect(rig.kind == .checkResult)
        rig.desktop.advance(1)
        actions.markVerified(step.id, summary: "Body now reads 216 seats", how: .visuallyReviewed(by: "Ryan"))

        // The step is done and is no longer the current step, and the strip reports the
        // observed result without going back to "active" on its own, however long we wait.
        let plan = rig.store.currentTask!.plan
        #expect(plan.steps[0].state == .done)
        #expect(plan.currentStep?.text == "Read back and review")
        #expect(plan.lastVerified?.summary == "Body now reads 216 seats")
        #expect(rig.kind == .checkResult)
        for _ in 0..<5 {
            rig.desktop.advance(2)
            await rig.controller.tick()
            expectNotActive(rig)
        }
        // Nothing in the feature can dispatch an edit, so there is nothing to replay;
        // the next edit needs its own fresh check.
        await rig.controller.recheck()
        #expect(rig.kind == .activeEditTarget)
    }

    @Test func selectionChangesAndUndoInTheApp() async {
        let rig = await activeRig()
        let target = rig.store.status!.target
        rig.desktop.advance(1)
        rig.desktop.send(AXSignal.selectionChanged)
        await rig.settle()
        guard case .needsRecheck(let kept, let event) = rig.store.status else {
            Issue.record("expected needs recheck"); return
        }
        #expect(event.reason == .selectionChanged)
        #expect(kept == target)

        // The document in the window is replaced by another one.
        let again = await activeRig()
        again.desktop.advance(1)
        let replaced = Fixture.window(title: "Launch — Press", document: "file:///press.rtf")
        again.desktop.accessibility?.windows = [replaced]
        again.desktop.accessibility?.focusedWindow = replaced
        again.desktop.send(AXSignal.titleChanged)
        await again.settle()
        #expect(again.kind == .needsRecheck)
        again.desktop.advance(0.5)
        await again.controller.recheck()
        expectNotActive(again)
        #expect(again.controller.lastShortfall == .documentChanged)
        // Choosing the target again is the explicit way to accept the new document.
        await again.chooseTarget()
        await again.recheckWithTargetInFront()
        #expect(again.kind == .activeEditTarget)
    }

    // MARK: Expiry and the periodic re-check

    @Test func periodicCheckDetectsSilentSelectionAndFieldChanges() async {
        let moved = await activeRig()
        moved.desktop.accessibility?.focusedElement?.selectedRangeLocation = 42
        moved.desktop.advance(3)
        await moved.controller.tick()
        guard case .needsRecheck(_, let selection) = moved.store.status else {
            Issue.record("identical text at a new range must invalidate focus"); return
        }
        #expect(selection.reason == .selectionChanged)

        let switched = await activeRig()
        switched.desktop.accessibility?.focusedElement?.label = UntrustedText("Footer")
        switched.desktop.advance(3)
        await switched.controller.tick()
        guard case .needsRecheck(_, let field) = switched.store.status else {
            Issue.record("a different field must invalidate focus"); return
        }
        #expect(field.reason == .focusChanged)
    }

    @Test func evidenceIsRecheckedBeforeItAgesOutAndExpiresIfItCannotBe() async {
        let rig = await activeRig()
        guard case .activeEditTarget(_, let first) = rig.store.status else { return }
        rig.desktop.advance(3)
        await rig.controller.tick()
        guard case .activeEditTarget(_, let second) = rig.store.status else {
            Issue.record("expected still active after a successful re-check"); return
        }
        #expect(second.checkedAt > first.checkedAt)
        #expect(rig.isHonest)

        // If no pass runs in time, the state does not outlive its evidence.
        rig.desktop.advance(6)
        #expect(!rig.isHonest)   // nothing has run yet: this is what the expiry timer prevents
        let drawn = StatusStripContent.make(
            status: rig.store.status!, now: rig.desktop.clock, context: StripContext())
        #expect(drawn.heading == "NEEDS RECHECK")   // and the view never draws it as active
        await rig.controller.tick()
        guard case .needsRecheck(_, let event) = rig.store.status else {
            Issue.record("expected needs recheck"); return
        }
        #expect(event.reason == .evidenceExpired)
        #expect(rig.isHonest)
    }
}
