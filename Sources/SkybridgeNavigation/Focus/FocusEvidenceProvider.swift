import Foundation
import SkybridgeCore

/// A focus check with Skybridge's reasons attached. The controller uses this richer form;
/// `FocusEvidenceProviding.checkFocus` returns just the evidence.
@MainActor
protocol FocusAssessing: FocusEvidenceProviding {
    func assess(_ target: TargetDescriptor) async -> FocusAssessment
    /// Start (or stop, with nil) watching the app that owns the intended target.
    func watch(_ target: TargetDescriptor?)
    var accessibilityState: AccessibilityState { get }
    /// Re-evaluates whether Accessibility notifications should be flowing.
    func refreshObservation()
    /// False once the bound window is known to be gone. Nil when there is nothing to ask.
    func targetWindowExists(_ target: TargetDescriptor) -> Bool?
}

/// Watches for anything that should flip the strip to "needs recheck" and gathers focus
/// evidence on request.
///
/// Without Accessibility (the default) it reports only what the public window list and
/// the frontmost process say, as `.windowList` evidence, which can never support "active".
@MainActor
final class LiveFocusEvidenceProvider: FocusAssessing {
    let events: AsyncStream<InvalidationEvent>
    private let continuation: AsyncStream<InvalidationEvent>.Continuation
    private let environment: NavigationEnvironment
    private let source: (SourceID) -> Source?
    private let privacy: () -> PrivacyPolicy

    private var watched: TargetDescriptor?
    private var watchedPID: Int32?
    private var isObservingAccessibility = false
    /// The document seen at the last full check of each target, so a different document
    /// in the same window is noticed. Forgotten when the target is chosen again.
    private var pinnedDocument: [SourceID: UntrustedText] = [:]

    init(
        environment: NavigationEnvironment, source: @escaping (SourceID) -> Source?,
        privacy: @escaping () -> PrivacyPolicy
    ) {
        self.environment = environment
        self.source = source
        self.privacy = privacy
        (events, continuation) = AsyncStream.makeStream(of: InvalidationEvent.self)
        environment.workspaceEvents.start { [weak self] signal in
            self?.handle(signal)
        }
    }

    var accessibilityState: AccessibilityState {
        guard privacy().usesAccessibilityForFocusEvidence else { return .optedOut }
        return environment.accessibility.isTrusted ? .available : .notGranted
    }

    func emit(_ event: InvalidationEvent) {
        continuation.yield(event)
    }

    // MARK: Checking

    func checkFocus(for target: TargetDescriptor) async -> FocusEvidence {
        await assess(target).evidence
    }

    func assess(_ target: TargetDescriptor) async -> FocusAssessment {
        // Stamped before anything is read, so an event during the read outdates it.
        let checkedAt = environment.now()
        guard let source = source(target.sourceID) else {
            return .nothing(.noLiveWindow, checkedAt: checkedAt)
        }
        // Excluded apps are never inspected, with or without Accessibility.
        guard !privacy().isExcluded(source) else {
            return .nothing(.excludedSource, checkedAt: checkedAt)
        }
        guard let binding = source.binding else {
            return .nothing(.noLiveWindow, checkedAt: checkedAt)
        }

        let list = environment.windowList.reading(for: binding)
        let state = accessibilityState
        var accessibility: AccessibilityReading?
        // Only ask the app anything once the cheap facts say it is the app in front.
        if state == .available, list.targetProcessRunning, list.targetWindowExists,
           list.frontmostPID == list.targetPID {
            accessibility = environment.accessibility.read(pid: binding.processID)
        }
        let assessment = FocusEvidenceDecider.assess(
            FocusReading(windowList: list, accessibilityState: state, accessibility: accessibility),
            expectedDocument: pinnedDocument[target.sourceID], checkedAt: checkedAt)
        if assessment.shortfall == nil, let identity = assessment.documentIdentity {
            pinnedDocument[target.sourceID] = identity
        }
        return assessment
    }

    func targetWindowExists(_ target: TargetDescriptor) -> Bool? {
        guard let binding = source(target.sourceID)?.binding else { return nil }
        let list = environment.windowList.reading(for: binding)
        return list.targetProcessRunning && list.targetWindowExists
    }

    // MARK: Watching

    func watch(_ target: TargetDescriptor?) {
        if target?.sourceID != watched?.sourceID, let old = watched?.sourceID {
            pinnedDocument[old] = nil
        }
        if let target { pinnedDocument[target.sourceID] = nil }
        watched = target
        refreshObservation()
    }

    /// Re-evaluates whether Accessibility notifications should be flowing. Called when
    /// the target, the opt-in or the system grant changes.
    func refreshObservation() {
        environment.accessibility.stopObserving()
        isObservingAccessibility = false
        watchedPID = nil
        guard let watched, let source = source(watched.sourceID), !privacy().isExcluded(source),
              let binding = source.binding
        else { return }
        watchedPID = binding.processID
        guard accessibilityState == .available else { return }
        let frame = environment.windowList.reading(for: binding).targetWindowFrame
        isObservingAccessibility = environment.accessibility.startObserving(
            pid: binding.processID, windowFrame: frame
        ) { [weak self] signal in
            guard let self else { return }
            self.emit(InvalidationEvent(reason: signal.reason, at: self.environment.now()))
        }
    }

    // MARK: Always-available events

    private func handle(_ signal: WorkspaceSignal) {
        let policy = privacy()
        if let event = Self.event(
            for: signal, now: environment.now(), ownPID: ProcessInfo.processInfo.processIdentifier,
            watchedPID: watchedPID, isExcluded: { policy.isExcluded(bundleID: $0) }) {
            emit(event)
        }
    }

    /// Pure translation of a system signal into an invalidation.
    ///
    /// The name of the app that came forward is that app's own text, so it is untrusted;
    /// the name of an excluded app is not carried at all.
    static func event(
        for signal: WorkspaceSignal, now: Date, ownPID: Int32, watchedPID: Int32?,
        isExcluded: (String?) -> Bool
    ) -> InvalidationEvent? {
        switch signal {
        case .appActivated(let pid, let name, let bundleID):
            var detail: UntrustedText?
            if pid != ownPID, !isExcluded(bundleID), let name, !name.isEmpty {
                detail = UntrustedText(name)
            }
            return InvalidationEvent(reason: .focusChanged, at: now, detail: detail)
        case .appHidden(let pid):
            guard pid == watchedPID else { return nil }
            return InvalidationEvent(reason: .focusChanged, at: now)
        case .appTerminated(let pid):
            guard pid == watchedPID else { return nil }
            return InvalidationEvent(reason: .targetWindowClosed, at: now)
        case .spaceChanged:
            return InvalidationEvent(reason: .spaceChanged, at: now)
        case .willSleep, .didWake, .screensSlept, .sessionResigned, .sessionBecameActive:
            return InvalidationEvent(reason: .systemSleptOrLocked, at: now)
        case .screenParametersChanged:
            return InvalidationEvent(reason: .displayChanged, at: now)
        }
    }
}
