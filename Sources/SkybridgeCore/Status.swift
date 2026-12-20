import Foundation

/// What the status strip is talking about.
public struct TargetDescriptor: Codable, Hashable, Sendable {
    public var sourceID: SourceID
    public var appName: String
    /// The user's alias for the target. Trusted.
    public var alias: String
    /// Document, field and selection as read from the app. Untrusted.
    public var documentName: UntrustedText?
    public var field: UntrustedText?
    public var selection: UntrustedText?

    public init(
        sourceID: SourceID, appName: String, alias: String,
        documentName: UntrustedText? = nil, field: UntrustedText? = nil,
        selection: UntrustedText? = nil
    ) {
        self.sourceID = sourceID
        self.appName = appName
        self.alias = alias
        self.documentName = documentName
        self.field = field
        self.selection = selection
    }
}

/// One fact that a focus check can establish.
public enum CheckedFact: String, Codable, Sendable, CaseIterable {
    case appInstance, window, windowFrontmost, document, editableControl, selection
}

public enum EvidenceMethod: String, Codable, Sendable {
    /// Read through the Accessibility API.
    case accessibility
    /// Inferred from the public window list and frontmost app. Cannot establish a field
    /// or a selection.
    case windowList
}

/// What was checked, how and when. The strip shows exactly this, no more.
public struct FocusEvidence: Codable, Hashable, Sendable {
    public var facts: Set<CheckedFact>
    public var method: EvidenceMethod
    public var checkedAt: Date

    public init(facts: Set<CheckedFact>, method: EvidenceMethod, checkedAt: Date) {
        self.facts = facts
        self.method = method
        self.checkedAt = checkedAt
    }

    /// The facts that must all agree before the strip may say "active edit target".
    /// The right app alone never passes.
    public static let requiredForActive: Set<CheckedFact> = [
        .appInstance, .window, .document, .editableControl, .selection,
    ]

    /// Evidence older than this has expired. A proposal, not a measured value.
    public static let defaultMaxAge: TimeInterval = 5

    public func supportsActive(now: Date, maxAge: TimeInterval = defaultMaxAge) -> Bool {
        method == .accessibility
            && facts.isSuperset(of: FocusEvidence.requiredForActive)
            && now.timeIntervalSince(checkedAt) <= maxAge
            && now.timeIntervalSince(checkedAt) >= 0
    }
}

/// Why earlier evidence no longer holds.
public enum InvalidationReason: String, Codable, Sendable, CaseIterable {
    case focusChanged, selectionChanged, displayChanged, spaceChanged
    case modalAppeared, documentChanged, permissionChanged, sourceVersionChanged
    case targetWindowClosed, evidenceExpired, interruption, systemSleptOrLocked

    public var displayText: String {
        switch self {
        case .focusChanged: return "Focus moved"
        case .selectionChanged: return "Selection changed"
        case .displayChanged: return "Display layout changed"
        case .spaceChanged: return "Space changed"
        case .modalAppeared: return "A sheet or dialog appeared"
        case .documentChanged: return "Document changed"
        case .permissionChanged: return "Permission changed"
        case .sourceVersionChanged: return "A source changed"
        case .targetWindowClosed: return "Target window closed"
        case .evidenceExpired: return "Last check expired"
        case .interruption: return "Interrupted"
        case .systemSleptOrLocked: return "Mac slept or locked"
        }
    }
}

public struct InvalidationEvent: Codable, Hashable, Sendable {
    public var reason: InvalidationReason
    public var at: Date
    /// Where focus went, for example. Untrusted: it may be another app's window title.
    public var detail: UntrustedText?
    public init(reason: InvalidationReason, at: Date, detail: UntrustedText? = nil) {
        self.reason = reason
        self.at = at
        self.detail = detail
    }
}

public enum CheckOutcome: Codable, Hashable, Sendable {
    /// Attempted; the effect has not been read back yet.
    case unresolved
    /// The expected change was observed. Says nothing about saved or delivered.
    case verified(VerifiedResult)
    /// The state read back does not match what was expected.
    case mismatch(detail: String)
    case timedOut
}

/// The four things the status strip can say. There is no fifth.
///
/// When no target has been chosen there is no strip: model that as `StatusState?`.
public enum StatusState: Codable, Hashable, Sendable {
    /// The user chose a destination; the field, document or focus is not established.
    case intendedTargetFocusUnknown(target: TargetDescriptor, note: String?)
    /// Fresh agreement on app, window, document, control and selection.
    /// Build this with `StatusState.active(target:evidence:now:)`, not directly.
    case activeEditTarget(target: TargetDescriptor, evidence: FocusEvidence)
    /// Something invalidated the last check. The intended target is preserved.
    case needsRecheck(target: TargetDescriptor, event: InvalidationEvent)
    /// An operation was attempted and its effect is being, or has been, read back.
    case checkResult(target: TargetDescriptor, outcome: CheckOutcome, attemptedAt: Date)

    public enum Kind: String, Codable, Sendable, CaseIterable {
        case intendedTargetFocusUnknown, activeEditTarget, needsRecheck, checkResult
    }

    public var kind: Kind {
        switch self {
        case .intendedTargetFocusUnknown: return .intendedTargetFocusUnknown
        case .activeEditTarget: return .activeEditTarget
        case .needsRecheck: return .needsRecheck
        case .checkResult: return .checkResult
        }
    }

    public var target: TargetDescriptor {
        switch self {
        case .intendedTargetFocusUnknown(let target, _),
             .activeEditTarget(let target, _),
             .needsRecheck(let target, _),
             .checkResult(let target, _, _):
            return target
        }
    }

    /// The plain-text heading. State is carried by words, never by colour alone.
    public var heading: String {
        switch kind {
        case .intendedTargetFocusUnknown: return "INTENDED TARGET · FOCUS UNKNOWN"
        case .activeEditTarget: return "ACTIVE EDIT TARGET"
        case .needsRecheck: return "NEEDS RECHECK"
        case .checkResult: return "CHECK RESULT"
        }
    }

    /// The only sanctioned way to reach "active". Returns "focus unknown" unless the
    /// evidence is complete, came from a real focus check and is fresh.
    public static func active(
        target: TargetDescriptor, evidence: FocusEvidence, now: Date,
        maxAge: TimeInterval = FocusEvidence.defaultMaxAge
    ) -> StatusState {
        guard evidence.supportsActive(now: now, maxAge: maxAge) else {
            let missing = FocusEvidence.requiredForActive.subtracting(evidence.facts)
            let note: String
            if evidence.method != .accessibility {
                note = "Field and selection cannot be checked without Accessibility"
            } else if !missing.isEmpty {
                note = "Not established: "
                    + missing.map(\.rawValue).sorted().joined(separator: ", ")
            } else {
                note = "Last check expired"
            }
            return .intendedTargetFocusUnknown(target: target, note: note)
        }
        return .activeEditTarget(target: target, evidence: evidence)
    }

    /// True if this state is one the strip may truthfully show at `now`.
    /// The fault suite asserts this after every event.
    public func isHonest(now: Date, maxAge: TimeInterval = FocusEvidence.defaultMaxAge) -> Bool {
        if case .activeEditTarget(_, let evidence) = self {
            return evidence.supportsActive(now: now, maxAge: maxAge)
        }
        return true
    }
}

/// The status strip's state machine. The Navigation feature implements it.
///
/// Required behaviour:
/// - `invalidate` from any state yields `.needsRecheck` and keeps the intended target.
/// - "Active" is reached only through `StatusState.active(target:evidence:now:)`.
/// - After `invalidate`, evidence gathered before the event is ignored (late callbacks).
/// - `state?.isHonest(now:)` holds after every call.
public protocol StatusStateMachine {
    var state: StatusState? { get }
    mutating func setIntendedTarget(_ target: TargetDescriptor?, now: Date)
    mutating func apply(evidence: FocusEvidence, now: Date)
    mutating func invalidate(_ event: InvalidationEvent)
    mutating func recordAttempt(now: Date)
    mutating func recordOutcome(_ outcome: CheckOutcome, now: Date)
    /// Call on a timer so evidence that has aged out flips the strip without an event.
    mutating func tick(now: Date)
}
