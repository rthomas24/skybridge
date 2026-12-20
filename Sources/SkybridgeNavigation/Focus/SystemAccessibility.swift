import AppKit
import ApplicationServices
import SkybridgeCore

/// The live Accessibility reader. Read-only attribute queries, the window's own "raise"
/// action, and notifications. It never sets an attribute and never reads a secure field's
/// value or selection.
///
/// Calls are synchronous messages to the target app, made on the main thread with a short
/// timeout so an unresponsive app cannot stall Skybridge for long.
@MainActor
final class SystemAccessibility: AccessibilityQuerying {
    static let messagingTimeout: Float = 0.3

    private final class HandlerBox {
        let handler: @MainActor (AXSignal) -> Void
        init(_ handler: @escaping @MainActor (AXSignal) -> Void) { self.handler = handler }
    }

    private var observer: AXObserver?
    private var handlerBox: HandlerBox?

    var isTrusted: Bool { AXIsProcessTrusted() }

    func promptForTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    // MARK: Reading

    func read(pid: Int32) -> AccessibilityReading? {
        guard isTrusted else { return nil }
        let app = applicationElement(pid)
        // If the app does not answer even this, report a failed read rather than guess.
        guard let windows = Self.elements(app, kAXWindowsAttribute) else { return nil }

        var focusedPID: Int32?
        if let focusedApp = Self.element(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute) {
            var value: pid_t = 0
            if AXUIElementGetPid(focusedApp, &value) == .success { focusedPID = value }
        }

        return AccessibilityReading(
            focusedApplicationPID: focusedPID,
            windows: windows.map(Self.windowReading),
            focusedWindow: Self.element(app, kAXFocusedWindowAttribute).map(Self.windowReading),
            focusedElement: Self.element(app, kAXFocusedUIElementAttribute).map(Self.elementReading))
    }

    private func applicationElement(_ pid: Int32) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Self.messagingTimeout)
        return app
    }

    private static func windowReading(_ window: AXUIElement) -> AXWindowReading {
        var hasSheet: Bool?
        if let children = elements(window, kAXChildrenAttribute) {
            hasSheet = children.contains { string($0, kAXRoleAttribute) == kAXSheetRole }
        }
        return AXWindowReading(
            frame: frame(window), title: text(window, kAXTitleAttribute),
            document: text(window, kAXDocumentAttribute), role: string(window, kAXRoleAttribute),
            subrole: string(window, kAXSubroleAttribute), isModal: bool(window, kAXModalAttribute),
            hasSheet: hasSheet, isMinimized: bool(window, kAXMinimizedAttribute))
    }

    private static func elementReading(_ element: AXUIElement) -> AXElementReading {
        var reading = AXElementReading(
            role: string(element, kAXRoleAttribute), subrole: string(element, kAXSubroleAttribute))
        // A secure field: stop here. Its label, value and selection are never requested.
        if reading.isSecure { return reading }

        reading.label = text(element, kAXTitleAttribute) ?? text(element, kAXDescriptionAttribute)
            ?? text(element, kAXRoleDescriptionAttribute)
        reading.isEnabled = bool(element, kAXEnabledAttribute)
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success {
            reading.isValueSettable = settable.boolValue
        }
        if let window = Self.element(element, kAXWindowAttribute) {
            reading.windowFrame = frame(window)
        }
        if let topLevel = Self.element(element, kAXTopLevelUIElementAttribute) {
            reading.topLevelRole = string(topLevel, kAXRoleAttribute)
        }
        if let value = copy(element, kAXSelectedTextRangeAttribute),
           CFGetTypeID(value) == AXValueGetTypeID() {
            var range = CFRange(location: 0, length: 0)
            if AXValueGetValue(unsafeBitCast(value, to: AXValue.self), .cfRange, &range) {
                reading.selectedRangeLocation = range.location
                reading.selectedRangeLength = range.length
                if range.length > 0 {
                    reading.selectedText = text(element, kAXSelectedTextAttribute)
                }
            }
        }
        return reading
    }

    // MARK: Raise

    // Check window identity without reading any field, value, or selection.
    func focusedWindowMatches(pid: Int32, frame: CGRect) -> Bool {
        guard isTrusted else { return false }
        let app = applicationElement(pid)
        guard let focus = Self.element(app, kAXFocusedWindowAttribute),
              let windows = Self.elements(app, kAXWindowsAttribute) else { return false }
        let matches = windows.filter { FocusEvidenceDecider.framesMatch(Self.frame($0), frame) }
        return matches.count == 1 && CFEqual(focus, matches[0])
    }

    func raiseWindow(pid: Int32, frame: CGRect) -> Bool {
        guard isTrusted else { return false }
        let app = applicationElement(pid)
        let matches = (Self.elements(app, kAXWindowsAttribute) ?? []).filter {
            FocusEvidenceDecider.framesMatch(Self.frame($0), frame)
        }
        // Raising the wrong one of two indistinguishable windows would be worse than not
        // raising at all.
        guard matches.count == 1, let window = matches.first else { return false }
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
    }

    // MARK: Observing

    func startObserving(
        pid: Int32, windowFrame: CGRect?, handler: @escaping @MainActor (AXSignal) -> Void
    ) -> Bool {
        stopObserving()
        guard isTrusted else { return false }

        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon, let signal = AXSignal(notificationName: notification as String) else {
                return
            }
            let box = Unmanaged<HandlerBox>.fromOpaque(refcon).takeUnretainedValue()
            // The observer's run loop source is on the main run loop.
            MainActor.assumeIsolated { box.handler(signal) }
        }
        var created: AXObserver?
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return false }

        let box = HandlerBox(handler)
        let refcon = Unmanaged.passUnretained(box).toOpaque()
        let app = applicationElement(pid)
        let appNotifications = [
            kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
            kAXFocusedUIElementChangedNotification, kAXSelectedTextChangedNotification,
            kAXSheetCreatedNotification, kAXWindowCreatedNotification,
            kAXTitleChangedNotification, kAXApplicationDeactivatedNotification,
        ]
        var added = 0
        for name in appNotifications
        where AXObserverAddNotification(created, app, name as CFString, refcon) == .success {
            added += 1
        }
        if let windowFrame {
            let matches = (Self.elements(app, kAXWindowsAttribute) ?? []).filter {
                FocusEvidenceDecider.framesMatch(Self.frame($0), windowFrame)
            }
            if matches.count == 1, let window = matches.first {
                _ = AXObserverAddNotification(
                    created, window, kAXUIElementDestroyedNotification as CFString, refcon)
            }
        }
        guard added > 0 else { return false }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
        handlerBox = box
        return true
    }

    func stopObserving() {
        if let observer {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        handlerBox = nil
    }

    // MARK: Read-only attribute helpers

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        copy(element, attribute) as? String
    }

    /// Text that the other app controls: untrusted from the moment it is read.
    private static func text(_ element: AXUIElement, _ attribute: String) -> UntrustedText? {
        guard let raw = string(element, attribute), !raw.isEmpty else { return nil }
        return UntrustedText(String(raw.prefix(2_000)))
    }

    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        (copy(element, attribute) as? NSNumber)?.boolValue
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copy(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        guard let array = copy(element, attribute) as? [AnyObject] else { return nil }
        return array.filter { CFGetTypeID($0) == AXUIElementGetTypeID() }
            .map { unsafeBitCast($0, to: AXUIElement.self) }
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = copy(element, kAXPositionAttribute),
              let size = copy(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeBitCast(size, to: AXValue.self), .cgSize, &extent)
        else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}
