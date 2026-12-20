import Foundation

public enum CaptureMode: String, Codable, Sendable {
    /// The user picks each window in the system picker. The default.
    case curated
    /// Broad Screen Recording permission, so the map can be complete. Opt-in.
    case fullMap
}

/// The privacy boundary. Anything Skybridge draws while an agent is watching is disclosed
/// to that agent's service, so the defaults show as little as possible.
public struct PrivacyPolicy: Codable, Hashable, Sendable {
    public var captureMode: CaptureMode
    /// Apps that are never captured and whose window titles are never shown.
    public var excludedBundleIDs: Set<String>
    /// Show the window's own title next to the alias. Off by default: aliases only.
    public var showsWindowTitles: Bool
    /// Skybridge may ask Accessibility for focus evidence. Off until the user opts in.
    public var usesAccessibilityForFocusEvidence: Bool

    /// Imagery is never written to disk. Not configurable.
    public var retainsImagery: Bool { false }
    /// Skybridge never generates pointer or keyboard events. Not configurable.
    public var synthesizesInput: Bool { false }

    public init(
        captureMode: CaptureMode = .curated,
        excludedBundleIDs: Set<String> = PrivacyPolicy.defaultExcludedBundleIDs,
        showsWindowTitles: Bool = false,
        usesAccessibilityForFocusEvidence: Bool = false
    ) {
        self.captureMode = captureMode
        self.excludedBundleIDs = excludedBundleIDs
        self.showsWindowTitles = showsWindowTitles
        self.usesAccessibilityForFocusEvidence = usesAccessibilityForFocusEvidence
    }

    public static let `default` = PrivacyPolicy()

    /// Password managers, system credential stores and private messaging.
    public static let defaultExcludedBundleIDs: Set<String> = [
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.apple.MobileSMS",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.lastpass.LastPass",
        "com.dashlane.Dashlane",
        "org.keepassxc.keepassxc",
        "org.whispersystems.signal-desktop",
    ]

    /// Unknown apps (no bundle ID) are treated as excluded: fail closed.
    public func isExcluded(bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return true }
        return excludedBundleIDs.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    public func isExcluded(_ source: Source) -> Bool {
        source.availability == .excluded || isExcluded(bundleID: source.bundleID)
    }

    /// Pixels need three things: the app is not excluded, the user explicitly allowed this
    /// source, and there is a live window to draw.
    public func mayShowPixels(of source: Source) -> Bool {
        guard !isExcluded(source), source.pixelConsent == .pixelsAllowed else { return false }
        switch source.availability {
        case .available, .notOnScreen, .paused: return true
        case .nameOnly, .excluded, .disconnected, .unavailable: return false
        }
    }

    public func mayShowWindowTitle(of source: Source) -> Bool {
        showsWindowTitles && !isExcluded(source)
    }

    /// The label to draw for a source under this policy.
    public func displayName(for source: Source) -> String {
        if isExcluded(source) { return source.alias.isEmpty ? "Excluded" : source.alias }
        return source.alias.isEmpty ? source.appName : source.alias
    }
}
