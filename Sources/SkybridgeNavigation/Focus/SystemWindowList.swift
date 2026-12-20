import AppKit
import CoreGraphics
import SkybridgeCore

/// Reads the public window list. This returns window metadata only: no pixels, and no
/// titles are requested, so it needs no Screen Recording permission.
@MainActor
final class SystemWindowList: WindowListQuerying {
    func reading(for binding: WindowBinding) -> WindowListReading {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let app = NSRunningApplication(processIdentifier: binding.processID)
        var reading = WindowListReading(
            ownPID: ownPID, targetPID: binding.processID,
            frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            targetProcessRunning: app.map { !$0.isTerminated } ?? false,
            targetWindowExists: false, targetWindowOnScreen: nil, targetWindowFrame: nil,
            targetWindowIsTopmostOfApp: nil)

        let one = CGWindowListCopyWindowInfo([.optionIncludingWindow], binding.windowID)
            as? [[String: Any]] ?? []
        guard let info = one.first(where: { Self.windowID($0) == binding.windowID }),
              Self.ownerPID(info) == binding.processID
        else { return reading }
        reading.targetWindowExists = true
        reading.targetWindowOnScreen = info[kCGWindowIsOnscreen as String] as? Bool ?? false
        if let bounds = info[kCGWindowBounds as String] as? NSDictionary {
            reading.targetWindowFrame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }

        // Front to back. The first ordinary window of the app is its front window.
        let onScreen = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let frontOfApp = onScreen.first {
            Self.ownerPID($0) == binding.processID && ($0[kCGWindowLayer as String] as? Int) == 0
                && (($0[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0
        }
        reading.targetWindowOnScreen = onScreen.contains { Self.windowID($0) == binding.windowID && Self.ownerPID($0) == binding.processID }
        reading.targetWindowIsTopmostOfApp = frontOfApp.map { Self.windowID($0) == binding.windowID }
        return reading
    }

    private static func windowID(_ info: [String: Any]) -> UInt32? {
        (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value
    }

    private static func ownerPID(_ info: [String: Any]) -> Int32? {
        (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
    }
}

/// Cooperative activation with public AppKit calls. A clicked Skybridge control makes
/// Skybridge the active app, so it can yield activation to the target and ask the target
/// to take it. The system may still decline; the caller verifies afterwards.
@MainActor
final class SystemApplications: ApplicationActivating {
    func requestActivation(pid: Int32) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            return false
        }
        if app.isHidden { app.unhide() }
        NSApplication.shared.yieldActivation(to: app)
        if app.activate(from: NSRunningApplication.current, options: []) { return true }
        return app.activate(options: [])
    }
}

/// NSWorkspace and NSApplication notifications. None of these needs a permission.
@MainActor
final class SystemWorkspaceEvents: WorkspaceEventObserving {
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    func start(handler: @escaping @MainActor (WorkspaceSignal) -> Void) {
        stop()
        let workspace = NSWorkspace.shared.notificationCenter

        func observe(
            _ center: NotificationCenter, _ name: Notification.Name,
            _ make: @escaping @MainActor (NSRunningApplication?) -> WorkspaceSignal?
        ) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                // Delivered on the main queue, as asked for above.
                MainActor.assumeIsolated {
                    if let signal = make(app) { handler(signal) }
                }
            }
            tokens.append((center, token))
        }

        observe(workspace, NSWorkspace.didActivateApplicationNotification) { app in
            app.map {
                .appActivated(
                    pid: $0.processIdentifier, name: $0.localizedName,
                    bundleID: $0.bundleIdentifier)
            }
        }
        observe(workspace, NSWorkspace.didHideApplicationNotification) { app in
            app.map { .appHidden(pid: $0.processIdentifier) }
        }
        observe(workspace, NSWorkspace.didTerminateApplicationNotification) { app in
            app.map { .appTerminated(pid: $0.processIdentifier) }
        }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { _ in .spaceChanged }
        observe(workspace, NSWorkspace.willSleepNotification) { _ in .willSleep }
        observe(workspace, NSWorkspace.didWakeNotification) { _ in .didWake }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { _ in .screensSlept }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { _ in .sessionResigned }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { _ in
            .sessionBecameActive
        }
        observe(.default, NSApplication.didChangeScreenParametersNotification) { _ in
            .screenParametersChanged
        }
    }

    func stop() {
        for (center, token) in tokens { center.removeObserver(token) }
        tokens = []
    }
}
