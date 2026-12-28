import AppKit
import Sparkle
import SwiftUI

/// One-click updates through Sparkle. Only a packaged release carries the feed address
/// and the public key that updates must be signed with; without both, nothing starts and
/// no network request is made. Sparkle asks before it checks by itself.
@MainActor @Observable
final class Updates {
    static let shared = Updates()

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var watching: NSKeyValueObservation?
    private(set) var canCheck = false
    let isConfigured: Bool

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        isConfigured = Self.isConfigured(info)
    }

    nonisolated static func isConfigured(_ info: [String: Any]) -> Bool {
        guard let feed = info["SUFeedURL"] as? String, URL(string: feed)?.scheme == "https",
              let key = info["SUPublicEDKey"] as? String else { return false }
        return Data(base64Encoded: key)?.count == 32
    }

    func start() {
        guard isConfigured, controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        watching = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { updater, _ in
            MainActor.assumeIsolated { Updates.shared.canCheck = updater.canCheckForUpdates }
        }
    }

    func check() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    var checksAutomatically: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }
}

struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if Updates.shared.isConfigured {
                Button("Check for Updates…") { Updates.shared.check() }
                    .disabled(!Updates.shared.canCheck)
                Toggle("Check for Updates Automatically", isOn: Binding(
                    get: { Updates.shared.checksAutomatically },
                    set: { Updates.shared.checksAutomatically = $0 }))
            }
        }
    }
}
