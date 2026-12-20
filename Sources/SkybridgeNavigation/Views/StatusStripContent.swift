import Foundation
import SkybridgeCore

/// One run of text on the strip, tagged with whose words it is.
struct StripSegment: Hashable, Sendable {
    enum Voice: Hashable, Sendable {
        /// Skybridge's own words.
        case skybridge
        /// Text read from the target app or another app. Drawn quoted and set apart.
        case source
    }
    var text: String
    var voice: Voice

    static func words(_ text: String) -> StripSegment { StripSegment(text: text, voice: .skybridge) }

    /// Source text for the strip: sanitised, shortened, and with quotation marks replaced
    /// so it cannot close Skybridge's quotes and continue in Skybridge's voice.
    static func quoted(_ text: UntrustedText, maxLength: Int = 60) -> StripSegment {
        let cleaned = String(text.displayText(maxLength: maxLength).map { character in
            "\"“”„‟«»".contains(character) ? "'" : character
        })
        return StripSegment(text: cleaned, voice: .source)
    }
}

/// What the strip view needs besides the state itself.
struct StripContext: Hashable, Sendable {
    /// Whether document, field and selection text may be drawn (the window-title setting).
    var showsSourceText = false
    var accessibilityState: AccessibilityState = .optedOut
    var unresolvedAttemptAt: Date?
    var recheckArmed = false
    var maxAge: TimeInterval = FocusEvidence.defaultMaxAge
    var timeZone: TimeZone = .current
}

/// The words on the status strip, worked out apart from the view so they can be tested.
/// Every state is carried by its heading in words; `cue` adds a shape, never a meaning
/// that the words do not have.
struct StatusStripContent: Hashable, Sendable {
    enum Cue: Hashable, Sendable { case unknown, active, recheck, result }

    var heading: String
    var cue: Cue
    var target: [StripSegment]
    var detail: [StripSegment]
    /// Further lines in Skybridge's words.
    var notes: [String]

    var plainText: String {
        ([heading, target.map(\.text).joined(), detail.map(\.text).joined()] + notes)
            .joined(separator: "\n")
    }

    static func make(status: StatusState, now: Date, context: StripContext) -> StatusStripContent {
        // Defence in depth: an "active" state that is no longer honest at `now` is never
        // drawn as active, whoever wrote it.
        var status = status
        if case .activeEditTarget(let target, _) = status,
           !status.isHonest(now: now, maxAge: context.maxAge) {
            status = .needsRecheck(
                target: target, event: InvalidationEvent(reason: .evidenceExpired, at: now))
        }

        let target = status.target
        var targetLine: [StripSegment] = [.words("\(target.alias) · \(target.appName)")]
        var detail: [StripSegment] = []
        var notes: [String] = []
        let cue: Cue
        func time(_ date: Date) -> String { clock(date, context.timeZone) }

        switch status {
        case .intendedTargetFocusUnknown(_, let note):
            cue = .unknown
            detail = [.words(note ?? "Chosen as the destination. Document, field and focus are not established")]

        case .activeEditTarget(_, let evidence):
            cue = .active
            if context.showsSourceText {
                if let document = target.documentName {
                    targetLine += [.words(" / "), .quoted(document)]
                }
                if let field = target.field {
                    targetLine += [.words(" · field "), .quoted(field)]
                }
                if let selection = target.selection {
                    targetLine += [.words(" · "), .quoted(selection), .words(" selected")]
                }
            }
            let facts = CheckedFact.allCases.filter(evidence.facts.contains)
                .map { label(for: $0, method: evidence.method) }
            detail = [.words(
                "Focus checked \(time(evidence.checkedAt)) by \(methodWords(evidence.method))"
                    + " · " + facts.joined(separator: " · "))]
            notes.append("True at the check time only. Focus can move before an edit lands")

        case .needsRecheck(_, let event):
            cue = .recheck
            targetLine.append(.words(" · intended target unchanged"))
            detail = [.words(event.reason.displayText)]
            if let destination = event.detail, !destination.isEmpty {
                detail += [.words(" to "), .quoted(destination)]
            }
            detail.append(.words(" \(time(event.at)) · focus and selection no longer verified"))

        case .checkResult(_, let outcome, let attemptedAt):
            cue = .result
            var text = "Edit attempted \(time(attemptedAt)) · "
            switch outcome {
            case .unresolved:
                text += "result not yet read back · saved state unknown"
            case .verified(let result):
                text += "observed: \(result.summary) · \(result.method.words) \(time(result.at))"
                    + " · saved state unknown"
                notes.append("An observed result does not clear the next edit. Recheck the target first")
            case .mismatch(let detail):
                text += "does not match what was expected"
                    + (detail.isEmpty ? "" : ": \(detail)") + " · inspect before retrying"
            case .timedOut:
                text += "no readback in time · effect unknown · inspect before retrying, do not repeat it blind"
            }
            detail = [.words(text)]
        }

        if let attempted = context.unresolvedAttemptAt, status.kind != .checkResult {
            notes.append(
                "An edit attempted at \(time(attempted)) has not been inspected. "
                    + "Record what you see on the plan card before rechecking")
        }
        if context.recheckArmed, status.kind != .activeEditTarget {
            notes.append("Recheck is waiting: it runs when \(target.appName) is in front")
        }
        switch context.accessibilityState {
        case .optedOut:
            notes.append(
                "Accessibility is off. Skybridge can tell which app is in front, "
                    + "not the field or the selection")
        case .notGranted:
            notes.append("Accessibility is switched on here, but macOS has not granted it to Skybridge")
        case .available:
            break
        }

        return StatusStripContent(
            heading: status.heading, cue: cue, target: targetLine, detail: detail, notes: notes)
    }

    static func label(for fact: CheckedFact, method: EvidenceMethod) -> String {
        switch fact {
        case .appInstance: return "app in front"
        case .window: return method == .accessibility ? "window has focus" : "window still open"
        case .windowFrontmost: return "window frontmost"
        case .document: return "document identified"
        case .editableControl: return "editable field has keyboard focus"
        case .selection: return "selection read"
        }
    }

    static func methodWords(_ method: EvidenceMethod) -> String {
        switch method {
        case .accessibility: return "Accessibility"
        case .windowList: return "window list only"
        }
    }

    static func clock(_ date: Date, _ timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }
}

extension VerificationMethod {
    /// How a result was established, in words. A visible edit, a saved file and a
    /// delivered message are different things; this only ever names the first.
    var words: String {
        switch self {
        case .independentReadback: return "read back by Skybridge"
        case .visuallyReviewed(let by):
            if let by, !by.isEmpty { return "visually reviewed by \(by)" }
            return "visually reviewed"
        case .userMarked: return "marked by hand, not checked by Skybridge"
        }
    }
}
