import Foundation
import SkybridgeCore

/// The locator line of a lens. Skybridge knows only which part of the window was selected
/// and when. A page, section, row or cell appears only if the user typed it.
enum LensLocatorText {
    static let maxLabelLength = 80

    /// The user's typed label on one line, trimmed and capped. Nil when there is none.
    static func sanitizedLabel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let singleLine = raw.unicodeScalars
            .map { scalar -> Character in
                let isBreak = scalar.properties.generalCategory == .control
                    || scalar.properties.generalCategory == .lineSeparator
                    || scalar.properties.generalCategory == .paragraphSeparator
                return isBreak ? " " : Character(scalar)
            }
        let collapsed = String(singleLine).split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(maxLabelLength))
    }

    /// "whole window", or "region 12–62% across, 40–60% down".
    static func regionDescription(_ region: UnitRect) -> String {
        func percent(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 100).rounded()) }
        let left = percent(region.x), right = percent(region.x + region.width)
        let top = percent(region.y), bottom = percent(region.y + region.height)
        if left == 0, top == 0, right == 100, bottom == 100 { return "whole window" }
        return "region \(left)–\(right)% across, \(top)–\(bottom)% down"
    }

    struct Line: Equatable {
        var text: String
        /// True when `text` is what the user typed. False when Skybridge described the
        /// lens by window, region and time.
        var isUserLabel: Bool
    }

    static func describe(locator: SourceLocator, alias: String, capturedAtText: String) -> Line {
        if let label = sanitizedLabel(locator.userLabel) {
            return Line(text: label, isUserLabel: true)
        }
        return Line(
            text: "\(alias) · \(regionDescription(locator.region)) · captured \(capturedAtText)",
            isUserLabel: false)
    }
}

/// Whether a stored lens picture may be drawn, and what to say when it may not.
enum LensPictureState: Equatable {
    case picture
    /// "Hide sources" is on: labels only.
    case sourcesHidden
    /// Excluded, not consented, or name-only: never drawn.
    case pixelsNotAllowed
    /// No picture in memory: purged, or the app was relaunched.
    case cleared

    /// Capturing needs `PrivacyPolicy.mayShowPixels`. Drawing a snapshot that was taken
    /// while that held needs slightly less: the source must still be consented and not
    /// excluded, but its window may since have closed or been minimised. The lens is then
    /// shown as stale, as a record of what was cited.
    static func mayDrawStoredPicture(of source: Source, policy: PrivacyPolicy) -> Bool {
        guard !policy.isExcluded(source), source.pixelConsent == .pixelsAllowed else { return false }
        switch source.availability {
        case .nameOnly, .excluded: return false
        case .available, .notOnScreen, .paused, .disconnected, .unavailable: return true
        }
    }

    static func evaluate(
        source: Source?, hasImage: Bool, sourcesHidden: Bool, policy: PrivacyPolicy
    ) -> LensPictureState {
        guard let source, mayDrawStoredPicture(of: source, policy: policy) else {
            return .pixelsNotAllowed
        }
        if sourcesHidden { return .sourcesHidden }
        return hasImage ? .picture : .cleared
    }
}
