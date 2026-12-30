import Foundation
import SkybridgeCore

/// How current the picture of a source is. A thumbnail is never drawn without one of
/// these beside it in words.
public enum FrameFreshness: Hashable, Sendable {
    /// No picture is held.
    case noPicture
    /// A new picture arrived within the last few seconds.
    case live
    /// The stream is still reporting, but has sent no new picture for `age` seconds.
    case unchanged(age: TimeInterval)
    /// The window is minimised or the stream has gone quiet. The picture is `age` seconds old.
    case paused(age: TimeInterval)

    public var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }
}

/// Decides whether a held picture may be called current. Pure.
public struct FreshnessRule: Hashable, Sendable {
    /// A picture newer than this is "live".
    public var liveWindow: TimeInterval
    /// A stream that has reported nothing at all for this long is treated as paused.
    /// A proposal, not a measured value.
    public var silenceMeansPaused: TimeInterval

    public init(liveWindow: TimeInterval = 3, silenceMeansPaused: TimeInterval = 6) {
        self.liveWindow = liveWindow
        self.silenceMeansPaused = silenceMeansPaused
    }

    /// - Parameters:
    ///   - frameAt: When the held picture was captured. Nil when there is none.
    ///   - lastSignalAt: When the stream last reported anything, a picture or "no change".
    ///   - streamSuspended: The stream itself said that updates are suspended.
    public func evaluate(
        frameAt: Date?, lastSignalAt: Date?, streamSuspended: Bool = false,
        availability: SourceAvailability, now: Date
    ) -> FrameFreshness {
        guard let frameAt else { return .noPicture }
        let age = max(0, now.timeIntervalSince(frameAt))
        if availability == .paused || streamSuspended { return .paused(age: age) }
        let lastSignal = max(frameAt, lastSignalAt ?? frameAt)
        if now.timeIntervalSince(lastSignal) > silenceMeansPaused { return .paused(age: age) }
        return age <= liveWindow ? .live : .unchanged(age: age)
    }
}

/// Why a source that the user allowed has no picture.
public enum CaptureRefusal: Hashable, Sendable {
    case captureStopped
    case unknownSource
    case excluded
    case noConsent
    case noLiveWindow
    /// Curated mode: the user has not chosen this window in the system picker.
    case notPicked
    /// Full Map mode: Screen Recording has not been granted.
    case notAuthorized
}

/// The plain-text state line on a tile. State is always written out in words, with a
/// symbol name to go beside it, so it never depends on colour.
public struct SourceStateLine: Hashable, Sendable {
    public var text: String
    public var symbolName: String

    public static func ageText(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded())
        if total < 60 { return "\(total) s" }
        if total < 3600 { return "\(total / 60) min" }
        let minutes = (total % 3600) / 60
        return minutes == 0 ? "\(total / 3600) h" : "\(total / 3600) h \(minutes) min"
    }

    /// - Parameters:
    ///   - refusal: Why capture is not running for this source, if it is not.
    ///   - freshness: The state of the held picture. Pass `.noPicture` when none is drawn.
    ///   - sourcesHidden: True after "hide sources".
    ///   - covered: True when another window hides this one completely.
    public static func make(
        for source: Source, policy: PrivacyPolicy, refusal: CaptureRefusal?,
        freshness: FrameFreshness, sourcesHidden: Bool, covered: Bool = false, failure: String? = nil
    ) -> SourceStateLine {
        if policy.isExcluded(source) {
            return SourceStateLine(text: "Excluded · name only, never captured", symbolName: "nosign")
        }
        let window: String
        let symbol: String
        switch source.availability {
        case .available:
            window = "On screen"; symbol = "macwindow"
        case .notOnScreen:
            // Another Space, a hidden app or a minimised window: the public window list
            // does not say which, so Skybridge does not either.
            window = "Not on screen"; symbol = "rectangle.dashed"
        case .paused:
            window = "Paused · minimised"; symbol = "pause.circle"
        case .nameOnly:
            return SourceStateLine(text: "Name only", symbolName: "textformat")
        case .excluded:
            return SourceStateLine(text: "Excluded · name only, never captured", symbolName: "nosign")
        case .disconnected:
            return SourceStateLine(
                text: "Disconnected · its window has gone", symbolName: "bolt.horizontal.circle")
        case .unavailable(let reason):
            let detail = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            return SourceStateLine(
                text: detail.isEmpty ? "Unavailable" : "Unavailable · \(detail)",
                symbolName: "exclamationmark.triangle")
        }

        guard source.pixelConsent == .pixelsAllowed else {
            return SourceStateLine(text: "\(window) · name only", symbolName: symbol)
        }
        if sourcesHidden {
            return SourceStateLine(text: "\(window) · pictures hidden", symbolName: symbol)
        }
        switch freshness {
        case .live where covered, .unchanged where covered:
            return SourceStateLine(text: "Behind another window · may be paused", symbolName: symbol)
        case .live:
            return SourceStateLine(text: "\(window) · live picture", symbolName: symbol)
        case .unchanged(let age):
            return SourceStateLine(
                text: "\(window) · picture \(ageText(age)) old, no change reported",
                symbolName: symbol)
        case .paused(let age):
            let lead = source.availability == .paused ? window : "\(window) · paused"
            return SourceStateLine(
                text: "\(lead) · picture \(ageText(age)) old", symbolName: "pause.circle")
        case .noPicture:
            break
        }
        if let failure, !failure.isEmpty {
            return SourceStateLine(
                text: "\(window) · no picture: \(failure)", symbolName: "exclamationmark.triangle")
        }
        let reason: String
        switch refusal {
        case .none: reason = "waiting for first picture"
        case .captureStopped: reason = "capture stopped"
        case .notPicked: reason = "pixels allowed, not picked yet"
        case .notAuthorized: reason = "Screen Recording not granted"
        case .noLiveWindow, .unknownSource: reason = "no window to capture"
        case .excluded: reason = "excluded"
        case .noConsent: reason = "name only"
        }
        return SourceStateLine(text: "\(window) · \(reason)", symbolName: symbol)
    }
}
