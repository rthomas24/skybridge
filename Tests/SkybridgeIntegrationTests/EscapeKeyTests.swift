import AppKit
import SwiftUI
import Testing
@testable import Skybridge

/// Sends the key to a window of the test itself that is never put on screen.
@MainActor @Suite struct EscapeKeyTests {
    private final class Count { var value = 0 }

    private func presses<Content: View>(focus: Bool = false, @ViewBuilder _ content: (Count) -> Content) throws -> Int {
        _ = NSApplication.shared
        let count = Count()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: content(count).frame(width: 300, height: 200))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        // As the grid does when it opens: nothing in the window has the focus.
        window.makeFirstResponder(nil)
        if focus {
            func field(_ view: NSView) -> NSTextField? {
                (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? view.subviews.lazy.compactMap(field).first
            }
            let found: NSTextField = try #require(field(host))
            #expect(window.makeFirstResponder(found) && found.currentEditor() != nil)
        }
        let key = try key(repeating: false, in: window)
        if !window.performKeyEquivalent(with: key) { window.sendEvent(key) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        return count.value
    }

    private func key(repeating: Bool, in window: NSWindow? = nil) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window?.windowNumber ?? 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: repeating, keyCode: 53))
    }

    @Test func escapeWorksWithNothingInFocus() throws {
        #expect(try presses { count in Text("Grid").onEscapeKey { count.value += 1 } } == 1)
    }

    @Test func escapeCountsOnceWhileTypingInAField() throws {
        #expect(try presses(focus: true) { count in
            TextField("Find", text: .constant("")).onEscapeKey { count.value += 1 }
        } == 1)
    }

    /// Holding the key must not close a card and then also leave Skybridge.
    @Test func aHeldKeyIsNotASecondPress() throws {
        #expect(EscapeKey.isPress(try key(repeating: false)))
        #expect(!EscapeKey.isPress(try key(repeating: true)))
        #expect(EscapeKey.isPress(nil))
    }
}
