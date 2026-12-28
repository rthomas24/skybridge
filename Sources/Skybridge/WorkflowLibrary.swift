import SkybridgeCore
import Foundation
import Observation

/// Only names and counts go to disk. Process and window handles have session lifetime.
@Observable @MainActor final class WorkflowLibrary {
    struct Entry: Identifiable, Codable {
        let id: UUID
        let name: String
        let count: Int
        var handles: [(SourceID, WindowBinding)] = []
        private enum CodingKeys: CodingKey { case id, name, count }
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

    /// The windows of a workspace that are still open, also when minimized, on another Space
    /// or moved to another display.
    func resolve(_ entry: Entry, in store: WorkspaceStore) -> [Source] {
        entry.handles.compactMap { id, binding in
            guard let source = store.source(id), source.binding?.window == binding.window,
                  !store.privacy.isExcluded(source) else { return nil }
            switch source.availability {
            case .available, .notOnScreen, .paused: return source
            default: return nil
            }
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
            guard let binding = source.binding else { return nil }
            entry.handles.append((source.id, binding))
        }
        guard resolve(entry, in: store).count == entry.count else { return nil }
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
