import SkybridgeCore
import SwiftUI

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

    func resolve(_ entry: Entry, in store: WorkspaceStore) -> [Source] {
        entry.handles.compactMap { id, binding in
            guard let source = store.source(id), source.binding == binding,
                  !store.privacy.isExcluded(source) else { return nil }
            switch source.availability {
            case .available, .notOnScreen: return source
            default: return nil
            }
        }
    }

    func action(for entry: Entry?, in store: WorkspaceStore) -> String {
        guard let entry else { return "Save" }
        return resolve(entry, in: store).count == entry.count ? "Replace" : "Relink"
    }

    static func label(_ pending: Source, in store: WorkspaceStore) -> String {
        guard let current = store.source(pending.id), current.binding != nil,
              current.binding == pending.binding else { return "Window unavailable" }
        return WindowLabel.name(for: current, among: store.sources, policy: store.privacy, hidden: store.sourcesHidden)
    }

    @discardableResult
    func save(_ title: String, windows: [Source], in store: WorkspaceStore) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !windows.isEmpty, Set(windows.map(\.id)).count == windows.count else { return false }
        let id = matching(name)?.id ?? UUID()
        var entry = Entry(id: id, name: name, count: windows.count)
        for source in windows {
            guard let binding = source.binding else { return false }
            entry.handles.append((source.id, binding))
        }
        guard resolve(entry, in: store).count == entry.count else { return false }
        var next = entries.filter { $0.id != id }
        next.append(entry)
        return persist(next.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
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

struct WorkflowMenu: View {
    let store: WorkspaceStore
    let windows: [Source]
    let choose: () -> Void
    let recall: ([Source]) -> Void
    @State private var library = WorkflowLibrary.shared
    private struct Edit: Identifiable {
        let id = UUID()
        let title: String
        let windows: [Source]
    }
    @State private var editing: Edit?

    var body: some View {
        Menu {
            Button("Save current windows…") { edit("") }.disabled(windows.isEmpty)
            if windows.isEmpty { Text("Select windows to save a group.") }
            if !library.entries.isEmpty {
                Divider()
                ForEach(library.entries) { entry in
                    let missing = entry.count - library.resolve(entry, in: store).count
                    if missing == 0 {
                        Button(entry.name) {
                            let resolved = library.resolve(entry, in: store)
                            if resolved.count == entry.count { recall(resolved) }
                            else { edit(entry.name) }
                        }
                    } else {
                        let status = entry.handles.isEmpty ? "Relink" : "\(missing) missing"
                        Button("\(entry.name) · \(status)…") { edit(entry.name) }
                    }
                }
                Divider()
                Menu("Manage workspaces") {
                    ForEach(library.entries) { entry in
                        Menu(entry.name) {
                            Button("\(library.action(for: entry, in: store)) with current windows…") { edit(entry.name) }.disabled(windows.isEmpty)
                            Button("Remove", role: .destructive) { library.remove(entry.id) }
                        }
                    }
                }
            }
        } label: {
            Label("Workspaces", systemImage: "square.stack.3d.up")
        }
        .fixedSize()
        .sheet(item: $editing) { edit in
            WorkspaceForm(store: store, library: library, pending: edit.windows,
                          name: edit.title, choose: choose)
        }
    }

    private func edit(_ title: String) {
        editing = Edit(title: title, windows: windows)
    }
}

private struct WorkspaceForm: View {
    let store: WorkspaceStore
    let library: WorkflowLibrary
    let pending: [Source]
    @State var name: String
    let choose: () -> Void
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let existing = library.matching(trimmed)
            let action = library.action(for: existing, in: store)
            Text("\(action) workspace").font(.title2.bold())
            TextField("Workspace name", text: $name)
                .textFieldStyle(.roundedBorder).onChange(of: name) { issue = nil }
            if let existing {
                Text("\(existing.name) · \(existing.count) saved · \(library.resolve(existing, in: store).count) available")
            }
            if pending.isEmpty {
                Text("Select the windows you want, then reopen this workspace to link them.")
            } else {
                Text("Use the current group of \(pending.count) windows.")
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(pending.enumerated()), id: \.element.id) { index, source in
                            HStack(alignment: .firstTextBaseline) {
                                Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                                    .frame(width: 22, alignment: .trailing)
                                Text(verbatim: WorkflowLibrary.label(source, in: store))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(180, CGFloat(pending.count) * 42))
                .scrollBounceBehavior(.basedOnSize)
            }
            Text("The name and count stay on this Mac. Relink windows after restarting. Sharing still requires permission.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let issue { Text(issue).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if pending.isEmpty {
                    Button("Choose windows") { dismiss(); choose() }
                } else {
                    Button(action) {
                        if library.save(trimmed, windows: pending, in: store) {
                            dismiss()
                        } else { issue = "A window changed. Select the group again." }
                    }.disabled(trimmed.isEmpty || trimmed.count > 60)
                }
            }
        }
        .frame(width: 390).padding(24)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}
