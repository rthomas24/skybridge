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
                .frame(minWidth: 280, minHeight: 116)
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
        MenuBarExtra("Skybridge", systemImage: "square.grid.2x2.fill") {
            Button("Show Skybridge") { DesktopSession.shared.show() }
            Button("Restore windows") { DesktopSession.shared.restore() }
                .disabled(!DesktopSession.shared.arranged)
            Button("Return to Mac and stop capture") { DesktopSession.shared.exit() }
            Button("Quit Skybridge") { NSApp.terminate(nil) }
        }
    }
}

/// The composition root: the one place that knows about every feature.
@MainActor
enum Composition {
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
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run) rather than from a bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()

        // Imagery is cleared whenever the screen locks, the session switches or the Mac sleeps.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.willSleepNotification,
                     NSWorkspace.screensDidSleepNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AppDelegate.store?.stopCaptureAndPurge() }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppDelegate.store?.stopCaptureAndPurge() }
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
