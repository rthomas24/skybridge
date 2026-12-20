import Foundation
import Testing
@testable import SkybridgeCore

@Suite struct StatusStateTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let target = TargetDescriptor(sourceID: SourceID(), appName: "TextEdit", alias: "Internal draft")

    func evidence(
        _ facts: Set<CheckedFact>, _ method: EvidenceMethod = .accessibility, age: TimeInterval = 0
    ) -> FocusEvidence {
        FocusEvidence(facts: facts, method: method, checkedAt: now.addingTimeInterval(-age))
    }

    @Test func exactlyFourStates() {
        #expect(StatusState.Kind.allCases.count == 4)
        #expect(Set(StatusState.Kind.allCases.map(\.rawValue)).count == 4)
    }

    @Test func completeFreshEvidenceIsActive() {
        let state = StatusState.active(
            target: target, evidence: evidence(Set(CheckedFact.allCases)), now: now)
        #expect(state.kind == .activeEditTarget)
        #expect(state.isHonest(now: now))
    }

    @Test func anyMissingRequiredFactIsNeverActive() {
        for missing in FocusEvidence.requiredForActive {
            let facts = Set(CheckedFact.allCases).subtracting([missing])
            let state = StatusState.active(target: target, evidence: evidence(facts), now: now)
            #expect(state.kind == .intendedTargetFocusUnknown, "missing \(missing)")
        }
    }

    @Test func rightAppAloneNeverPasses() {
        let state = StatusState.active(
            target: target, evidence: evidence([.appInstance, .window, .windowFrontmost]), now: now)
        #expect(state.kind == .intendedTargetFocusUnknown)
    }

    @Test func withoutAccessibilityIsNeverActive() {
        let state = StatusState.active(
            target: target, evidence: evidence(Set(CheckedFact.allCases), .windowList), now: now)
        #expect(state.kind == .intendedTargetFocusUnknown)
    }

    @Test func staleOrFutureEvidenceIsNeverActive() {
        let all = Set(CheckedFact.allCases)
        #expect(StatusState.active(target: target, evidence: evidence(all, age: 60), now: now).kind
            == .intendedTargetFocusUnknown)
        #expect(StatusState.active(target: target, evidence: evidence(all, age: -60), now: now).kind
            == .intendedTargetFocusUnknown)
    }

    @Test func forgedActiveStateIsDetectedAsDishonest() {
        let forged = StatusState.activeEditTarget(target: target, evidence: evidence([.appInstance]))
        #expect(!forged.isHonest(now: now))
        let aged = StatusState.activeEditTarget(
            target: target, evidence: evidence(Set(CheckedFact.allCases)))
        #expect(aged.isHonest(now: now))
        #expect(!aged.isHonest(now: now.addingTimeInterval(60)))
    }

    @Test func headingsAreThePlanWording() {
        let event = InvalidationEvent(reason: .focusChanged, at: now)
        #expect(StatusState.intendedTargetFocusUnknown(target: target, note: nil).heading
            == "INTENDED TARGET · FOCUS UNKNOWN")
        #expect(StatusState.needsRecheck(target: target, event: event).heading == "NEEDS RECHECK")
        #expect(StatusState.checkResult(target: target, outcome: .unresolved, attemptedAt: now).heading
            == "CHECK RESULT")
    }
}

@Suite struct PlanCardTests {
    @Test func editingAndVerification() {
        var card = PlanCard()
        #expect(card.stopsAtDraft)
        card.addStep("Locate both sources")
        card.addStep("Replace 240 seats in Internal draft only")
        card.addStep("Read back and review")
        #expect(card.currentStep?.text == "Locate both sources")

        let first = card.steps[0].id
        let result = VerifiedResult(
            summary: "Both sources located", method: .visuallyReviewed(by: "Ryan"),
            at: Date(timeIntervalSince1970: 100))
        card.markVerified(first, result: result)
        #expect(card.steps[0].state == .done)
        #expect(card.lastVerified == result)
        #expect(card.currentStep?.text == "Replace 240 seats in Internal draft only")

        card.setState(.attempted, for: card.steps[1].id)
        #expect(card.currentStep?.state == .attempted)

        card.moveStep(card.steps[2].id, to: 0)
        #expect(card.steps[0].text == "Read back and review")
        card.editStep(card.steps[0].id, text: "Review")
        card.removeStep(card.steps[0].id)
        #expect(card.steps.count == 2)
    }

    @Test func roundTrips() throws {
        var card = PlanCard(steps: [PlanStep(text: "One", state: .now)])
        card.lastVerified = VerifiedResult(
            summary: "Checked", method: .independentReadback, at: Date(timeIntervalSince1970: 5))
        let decoded = try JSONDecoder().decode(PlanCard.self, from: JSONEncoder().encode(card))
        #expect(decoded == card)
    }
}
