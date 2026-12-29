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
            // Closing the grid would leave the menu bar icon with nothing to open.
            CommandGroup(replacing: .saveItem) {
                Button("Close") {
                    if let key = NSApp.keyWindow, key !== DesktopSession.shared.window {
                        key.performClose(nil)
                    } else {
                        DesktopSession.shared.exit()
                    }
                }
                .keyboardShortcut("w")
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { DesktopSession.shared.openSettings() }
                    .keyboardShortcut(",")
            }
            // Minimizing would leave an empty screen and a picture of the grid in the Dock.
            CommandGroup(replacing: .windowSize) {}
            // Skybridge has no menus on screen. These are here for their shortcuts, which work
            // while it is in front. Every command is also behind the menu bar icon.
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
        if let map = MapFeature.model(for: store) { WatchTiles.shared.attach(to: store, map: map) }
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
    private static var unlocking: Task<Void, Never>?

    /// Any app can send the "unlocked" message, so macOS itself is asked. It can be a moment
    /// behind the real message, so this keeps asking until the screen is open.
    static func unlockWhenTrue() {
        unlocking?.cancel()
        unlocking = Task { @MainActor in
            while isLocked(CGSessionCopyCurrentDictionary() as? [String: Any]) {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            screenLocked = false
            DesktopSession.shared.screenAway = false
        }
    }

    nonisolated static func isLocked(_ session: [String: Any]?) -> Bool {
        (session?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
    }
    private var observers: [NSObjectProtocol] = []
    private var statusItem: NSStatusItem?

    /// One click on the menu bar icon goes straight into Skybridge. The other commands
    /// sit behind a right-click or Control-click.
    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { return }
        button.image = MenuBarIcon.image()
        button.target = self
        button.action = #selector(statusItemClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        // A count beside the icon shows that something needs attention even while
        // Skybridge is off screen.
        Attention.shared.changed = { [weak self] count in
            self?.attention = count
            self?.labelStatusItem()
        }
        Updates.shared.waitingChanged = { [weak self] in self?.labelStatusItem() }
        labelStatusItem()
    }

    private var attention = 0

    private func labelStatusItem() {
        guard let button = statusItem?.button else { return }
        let label = StatusItemLabel(attention: attention, update: Updates.shared.waiting)
        button.title = label.title
        button.imagePosition = label.title.isEmpty ? .imageOnly : .imageLeading
        button.toolTip = label.toolTip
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
            menu.addItem(withTitle: "About Skybridge", action: #selector(showAbout), keyEquivalent: "").target = self
            if Updates.shared.isConfigured {
                let title = Updates.shared.waiting.map { "Update to Skybridge \($0)…" } ?? "Check for Updates…"
                let update = menu.addItem(withTitle: title, action: #selector(checkForUpdates), keyEquivalent: "")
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
    @objc private func showAbout() {
        Foreground.bringSkybridge()
        NSApp.orderFrontStandardAboutPanel(nil)
    }
    @objc private func checkForUpdates() { Updates.shared.check() }
    @objc private func returnToMac() { DesktopSession.shared.exit() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Only the menu bar icon: no Dock icon and no place in Command-Tab. The app bundle says
        // so too (LSUIElement), so no Dock icon flashes at launch. This covers `swift run`.
        NSApp.setActivationPolicy(.accessory)
        Foreground.bringSkybridge()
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
                AppDelegate.unlocking?.cancel()
                AppDelegate.screenLocked = true
                DesktopSession.shared.screenAway = true
                AppDelegate.store?.stopCaptureAndPurge()
            }
        })
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                AppDelegate.unlockWhenTrue()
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

    /// Without a Dock icon, macOS also counts the menu bar icon's own menu as a last window.
    /// Closing it after Return to Mac would quit Skybridge and take the icon away.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// What the menu bar icon says beside itself and on hover.
struct StatusItemLabel: Equatable {
    let title: String
    let toolTip: String

    init(attention: Int, update: String?) {
        title = (attention > 0 ? " \(attention)" : "") + (update == nil ? "" : " ↑")
        let alerts = attention == 0 ? nil : attention == 1 ? "1 needs attention." : "\(attention) need attention."
        let news = update.map { "Skybridge \($0) is available. Right-click to update." }
        let notes = [alerts, news].compactMap { $0 }
        toolTip = notes.isEmpty ? "Click to turn Skybridge on or off. Right-click for more."
            : (notes + ["Click to open Skybridge."]).joined(separator: " ")
    }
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
