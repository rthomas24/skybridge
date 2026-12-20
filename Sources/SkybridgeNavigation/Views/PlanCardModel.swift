import Foundation
import SkybridgeCore

/// The ways a person can vouch for a step. Skybridge has no readback of its own in this
/// build, so "read back by Skybridge" is deliberately not on offer: choosing it would
/// claim a check that did not happen.
enum ManualVerification: Hashable, Sendable {
    case visuallyReviewed(by: String)
    case userMarked

    var method: VerificationMethod {
        switch self {
        case .visuallyReviewed(let by):
            let name = by.trimmingCharacters(in: .whitespacesAndNewlines)
            return .visuallyReviewed(by: name.isEmpty ? nil : name)
        case .userMarked:
            return .userMarked
        }
    }
}

/// The plan card's words, worked out apart from the view.
enum PlanCardSummary {
    static let stopsAtDraftRule =
        "Skybridge stops at a draft; send, publish and delete stay with you"

    static func lastVerified(_ card: PlanCard, timeZone: TimeZone = .current) -> String {
        guard let result = card.lastVerified else { return "Nothing verified yet" }
        return "\(result.summary) · \(result.method.words) · "
            + StatusStripContent.clock(result.at, timeZone)
    }

    /// Where things stood, for the header shown when a task is resumed. It restates the
    /// saved card and says plainly that focus is not carried over.
    static func resumeLines(
        for card: PlanCard, status: StatusState?, timeZone: TimeZone = .current
    ) -> [String] {
        var lines = ["Last verified: " + lastVerified(card, timeZone: timeZone)]
        if let step = card.currentStep {
            lines.append("Current step: \(step.text) (\(label(for: step.state)))")
        } else if card.steps.isEmpty {
            lines.append("Current step: none yet")
        } else {
            lines.append("Current step: none left")
        }
        if status?.kind != .activeEditTarget {
            lines.append("Focus must be rechecked before any edit")
        }
        return lines
    }

    static func label(for state: PlanStep.State) -> String {
        switch state {
        case .todo: return "to do"
        case .now: return "now"
        case .attempted: return "attempted, not verified"
        case .done: return "done"
        case .skipped: return "skipped"
        }
    }

    /// A text marker for each step state, so the state never rests on colour.
    static func marker(for state: PlanStep.State) -> String {
        switch state {
        case .todo: return "○"
        case .now: return "▶"
        case .attempted: return "…"
        case .done: return "✓"
        case .skipped: return "–"
        }
    }
}

/// Every change the plan card can make, going through the store so the card is always
/// the saved one. The strip is told about attempts and observed results on the task's
/// own target.
@MainActor
struct PlanCardActions {
    let store: WorkspaceStore
    var now: () -> Date = { Date() }

    private var controller: LiveStatusController? { store.services.status as? LiveStatusController }

    private func update(_ change: (inout PlanCard) -> Void) {
        guard let id = store.currentTaskID else { return }
        store.updateTask(id) { change(&$0.plan) }
    }

    /// True when the strip is showing this task's target, so attempts belong on it.
    private var stripShowsTaskTarget: Bool {
        guard let target = store.currentTask?.targetSourceID else { return false }
        return store.status?.target.sourceID == target
    }

    func addStep(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update { $0.addStep(trimmed) }
    }

    func editStep(_ id: PlanStep.ID, text: String) {
        update { $0.editStep(id, text: text) }
    }

    func removeStep(_ id: PlanStep.ID) {
        update { $0.removeStep(id) }
    }

    func moveStep(_ id: PlanStep.ID, by offset: Int) {
        update { card in
            guard let index = card.steps.firstIndex(where: { $0.id == id }) else { return }
            card.moveStep(id, to: index + offset)
        }
    }

    /// Sets a step's state. "Done" is not available here: a step is only marked done
    /// together with how it was verified (`markVerified`).
    func setState(_ state: PlanStep.State, for id: PlanStep.ID) {
        guard state != .done else { return }
        update { $0.setState(state, for: id) }
        if state == .attempted, stripShowsTaskTarget { controller?.recordAttempt() }
    }

    func markVerified(_ id: PlanStep.ID, summary: String, how: ManualVerification) {
        guard let step = store.currentTask?.plan.steps.first(where: { $0.id == id }) else { return }
        let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = VerifiedResult(
            summary: text.isEmpty ? step.text : text, method: how.method, at: now())
        update { $0.markVerified(id, result: result) }
        if stripShowsTaskTarget { controller?.recordOutcome(.verified(result)) }
    }

    /// The effect was inspected and is not what was expected. The step goes back to
    /// "now"; nothing is marked verified.
    func markNotAsExpected(_ id: PlanStep.ID, detail: String) {
        update { $0.setState(.now, for: id) }
        if stripShowsTaskTarget {
            controller?.recordOutcome(
                .mismatch(detail: detail.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
    }
}
