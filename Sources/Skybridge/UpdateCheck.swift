import AppKit
import SwiftUI

/// Asks GitHub which Skybridge release is newest and offers its download page.
/// This is the app's only network request. It runs when the person chooses it, or once
/// a day after they switch that on. Nothing is downloaded or installed from here.
@MainActor @Observable
final class UpdateCheck {
    enum Outcome: Equatable {
        case newer(String), current, unpublished, failed
    }

    static let shared = UpdateCheck()
    static let latest = URL(string: "https://api.github.com/repos/rthomas24/skybridge/releases/latest")!
    /// Fixed here, never taken from the response.
    static let page = URL(string: "https://github.com/rthomas24/skybridge/releases/latest")!
    static let automaticKey = "updates.checksDaily"
    private static let checkedKey = "updates.lastCheck"
    private static let announcedKey = "updates.lastAnnounced"

    typealias Fetch = (URL) async throws -> (status: Int, body: Data)
    private let fetch: Fetch
    private let defaults: UserDefaults
    let installed: String
    private(set) var available: String?
    private(set) var checking = false

    init(installed: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
         defaults: UserDefaults = .standard, fetch: @escaping Fetch = UpdateCheck.request) {
        self.installed = installed
        self.defaults = defaults
        self.fetch = fetch
    }

    var title: String { available.map { "Update to \($0)…" } ?? "Check for Updates…" }

    func check() async -> Outcome {
        checking = true
        defer { checking = false }
        guard let answer = try? await fetch(Self.latest) else { return .failed }
        let outcome = Self.outcome(status: answer.status, body: answer.body, installed: installed)
        switch outcome {
        case .newer(let version): available = version
        case .current, .unpublished: available = nil
        case .failed: break
        }
        return outcome
    }

    /// The daily check. Off until the person turns it on, and quiet unless there is a
    /// version it has not mentioned before.
    func checkIfDue(now: Date = .now) async -> String? {
        guard defaults.bool(forKey: Self.automaticKey), !checking else { return nil }
        if let last = defaults.object(forKey: Self.checkedKey) as? Date,
           (0..<86_400).contains(now.timeIntervalSince(last)) { return nil }
        defaults.set(now, forKey: Self.checkedKey)
        guard case .newer(let version) = await check(),
              defaults.string(forKey: Self.announcedKey) != version else { return nil }
        defaults.set(version, forKey: Self.announcedKey)
        return version
    }

    nonisolated static func outcome(status: Int, body: Data, installed: String) -> Outcome {
        struct Release: Decodable { let tag_name: String }
        if status == 404 { return .unpublished }
        guard status == 200, let release = try? JSONDecoder().decode(Release.self, from: body),
              let new = numbers(release.tag_name), let old = numbers(installed) else { return .failed }
        return old.lexicographicallyPrecedes(new)
            ? .newer(new.map(String.init).joined(separator: ".")) : .current
    }

    /// "v0.2.0" or "0.2" as three numbers. Anything else is not a version we publish.
    nonisolated static func numbers(_ version: String) -> [Int]? {
        let text = version.hasPrefix("v") ? String(version.dropFirst()) : version
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let values = parts.compactMap { part in
            part.allSatisfy { $0.isASCII && $0.isNumber } ? Int(part) : nil
        }
        guard (1...3).contains(parts.count), values.count == parts.count else { return nil }
        return values + Array(repeating: 0, count: 3 - values.count)
    }

    nonisolated static func request(_ url: URL) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // No cookies, cache or stored credentials.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (body, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, body)
    }

    // MARK: What the person sees

    func checkNow() {
        guard !checking else { return }
        Task { present(await check()) }
    }

    /// Looks hourly whether the daily check is due.
    func runDaily() async {
        while !Task.isCancelled {
            if let version = await checkIfDue() { present(.newer(version)) }
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    private func present(_ outcome: Outcome) {
        let alert = NSAlert()
        switch outcome {
        case .newer(let version):
            alert.messageText = "Skybridge \(version) is available"
            alert.informativeText = "You have \(installed). Download the disk image, quit Skybridge, then drag the "
                + "new version into Applications and choose Replace. Your settings and permissions stay."
            alert.addButton(withTitle: "Open Download Page")
            alert.addButton(withTitle: "Later")
        case .current:
            alert.messageText = "Skybridge is up to date"
            alert.informativeText = "You have \(installed), the newest version."
        case .unpublished:
            alert.messageText = "No download has been published yet"
            alert.informativeText = "You have \(installed)."
        case .failed:
            alert.messageText = "Couldn’t check for updates"
            alert.informativeText = "Check your internet connection and try again."
        }
        NSApp.activate()
        let answer = alert.runModal()
        if case .newer = outcome, answer == .alertFirstButtonReturn {
            DesktopSession.shared.exit() // Skybridge covers the screen, so step aside for the browser.
            NSWorkspace.shared.open(Self.page)
        }
    }
}

struct UpdateCommands: Commands {
    @AppStorage(UpdateCheck.automaticKey) private var daily = false

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button(UpdateCheck.shared.title) { UpdateCheck.shared.checkNow() }
                .disabled(UpdateCheck.shared.checking)
            Toggle("Check for Updates Daily", isOn: $daily)
        }
    }
}
