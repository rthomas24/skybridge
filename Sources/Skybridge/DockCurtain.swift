import AppKit
import SwiftUI

/// Keeps the Dock out of sight while another app has focus inside Skybridge.
///
/// macOS hides the Dock for an app only while that app is in front, so it comes back as
/// soon as a window on the stage takes focus. Rather than change the person's Dock setting,
/// a strip of the backdrop lies over it and steps aside when the pointer reaches the edge
/// of the screen. Nothing is left to undo after a quit or a crash.
enum DockCurtainRule {
    /// How close to the screen edge counts as asking for the Dock.
    static let edge: CGFloat = 3
    /// Room above the Dock, so aiming at an icon does not close it.
    static let slack: CGFloat = 24

    /// The part of the display the Dock keeps for itself, or nil when it is hidden already
    /// or on another display. The top is the menu bar, which stays.
    static func area(display: CGRect, visible: CGRect) -> CGRect? {
        let bottom = visible.minY - display.minY
        let left = visible.minX - display.minX, right = display.maxX - visible.maxX
        let least: CGFloat = 10
        if bottom >= least { return CGRect(x: display.minX, y: display.minY, width: display.width, height: bottom) }
        let height = visible.maxY - display.minY
        if left >= least { return CGRect(x: display.minX, y: display.minY, width: left, height: height) }
        if right >= least { return CGRect(x: visible.maxX, y: display.minY, width: right, height: height) }
        return nil
    }

    static func shows(_ showing: Bool, pointer: CGPoint, area: CGRect, display: CGRect) -> Bool {
        if showing { return area.insetBy(dx: -slack, dy: -slack).contains(pointer) }
        guard area.insetBy(dx: -1, dy: -1).contains(pointer) else { return false }
        if area.width > area.height { return pointer.y <= display.minY + edge }
        return area.minX == display.minX ? pointer.x <= display.minX + edge : pointer.x >= display.maxX - edge
    }
}

@MainActor
final class DockCurtain {
    private let panel: NSPanel
    private let area: CGRect
    private let display: CGRect
    private var showing = false
    private var timer: Timer?

    init?(display: CGRect, visible: CGRect) {
        guard let area = DockCurtainRule.area(display: display, visible: visible) else { return nil }
        self.area = area
        self.display = display
        panel = NSPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Just above the Dock, below menus and system alerts.
        panel.level = NSWindow.Level(Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.animationBehavior = .none
        panel.hasShadow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.fullScreenNone, .ignoresCycle]
        // The same backdrop at full size, showing only this part, so no seam appears.
        panel.contentView = NSHostingView(rootView: Color.clear.overlay(alignment: .topLeading) {
            GlassDesktop().frame(width: display.width, height: display.height)
                .offset(x: display.minX - area.minX, y: area.maxY - display.maxY)
        }.clipped().preferredColorScheme(.dark).accessibilityHidden(true))
        panel.setFrame(area, display: true)
        panel.orderFrontRegardless()
        // The pointer's place needs no permission and is not an input event.
        let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func look() {
        let next = DockCurtainRule.shows(showing, pointer: NSEvent.mouseLocation, area: area, display: display)
        guard next != showing else { return }
        showing = next
        // Clicks go to the Dock as soon as it is asked for.
        panel.ignoresMouseEvents = next
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = next ? 0 : 1
        }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel.close()
    }
}
