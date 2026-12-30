import AppKit
import SwiftUI
import SkybridgeCore

@MainActor @Observable
final class DesktopSession {
    static let shared = DesktopSession()
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var bar: NSPanel?
    @ObservationIgnored private let tiler = WindowTiler()
    let silo = Silo()
    var issue: String?
    var arranged = false
    var expanded: String?
    /// The settings open from the grid's header, so this counts only while the grid shows.
    var showsSettings = false
    var stackView: SourceStack?
    /// The person's order of the windows, by source, for the grid and the Stack.
    var order: [String] = []
    /// The person turned the Stack on and has not turned it off. It is hidden while they are
    /// inside Skybridge and comes back when they go to another app.
    var stackOn = false {
        didSet { if oldValue, !stackOn { releaseStackSpace() } }
    }
    @ObservationIgnored let stackSpace = StackSpace()
    /// The app the person last used other than Skybridge.
    @ObservationIgnored private var lastApp: NSRunningApplication?
    @ObservationIgnored private var appObserver: NSObjectProtocol?

    /// Pressing on the Stack makes Skybridge the active app. After a drag the person is still
    /// working in the app they came from, so it gets the keyboard back.
    func returnFocus() {
        guard stackView != nil, NSApp.isActive, let lastApp, !lastApp.isTerminated else { return }
        Foreground.bring(lastApp)
    }

    private func followApps() {
        guard appObserver == nil else { return }
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated { self?.lastApp = app }
        }
    }
    @ObservationIgnored private var stackWidth = StackLayout.width
    @ObservationIgnored private var stackKeeper: Task<Void, Never>?

    /// Keeps the Stack in its section and other windows out of it, while it is showing.
    private func keepStackSpace() {
        stackKeeper?.cancel()
        stackKeeper = Task { [weak self] in
            var first = true
            while !Task.isCancelled {
                guard let self, let window = self.window, self.stackView != nil else { return }
                var again = false
                if window.isVisible, window.isOnActiveSpace, !self.screenAway, !NSApp.isHidden,
                   !window.inLiveResize, NSEvent.pressedMouseButtons == 0,
                   let screen = window.screen, let primary = NSScreen.screens.first {
                    let area = self.clearArea(of: screen)
                    self.stackWidth = window.frame.width
                    let column = StackLayout.column(in: area, width: self.stackWidth)
                    if !TileGrid.matches(window.frame, column) { window.setFrame(column, display: true) }
                    self.stackFrame = column
                    let height = primary.frame.height
                    again = self.stackSpace.look(
                        space: StackLayout.flip(StackLayout.remainder(of: area, column: column), primaryHeight: height),
                        display: StackLayout.flip(screen.frame, primaryHeight: height), settled: first)
                }
                // The first round moves what is there already; later ones wait for windows to rest.
                if !again { first = false }
                try? await Task.sleep(for: .milliseconds(again ? 10 : 250))
            }
        }
    }

    private func releaseStackSpace() {
        stackKeeper?.cancel()
        stackKeeper = nil
        stackSpace.release()
        confirmStackSpace()
    }

    /// Checks twice, shortly after windows were put back, that they stayed there.
    func confirmStackSpace() {
        Task { [weak self] in
            var failed = 0
            for _ in 0..<2 {
                try? await Task.sleep(for: StackSpace.settling)
                failed = self?.stackSpace.confirm() ?? 0
            }
            self?.reportNotPutBack(failed)
        }
    }

    private func reportNotPutBack(_ failed: Int) {
        if failed > 0 { issue = failed == 1 ? "One window could not be put back." : "\(failed) windows could not be put back." }
    }
    var presenting: Bool { bars.hidden }
    /// True from lock, sleep or a user switch until the person is back. Previews that
    /// start by default must not start while nobody is looking.
    var screenAway = false
    private var bars = GridBars()

    /// Just short of solid, by less than one step of colour. A solid grid counts as covering
    /// every window below it: macOS may then stop sending their pictures, and many apps, such as
    /// Clock, stop drawing.
    static let gridAlpha: CGFloat = 0.999

    func install(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        followApps()
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = true
        }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = Self.gridAlpha
        window.isMovable = false
        window.isRestorable = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenNone]
        for change in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(gridMoved), name: change, object: window)
        }
        show()
    }

    @ObservationIgnored private var pickerReturn: Task<Void, Never>?

    private(set) var awaitingPickerFocus = false

    func finishPickerActivation() {
        guard awaitingPickerFocus, presenting, NSApp.isActive, let window,
              let screen = window.screen, !NSApp.isHidden else { return }
        awaitingPickerFocus = false
        window.setFrame(gridFrame(on: screen), display: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func protectPickerToolbar(_ window: NSWindow) {
        guard !NSApp.isActive, let screen = window.screen else { return }
        awaitingPickerFocus = true
        if window.frame != screen.visibleFrame {
            window.setFrame(screen.visibleFrame, display: true)
        }
    }

    func returnFromPicker(_ source: WindowBinding?) {
        show()
        guard let source, let window, let id = CGWindowID(exactly: window.windowNumber) else { return }
        let check = PickerReturn(source: source, gridID: id,
                                 skybridgePID: ProcessInfo.processInfo.processIdentifier)
        // Activation is cooperative. Order our normal-level window independently,
        // then catch a late raise by the picker without pinning the grid on top.
        // Until Skybridge owns the menu bar, its presentation options may
        // have no effect. Keep the toolbar clear of the Dock in the meantime.
        protectPickerToolbar(window)
        window.orderFrontRegardless()
        let initialPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        pickerReturn = Task { @MainActor [weak self, weak window] in
            var handoff = PickerReturn.Activation(initialPID: initialPID)
            let start = ContinuousClock.now
            let began = ProcessInfo.processInfo.systemUptime
            let tracing = Developer.setting("SKYBRIDGE_PICKER_QA") == "1"
            for delay in [50, 100, 150, 250, 350, 300] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard !Task.isCancelled, let self, let window, self.window === window,
                      self.presenting, self.stackView == nil, window.isVisible,
                      !NSApp.isHidden, NSApp.modalWindow == nil, window.attachedSheet == nil else { return }
                let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
                let action = check.check(window, frontPID: pid)
                if tracing {
                    let front = pid == check.skybridgePID ? "grid" : pid == source.processID ? "source" : pid == nil ? "none" : "other"
                    print("Picker return", start.duration(to: .now), action, front,
                          "active", NSApp.isActive, "key", window.isKeyWindow)
                }
                self.protectPickerToolbar(window)
                if delay == 100 {
                    // Only elapsed times, never event contents or a global input hook.
                    let elapsed = ProcessInfo.processInfo.systemUptime - began
                    let userActed = [CGEventType.leftMouseDown, .rightMouseDown, .keyDown].contains {
                        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < elapsed
                    }
                    if elapsed < 0.5, handoff.shouldReopen(frontPID: pid, active: NSApp.isActive,
                                                          userActed: userActed),
                       Bundle.main.bundleURL.pathExtension == "app" {
                        let config = NSWorkspace.OpenConfiguration()
                        config.createsNewApplicationInstance = false
                        config.activates = true
                        config.promptsUserIfNeeded = false
                        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { app, error in
                            if tracing { print("Picker foreground request", app != nil && error == nil) }
                        }
                    }
                }
                switch action {
                case .yieldFocus, .wait: continue
                case .ready: self.finishPickerActivation()
                case .raise:
                    if !NSApp.isActive { Foreground.bringSkybridge() }
                    window.makeKeyAndOrderFront(nil)
                    window.orderFrontRegardless()
                }
            }
        }
    }

    @ObservationIgnored private var stackFrame: CGRect?

    func show() {
        // Not when this window holds the Stack: its cards must not flash across the display.
        let ready = stackView == nil
        awaitingPickerFocus = false
        pickerReturn?.cancel()
        if stackView != nil, let window { stackFrame = window.frame }
        stackView = nil
        // Windows keep their places while the Stack is only hidden.
        stackKeeper?.cancel()
        window?.level = .normal
        window?.isMovableByWindowBackground = false
        window?.isMovable = false
        // Only Stack is resizable. The grid always fills the screen.
        window?.styleMask.remove(.resizable)
        returnPanel?.close()
        returnPanel = nil
        guard let window, let screen = NSScreen.main ?? window.screen else { return }
        // The switcher floats above every window, the grid included, so it goes first.
        silo.hideSwitcher()
        if !presenting {
            bars.willHide(from: NSApp.presentationOptions)
            // Coming back soon after leaving, macOS can still report the bars as hidden.
            // A larger area on the same display is that late answer, so keep the first one.
            if desktopArea.map({ $0.display != screen.frame || !screen.visibleFrame.contains($0.visible) }) ?? true {
                desktopArea = (screen.frame, screen.visibleFrame)
            }
        }
        // Activation takes macOS a moment. Put the grid on top now instead of after it.
        PerfBench.time("show.order") {
            let frame = gridFrame(on: screen)
            if window.frame != frame { window.setFrame(frame, display: true) }
            window.orderFrontRegardless()
            // macOS shows a window that was put in front only once everything changed in this
            // turn is laid out. The grid as it was is right already, so show it now.
            if ready { CATransaction.flush() }
        }
        PerfBench.time("show.activate") {
            Foreground.bringSkybridge()
            NSApp.presentationOptions = DockChoice.bars(alwaysShows: DockChoice.shared.alwaysShows)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(nil)
        }
        fitGrid()
        // The grid covers the display again, so windows go back out of sight.
        if let problem = PerfBench.time("show.siloEnd", { silo.end() }) { issue = problem }
    }

    /// Shows the settings, coming back to the grid first if something else is in front.
    func openSettings() {
        guard window?.attachedSheet == nil else { return }
        if !presenting || stackView != nil || silo.active { show() }
        showsSettings = true
    }

    /// The part of the grid's window that the Dock covers when it stays in view.
    private(set) var dockInsets = EdgeInsets()

    /// The grid's place on this display. Also notes the room its content leaves for the Dock.
    private func gridFrame(on screen: NSScreen) -> CGRect {
        let grid = DesktopArea.grid(display: screen.frame, clear: clearArea(of: screen),
                                    showsDock: DockChoice.shared.alwaysShows)
        if grid.insets != dockInsets { dockInsets = grid.insets }
        return grid.frame
    }

    /// Applies a change of the Dock setting, or of the Dock itself, to a grid that is open.
    func fitDock() {
        guard presenting, stackView == nil, let window, let screen = window.screen else { return }
        NSApp.presentationOptions = DockChoice.bars(alwaysShows: DockChoice.shared.alwaysShows)
        window.setFrame(gridFrame(on: screen), display: true)
        fitGrid()
    }

    @ObservationIgnored private var fitting: Task<Void, Never>?

    /// macOS can shorten the grid to end above a Dock that is in view. Put it back, so the
    /// desktop never shows behind the Dock.
    @objc private func gridMoved() {
        guard DockChoice.shared.alwaysShows, fitting == nil, presenting, stackView == nil, !arranged,
              !silo.active, !awaitingPickerFocus, let window, let screen = window.screen,
              window.frame != gridFrame(on: screen) else { return }
        fitGrid()
    }

    /// While the menu bar still shows, macOS moves a window that covers the display down below
    /// it, and leaves it there once the bar has hidden. Fill the display again until it stays.
    private func fitGrid() {
        fitting?.cancel()
        fitting = Task { [weak self] in
            defer { if !Task.isCancelled { self?.fitting = nil } }
            await GridFit.settle {
                guard let self, let window = self.window, let screen = window.screen, self.presenting,
                      self.stackView == nil, !self.arranged, !self.silo.active, !self.awaitingPickerFocus,
                      !NSApp.isHidden else { return nil }
                // SwiftUI makes the window resizable again after launch, and macOS keeps a
                // resizable window from running on behind a Dock that is in view.
                if window.styleMask.contains(.resizable) { window.styleMask.remove(.resizable) }
                return (window.frame, self.gridFrame(on: screen))
            } set: { self?.window?.setFrame($0, display: true) }
        }
    }

    /// The display and the part clear of the menu bar and Dock, measured before the grid
    /// hides both. They are back while a window is on the stage, but macOS reports it late.
    @ObservationIgnored private var desktopArea: (display: CGRect, visible: CGRect)?

    private func clearArea(of screen: NSScreen) -> CGRect {
        DesktopArea.clear(display: screen.frame, reported: screen.visibleFrame, measured: desktopArea)
    }

    /// The Dock and menu bar coming back also count as a screen change. Only a different
    /// display means the stage no longer fits.
    func screensChanged() {
        if silo.active {
            if let area = desktopArea, NSScreen.screens.contains(where: { $0.frame == area.display }) { return }
            show()
        } else if NSApp.isActive && presenting && !arranged {
            // The Dock setting changes the bars while the settings are open. Leave them open.
            if showsSettings { fitDock() } else { show() }
        }
    }

    /// Shows one real window alone on a Skybridge backdrop, with `rail` beside it.
    func work<Rail: View>(on source: Source, members: @escaping () -> [Source],
                          @ViewBuilder rail: @escaping () -> Rail) throws {
        guard let screen = window?.screen ?? NSScreen.main else { throw TileFailure("No display found.") }
        try silo.enter(source, on: screen, visible: clearArea(of: screen),
                       surface: SiloPanels(silo: silo, rail: rail), members: members)
        // Only now, with the backdrop up, so the desktop never shows in between.
        PerfBench.time("silo.leaveGrid") {
            leave()
            returnPanel?.close()
            returnPanel = nil
            window?.orderBack(nil)
        }
    }

    func leave() {
        showsSettings = false
        awaitingPickerFocus = false
        pickerReturn?.cancel()
        pickerReturn = nil
        fitting?.cancel()
        fitting = nil
        if let before = bars.finish() { NSApp.presentationOptions = before }
    }

    @ObservationIgnored private var returnPanel: NSPanel?
    /// True while the "Back to Skybridge" button floats over the desktop.
    var offeringReturn: Bool { returnPanel != nil }

    /// Only for someone who has left Skybridge. A slow open can finish after the person is
    /// back on the grid or in another window on the stage, and must not pull them out.
    func offerReturn(on screen: NSScreen?, stack: SourceStack? = nil) {
        guard let screen, !arranged, !presenting, !silo.active else { return }
        // macOS reports the menu bar and Dock as hidden for a moment after the grid.
        let bounds = clearArea(of: screen)
        if let stack, let window {
            // Keep the size and place the person gave the Stack, for the whole session.
            if stackView != nil { stackFrame = window.frame }
            stackView = stack
            window.level = .floating
            // With Accessibility the Stack has its own section. Without it nothing can move
            // other windows, so it floats and the person can drag it out of the way.
            let fixed = stackSpace.isTrusted
            window.isMovable = !fixed
            window.isMovableByWindowBackground = !fixed
            window.styleMask.insert(.resizable)
            window.minSize = SourceStack.minimumSize
            let column = StackLayout.column(in: bounds, width: stackWidth)
            let frame = fixed ? column : stackFrame.flatMap { $0.intersects(bounds) ? $0 : nil } ?? column
            window.setFrame(frame, display: true)
            stackFrame = frame
            window.orderFrontRegardless()
            if fixed { keepStackSpace() }
            return
        }
        window?.orderBack(nil)
        returnPanel?.close()
        let button = NSPanel(contentRect: CGRect(x: bounds.maxX - 191, y: bounds.maxY - 60, width: 180, height: 46),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        button.isReleasedWhenClosed = false
        button.isMovableByWindowBackground = true
        button.isFloatingPanel = true
        button.hidesOnDeactivate = false
        button.level = .floating
        button.backgroundColor = .clear
        button.isOpaque = false
        button.contentView = FirstClickHostingView(rootView: Button {
            self.show()
        } label: {
            Label("Back to Skybridge", systemImage: "arrow.uturn.backward")
                .font(.headline).frame(width: 180, height: 46).contentShape(Capsule())
        }.buttonStyle(.plain).desktopGlass(Capsule()))
        button.orderFrontRegardless()
        returnPanel = button
    }

    func arrange(_ windows: [Source], focus: Bool) {
        guard !arranged, let screen = window?.screen else { return }
        issue = nil
        leave()
        window?.orderBack(nil)
        do {
            // The grid has only just closed, so macOS may still report the Dock as hidden.
            try tiler.arrange(windows, on: screen, visible: clearArea(of: screen), focus: focus)
        } catch {
            issue = error.localizedDescription
            show()
        }
        arranged = tiler.hasLayout
        if arranged {
            let bounds = clearArea(of: screen)
            let panel = NSPanel(contentRect: CGRect(x: bounds.midX - 168, y: bounds.maxY - 62,
                                                    width: 336, height: 52),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.contentView = FirstClickHostingView(rootView:
                HStack(spacing: 18) {
                    HStack(spacing: 8) { SkybridgeLogo(size: 28); Text("Skybridge").bold() }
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
        if !arranged { issue = nil; bar?.close(); bar = nil }
        show()
        return !arranged
    }

    func exit() {
        if Developer.setting("SKYBRIDGE_TRACE") == "1" {
            FileHandle.standardError.write(Data(("EXIT\n" + Thread.callStackSymbols.prefix(14).joined(separator: "\n") + "\n").utf8))
        }
        // First, so the pictures are gone even if a window cannot be put back.
        AppDelegate.store?.stopCaptureAndPurge()
        guard restore() else { return }
        silo.end()
        stackOn = false
        returnPanel?.close()
        returnPanel = nil
        stackView = nil
        AppDelegate.store?.stopCaptureAndPurge()
        leave()
        NSApp.hide(nil)
    }
}

enum DesktopArea {
    /// The part of a display clear of the menu bar and Dock. The Dock grows and shrinks as
    /// apps open and close, so the tighter of macOS's answer now and the one measured before
    /// the grid opened holds.
    static func clear(display: CGRect, reported: CGRect, measured: (display: CGRect, visible: CGRect)?) -> CGRect {
        guard let measured, measured.display == display else { return reported }
        return measured.visible.intersection(reported)
    }
}

extension DesktopArea {
    /// The grid's window, and the room its content leaves at the edges. With the Dock hidden
    /// it is the whole display. Otherwise it stops at the menu bar and runs on behind the
    /// Dock, so the background shows there and nothing else does.
    static func grid(display: CGRect, clear: CGRect, showsDock: Bool) -> (frame: CGRect, insets: EdgeInsets) {
        guard showsDock else { return (display, EdgeInsets()) }
        let frame = CGRect(x: display.minX, y: display.minY, width: display.width, height: clear.maxY - display.minY)
        return (frame, EdgeInsets(top: 0, leading: clear.minX - frame.minX, bottom: clear.minY - frame.minY,
                                  trailing: frame.maxX - clear.maxX))
    }
}

enum GridFit {
    /// Looks often at first, because the menu bar usually hides within a few frames, then for
    /// about two seconds in case macOS is slow or moves the window once more.
    static let looks: [Duration] = Array(repeating: .milliseconds(16), count: 20)
        + Array(repeating: .milliseconds(100), count: 17)

    /// `read` returns the window's frame and the wanted one, or nil once the grid is gone.
    @MainActor static func settle(looks: [Duration] = looks, read: () -> (now: CGRect, wanted: CGRect)?,
                                  set: (CGRect) -> Void) async {
        for look in looks {
            do { try await Task.sleep(for: look) } catch { return }
            guard let frame = read() else { return }
            if frame.now != frame.wanted { set(frame.wanted) }
        }
    }
}

/// What the menu bar and Dock were before the grid hid them.
struct GridBars {
    private var before: NSApplication.PresentationOptions?
    var hidden: Bool { before != nil }

    mutating func willHide(from current: NSApplication.PresentationOptions) { before = current }

    /// The value to put back. The grid counts as closed before the caller applies it: macOS
    /// reports the bars coming back as a screen change while they are being set, and an open
    /// grid answers a screen change by hiding them again.
    mutating func finish() -> NSApplication.PresentationOptions? {
        defer { before = nil }
        return before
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

/// The floating bars sit over other apps while Skybridge is not the active app. Without
/// this, a click there can be swallowed as the click that only wakes the window.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
