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
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []
    @ObservationIgnored private let reminder = UpdateReminder()
    private(set) var canCheck = false
    /// The version of an update found in the background that the person has not seen yet.
    private(set) var waiting: String? {
        didSet { if waiting != oldValue { waitingChanged() } }
    }
    @ObservationIgnored var waitingChanged: () -> Void = {}
    private var automatic = false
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
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: reminder)
        self.controller = controller
        watching = [
            controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.canCheck = updater.canCheckForUpdates }
            },
            controller.updater.observe(\.automaticallyChecksForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.automatic = updater.automaticallyChecksForUpdates }
            },
        ]
    }

    func check() {
        Foreground.bringSkybridge()
        controller?.checkForUpdates(nil)
    }

    var checksAutomatically: Bool {
        get { automatic }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    func found(_ version: String) { waiting = version }
    func seen() { waiting = nil }
}

/// An app without a Dock icon has no icon to bounce, and Sparkle would open its window behind
/// everything else. An update found in the background is marked on the menu bar icon instead.
@MainActor
private final class UpdateReminder: NSObject, @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if !handleShowingUpdate { Updates.shared.found(update.displayVersionString) }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) { Updates.shared.seen() }
    func standardUserDriverWillFinishUpdateSession() { Updates.shared.seen() }
}
