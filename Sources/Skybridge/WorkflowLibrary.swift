import SkybridgeCore
import Foundation
import Observation

/// Saves the name of each workspace and, for each window in it, the app and macOS's number
/// for the window. Never a title or a picture. The numbers find the same window again while
/// its app stays open. After that only the app is known.
@Observable @MainActor final class WorkflowLibrary {
    struct App: Codable, Hashable {
        let bundleID: String
        let name: String
    }

    struct Window: Codable, Equatable {
        let app: App
        let process: Int32
        let window: UInt32
    }

    struct Entry: Identifiable, Codable {
        let id: UUID
        let name: String
        let count: Int
        /// Empty for a workspace from an earlier build, which kept only the name and count.
        var windows: [Window] = []
        private enum CodingKeys: CodingKey { case id, name, count, windows }

        init(id: UUID, name: String, count: Int) {
            self.id = id
            self.name = name
            self.count = count
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(UUID.self, forKey: .id)
            name = try values.decode(String.self, forKey: .name)
            count = try values.decode(Int.self, forKey: .count)
            windows = try values.decodeIfPresent([Window].self, forKey: .windows) ?? []
        }

        /// Each app once, in the order its first window was chosen.
        var apps: [App] {
            var seen = Set<String>()
            return windows.map(\.app).filter { seen.insert($0.bundleID).inserted }
        }
    }

    static let shared = WorkflowLibrary()
    private let defaults: UserDefaults
    private let key = "Skybridge.namedWorkspaces.v1"
    private(set) var entries: [Entry]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    func matching(_ name: String) -> Entry? {
        entries.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    /// The workspace that was saved with exactly these windows.
    func holding(_ windows: [WindowBinding]) -> Entry? {
        let wanted = Set(windows.map(\.window))
        guard !wanted.isEmpty else { return nil }
        return entries.first { entry in
            Set(entry.windows.map { WindowBinding(processID: $0.process, windowID: $0.window) }) == wanted
        }
    }

    /// The windows to show for a workspace: the same ones where they are still open, also
    /// minimized or on another display. An app with none of its own left, because it was
    /// closed and opened again, is shown with the windows it has now.
    func resolve(_ entry: Entry, in store: WorkspaceStore) -> [Source] {
        let same = same(entry, in: store)
        let kept = Set(same.compactMap { $0?.bundleID })
        var filled = Set<String>()
        return zip(entry.windows, same).flatMap { saved, source -> [Source] in
            if let source { return [source] }
            guard !kept.contains(saved.app.bundleID), filled.insert(saved.app.bundleID).inserted else { return [] }
            let windows = store.sources.filter { $0.bundleID == saved.app.bundleID && Self.isOpen($0, in: store) }
            let here = windows.filter { $0.availability == .available }
            return here.isEmpty ? windows : here
        }
    }

    /// Apps with nothing on screen for this workspace: not running, or without a visible
    /// window. macOS can also list a closed window for a while, off screen.
    func appsToOpen(_ entry: Entry, in store: WorkspaceStore) -> [App] {
        let here = Set(resolve(entry, in: store).filter { $0.availability == .available }.compactMap(\.bundleID))
        return entry.apps.filter { !here.contains($0.bundleID) && !store.privacy.isExcluded(bundleID: $0.bundleID) }
    }

    private func same(_ entry: Entry, in store: WorkspaceStore) -> [Source?] {
        entry.windows.map { saved in
            store.sources.first {
                $0.binding?.processID == saved.process && $0.binding?.windowID == saved.window
                    && $0.bundleID == saved.app.bundleID && Self.isOpen($0, in: store)
            }
        }
    }

    private static func isOpen(_ source: Source, in store: WorkspaceStore) -> Bool {
        guard source.binding != nil, !store.privacy.isExcluded(source) else { return false }
        switch source.availability {
        case .available, .notOnScreen, .paused: return true
        default: return false
        }
    }

    /// The name offered for a new workspace, so creating one never needs typing.
    var suggestedName: String {
        var number = 1
        while matching("Workspace \(number)") != nil { number += 1 }
        return "Workspace \(number)"
    }

    static func label(_ pending: Source, in store: WorkspaceStore) -> String {
        guard let current = store.source(pending.id), current.binding != nil,
              current.binding == pending.binding else { return "Window unavailable" }
        return WindowLabel.name(for: current, among: store.sources, policy: store.privacy, hidden: store.sourcesHidden)
    }

    /// Saves exactly these windows, as a new workspace or in place of `replacing`, which may
    /// also be given a new name. Nothing is saved if a window or the name is no longer right.
    @discardableResult
    func save(_ title: String, windows: [Source], in store: WorkspaceStore, replacing: Entry? = nil) -> Entry? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !windows.isEmpty, Set(windows.map(\.id)).count == windows.count else { return nil }
        if let same = matching(name), same.id != replacing?.id { return nil }
        if let replacing, !entries.contains(where: { $0.id == replacing.id }) { return nil }
        var entry = Entry(id: replacing?.id ?? UUID(), name: name, count: windows.count)
        for source in windows {
            guard let binding = source.binding, let bundleID = source.bundleID else { return nil }
            entry.windows.append(Window(app: App(bundleID: bundleID, name: source.appName),
                                        process: binding.processID, window: binding.windowID))
        }
        guard same(entry, in: store).allSatisfy({ $0 != nil }) else { return nil }
        let next = entries.filter { $0.id != entry.id } + [entry]
        return persist(next.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) ? entry : nil
    }

    func remove(_ id: UUID) {
        _ = persist(entries.filter { $0.id != id })
    }

    private func persist(_ next: [Entry]) -> Bool {
        guard let data = try? JSONEncoder().encode(next) else { return false }
        defaults.set(data, forKey: key)
        entries = next
        return true
    }
}
