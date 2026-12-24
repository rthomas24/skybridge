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
            CommandMenu("Desktop") {
                Button("Show Skybridge") { DesktopSession.shared.show() }
                    .keyboardShortcut("0")
                Button("Restore windows") { DesktopSession.shared.restore() }
                    .disabled(!DesktopSession.shared.arranged)
                Button("Return to Mac") { DesktopSession.shared.exit() }
                    .keyboardShortcut(".", modifiers: [.command, .shift])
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
        do {
            try store.loadSaved()
        } catch {
            // A damaged file must not block launch; start empty and leave the file alone
            // for the entire session.
            NSLog("Skybridge: could not read saved workspace: \(error.localizedDescription)")
        }
        store.privacy = desktopPolicy(store.privacy)
        MapFeature.install(into: store)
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
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = item.button else { return }
        button.image = MenuBarIcon.image()
        button.toolTip = "Show Skybridge. Right-click for more."
        button.target = self
        button.action = #selector(statusItemClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        switch StatusItemClick.action(rightButton: event?.type == .rightMouseUp,
                                      control: event?.modifierFlags.contains(.control) ?? false) {
        case .enter: enterSkybridge()
        case .menu:
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.addItem(withTitle: "Show Skybridge", action: #selector(enterSkybridge), keyEquivalent: "").target = self
            let restore = menu.addItem(withTitle: "Restore windows", action: #selector(restoreWindows), keyEquivalent: "")
            restore.target = self
            restore.isEnabled = DesktopSession.shared.arranged
            menu.addItem(withTitle: "Return to Mac and stop capture", action: #selector(returnToMac), keyEquivalent: "").target = self
            menu.addItem(.separator())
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
    @objc private func restoreWindows() { DesktopSession.shared.restore() }
    @objc private func returnToMac() { DesktopSession.shared.exit() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run) rather than from a bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        installStatusItem()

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
        if NSApp.isActive && DesktopSession.shared.presenting && !DesktopSession.shared.arranged { DesktopSession.shared.show() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        DesktopSession.shared.restore()
        DesktopSession.shared.leave()
        AppDelegate.store?.stopCaptureAndPurge()
        try? AppDelegate.store?.save()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

enum StatusItemClick: Equatable {
    case enter, menu
    static func action(rightButton: Bool, control: Bool) -> Self {
        rightButton || control ? .menu : .enter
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
