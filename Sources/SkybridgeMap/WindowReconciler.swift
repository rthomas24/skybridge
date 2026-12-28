import Foundation
import SkybridgeCore

/// What one refresh should change. Produced by `WindowReconciler`, applied to the store by
/// `WindowReconciler.apply`.
public struct ReconciliationPlan: Equatable, Sendable {
    public struct SourceUpdate: Equatable, Sendable {
        public var sourceID: SourceID
        public var binding: WindowBinding?
        public var availability: SourceAvailability
        public var windowTitle: UntrustedText?
        /// True when the source lost its window or became excluded: its stream must end
        /// and its cached picture must go.
        public var endsCapture: Bool
    }

    /// Changes to sources that already exist. Only sources that actually change appear.
    public var updates: [SourceUpdate] = []
    /// Windows with no source yet. Each becomes one new source.
    public var newWindows: [DiscoveredWindow] = []

    public init(updates: [SourceUpdate] = [], newWindows: [DiscoveredWindow] = []) {
        self.updates = updates
        self.newWindows = newWindows
    }
}

/// Matches the windows found on the system to the sources Skybridge already knows. Pure:
/// it takes values and returns a plan.
///
/// Rules:
/// - A source keeps its identity and callsign for good. This type never creates, removes
///   or renames a source; it only rebinds and relabels availability.
/// - A window that is already bound to a source never produces a second source.
/// - A source whose window has gone becomes `.disconnected`. It is not removed.
/// - A disconnected source is bound again only when the match is unambiguous: one unbound
///   source and one unclaimed window of the same app, with the same title when both titles
///   are known. Otherwise the source stays disconnected and the window comes in as new,
///   so a user's alias is never silently attached to a different document.
/// - Excluded apps get at most one alias-only source per app, with no binding and no title.
public struct WindowReconciler: Sendable {
    public var policy: PrivacyPolicy
    /// Windows the user removed from the Map this session. They are not added again.
    public var ignoredWindowIDs: Set<UInt32>
    /// Excluded apps whose alias-only tile the user removed this session.
    public var ignoredExcludedApps: Set<String>

    public init(
        policy: PrivacyPolicy, ignoredWindowIDs: Set<UInt32> = [],
        ignoredExcludedApps: Set<String> = []
    ) {
        self.policy = policy
        self.ignoredWindowIDs = ignoredWindowIDs
        self.ignoredExcludedApps = ignoredExcludedApps
    }

    /// The key that identifies an excluded app: its bundle ID, or its name when it has none.
    public static func appKey(bundleID: String?, appName: String) -> String {
        if let bundleID, !bundleID.isEmpty { return bundleID.lowercased() }
        return "name:" + appName.lowercased()
    }

    /// What Skybridge can honestly say about a live window. "Not on screen" covers another
    /// Space, a hidden app and a minimised window alike; the public window list cannot
    /// tell them apart.
    public static func availability(for window: DiscoveredWindow, excluded: Bool) -> SourceAvailability {
        if excluded { return .excluded }
        if window.isMinimized == true { return .paused }
        switch window.isOnScreen {
        case .some(true): return .available
        case .some(false): return .notOnScreen
        case .none: return .nameOnly
        }
    }

    public func plan(sources: [Source], discovered: [DiscoveredWindow]) -> ReconciliationPlan {
        var plan = ReconciliationPlan()

        var seenIDs = Set<UInt32>()
        let windows = discovered.filter { seenIDs.insert($0.binding.windowID).inserted }
        var claimed = Set<UInt32>()

        func record(_ source: Source, binding: WindowBinding?, availability: SourceAvailability,
                    title: UntrustedText?, endsCapture: Bool) {
            guard source.binding != binding || source.availability != availability
                || source.windowTitle != title else { return }
            plan.updates.append(.init(
                sourceID: source.id, binding: binding, availability: availability,
                windowTitle: title, endsCapture: endsCapture))
        }

        let windowSources = sources.filter { $0.kind == .window }

        // Pass 1: sources that hold a live binding.
        for source in windowSources {
            guard let binding = source.binding else { continue }
            let match = windows.first {
                $0.binding.windowID == binding.windowID && $0.binding.processID == binding.processID
            }
            if let match { claimed.insert(match.binding.windowID) }
            if policy.isExcluded(bundleID: source.bundleID) {
                // The app was excluded after this source was bound.
                record(source, binding: nil, availability: .excluded, title: nil, endsCapture: true)
            } else if let match {
                record(source, binding: match.binding,
                       availability: WindowReconciler.availability(for: match, excluded: false),
                       title: match.title ?? source.windowTitle, endsCapture: false)
            } else {
                record(source, binding: nil, availability: .disconnected,
                       title: source.windowTitle, endsCapture: true)
            }
        }

        // Pass 2: sources without a binding (restored from disk, or disconnected earlier).
        let unbound = windowSources.filter {
            $0.binding == nil && $0.availability != .excluded
                && !policy.isExcluded(bundleID: $0.bundleID)
        }
        // A dialog has no title of its own. Among titled windows it is not an old window back.
        let titlesWithheld = windows.allSatisfy { $0.title == nil }
        for source in unbound {
            guard let bundleID = source.bundleID else { continue }
            let candidates = windows.filter {
                !claimed.contains($0.binding.windowID) && $0.bundleID == bundleID
                    && !policy.isExcluded(bundleID: $0.bundleID)
            }
            let rivals = unbound.filter { $0.bundleID == bundleID }
            var match: DiscoveredWindow?
            if let title = source.titleKey {
                let sameTitle = candidates.filter { $0.title?.comparisonKey == title }
                let rivalsWithTitle = rivals.filter { $0.titleKey == title }
                if sameTitle.count == 1, rivalsWithTitle.count == 1 {
                    match = sameTitle[0]
                } else if candidates.count == 1, rivals.count == 1, titlesWithheld {
                    // The system is not reporting titles now; one window, one source.
                    match = candidates[0]
                }
            } else if candidates.count == 1, rivals.count == 1 {
                match = candidates[0]
            }
            if let match {
                claimed.insert(match.binding.windowID)
                record(source, binding: match.binding,
                       availability: WindowReconciler.availability(for: match, excluded: false),
                       title: match.title ?? source.windowTitle, endsCapture: false)
            } else if source.availability != .disconnected {
                record(source, binding: nil, availability: .disconnected,
                       title: source.windowTitle, endsCapture: true)
            }
        }

        // Pass 3: windows nobody claimed.
        var excludedKeys = Set(sources.filter { policy.isExcluded($0) }.map {
            WindowReconciler.appKey(bundleID: $0.bundleID, appName: $0.appName)
        })
        for window in windows where !claimed.contains(window.binding.windowID) {
            if policy.isExcluded(bundleID: window.bundleID) {
                let key = WindowReconciler.appKey(bundleID: window.bundleID, appName: window.appName)
                guard !excludedKeys.contains(key), !ignoredExcludedApps.contains(key) else {
                    continue
                }
                excludedKeys.insert(key)
                plan.newWindows.append(window)
            } else if !ignoredWindowIDs.contains(window.binding.windowID) {
                plan.newWindows.append(window)
            }
        }
        return plan
    }

    /// Carries a plan out on the store. Returns the sources it created.
    @MainActor
    @discardableResult
    public static func apply(_ plan: ReconciliationPlan, to store: WorkspaceStore) -> [Source] {
        for update in plan.updates {
            if update.endsCapture {
                // Consent belongs to the old window, never to a future alias match.
                store.setPixelConsent(.aliasOnly, for: update.sourceID)
            }
            store.updateSource(update.sourceID) { source in
                source.binding = update.binding
                source.availability = update.availability
                source.windowTitle = update.windowTitle
            }
        }
        return plan.newWindows.map { window in
            // The alias defaults to the app name inside `addSource`: never the title.
            let source = store.addSource(from: window)
            let availability = WindowReconciler.availability(
                for: window, excluded: store.privacy.isExcluded(bundleID: window.bundleID))
            store.updateSource(source.id) { $0.availability = availability }
            return store.source(source.id) ?? source
        }
    }
}
