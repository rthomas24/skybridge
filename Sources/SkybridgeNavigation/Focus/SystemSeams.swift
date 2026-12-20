import CoreGraphics
import Foundation
import SkybridgeCore

// The seams between the Navigation logic and macOS. Everything above these protocols is
// tested with fakes; the live implementations below them are thin and read-only, apart
// from asking an app to come forward and the semantic "raise" action on a window.
// Nothing behind these protocols may create, post or tap input events, or set an
// attribute on another app's content.

/// The public window list and the frontmost process. Needs no permission.
@MainActor
protocol WindowListQuerying: AnyObject {
    func reading(for binding: WindowBinding) -> WindowListReading
}

/// What an accessibility notification from the target app means to the strip.
enum AXSignal: Hashable, Sendable {
    case focusedWindowChanged, focusedElementChanged, selectionChanged
    case sheetAppeared, windowCreated, titleChanged, targetWindowDestroyed, appDeactivated

    /// Pure mapping from the notification name the system delivers.
    init?(notificationName: String) {
        switch notificationName {
        case "AXFocusedWindowChanged", "AXMainWindowChanged": self = .focusedWindowChanged
        case "AXFocusedUIElementChanged": self = .focusedElementChanged
        case "AXSelectedTextChanged": self = .selectionChanged
        case "AXSheetCreated": self = .sheetAppeared
        case "AXWindowCreated": self = .windowCreated
        case "AXTitleChanged": self = .titleChanged
        case "AXUIElementDestroyed": self = .targetWindowDestroyed
        case "AXApplicationDeactivated": self = .appDeactivated
        default: return nil
        }
    }

    var reason: InvalidationReason {
        switch self {
        case .focusedWindowChanged, .focusedElementChanged, .windowCreated, .appDeactivated:
            return .focusChanged
        case .selectionChanged: return .selectionChanged
        case .sheetAppeared: return .modalAppeared
        case .titleChanged: return .documentChanged
        case .targetWindowDestroyed: return .targetWindowClosed
        }
    }
}

/// Read-only Accessibility queries, the semantic raise action, and notifications.
/// Used only when the user has opted in and macOS has granted access.
@MainActor
protocol AccessibilityQuerying: AnyObject {
    /// Whether macOS trusts this process. Never prompts.
    var isTrusted: Bool { get }
    /// Shows the system's permission prompt. Call only from an explicit user click.
    func promptForTrust()
    /// One read-only pass. Nil when the app does not answer.
    func read(pid: Int32) -> AccessibilityReading?
    /// Performs the window's own "raise" action. Returns false if no single window matches.
    func focusedWindowMatches(pid: Int32, frame: CGRect) -> Bool
    func raiseWindow(pid: Int32, frame: CGRect) -> Bool
    /// Starts delivering notifications for one app, replacing any earlier observation.
    func startObserving(
        pid: Int32, windowFrame: CGRect?, handler: @escaping @MainActor (AXSignal) -> Void
    ) -> Bool
    func stopObserving()
}

/// Asking another app to come forward. Public AppKit only.
@MainActor
protocol ApplicationActivating: AnyObject {
    /// Yields activation to the app and asks it to activate. True if the request was sent.
    func requestActivation(pid: Int32) -> Bool
}

/// System events that need no permission and always invalidate a focus check.
enum WorkspaceSignal: Hashable, Sendable {
    case appActivated(pid: Int32, name: String?, bundleID: String?)
    case appHidden(pid: Int32)
    case appTerminated(pid: Int32)
    case spaceChanged
    case willSleep, didWake, screensSlept
    case sessionResigned, sessionBecameActive
    case screenParametersChanged
}

@MainActor
protocol WorkspaceEventObserving: AnyObject {
    func start(handler: @escaping @MainActor (WorkspaceSignal) -> Void)
    func stop()
}

/// Everything the Navigation feature needs from the outside world.
@MainActor
struct NavigationEnvironment {
    var windowList: any WindowListQuerying
    var accessibility: any AccessibilityQuerying
    var applications: any ApplicationActivating
    var workspaceEvents: any WorkspaceEventObserving
    var now: () -> Date = { Date() }
    var sleep: (TimeInterval) async -> Void = { seconds in
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
    /// False in tests: the controller is then driven by hand, with no timer.
    var runsTimers = true

    static func live() -> NavigationEnvironment {
        NavigationEnvironment(
            windowList: SystemWindowList(), accessibility: SystemAccessibility(),
            applications: SystemApplications(), workspaceEvents: SystemWorkspaceEvents())
    }
}
