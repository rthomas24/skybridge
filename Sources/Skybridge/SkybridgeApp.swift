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
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1360, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Workspace") {
                ForEach(Array(WorkspaceView.allCases.enumerated()), id: \.element) { index, view in
                    Button(view.title) {
                        run(.show(view), control: "menu.\(view.rawValue)")
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
                Divider()
                Button("Back") { run(.back, control: "menu.back") }
                    .keyboardShortcut("[", modifiers: .command)
                Button("Recheck Target") { run(.recheckTarget, control: "menu.recheck") }
                    .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button("Hide Sources") { run(.hideSources, control: "menu.hide") }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Stop Skybridge Capture") { run(.stopCapture, control: "menu.stop") }
                    .keyboardShortcut(".", modifiers: [.command, .shift])
            }
        }
    }

    private func run(_ command: Command, control: String) {
        Task { await store.perform(command, origin: .chrome(control: control)) }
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
            // until the next successful save.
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

    func applicationWillTerminate(_ notification: Notification) {
        AppDelegate.store?.stopCaptureAndPurge()
        try? AppDelegate.store?.save()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
