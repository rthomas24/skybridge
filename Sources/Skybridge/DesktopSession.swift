import AppKit
import SwiftUI
import SkybridgeCore

@MainActor @Observable
final class DesktopSession {
    static let shared = DesktopSession()
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var bar: NSPanel?
    @ObservationIgnored private let tiler = WindowTiler()
    var issue: String?
    var arranged = false
    var demo = false
    var expanded: String?
    private var original: NSApplication.PresentationOptions?

    func install(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = true
        }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovable = false
        window.isRestorable = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenNone]
        show()
    }

    func show() {
        guard let window, let screen = NSScreen.main ?? window.screen else { return }
        if original == nil { original = NSApp.presentationOptions }
        NSApp.activate()
        NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]
        window.setFrame(screen.frame, display: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
    }

    func leave() {
        if let original { NSApp.presentationOptions = original }
        original = nil
    }

    func arrange(_ windows: [Source]) {
        guard !arranged, let screen = window?.screen else { return }
        leave()
        window?.orderBack(nil)
        do {
            try tiler.arrange(windows, on: screen)
        } catch {
            issue = error.localizedDescription
            show()
        }
        arranged = tiler.hasLayout
        if arranged {
            let bounds = screen.visibleFrame
            let panel = NSPanel(contentRect: CGRect(x: bounds.midX - 168, y: bounds.maxY - 62,
                                                    width: 336, height: 52),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.contentView = NSHostingView(rootView:
                HStack(spacing: 18) {
                    Label("Skybridge", systemImage: "square.grid.2x2.fill").bold()
                    Button("Restore windows") { self.restore() }.controlSize(.large)
                }.frame(width: 336, height: 52).background(.regularMaterial, in: Capsule()))
            panel.orderFrontRegardless()
            bar = panel
        }
    }

    @discardableResult func restore() -> Bool {
        guard arranged else { return true }
        do { try tiler.restore() } catch { issue = error.localizedDescription }
        arranged = tiler.hasLayout
        if !arranged { bar?.close(); bar = nil }
        show()
        return !arranged
    }

    func exit() {
        guard restore() else { return }
        AppDelegate.store?.stopCaptureAndPurge()
        leave()
        NSApp.hide(nil)
    }
}

struct DesktopWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window { DesktopSession.shared.install(window) }
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
