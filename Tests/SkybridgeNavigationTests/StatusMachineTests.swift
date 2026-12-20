import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeNavigation

@Suite struct StatusMachineTests {
    let target = Fixture.target()

    func machineWithTarget() -> NavigationStatusMachine {
        var machine = NavigationStatusMachine()
        machine.setIntendedTarget(target, now: t0)
        return machine
    }

    func activeMachine() -> NavigationStatusMachine {
        var machine = machineWithTarget()
        machine.apply(evidence: Fixture.evidence(at: t0 + 1), now: t0 + 1)
        return machine
    }

    @Test func startsEmptyAndChoosingATargetIsFocusUnknown() {
        var machine = NavigationStatusMachine()
        #expect(machine.state == nil)
        machine.apply(evidence: Fixture.evidence(at: t0), now: t0)
        machine.invalidate(InvalidationEvent(reason: .focusChanged, at: t0))
        machine.recordAttempt(now: t0)
        machine.tick(now: t0)
        #expect(machine.state == nil)

        machine.setIntendedTarget(target, now: t0)
        #expect(machine.state == .intendedTargetFocusUnknown(target: target, note: nil))
    }

    @Test func completeFreshEvidenceReachesActive() {
        let machine = activeMachine()
        #expect(machine.state?.kind == .activeEditTarget)
        #expect(machine.state?.isHonest(now: t0 + 1) == true)
    }

    @Test func insufficientNonAccessibilityOrStaleEvidenceIsNeverActive() {
        for missing in FocusEvidence.requiredForActive {
            var machine = machineWithTarget()
            let facts = Fixture.fullFacts.subtracting([missing])
            let disposition = machine.apply(
                evidence: Fixture.evidence(facts, at: t0 + 1), observed: nil, note: nil, for: nil,
                now: t0 + 1)
            #expect(disposition == .notEstablished)
            #expect(machine.state?.kind == .intendedTargetFocusUnknown)
        }
        var machine = machineWithTarget()
        machine.apply(evidence: Fixture.evidence(Fixture.fullFacts, .windowList, at: t0 + 1), now: t0 + 1)
        #expect(machine.state?.kind == .intendedTargetFocusUnknown)

        machine = machineWithTarget()
        #expect(machine.apply(
            evidence: Fixture.evidence(at: t0 + 1), observed: nil, note: nil, for: nil, now: t0 + 60)
            == .ignoredExpired)
        #expect(machine.apply(
            evidence: Fixture.evidence(at: t0 + 90), observed: nil, note: nil, for: nil, now: t0 + 60)
            == .ignoredFromFuture)
        #expect(machine.state?.kind == .intendedTargetFocusUnknown)
    }

    @Test func invalidateFromEveryStateIsNeedsRecheckAndKeepsTheTarget() {
        let event = InvalidationEvent(reason: .focusChanged, at: t0 + 2)
        let unknown = machineWithTarget()
        let active = activeMachine()
        let recheck: NavigationStatusMachine = {
            var machine = activeMachine()
            machine.invalidate(InvalidationEvent(reason: .spaceChanged, at: t0 + 1.5))
            return machine
        }()
        let unresolved: NavigationStatusMachine = {
            var machine = activeMachine()
            machine.recordAttempt(now: t0 + 1.5)
            return machine
        }()
        let verified: NavigationStatusMachine = {
            var machine = unresolved
            machine.recordOutcome(
                .verified(VerifiedResult(summary: "216 seats", method: .userMarked, at: t0 + 1.8)),
                now: t0 + 1.8)
            return machine
        }()

        for var machine in [unknown, active, recheck, unresolved, verified] {
            let before = machine.state!.target
            machine.invalidate(event)
            #expect(machine.state == .needsRecheck(target: before, event: event))
        }
    }

    @Test func lateEvidenceAfterInvalidationIsIgnored() {
        var machine = activeMachine()
        machine.invalidate(InvalidationEvent(reason: .focusChanged, at: t0 + 3))

        // Gathered before the event, delivered after it.
        #expect(machine.apply(
            evidence: Fixture.evidence(at: t0 + 2.9), observed: nil, note: nil, for: nil, now: t0 + 3.5)
            == .ignoredLate)
        // Gathered at the very instant of the event: still not after it.
        #expect(machine.apply(
            evidence: Fixture.evidence(at: t0 + 3), observed: nil, note: nil, for: nil, now: t0 + 3.5)
            == .ignoredLate)
        #expect(machine.state?.kind == .needsRecheck)

        #expect(machine.apply(
            evidence: Fixture.evidence(at: t0 + 3.2), observed: nil, note: nil, for: nil, now: t0 + 3.5)
            == .active)
    }

    @Test func aLateInvalidationStillFlipsANewerActiveState() {
        var machine = machineWithTarget()
        machine.apply(evidence: Fixture.evidence(at: t0 + 5), now: t0 + 5)
        // The event is older than the evidence. The strip errs towards rechecking.
        machine.invalidate(InvalidationEvent(reason: .selectionChanged, at: t0 + 4))
        #expect(machine.state?.kind == .needsRecheck)
    }

    @Test func evidenceForAnotherTargetIsIgnored() {
        var machine = machineWithTarget()
        let disposition = machine.apply(
            evidence: Fixture.evidence(at: t0 + 1), observed: nil, note: nil, for: SourceID(),
            now: t0 + 1)
        #expect(disposition == .ignoredOtherTarget)
        #expect(machine.state?.kind == .intendedTargetFocusUnknown)
    }

    @Test func tickExpiresAnAgedActiveState() {
        var machine = activeMachine()
        machine.tick(now: t0 + 1 + machine.maxAge)
        #expect(machine.state?.kind == .activeEditTarget)
        machine.tick(now: t0 + 1.01 + machine.maxAge)
        guard case .needsRecheck(let kept, let event) = machine.state else {
            Issue.record("expected needs recheck"); return
        }
        #expect(kept.sourceID == target.sourceID)
        #expect(event.reason == .evidenceExpired)
        // The evidence that expired cannot bring it back.
        machine.apply(evidence: Fixture.evidence(at: t0 + 1), now: t0 + 6.1)
        #expect(machine.state?.kind == .needsRecheck)
    }

    @Test func attemptThenOutcomeAndAVerifiedOutcomeIsNotPermission() {
        var machine = activeMachine()
        machine.recordAttempt(now: t0 + 2)
        #expect(machine.state == .checkResult(target: machine.state!.target, outcome: .unresolved, attemptedAt: t0 + 2))

        // While nobody has inspected the effect, even perfect fresh evidence is held.
        #expect(machine.apply(
            evidence: Fixture.evidence(at: t0 + 2.5), observed: nil, note: nil, for: nil, now: t0 + 2.5)
            == .heldForUnresolvedAttempt)

        let result = VerifiedResult(summary: "216 seats shown", method: .visuallyReviewed(by: "Ryan"), at: t0 + 3)
        machine.recordOutcome(.verified(result), now: t0 + 3)
        #expect(machine.state == .checkResult(target: machine.state!.target, outcome: .verified(result), attemptedAt: t0 + 2))

        // Verified does not turn into active by itself, by waiting, or on old evidence.
        machine.tick(now: t0 + 3.5)
        #expect(machine.state?.kind == .checkResult)
        #expect(machine.apply(
            evidence: Fixture.evidence(at: t0 + 2.5), observed: nil, note: nil, for: nil, now: t0 + 3.5)
            == .ignoredLate)
        #expect(machine.state?.kind == .checkResult)
        // Only a check made after the result was observed can.
        #expect(machine.apply(
            evidence: Fixture.evidence(at: t0 + 3.6), observed: nil, note: nil, for: nil, now: t0 + 3.6)
            == .active)
    }

    @Test func unresolvedAttemptTimesOutAndATimeoutIsNotAnInspection() {
        var machine = activeMachine()
        machine.recordAttempt(now: t0 + 2)
        machine.tick(now: t0 + 2 + machine.outcomeTimeout)
        #expect(machine.state == .checkResult(target: machine.state!.target, outcome: .unresolved, attemptedAt: t0 + 2))
        machine.tick(now: t0 + 2.1 + machine.outcomeTimeout)
        #expect(machine.state == .checkResult(target: machine.state!.target, outcome: .timedOut, attemptedAt: t0 + 2))
        #expect(machine.unresolvedAttemptAt == t0 + 2)
        #expect(machine.apply(
            evidence: Fixture.evidence(at: t0 + 40), observed: nil, note: nil, for: nil, now: t0 + 40)
            == .heldForUnresolvedAttempt)
        machine.recordOutcome(.mismatch(detail: "still 240"), now: t0 + 41)
        #expect(machine.unresolvedAttemptAt == nil)
        #expect(machine.apply(
            evidence: Fixture.evidence(at: t0 + 42), observed: nil, note: nil, for: nil, now: t0 + 42)
            == .active)
    }

    @Test func changingTheTargetCancelsThePreviousDesignation() {
        var machine = activeMachine()
        machine.recordAttempt(now: t0 + 2)
        let other = Fixture.target()
        machine.setIntendedTarget(other, now: t0 + 3)
        #expect(machine.state == .intendedTargetFocusUnknown(target: other, note: nil))
        #expect(machine.unresolvedAttemptAt == nil)
        // Evidence gathered for the old designation, even untagged, is too old to count.
        machine.apply(evidence: Fixture.evidence(at: t0 + 2.5), now: t0 + 3.1)
        #expect(machine.state?.kind == .intendedTargetFocusUnknown)

        // Choosing the same target again also starts over.
        machine.apply(evidence: Fixture.evidence(at: t0 + 3.5), now: t0 + 3.5)
        #expect(machine.state?.kind == .activeEditTarget)
        machine.setIntendedTarget(other, now: t0 + 4)
        #expect(machine.state?.kind == .intendedTargetFocusUnknown)

        machine.setIntendedTarget(nil, now: t0 + 5)
        #expect(machine.state == nil)
    }

    @Test func observedTextIsKeptOnlyForEstablishedFacts() {
        var machine = machineWithTarget()
        let observed = ObservedFocus(
            document: UntrustedText("Launch — Internal"), field: UntrustedText("Body"),
            selection: UntrustedText("240 seats"), selectionLength: 9)
        machine.apply(
            evidence: Fixture.evidence([.appInstance, .window, .document], at: t0 + 1),
            observed: observed, note: "Skybridge's own note", for: target.sourceID, now: t0 + 1)
        guard case .intendedTargetFocusUnknown(let kept, let note) = machine.state else {
            Issue.record("expected focus unknown"); return
        }
        #expect(note == "Skybridge's own note")
        #expect(kept.documentName == UntrustedText("Launch — Internal"))
        #expect(kept.field == nil)
        #expect(kept.selection == nil)
    }
}
