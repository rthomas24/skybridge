import Foundation
import SkybridgeCore

/// What a focus check read from the target app, for display only. All of it is the
/// app's own text, so all of it is untrusted.
public struct ObservedFocus: Hashable, Sendable {
    public var document: UntrustedText?
    public var field: UntrustedText?
    public var selection: UntrustedText?
    /// Length of the selected range; 0 is an insertion point. Nil when not read.
    public var selectionLength: Int?
    /// Kept in memory to detect selection changes when an app omits notifications.
    var selectionLocation: Int?

    public init(
        document: UntrustedText? = nil, field: UntrustedText? = nil,
        selection: UntrustedText? = nil, selectionLength: Int? = nil
    ) {
        self.document = document
        self.field = field
        self.selection = selection
        self.selectionLength = selectionLength
    }
}

/// What the machine did with a piece of evidence. Only `.active` changes the strip to
/// "active edit target"; every `ignored…` and `held…` case leaves the state as it was.
public enum EvidenceDisposition: Hashable, Sendable {
    case active
    /// Accepted, but it does not establish every required fact: the strip says focus unknown.
    case notEstablished
    case ignoredNoTarget
    /// The evidence is for a target that is no longer the intended one.
    case ignoredOtherTarget
    /// Gathered at or before the last invalidation, attempt, outcome or target change.
    case ignoredLate
    case ignoredFromFuture
    case ignoredExpired
    /// An attempted edit has not been inspected yet. Nothing may look ready until it is.
    case heldForUnresolvedAttempt
}

/// The status strip's state machine: a pure value with no clock and no I/O.
///
/// Rules, each covered by the fault suite:
/// - `invalidate` from any state gives `.needsRecheck` and keeps the intended target.
/// - "Active" is only ever produced by `StatusState.active(target:evidence:now:)`.
/// - Evidence gathered at or before the last invalidation, attempt, recorded outcome or
///   target change is ignored, however late it arrives. So is evidence for another target.
/// - An attempt whose effect nobody has inspected blocks "active" until an observed
///   outcome (verified or mismatch) is recorded or the target is chosen again. A timeout
///   is not an inspection.
/// - A verified outcome stays a check result. It is never permission for a next action.
public struct NavigationStatusMachine: StatusStateMachine, Sendable {
    public private(set) var state: StatusState?
    public let maxAge: TimeInterval
    /// How long an attempt may stay unresolved before the strip says it timed out.
    public let outcomeTimeout: TimeInterval
    /// Evidence must have been gathered strictly after this instant to count.
    public private(set) var evidenceBarrier: Date?
    /// When an edit was attempted whose effect has not been inspected yet.
    public private(set) var unresolvedAttemptAt: Date?

    public init(
        maxAge: TimeInterval = FocusEvidence.defaultMaxAge, outcomeTimeout: TimeInterval = 30
    ) {
        self.maxAge = maxAge
        self.outcomeTimeout = outcomeTimeout
    }

    // MARK: StatusStateMachine

    public mutating func setIntendedTarget(_ target: TargetDescriptor?, now: Date) {
        setIntendedTarget(target, note: nil, now: now)
    }

    /// Choosing a target, even the same one again, cancels the previous designation and
    /// everything known about it. It always starts at focus unknown.
    public mutating func setIntendedTarget(_ target: TargetDescriptor?, note: String?, now: Date) {
        raiseBarrier(to: now)
        unresolvedAttemptAt = nil
        state = target.map { .intendedTargetFocusUnknown(target: $0, note: note) }
    }

    public mutating func apply(evidence: FocusEvidence, now: Date) {
        apply(evidence: evidence, observed: nil, note: nil, for: nil, now: now)
    }

    public mutating func invalidate(_ event: InvalidationEvent) {
        guard let target = state?.target else { return }
        raiseBarrier(to: event.at)
        state = .needsRecheck(target: target, event: event)
    }

    public mutating func recordAttempt(now: Date) {
        guard let target = state?.target else { return }
        raiseBarrier(to: now)
        unresolvedAttemptAt = now
        state = .checkResult(target: target, outcome: .unresolved, attemptedAt: now)
    }

    public mutating func recordOutcome(_ outcome: CheckOutcome, now: Date) {
        expireIfAgedOut(now: now)
        switch outcome {
        case .verified, .mismatch:
            // Someone looked at the effect. Whatever was known about focus before they
            // looked is spent.
            if unresolvedAttemptAt != nil || state?.kind == .checkResult { raiseBarrier(to: now) }
            unresolvedAttemptAt = nil
        case .unresolved, .timedOut:
            // Neither is an inspection: the attempt is (still, or again) unresolved.
            if case .checkResult(_, _, let attemptedAt) = state { unresolvedAttemptAt = attemptedAt }
        }
        // After an interruption the strip stays on "needs recheck": only fresh evidence
        // leaves that state. The outcome itself belongs on the plan card.
        guard case .checkResult(let target, _, let attemptedAt) = state else { return }
        state = .checkResult(target: target, outcome: outcome, attemptedAt: attemptedAt)
    }

    public mutating func tick(now: Date) {
        expireIfAgedOut(now: now)
        switch state {
        case .checkResult(let target, .unresolved, let attemptedAt):
            if now.timeIntervalSince(attemptedAt) > outcomeTimeout {
                state = .checkResult(target: target, outcome: .timedOut, attemptedAt: attemptedAt)
            }
        default:
            break
        }
    }

    // MARK: Evidence

    /// Applies the result of a focus check.
    /// - Parameters:
    ///   - observed: What the check read, shown next to the target when it is established.
    ///   - note: Skybridge's own words for what is missing, used when the result is not active.
    ///   - sourceID: The target the check was made for. Evidence for any other target is ignored.
    @discardableResult
    public mutating func apply(
        evidence: FocusEvidence, observed: ObservedFocus?, note: String?,
        for sourceID: SourceID?, now: Date
    ) -> EvidenceDisposition {
        // Whatever happens to this evidence, an aged-out active state does not survive
        // the call: every entry point that is told the time enforces expiry.
        expireIfAgedOut(now: now)
        guard let current = state else { return .ignoredNoTarget }
        if let sourceID, sourceID != current.target.sourceID { return .ignoredOtherTarget }
        if let barrier = evidenceBarrier, evidence.checkedAt <= barrier { return .ignoredLate }
        if evidence.checkedAt > now { return .ignoredFromFuture }
        if now.timeIntervalSince(evidence.checkedAt) > maxAge { return .ignoredExpired }
        if unresolvedAttemptAt != nil { return .heldForUnresolvedAttempt }

        var target = current.target
        target.documentName = evidence.facts.contains(.document) ? observed?.document : nil
        target.field = evidence.facts.contains(.editableControl) ? observed?.field : nil
        target.selection = evidence.facts.contains(.selection) ? observed?.selection : nil

        let next = StatusState.active(target: target, evidence: evidence, now: now, maxAge: maxAge)
        if case .intendedTargetFocusUnknown(let unknownTarget, let coreNote) = next {
            state = .intendedTargetFocusUnknown(target: unknownTarget, note: note ?? coreNote)
            return .notEstablished
        }
        state = next
        return .active
    }

    private mutating func expireIfAgedOut(now: Date) {
        if case .activeEditTarget(_, let evidence) = state,
           !evidence.supportsActive(now: now, maxAge: maxAge) {
            invalidate(InvalidationEvent(reason: .evidenceExpired, at: now))
        }
    }

    private mutating func raiseBarrier(to date: Date) {
        evidenceBarrier = evidenceBarrier.map { max($0, date) } ?? date
    }
}
