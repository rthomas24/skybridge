import AppKit
import SwiftUI

enum EscapeKey {
    /// False while the key is held down, so one long press does not go back two steps.
    static func isPress(_ event: NSEvent?) -> Bool {
        guard let event, event.type == .keyDown else { return true }
        return !event.isARepeat
    }
}

extension View {
    /// Runs `action` when the person presses Escape in this window. Unlike `onExitCommand`,
    /// this does not need a control in the window to have the keyboard focus. The grid gives
    /// none the focus, so Escape used to go nowhere.
    func onEscapeKey(perform action: @escaping () -> Void) -> some View {
        background {
            Button("") { if EscapeKey.isPress(NSApp.currentEvent) { action() } }
                .keyboardShortcut(.cancelAction).buttonStyle(.plain)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
