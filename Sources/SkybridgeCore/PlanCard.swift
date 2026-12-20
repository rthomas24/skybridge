import Foundation

/// How a result was established. A visible edit, a saved file and a delivered message are
/// different outcomes; the card says which one was actually observed.
public enum VerificationMethod: Codable, Hashable, Sendable {
    /// Skybridge read the state back itself.
    case independentReadback
    /// Someone looked. Say who, when known.
    case visuallyReviewed(by: String?)
    /// The user marked the checkpoint by hand.
    case userMarked
}

public struct VerifiedResult: Codable, Hashable, Sendable {
    /// Written by Skybridge or the user, never copied from a source.
    public var summary: String
    public var method: VerificationMethod
    public var at: Date
    public init(summary: String, method: VerificationMethod, at: Date) {
        self.summary = summary
        self.method = method
        self.at = at
    }
}

public struct PlanStep: Identifiable, Codable, Hashable, Sendable {
    public enum State: String, Codable, Sendable {
        case todo, now, attempted, done, skipped
    }
    public let id: UUID
    public var text: String
    public var state: State
    public init(id: UUID = UUID(), text: String, state: State = .todo) {
        self.id = id
        self.text = text
        self.state = state
    }
}

/// A short editable list of steps plus the last verified result. It is re-read when a task
/// resumes, so the workspace can say where things stood without replaying a transcript.
public struct PlanCard: Codable, Hashable, Sendable {
    public var steps: [PlanStep]
    public var lastVerified: VerifiedResult?
    /// First releases stop at a draft: the final send, publish or delete stays with the user.
    public var stopsAtDraft: Bool

    public init(
        steps: [PlanStep] = [], lastVerified: VerifiedResult? = nil, stopsAtDraft: Bool = true
    ) {
        self.steps = steps
        self.lastVerified = lastVerified
        self.stopsAtDraft = stopsAtDraft
    }

    public var currentStep: PlanStep? {
        steps.first { $0.state == .now || $0.state == .attempted }
            ?? steps.first { $0.state == .todo }
    }

    public mutating func addStep(_ text: String) {
        steps.append(PlanStep(text: text))
    }

    public mutating func setState(_ state: PlanStep.State, for id: PlanStep.ID) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[index].state = state
    }

    public mutating func editStep(_ id: PlanStep.ID, text: String) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[index].text = text
    }

    public mutating func removeStep(_ id: PlanStep.ID) {
        steps.removeAll { $0.id == id }
    }

    public mutating func moveStep(_ id: PlanStep.ID, to newIndex: Int) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        let step = steps.remove(at: index)
        steps.insert(step, at: min(max(newIndex, 0), steps.count))
    }

    /// Marks a step done only together with the evidence for it.
    public mutating func markVerified(_ id: PlanStep.ID, result: VerifiedResult) {
        setState(.done, for: id)
        lastVerified = result
    }
}
