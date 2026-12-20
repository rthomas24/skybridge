import CoreGraphics
import Foundation
import SkybridgeCore

// Raw readings: what the system said, before any judgement. The live readers fill these
// in; tests build them by hand. Text read from another app is `UntrustedText` from the
// moment it is read, so it can be compared and displayed but never used as a command.

/// Facts available without any permission: the frontmost process and the public window list.
struct WindowListReading: Hashable, Sendable {
    var ownPID: Int32
    var targetPID: Int32
    var frontmostPID: Int32?
    var targetProcessRunning: Bool
    var targetWindowExists: Bool
    /// Nil when the system does not say.
    var targetWindowOnScreen: Bool?
    var targetWindowFrame: CGRect?
    /// True when the bound window is the frontmost ordinary window of its app.
    var targetWindowIsTopmostOfApp: Bool?
}

struct AXWindowReading: Hashable, Sendable {
    var frame: CGRect?
    var title: UntrustedText?
    /// The AXDocument attribute: usually a file URL.
    var document: UntrustedText?
    var role: String?
    var subrole: String?
    var isModal: Bool?
    /// True when a sheet is attached. Nil when the children could not be read.
    var hasSheet: Bool?
    var isMinimized: Bool?
}

struct AXElementReading: Hashable, Sendable {
    var role: String?
    var subrole: String?
    /// The control's own title or description. Never its value.
    var label: UntrustedText?
    var isEnabled: Bool?
    var isValueSettable: Bool?
    /// Frame of the window that contains the control.
    var windowFrame: CGRect?
    /// Role of the control's top-level container: a window, or a sheet.
    var topLevelRole: String?
    var selectedRangeLocation: Int?
    var selectedRangeLength: Int?
    var selectedText: UntrustedText?

    var isSecure: Bool { subrole == AXNames.secureTextFieldSubrole }
}

/// One read-only pass over the target app's accessibility tree.
struct AccessibilityReading: Hashable, Sendable {
    /// The process the system-wide element reports as focused.
    var focusedApplicationPID: Int32?
    var windows: [AXWindowReading]
    var focusedWindow: AXWindowReading?
    var focusedElement: AXElementReading?
}

enum AccessibilityState: Hashable, Sendable {
    /// The default: the user has not opted in.
    case optedOut
    /// Opted in, but macOS has not granted this app Accessibility.
    case notGranted
    case available
}

struct FocusReading: Hashable, Sendable {
    var windowList: WindowListReading
    var accessibilityState: AccessibilityState
    /// Nil unless Accessibility is opted in, granted and answered.
    var accessibility: AccessibilityReading?
}

/// The accessibility names the decision logic compares against. Spelled out here so the
/// pure logic and its tests need no system framework.
enum AXNames {
    static let windowRole = "AXWindow"
    static let sheetRole = "AXSheet"
    static let standardWindowSubrole = "AXStandardWindow"
    static let dialogSubrole = "AXDialog"
    static let systemDialogSubrole = "AXSystemDialog"
    static let textAreaRole = "AXTextArea"
    static let textFieldRole = "AXTextField"
    static let comboBoxRole = "AXComboBox"
    static let secureTextFieldSubrole = "AXSecureTextField"
    static let searchFieldSubrole = "AXSearchField"

    static let editableRoles: Set<String> = [textAreaRole, textFieldRole, comboBoxRole]
}
