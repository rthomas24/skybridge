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

    enum Intent {
        case create, relink(Entry), replace(Entry)

        var title: String {
            switch self {
            case .create: return "Save"
            case .relink: return "Relink"
            case .replace: return "Replace"
            }
        }

        var target: Entry? {
            switch self {
            case .create: return nil
            case .relink(let entry), .replace(let entry): return entry
            }
        }

        func needsSelection(_ count: Int) -> Bool {
            if case .relink(let entry) = self { return count != entry.count }
            return count == 0
        }
    }

    static func label(_ pending: Source, in store: WorkspaceStore) -> String {
        guard let current = store.source(pending.id), current.binding != nil,
              current.binding == pending.binding else { return "Window unavailable" }
        return WindowLabel.name(for: current, among: store.sources, policy: store.privacy, hidden: store.sourcesHidden)
    }

    @discardableResult
    func save(_ title: String, windows: [Source], in store: WorkspaceStore, intent: Intent = .create) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !windows.isEmpty, Set(windows.map(\.id)).count == windows.count else { return false }
        let existing = matching(name)
        guard !intent.needsSelection(windows.count),
              existing?.id == intent.target?.id, existing?.count == intent.target?.count else { return false }
        let id = existing?.id ?? UUID()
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
        let intent: WorkflowLibrary.Intent
        let windows: [Source]
    }
    @State private var editing: Edit?

    var body: some View {
        Menu {
            Button("Save current windows…") { edit(.create) }.disabled(windows.isEmpty)
            if windows.isEmpty { Text("Select windows to save a group.") }
            if !library.entries.isEmpty {
                Divider()
                ForEach(library.entries) { entry in
                    let missing = entry.count - library.resolve(entry, in: store).count
                    if missing == 0 {
                        Button(entry.name) {
                            let resolved = library.resolve(entry, in: store)
                            if resolved.count == entry.count { recall(resolved) }
                            else { edit(.relink(entry)) }
                        }
                    } else {
                        let status = entry.handles.isEmpty ? "Relink" : "\(missing) missing"
                        Button("\(entry.name) · \(status)…") { edit(.relink(entry)) }
                    }
                }
                Divider()
                Menu("Manage workspaces") {
                    ForEach(library.entries) { entry in
                        Menu(entry.name) {
                            Button("Replace with current windows…") { edit(.replace(entry)) }.disabled(windows.isEmpty)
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
                          intent: edit.intent, choose: choose)
        }
    }

    private func edit(_ intent: WorkflowLibrary.Intent) {
        editing = Edit(intent: intent, windows: windows)
    }
}

private struct WorkspaceForm: View {
    let store: WorkspaceStore
    let library: WorkflowLibrary
    let pending: [Source]
    let intent: WorkflowLibrary.Intent
    @State private var name = ""
    let choose: () -> Void
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let existing = intent.target
            let duplicate = existing == nil && library.matching(trimmed) != nil
            Text("\(intent.title) workspace").font(.title2.bold())
            if let existing {
                Text(existing.name).font(.headline)
                Text("\(existing.count) saved · \(library.resolve(existing, in: store).count) available · \(pending.count) selected")
                if case .relink = intent, intent.needsSelection(pending.count) {
                    Text("Choose exactly \(existing.count) windows, then reopen this workspace to relink. To change the count, use Manage workspaces.")
                        .fixedSize(horizontal: false, vertical: true)
                } else if case .replace = intent {
                    Text("Replace the saved group of \(existing.count) with the \(pending.count) selected windows?")
                }
            } else {
                TextField("Workspace name", text: $name)
                    .textFieldStyle(.roundedBorder).onChange(of: name) { issue = nil }
                if duplicate { Text("Name already in use. Use Manage workspaces to replace it.").foregroundStyle(.orange) }
            }
            if !pending.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(pending.enumerated()), id: \.element.id) { index, source in
                            HStack(alignment: .firstTextBaseline) {
                                Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                                    .frame(width: 22, alignment: .trailing)
                                AppIcon(image: AppIcons.shared.icon(for: source, policy: store.privacy), size: 16)
                                    .alignmentGuide(.firstTextBaseline) { $0.height * 0.8 }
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
                if existing != nil || pending.isEmpty {
                    Button("Choose windows") { dismiss(); choose() }
                }
                if !intent.needsSelection(pending.count) {
                    Button(intent.title) {
                        if library.save(trimmed, windows: pending, in: store, intent: intent) {
                            dismiss()
                        } else { issue = "A window changed. Select the group again." }
                    }.disabled(duplicate || trimmed.isEmpty || trimmed.count > 60)
                }
            }
        }
        .frame(width: 390).padding(24)
    }

    private var trimmed: String { intent.target?.name ?? name.trimmingCharacters(in: .whitespacesAndNewlines) }
}
