import Foundation
import Observation
import SkybridgeCore

/// The live status strip: the state machine wired to real events. It is the only writer
/// of `store.status`.
///
/// Two things happen without a click, and both are real checks whose evidence is applied
/// through the same rules as any other:
/// - While the strip says "active", the check is repeated before the evidence ages out.
///   If anything no longer agrees the strip flips to "needs recheck".
/// - A recheck asked for while the target app is not in front (pressing the button puts
///   Skybridge in front) is held and run once, the next time focus changes and the target
///   app is in front. It is never armed by anything except the explicit recheck control.
@MainActor
@Observable
final class LiveStatusController: StatusControlling {
    /// How long a held recheck waits for the target app to come forward.
    static let armDuration: TimeInterval = 120
    /// Pause after a focus change before reading, so the app has finished moving focus.
    static let settleDelay: TimeInterval = 0.3

    private(set) var accessibilityState: AccessibilityState
    /// When an edit was attempted that nobody has inspected yet.
    private(set) var unresolvedAttemptAt: Date?
    /// Non-nil while a recheck is waiting for the target app to come forward.
    private(set) var recheckArmedUntil: Date?
    /// Why the last check stopped short, in Skybridge's words.
    private(set) var lastShortfall: FocusShortfall?

    @ObservationIgnored private var machine: NavigationStatusMachine
    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored let provider: any FocusAssessing
    @ObservationIgnored private let environment: NavigationEnvironment
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    /// The held recheck in flight, if any. Tests await it.
    @ObservationIgnored private(set) var armedCheck: Task<Void, Never>?
    @ObservationIgnored private var activeObservation: ObservedFocus?
    @ObservationIgnored private var reportedClosed: SourceID?

    init(
        store: WorkspaceStore, provider: any FocusAssessing, environment: NavigationEnvironment,
        machine: NavigationStatusMachine = NavigationStatusMachine()
    ) {
        self.store = store
        self.provider = provider
        self.environment = environment
        self.machine = machine
        self.accessibilityState = provider.accessibilityState
    }

    var maxAge: TimeInterval { machine.maxAge }

    // MARK: Lifecycle

    func start() {
        let events = provider.events
        eventTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.handle(event)
            }
        }
        if environment.runsTimers {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in await self?.tick() }
            }
            trackStore()
        }
        syncWithCurrentTask()
    }

    /// Re-syncs as soon as the current task or its saved target changes.
    private func trackStore() {
        guard let store else { return }
        withObservationTracking {
            _ = store.currentTaskID
            _ = store.currentTask?.targetSourceID
            _ = store.privacy.usesAccessibilityForFocusEvidence
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.syncWithCurrentTask()
                self.refreshAccessibilityState()
                self.trackStore()
            }
        }
    }

    // MARK: StatusControlling

    func setIntendedTarget(_ target: TargetDescriptor?) {
        setIntendedTarget(target, note: nil)
    }

    private func setIntendedTarget(_ target: TargetDescriptor?, note: String?) {
        machine.setIntendedTarget(target, note: note, now: environment.now())
        recheckArmedUntil = nil
        lastShortfall = nil
        reportedClosed = nil
        provider.watch(target)
        publish()
    }

    func recheck() async {
        reconcileWithStore()
        guard let target = machine.state?.target else { return }
        let assessment = await provider.assess(target)
        apply(assessment, for: target)
        if let shortfall = assessment.shortfall, shortfall.targetIsNotInFront {
            recheckArmedUntil = environment.now().addingTimeInterval(Self.armDuration)
        } else {
            recheckArmedUntil = nil
        }
    }

    // MARK: Events

    /// Anything that makes the last check untrustworthy. Safe to call from any state.
    func invalidate(_ event: InvalidationEvent) {
        reconcileWithStore()
        machine.invalidate(event)
        publish()
    }

    func handle(_ event: InvalidationEvent) {
        invalidate(event)
        guard event.reason == .focusChanged, isArmed, armedCheck == nil else { return }
        // Run apart from the event loop, so later events are never kept waiting.
        armedCheck = Task { [weak self] in
            await self?.runArmedCheck()
            self?.armedCheck = nil
        }
    }

    /// The held recheck. Its evidence is stamped after the settle delay, so it post-dates
    /// the event that triggered it; if yet another event lands first the machine discards
    /// the evidence and this tries again.
    private func runArmedCheck() async {
        for _ in 0..<3 {
            await environment.sleep(Self.settleDelay)
            guard isArmed, let target = machine.state?.target else { return }
            let assessment = await provider.assess(target)
            // Still not in front: keep waiting, and keep saying "needs recheck".
            if let shortfall = assessment.shortfall, shortfall.targetIsNotInFront { return }
            if apply(assessment, for: target) != .ignoredLate {
                recheckArmedUntil = nil
                return
            }
        }
    }

    private var isArmed: Bool {
        guard let until = recheckArmedUntil else { return false }
        return environment.now() <= until
    }

    /// The periodic pass: expiry, permission and window changes, and re-checking an
    /// active state before its evidence ages out.
    func tick() async {
        reconcileWithStore()
        syncWithCurrentTask()
        refreshAccessibilityState()
        let now = environment.now()
        if let until = recheckArmedUntil, now > until { recheckArmedUntil = nil }

        if let target = machine.state?.target, reportedClosed != target.sourceID,
           provider.targetWindowExists(target) == false {
            reportedClosed = target.sourceID
            machine.invalidate(InvalidationEvent(reason: .targetWindowClosed, at: now))
        }

        machine.tick(now: now)
        publish()

        if case .activeEditTarget(let target, let evidence) = machine.state,
           now.timeIntervalSince(evidence.checkedAt) >= machine.maxAge / 2 {
            let assessment = await provider.assess(target)
            guard case .activeEditTarget(target, evidence) = machine.state else { return }
            if let shortfall = assessment.shortfall {
                lastShortfall = shortfall
                machine.invalidate(InvalidationEvent(
                    reason: shortfall.invalidationReason, at: environment.now()))
                publish()
            } else if let previous = activeObservation, previous != assessment.observed {
                // A successful read can itself reveal a missed focus or selection event.
                let reason: InvalidationReason
                if previous.document != assessment.observed.document {
                    reason = .documentChanged
                } else if previous.field != assessment.observed.field {
                    reason = .focusChanged
                } else {
                    reason = .selectionChanged
                }
                invalidate(InvalidationEvent(reason: reason, at: environment.now()))
            } else {
                apply(assessment, for: target)
            }
        }
    }

    private func refreshAccessibilityState() {
        let current = provider.accessibilityState
        guard current != accessibilityState else { return }
        accessibilityState = current
        provider.refreshObservation()
        // What could be checked has changed, in either direction.
        machine.invalidate(InvalidationEvent(reason: .permissionChanged, at: environment.now()))
        publish()
    }

    // MARK: Attempts and outcomes

    /// An edit was attempted in the target. The strip says so until its effect is inspected.
    func recordAttempt() {
        reconcileWithStore()
        machine.recordAttempt(now: environment.now())
        publish()
    }

    func recordOutcome(_ outcome: CheckOutcome) {
        reconcileWithStore()
        machine.recordOutcome(outcome, now: environment.now())
        publish()
    }

    // MARK: Accessibility opt-in

    /// Called only from the explicit control in the strip. This is the one place the
    /// system permission prompt can be shown.
    func optInToAccessibility() {
        store?.privacy.usesAccessibilityForFocusEvidence = true
        if !environment.accessibility.isTrusted { environment.accessibility.promptForTrust() }
        refreshAccessibilityState()
    }

    func optOutOfAccessibility() {
        store?.privacy.usesAccessibilityForFocusEvidence = false
        refreshAccessibilityState()
    }

    // MARK: Store

    /// Makes the strip follow the current task's saved target. A carried-over target
    /// always starts at focus unknown: nothing about focus survives a task switch or a
    /// relaunch.
    func syncWithCurrentTask() {
        reconcileWithStore()
        guard let store, let task = store.currentTask else { return }
        let desired = task.targetSourceID
        guard desired != machine.state?.target.sourceID else { return }
        if let desired, let source = store.source(desired), !store.privacy.isExcluded(source) {
            setIntendedTarget(
                TargetDescriptor(sourceID: source.id, appName: source.appName, alias: source.alias),
                note: "Carried over from the saved task. Focus has not been checked")
        } else {
            setIntendedTarget(nil, note: nil)
        }
    }

    /// The store can clear or replace the strip without telling the controller (restore,
    /// removing a source). Follow it, and never adopt a state from it: only the target.
    private func reconcileWithStore() {
        guard let store else { return }
        let stored = store.status?.target.sourceID
        guard stored != machine.state?.target.sourceID else { return }
        machine.setIntendedTarget(store.status?.target, now: environment.now())
        recheckArmedUntil = nil
        lastShortfall = nil
        provider.watch(store.status?.target)
        publish()
    }

    /// Delivers a finished check, as a late callback would. For tests.
    func applyForTesting(
        _ assessment: FocusAssessment, for target: TargetDescriptor
    ) -> EvidenceDisposition {
        apply(assessment, for: target)
    }

    @discardableResult
    private func apply(
        _ assessment: FocusAssessment, for target: TargetDescriptor
    ) -> EvidenceDisposition {
        lastShortfall = assessment.shortfall
        let disposition = machine.apply(
            evidence: assessment.evidence, observed: assessment.observed,
            note: assessment.shortfall?.note, for: target.sourceID, now: environment.now())
        if disposition == .active { activeObservation = assessment.observed }
        publish()
        return disposition
    }

    private func publish() {
        if machine.state?.kind != .activeEditTarget { activeObservation = nil }
        if unresolvedAttemptAt != machine.unresolvedAttemptAt {
            unresolvedAttemptAt = machine.unresolvedAttemptAt
        }
        guard let store else { return }
        if store.status != machine.state { store.status = machine.state }
        scheduleExpiry()
    }

    /// The periodic tick is coarse. This flips an active state at the moment its evidence
    /// ages out, so the strip is not left saying "active" for the rest of the second.
    private func scheduleExpiry() {
        expiryTask?.cancel()
        expiryTask = nil
        guard environment.runsTimers, case .activeEditTarget(_, let evidence) = machine.state else {
            return
        }
        let delay = evidence.checkedAt.addingTimeInterval(machine.maxAge)
            .timeIntervalSince(environment.now()) + 0.01
        expiryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.machine.tick(now: self.environment.now())
            self.publish()
        }
    }
}
