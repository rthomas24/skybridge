import Foundation
import SkybridgeCore

/// Brings a source's window forward and says truthfully what happened.
///
/// Public APIs only: it asks the app to activate, and, if and only if Accessibility is
/// opted in and granted, performs the window's own "raise" action first. It generates no
/// pointer or keyboard input. Activation moves focus, so it always invalidates the status
/// strip before asking; a successful activation is never evidence that the target is
/// ready for an edit.
@MainActor
final class CallsignActivator: WindowActivating {
    /// How long to keep looking for the window in front before calling it unconfirmed.
    static let verificationBudget: TimeInterval = 1.5
    /// How often to raise the window again while the app keeps another one in front.
    static let raiseInterval: TimeInterval = 0.5

    /// The wait before the next look. Most windows arrive within a few hundredths of a
    /// second, so the first looks come quickly and later ones ease off.
    static func pause(after elapsed: TimeInterval) -> TimeInterval {
        elapsed < 0.15 ? 0.01 : elapsed < 0.4 ? 0.025 : 0.1
    }

    private let environment: NavigationEnvironment
    private let privacy: () -> PrivacyPolicy
    /// Told, before activation is requested, that focus is about to move.
    var onFocusDisturbed: (@MainActor (InvalidationEvent) -> Void)?

    init(environment: NavigationEnvironment, privacy: @escaping () -> PrivacyPolicy) {
        self.environment = environment
        self.privacy = privacy
    }

    func activate(
        _ source: Source, authorizedBy command: AuthorizedCommand
    ) async -> ActivationResult {
        let policy = privacy()
        guard !policy.isExcluded(source) else {
            return .manualRevealNeeded(reason: "Excluded sources are not brought forward by Skybridge.")
        }
        switch source.availability {
        case .disconnected, .unavailable:
            return .sourceUnavailable
        default:
            break
        }
        guard source.kind == .window, let binding = source.binding else {
            return .manualRevealNeeded(
                reason: "No live window is connected to \(source.alias). Open it in \(source.appName).")
        }

        var list = environment.windowList.reading(for: binding)
        guard list.targetProcessRunning, list.targetWindowExists else { return .sourceUnavailable }

        let accessibility = policy.usesAccessibilityForFocusEvidence
            && environment.accessibility.isTrusted

        onFocusDisturbed?(InvalidationEvent(reason: .focusChanged, at: environment.now()))

        var raised = false
        // An explicit desktop Open may raise a window with existing OS trust.
        // It does not opt the user into reading field or selection evidence.
        let explicitOpen = command.origin == .chrome(control: "desktop.open")
        if accessibility && !explicitOpen, let frame = list.targetWindowFrame {
            raised = environment.accessibility.raiseWindow(pid: binding.processID, frame: frame)
        }
        // For an explicit Open, raise first: the window is then already on top of its
        // app when the app comes forward, instead of following a moment later.
        if explicitOpen, environment.accessibility.isTrusted, let frame = list.targetWindowFrame {
            raised = environment.accessibility.raiseWindow(pid: binding.processID, frame: frame)
        }
        // Raising can itself activate the app. Its subsequent activation request
        // may be declined as redundant. Observe the actual result in either case.
        let accepted = environment.applications.requestActivation(pid: binding.processID)

        var appInFront = false
        var elapsed: TimeInterval = 0
        var raisedInFront: TimeInterval?
        var first = true
        while true {
            if !first {
                let pause = Self.pause(after: elapsed)
                guard elapsed + pause <= Self.verificationBudget + 0.0001 else { break }
                await environment.sleep(pause)
                elapsed += pause
            }
            first = false
            guard !Task.isCancelled else { return .requestedUnconfirmed }
            list = environment.windowList.reading(for: binding)
            guard list.targetProcessRunning, list.targetWindowExists else { return .sourceUnavailable }
            appInFront = list.frontmostPID == list.targetPID
            guard appInFront else { continue }
            if explicitOpen, environment.accessibility.isTrusted, let frame = list.targetWindowFrame {
                if environment.accessibility.focusedWindowMatches(pid: binding.processID, frame: frame) {
                    return .activated
                }
                // Activating the app can bring its previous key window back over the
                // earlier raise. Raise again at once, then every half second in case the
                // app keeps putting its own window back.
                if raisedInFront.map({ elapsed - $0 >= Self.raiseInterval }) ?? true {
                    raisedInFront = elapsed
                    raised = environment.accessibility.raiseWindow(pid: binding.processID, frame: frame)
                    if environment.accessibility.focusedWindowMatches(pid: binding.processID, frame: frame) {
                        return .activated
                    }
                }
            } else if accessibility {
                if windowHasFocus(binding: binding, list: list) { return .activated }
            } else if list.targetWindowIsTopmostOfApp == true, list.targetWindowOnScreen == true {
                return .activated
            }
        }

        if !accepted && !appInFront {
            return .manualRevealNeeded(reason: "Open " + source.appName + " from its Dock icon.")
        }
        guard appInFront else { return .requestedUnconfirmed }
        if accessibility || (explicitOpen && environment.accessibility.isTrusted) {
            return raised
                ? .requestedUnconfirmed
                : .manualRevealNeeded(
                    reason: "\(source.appName) is in front, but the window could not be raised. "
                        + "Choose it in \(source.appName).")
        }
        return .manualRevealNeeded(
            reason: "\(source.appName) is in front, but Skybridge cannot raise one particular "
                + "window without Accessibility. Choose the window in \(source.appName).")
    }

    private func windowHasFocus(binding: WindowBinding, list: WindowListReading) -> Bool {
        guard privacy().usesAccessibilityForFocusEvidence,
              let reading = environment.accessibility.read(pid: binding.processID)
        else { return false }
        return FocusEvidenceDecider.windowShortfall(list, reading) == nil
    }
}
