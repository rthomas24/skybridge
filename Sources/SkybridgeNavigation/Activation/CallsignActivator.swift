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
    static let verificationAttempts = 16
    static let verificationInterval: TimeInterval = 0.1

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
        // Raising can itself activate the app. Its subsequent activation request
        // may be declined as redundant. Observe the actual result in either case.
        let accepted = environment.applications.requestActivation(pid: binding.processID)

        var attemptedRaise = false
        if !accepted, explicitOpen, environment.accessibility.isTrusted, let frame = list.targetWindowFrame {
            raised = environment.accessibility.raiseWindow(pid: binding.processID, frame: frame)
            attemptedRaise = true
        }
        var appInFront = false
        for attempt in 0..<Self.verificationAttempts {
            if attempt > 0 { await environment.sleep(Self.verificationInterval) }
            guard !Task.isCancelled else { return .requestedUnconfirmed }
            list = environment.windowList.reading(for: binding)
            guard list.targetProcessRunning, list.targetWindowExists else { return .sourceUnavailable }
            appInFront = list.frontmostPID == list.targetPID
            guard appInFront else { continue }
            if explicitOpen, environment.accessibility.isTrusted, let frame = list.targetWindowFrame {
                // Activating the app can bring its previous key window back over
                // an earlier raise. Raise after activation, verify identity, and raise
                // again every half second in case the app put its own window back.
                if !attemptedRaise || (attempt > 0 && attempt % 5 == 0
                    && !environment.accessibility.focusedWindowMatches(pid: binding.processID, frame: frame)) {
                    attemptedRaise = true
                    raised = environment.accessibility.raiseWindow(pid: binding.processID, frame: frame)
                }
                if environment.accessibility.focusedWindowMatches(pid: binding.processID, frame: frame) {
                    return .activated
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
