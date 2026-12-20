import CoreGraphics
import Foundation
import SkybridgeCore

/// Why a focus check stopped short of establishing every fact. Each case has Skybridge's
/// own wording for the strip; none of it is text from the target app.
enum FocusShortfall: Hashable, Sendable {
    case excludedSource, noLiveWindow
    case targetNotRunning, targetWindowGone
    case skybridgeInFront, otherAppInFront
    case accessibilityOff, accessibilityNotGranted, accessibilityReadFailed
    case windowNotFocused, windowAmbiguous, modalPresent
    case documentUnreadable, documentAmbiguous, documentChanged
    case noFocusedControl, controlInOtherWindow, secureField, searchField, controlNotEditable
    case selectionUnreadable

    var note: String {
        switch self {
        case .excludedSource:
            return "This source is excluded. Skybridge does not check it"
        case .noLiveWindow:
            return "No live window is connected to this source"
        case .targetNotRunning:
            return "The target app is not running"
        case .targetWindowGone:
            return "The target window is no longer open"
        case .skybridgeInFront:
            return "Skybridge is in front, so keyboard focus is here and not in the target"
        case .otherAppInFront:
            return "Another app is in front"
        case .accessibilityOff:
            return "Field and selection cannot be checked without Accessibility"
        case .accessibilityNotGranted:
            return "Field and selection cannot be checked: macOS has not granted Skybridge Accessibility"
        case .accessibilityReadFailed:
            return "The target app did not answer the Accessibility check"
        case .windowNotFocused:
            return "The app is in front but a different window has focus"
        case .windowAmbiguous:
            return "Two windows cannot be told apart, so the window is not established"
        case .modalPresent:
            return "A sheet or dialog is open in the target app. Field and selection not established"
        case .documentUnreadable:
            return "The document could not be identified"
        case .documentAmbiguous:
            return "Two open documents cannot be told apart, so the document is not established"
        case .documentChanged:
            return "The window now shows a different document from the one checked before. "
                + "Choose the target again if that is intended"
        case .noFocusedControl:
            return "No field has keyboard focus"
        case .controlInOtherWindow:
            return "Keyboard focus is outside the target window"
        case .secureField:
            return "Focus is in a secure field. Skybridge does not read it: this is yours to handle"
        case .searchField:
            return "Focus is in a search field, not in the document"
        case .controlNotEditable:
            return "The focused control is not an editable text field"
        case .selectionUnreadable:
            return "The field is known but the selection could not be read"
        }
    }

    /// The reason to give when this shortfall is what ended an active state.
    var invalidationReason: InvalidationReason {
        switch self {
        case .excludedSource, .accessibilityOff, .accessibilityNotGranted, .accessibilityReadFailed:
            return .permissionChanged
        case .noLiveWindow, .targetNotRunning, .targetWindowGone:
            return .targetWindowClosed
        case .modalPresent:
            return .modalAppeared
        case .documentUnreadable, .documentAmbiguous, .documentChanged:
            return .documentChanged
        case .selectionUnreadable:
            return .selectionChanged
        case .skybridgeInFront, .otherAppInFront, .windowNotFocused, .windowAmbiguous,
             .noFocusedControl, .controlInOtherWindow, .secureField, .searchField,
             .controlNotEditable:
            return .focusChanged
        }
    }

    /// True when the target app simply is not the frontmost app.
    var targetIsNotInFront: Bool {
        self == .skybridgeInFront || self == .otherAppInFront
    }
}

struct FocusAssessment: Hashable, Sendable {
    var evidence: FocusEvidence
    var observed: ObservedFocus
    /// Nil only when every fact was established.
    var shortfall: FocusShortfall?
    /// What identified the document, kept so a later check can notice a different one.
    var documentIdentity: UntrustedText?

    static func nothing(
        _ shortfall: FocusShortfall, method: EvidenceMethod = .windowList, checkedAt: Date
    ) -> FocusAssessment {
        FocusAssessment(
            evidence: FocusEvidence(facts: [], method: method, checkedAt: checkedAt),
            observed: ObservedFocus(), shortfall: shortfall, documentIdentity: nil)
    }
}

/// Turns raw readings into checked facts. Pure: no system calls, no clock.
///
/// What each fact means here:
/// - `appInstance`: the frontmost process is the process the source is bound to.
/// - `window`: the bound window still exists; with Accessibility, also that the app's
///   focused window is that window and no other window could be mistaken for it.
/// - `windowFrontmost`: that window is the app's front window and the app is in front.
/// - `document`: the window's document could be identified, is not shared with another
///   open window, and is the one seen at the previous full check (if there was one).
/// - `editableControl`: keyboard focus is in an enabled, editable text control inside that
///   window. Search fields and secure fields never count.
/// - `selection`: the selected range (or insertion point) could be read.
///
/// The facts build on each other: the first one that fails ends the check, and nothing
/// after it is claimed. Without Accessibility only the first three can ever be reported.
enum FocusEvidenceDecider {
    /// Window frames from the window list and from Accessibility are compared with this
    /// tolerance, in points.
    static let frameTolerance: CGFloat = 1

    static func assess(
        _ reading: FocusReading, expectedDocument: UntrustedText? = nil, checkedAt: Date
    ) -> FocusAssessment {
        let list = reading.windowList
        let method: EvidenceMethod = reading.accessibility == nil ? .windowList : .accessibility
        var facts: Set<CheckedFact> = []
        var observed = ObservedFocus()
        var identity: UntrustedText?

        func result(_ shortfall: FocusShortfall?) -> FocusAssessment {
            FocusAssessment(
                evidence: FocusEvidence(facts: facts, method: method, checkedAt: checkedAt),
                observed: observed, shortfall: shortfall, documentIdentity: identity)
        }

        guard list.targetProcessRunning else { return result(.targetNotRunning) }
        guard list.targetWindowExists else { return result(.targetWindowGone) }

        guard let front = list.frontmostPID, front == list.targetPID else {
            return result(list.frontmostPID == list.ownPID ? .skybridgeInFront : .otherAppInFront)
        }
        facts.insert(.appInstance)

        guard let ax = reading.accessibility else {
            // The window list can say the window exists and is in front. Nothing more.
            facts.insert(.window)
            if list.targetWindowIsTopmostOfApp == true, list.targetWindowOnScreen == true {
                facts.insert(.windowFrontmost)
            }
            switch reading.accessibilityState {
            case .optedOut: return result(.accessibilityOff)
            case .notGranted: return result(.accessibilityNotGranted)
            case .available: return result(.accessibilityReadFailed)
            }
        }

        if let issue = windowShortfall(list, ax) { return result(issue) }
        guard let focusedWindow = ax.focusedWindow, let targetFrame = list.targetWindowFrame
        else { return result(.windowNotFocused) }
        facts.formUnion([.window, .windowFrontmost])

        guard let documentIdentity = self.identity(of: focusedWindow) else {
            return result(.documentUnreadable)
        }
        let sameIdentity = ax.windows.filter { self.identity(of: $0) == documentIdentity }
        guard sameIdentity.count <= 1 else { return result(.documentAmbiguous) }
        if let expectedDocument, expectedDocument != documentIdentity {
            return result(.documentChanged)
        }
        facts.insert(.document)
        identity = documentIdentity
        observed.document = nonEmpty(focusedWindow.title) ?? documentIdentity

        guard let element = ax.focusedElement else { return result(.noFocusedControl) }
        // Checked before anything else about the control, and nothing of it is kept.
        if element.isSecure { return result(.secureField) }
        guard element.topLevelRole == AXNames.windowRole,
              framesMatch(element.windowFrame, targetFrame)
        else { return result(.controlInOtherWindow) }
        if element.subrole == AXNames.searchFieldSubrole { return result(.searchField) }
        guard let role = element.role, AXNames.editableRoles.contains(role),
              element.isEnabled == true, element.isValueSettable == true
        else { return result(.controlNotEditable) }
        facts.insert(.editableControl)
        observed.field = nonEmpty(element.label)

        guard let length = element.selectedRangeLength, let location = element.selectedRangeLocation,
              location >= 0, length >= 0, length <= Int.max - location
        else { return result(.selectionUnreadable) }
        facts.insert(.selection)
        observed.selectionLocation = location
        observed.selectionLength = length
        observed.selection = length > 0 ? nonEmpty(element.selectedText) : nil

        return result(nil)
    }

    /// Activation and edit checks require the same independent window observations.
    /// AX can still describe a previously focused window while the app is switching.
    static func windowShortfall(_ list: WindowListReading, _ ax: AccessibilityReading) -> FocusShortfall? {
        guard ax.focusedApplicationPID == list.targetPID else { return .otherAppInFront }
        guard let window = ax.focusedWindow else { return .windowNotFocused }
        if isModal(window) { return .modalPresent }
        guard list.targetWindowOnScreen == true, list.targetWindowIsTopmostOfApp == true,
              window.role == AXNames.windowRole, window.isMinimized != true,
              framesMatch(window.frame, list.targetWindowFrame)
        else { return .windowNotFocused }
        let matches = ax.windows.filter { framesMatch($0.frame, list.targetWindowFrame) }
        guard matches.count == 1, matches.first == window else { return .windowAmbiguous }
        return nil
    }

    static func framesMatch(_ a: CGRect?, _ b: CGRect?) -> Bool {
        guard let a, let b else { return false }
        return abs(a.minX - b.minX) <= frameTolerance && abs(a.minY - b.minY) <= frameTolerance
            && abs(a.width - b.width) <= frameTolerance
            && abs(a.height - b.height) <= frameTolerance
    }

    /// A sheet, a dialog, a modal window or a window with a sheet attached. When the
    /// window does not say whether it is modal, only a standard document window passes.
    static func isModal(_ window: AXWindowReading) -> Bool {
        if window.role == AXNames.sheetRole { return true }
        if window.subrole == AXNames.dialogSubrole || window.subrole == AXNames.systemDialogSubrole {
            return true
        }
        if window.hasSheet != false { return true }
        if let isModal = window.isModal { return isModal }
        return window.subrole != AXNames.standardWindowSubrole
    }

    /// The document's file reference when the app gives one, otherwise the window title.
    static func identity(of window: AXWindowReading) -> UntrustedText? {
        nonEmpty(window.document) ?? nonEmpty(window.title)
    }

    private static func nonEmpty(_ text: UntrustedText?) -> UntrustedText? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}
