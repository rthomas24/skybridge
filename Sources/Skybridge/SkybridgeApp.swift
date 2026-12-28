import AppKit
import SkybridgeCore
import SkybridgeLenses
import SkybridgeMap
import SkybridgeNavigation
import SwiftUI

@main
struct SkybridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = Composition.makeStore()

    var body: some Scene {
        Window("Skybridge", id: "workspace") {
            RootView(store: store)
                .frame(minWidth: 200, minHeight: 116)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { DesktopSession.shared.openSettings() }
                    .keyboardShortcut(",")
            }
            UpdateCommands()
            CommandMenu("Desktop") {
                Button("Show Skybridge") { DesktopSession.shared.show() }
                    .keyboardShortcut("0")
                Button("Restore windows") { DesktopSession.shared.restore() }
                    .disabled(!DesktopSession.shared.arranged)
                Button("Return to Mac") { DesktopSession.shared.exit() }
                    .keyboardShortcut(".", modifiers: [.command, .shift])
                Divider()
                Picker("Color scheme", selection: Bindable(BackdropChoice.shared).current) {
                    ForEach(DesktopBackdrop.allCases) { Text($0.name).tag($0) }
                }
            }
        }
    }
}

/// The composition root: the one place that knows about every feature.
@MainActor
enum Composition {
    /// The desktop previews every window by default, including password managers and
    /// private messaging. The core's exclusion list stays available but starts empty here,
    /// also when an older saved workspace carried the earlier default list.
    static func desktopPolicy(_ saved: PrivacyPolicy) -> PrivacyPolicy {
        var policy = saved
        policy.excludedBundleIDs = []
        return policy
    }

    static func makeStore() -> WorkspaceStore {
        let store = WorkspaceStore()
        store.services.persistence = JSONWorkspaceStore(fileURL: JSONWorkspaceStore.defaultURL())
        // The desktop finds windows afresh on every launch. Keeping them on disk would only
        // leave a growing record of which apps and windows had been open.
        store.persistsSources = false
        do {
            try store.loadSaved()
        } catch {
            // A damaged file must not block launch; start empty and leave the file alone
            // for the entire session.
            NSLog("Skybridge: could not read saved workspace: \(error.localizedDescription)")
        }
        store.privacy = desktopPolicy(store.privacy)
        MapFeature.install(into: store, discovery: OpenWindowDiscovery())
        LensesFeature.install(into: store)
        NavigationFeature.install(into: store)
        AppDelegate.store = store
        return store
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var store: WorkspaceStore?
    static var screenLocked = false
    private var observers: [NSObjectProtocol] = []
    private var statusItem: NSStatusItem?

    /// One click on the menu bar icon goes straight into Skybridge. The other commands
    /// sit behind a right-click or Control-click.
    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { return }
        button.image = MenuBarIcon.image()
        button.toolTip = "Click to turn Skybridge on or off. Right-click for more."
        button.target = self
        button.action = #selector(statusItemClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        // A count beside the icon shows that something needs attention even while
        // Skybridge is off screen.
        Attention.shared.changed = { [weak self] count in
            guard let button = self?.statusItem?.button else { return }
            button.title = count > 0 ? " \(count)" : ""
            button.imagePosition = count > 0 ? .imageLeading : .imageOnly
            button.toolTip = count > 0
                ? (count == 1 ? "1 needs attention." : "\(count) need attention.") + " Click to open Skybridge."
                : "Click to turn Skybridge on or off. Right-click for more."
        }
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        let session = DesktopSession.shared
        // "On" means the full desktop is what the person is looking at. From Stack, an
        // arrangement or another app, a click brings the desktop back instead.
        let on = session.presenting && !NSApp.isHidden && NSApp.isActive
            && session.stackView == nil && !session.arranged
        switch StatusItemClick.action(rightButton: event?.type == .rightMouseUp,
                                      control: event?.modifierFlags.contains(.control) ?? false,
                                      showing: on) {
        case .enter: enterSkybridge()
        case .leave: returnToMac()
        case .menu:
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.addItem(withTitle: "Turn Skybridge on", action: #selector(enterSkybridge), keyEquivalent: "").target = self
            let restore = menu.addItem(withTitle: "Restore windows", action: #selector(restoreWindows), keyEquivalent: "")
            restore.target = self
            restore.isEnabled = DesktopSession.shared.arranged
            menu.addItem(withTitle: "Turn Skybridge off and stop capture", action: #selector(returnToMac), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
            if Updates.shared.isConfigured {
                let update = menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
                update.target = self
                update.isEnabled = Updates.shared.canCheck
            }
            menu.addItem(withTitle: "Quit Skybridge", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        }
    }

    @objc private func enterSkybridge() {
        if NSApp.isHidden { NSApp.unhide(nil) }
        DesktopSession.shared.show()
        // Activation is cooperative, and macOS can leave another app in front. Put the
        // window on top anyway, then ask the system to bring the app forward.
        DesktopSession.shared.window?.orderFrontRegardless()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !NSApp.isActive, Bundle.main.bundleURL.pathExtension == "app" else { return }
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = false
            config.activates = true
            config.promptsUserIfNeeded = false
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in }
        }
    }
    private func skydiveStarted() {
        let session = DesktopSession.shared
        guard SkydiveOpening.opens(away: session.screenAway,
                                   gridInFront: session.presenting && !NSApp.isHidden && NSApp.isActive,
                                   onStage: session.silo.active, stacked: session.stackOn,
                                   arranged: session.arranged) else { return }
        enterSkybridge()
    }
    @objc private func openSettings() {
        enterSkybridge()
        DesktopSession.shared.openSettings()
    }
    @objc private func restoreWindows() { DesktopSession.shared.restore() }
    @objc private func checkForUpdates() { Updates.shared.check() }
    @objc private func returnToMac() { DesktopSession.shared.exit() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run) rather than from a bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        installStatusItem()
        // Windows that a crash left beside a Stack that is no longer there.
        DesktopSession.shared.stackSpace.recover()
        DesktopSession.shared.confirmStackSpace()
        Updates.shared.start()
        SkydiveWatch.shared.started = { [weak self] in self?.skydiveStarted() }
        // A benchmark run must not be interrupted.
        SkydiveWatch.shared.set(SkydiveChoice.shared.opens && PerfBench.shared == nil)

        // Imagery is cleared whenever the screen locks, the session switches or the Mac sleeps.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.willSleepNotification,
                     NSWorkspace.screensDidSleepNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    DesktopSession.shared.screenAway = true
                    AppDelegate.store?.stopCaptureAndPurge()
                }
            })
        }
        for name in [NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if !AppDelegate.screenLocked { DesktopSession.shared.screenAway = false }
                }
            })
        }
        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                AppDelegate.screenLocked = true
                DesktopSession.shared.screenAway = true
                AppDelegate.store?.stopCaptureAndPurge()
            }
        })
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                AppDelegate.screenLocked = false
                DesktopSession.shared.screenAway = false
            }
        })
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if DesktopSession.shared.awaitingPickerFocus {
            DesktopSession.shared.finishPickerActivation()
        } else {
            DesktopSession.shared.show()
        }
        return true
    }

    func applicationDidUnhide(_ notification: Notification) {
        DesktopSession.shared.show()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        DesktopSession.shared.screensChanged()
    }

    func applicationWillTerminate(_ notification: Notification) {
        DesktopSession.shared.restore()
        DesktopSession.shared.silo.end()
        if DesktopSession.shared.stackOn {
            DesktopSession.shared.stackOn = false
            // Nothing scheduled runs after this returns, so wait here.
            for _ in 0..<2 {
                Thread.sleep(forTimeInterval: 0.2)
                DesktopSession.shared.stackSpace.confirm()
            }
        }
        DesktopSession.shared.leave()
        AppDelegate.store?.stopCaptureAndPurge()
        // A benchmark run leaves the saved workspace as it found it.
        if PerfBench.shared == nil { try? AppDelegate.store?.save() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

enum StatusItemClick: Equatable {
    case enter, leave, menu
    /// A plain click is the on/off switch. The menu sits behind right-click or Control-click.
    static func action(rightButton: Bool, control: Bool, showing: Bool = false) -> Self {
        if rightButton || control { return .menu }
        return showing ? .leave : .enter
    }
}

/// The monochrome menu bar mark. A template image, so macOS tints it for light and dark
/// menu bars. Falls back to a system symbol when run outside the app bundle.
enum MenuBarIcon {
    static let resource = "SkybridgeTemplate"

    static func image(in bundle: Bundle = .main) -> NSImage? {
        if let mark = bundle.image(forResource: resource) {
            mark.isTemplate = true
            mark.size = NSSize(width: 20, height: 18)
            mark.accessibilityDescription = "Skybridge"
            return mark
        }
        return NSImage(systemSymbolName: "square.grid.2x2.fill", accessibilityDescription: "Skybridge")
    }
}

/// The app icon beside the name. Falls back like the menu bar mark outside the app bundle.
struct SkybridgeLogo: View {
    static let resource = "Skybridge"
    static var bundle = Bundle.main
    let size: CGFloat
    private static let image = bundle.image(forResource: resource)

    var body: some View {
        Group {
            if let image = Self.image {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Image(systemName: "square.grid.2x2.fill").resizable().padding(size * 0.2)
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}
