import Foundation
import SkybridgeCore

/// When a lens stops being a plain snapshot. Pure: `now` is always passed in.
///
/// The rules, in order:
/// 1. `.anchorLost` stays until the user selects the region again.
/// 2. `.stale` stays until the user replaces the snapshot. A source coming back does not
///    make an old picture current.
/// 3. A snapshot becomes stale when its source is missing, disconnected, minimised
///    (capture pauses) or unavailable: stale since `now`, the moment it was noticed.
/// 4. A snapshot becomes stale when it is older than `agingThreshold`: stale since the
///    moment it crossed the threshold. Skybridge has not seen the source change; it only
///    knows nobody rechecked.
/// 5. `.live` is treated as a snapshot. This module draws stills only and has no updating
///    lens, so it never claims a picture is live.
enum LensFreshnessRules {
    /// Ten minutes. A proposal with no measurement behind it.
    static let agingThreshold: TimeInterval = 10 * 60

    static func evaluate(
        stored: Freshness, capturedAt: Date, availability: SourceAvailability?, now: Date,
        agingThreshold: TimeInterval = LensFreshnessRules.agingThreshold
    ) -> Freshness {
        switch stored {
        case .anchorLost: return .anchorLost
        case .stale(let since): return .stale(since: since)
        case .snapshot, .live: break
        }
        var since: Date?
        if sourceIsGoneOrNotDelivering(availability) { since = now }
        let agedAt = capturedAt.addingTimeInterval(agingThreshold)
        if now >= agedAt { since = min(since ?? agedAt, agedAt) }
        if let since { return .stale(since: since) }
        return .snapshot
    }

    static func sourceIsGoneOrNotDelivering(_ availability: SourceAvailability?) -> Bool {
        switch availability {
        case nil, .disconnected, .paused, .unavailable: return true
        case .available, .notOnScreen, .nameOnly, .excluded: return false
        }
    }
}

/// The words a lens shows for its freshness. State is always carried by text.
struct LensFreshnessText: Equatable {
    enum Kind: Equatable { case snapshot, stale, anchorLost }

    var kind: Kind
    /// "Snapshot · 09:14:02 · 3 min ago"
    var headline: String
    /// Why it is stale or lost, when it is.
    var detail: String?

    static func describe(
        effective: Freshness, capturedAt: Date, availability: SourceAvailability?, now: Date,
        agingThreshold: TimeInterval = LensFreshnessRules.agingThreshold,
        calendar: Calendar = .current
    ) -> LensFreshnessText {
        let taken = "Snapshot · \(timeText(capturedAt, now: now, calendar: calendar))"
            + " · \(ageText(from: capturedAt, now: now))"
        switch effective {
        case .snapshot, .live:
            return LensFreshnessText(kind: .snapshot, headline: taken, detail: nil)
        case .anchorLost:
            return LensFreshnessText(
                kind: .anchorLost, headline: "ANCHOR LOST · \(taken)",
                detail: "The window's size changed after this snapshot, so the same region may "
                    + "now show different content. The picture is still the old snapshot. "
                    + "Select the region again to cite current content.")
        case .stale(let since):
            var reasons: [String] = []
            switch availability {
            case nil: reasons.append("the source is no longer in the workspace")
            case .disconnected: reasons.append("the source window is gone")
            case .paused: reasons.append("the source is minimised, so capture is paused")
            case .unavailable: reasons.append("the source cannot be shown")
            case .available, .notOnScreen, .nameOnly, .excluded: break
            }
            if now.timeIntervalSince(capturedAt) >= agingThreshold {
                reasons.append("not rechecked for over \(durationText(agingThreshold))")
            }
            if reasons.isEmpty { reasons.append("marked stale earlier and not recaptured since") }
            return LensFreshnessText(
                kind: .stale,
                headline: "STALE since \(timeText(since, now: now, calendar: calendar)) · \(taken)",
                detail: "Stale: " + reasons.joined(separator: "; ") + ". Recapture to check.")
        }
    }

    /// "09:14:02", or "18 Dec 09:14:02" when it was not today.
    static func timeText(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "HH:mm:ss" : "d MMM HH:mm:ss"
        return formatter.string(from: date)
    }

    static func ageText(from date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        guard seconds >= 0 else { return "time is ahead of this Mac's clock" }
        return durationText(seconds) + " ago"
    }

    static func durationText(_ interval: TimeInterval) -> String {
        let seconds = Int(max(0, interval).rounded(.down))
        switch seconds {
        case ..<60: return "\(seconds) s"
        case ..<3600: return "\(seconds / 60) min"
        case ..<86_400: return "\(seconds / 3600) h \((seconds % 3600) / 60) min"
        default: return "\(seconds / 86_400) d \((seconds % 86_400) / 3600) h"
        }
    }
}
