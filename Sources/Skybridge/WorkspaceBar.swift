import AppKit
import SkybridgeCore
import SkybridgeMap
import SwiftUI

/// Saved workspaces side by side in the header, one click each, and the button that makes
/// a new one. When they do not all fit they fold into one menu.
struct WorkspaceBar: View {
    let store: WorkspaceStore
    var library = WorkflowLibrary.shared
    /// The workspace on show. Nil with `showsAll` false means some other group of windows.
    let active: UUID?
    let showsAll: Bool
    let accent: Color
    let create: () -> Void
    let open: (WorkflowLibrary.Entry) -> Void
    let edit: (WorkflowLibrary.Entry) -> Void
    let remove: (WorkflowLibrary.Entry) -> Void
    let showAll: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if !library.entries.isEmpty {
                ViewThatFits(in: .horizontal) {
                    chips
                    menu
                }
            }
            Button(action: create) {
                Label("Create a workspace", systemImage: "plus")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 15).padding(.vertical, 9).background(accent, in: Capsule())
                    .contentShape(Capsule())
            }
            .fixedSize()
            .help("Choose windows and save them as a workspace")
        }
    }

    private var chips: some View {
        HStack(spacing: 4) {
            chip("All", detail: nil, selected: showsAll, action: showAll)
                .help("Show every window")
            ForEach(library.entries) { entry in
                HStack(spacing: 0) {
                    chip(Self.short(entry.name), detail: detail(entry), selected: active == entry.id) { open(entry) }
                        .help(help(entry))
                    if active == entry.id {
                        Menu { actions(entry) } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                            .padding(.horizontal, 8)
                            .accessibilityLabel("Change " + entry.name)
                    }
                }
                .contextMenu { actions(entry) }
            }
        }
        .padding(4).desktopGlass(Capsule())
    }

    private var menu: some View {
        Menu {
            Button("All") { showAll() }
            Divider()
            ForEach(library.entries) { entry in
                Button([entry.name, detail(entry)].compactMap { $0 }.joined(separator: " · ")) { open(entry) }
            }
            Divider()
            Menu("Edit or remove") {
                ForEach(library.entries) { entry in Menu(entry.name) { actions(entry) } }
            }
        } label: {
            Label(library.entries.first { $0.id == active }.map { Self.short($0.name) } ?? "Workspaces",
                  systemImage: "square.stack.3d.up")
        }.fixedSize()
    }

    @ViewBuilder private func actions(_ entry: WorkflowLibrary.Entry) -> some View {
        Button("Edit windows or name…") { edit(entry) }
        Button("Remove workspace", role: .destructive) { remove(entry) }
    }

    private func chip(_ name: String, detail: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text(verbatim: name).font(.system(size: 14, weight: .semibold))
                if let detail { Text(detail).font(.callout).monospacedDigit().foregroundStyle(.secondary) }
            }
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 13).padding(.vertical, 7)
            .background(.white.opacity(selected ? 0.2 : 0), in: Capsule())
            .overlay(Capsule().strokeBorder(accent, lineWidth: selected ? 1.5 : 0))
            .contentShape(Capsule())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func short(_ name: String) -> String {
        name.count > 24 ? name.prefix(23) + "…" : name
    }

    private func detail(_ entry: WorkflowLibrary.Entry) -> String? {
        Self.detail(entry, toOpen: library.appsToOpen(entry, in: store).count)
    }

    /// Only what a click does besides showing the windows. A bare count beside a name like
    /// "Workspace 1" reads as part of the name.
    static func detail(_ entry: WorkflowLibrary.Entry, toOpen: Int) -> String? {
        if entry.windows.isEmpty { return "choose windows" }
        guard toOpen > 0 else { return nil }
        return toOpen == 1 ? "opens 1 app" : "opens \(toOpen) apps"
    }

    static func showing(_ entry: WorkflowLibrary.Entry, open: Int) -> String {
        "Show the windows of \(entry.name)" + (open < entry.count ? ". \(open) of \(entry.count) are open." : "")
    }

    private func help(_ entry: WorkflowLibrary.Entry) -> String {
        if entry.windows.isEmpty { return "Choose the windows of \(entry.name) again" }
        let apps = library.appsToOpen(entry, in: store)
        return apps.isEmpty ? Self.showing(entry, open: library.resolve(entry, in: store).count)
            : "Open " + Reopening.list(apps.map(\.name)) + " and show \(entry.name)"
    }
}

/// What the workspace editor was opened for. No entry means a new workspace.
struct WorkspaceEdit: Identifiable {
    let id = UUID()
    var entry: WorkflowLibrary.Entry?
    /// Windows already checked when it opens.
    var chosen: [Source] = []
}

/// Pick windows by clicking their pictures, name the group, done.
struct WorkspaceEditor: View {
    let store: WorkspaceStore
    let map: MapModel
    let apps: [NSRunningApplication]
    let library: WorkflowLibrary
    let edit: WorkspaceEdit
    let saved: (WorkflowLibrary.Entry) -> Void
    @State private var name: String
    @State private var selection: WindowGroupSelection
    @State private var search = ""
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss
    private let accent = DesktopBackdrop.currentAccent

    init(store: WorkspaceStore, map: MapModel, apps: [NSRunningApplication], library: WorkflowLibrary,
         edit: WorkspaceEdit, saved: @escaping (WorkflowLibrary.Entry) -> Void) {
        self.store = store
        self.map = map
        self.apps = apps
        self.library = library
        self.edit = edit
        self.saved = saved
        _name = State(initialValue: edit.entry?.name ?? "")
        var start = WindowGroupSelection()
        if !edit.chosen.isEmpty { start.toggle(edit.chosen) }
        _selection = State(initialValue: start)
    }

    /// The windows on the desktop, and any chosen before that are minimized or elsewhere.
    static func candidates(processes: [Int32], chosen: [Source], in store: WorkspaceStore) -> [Source] {
        let here = AppShelf.windows(processes: processes, in: store.sources, privacy: store.privacy)
        return here + chosen.compactMap { store.source($0.id) }.filter { source in
            source.binding != nil && !store.privacy.isExcluded(source) && !here.contains { $0.id == source.id }
        }
    }

    var body: some View {
        let windows = Self.candidates(processes: apps.map(\.processIdentifier), chosen: edit.chosen, in: store)
        // Only windows with a card here, in the order they were checked.
        let chosen = selection.bindings.compactMap { binding in windows.first { $0.binding == binding } }
        let shown = windows.filter { search.isEmpty || label($0).localizedCaseInsensitiveContains(search) }
        let title = trimmed.isEmpty ? library.suggestedName : trimmed
        let taken = library.matching(title).map { $0.id != edit.entry?.id } ?? false
        VStack(alignment: .leading, spacing: 16) {
            Text(edit.entry == nil ? "Create a workspace" : "Edit workspace").font(.title.bold())
            HStack(spacing: 12) {
                TextField("Name", text: $name, prompt: Text(library.suggestedName))
                    .textFieldStyle(.roundedBorder).controlSize(.large).frame(maxWidth: 340)
                    .onChange(of: name) { issue = nil }
                Spacer()
                TextField("Find a window", text: $search)
                    .textFieldStyle(.roundedBorder).controlSize(.large).frame(maxWidth: 210)
            }
            Text(prompt).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if shown.isEmpty {
                ContentUnavailableView("No windows found", systemImage: "macwindow",
                    description: Text(search.isEmpty ? "Open a window on this desktop first." : "Try another search."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
                        ForEach(shown) { source in
                            WorkspaceChoice(source: source, map: map, name: label(source),
                                            icon: AppIcons.shared.icon(for: source, policy: store.privacy),
                                            accent: accent, isSelected: selection.contains(source)) {
                                selection.toggle([source])
                                issue = nil
                            }
                        }
                    }.padding(3)
                }
            }
            if let message = taken ? "“\(title)” already exists. Choose another name." : issue {
                Text(message).foregroundStyle(.orange)
            }
            HStack(spacing: 12) {
                Text(chosen.isEmpty ? "No windows selected" : chosen.count == 1 ? "1 window selected" : "\(chosen.count) windows selected")
                    .font(.headline)
                if !chosen.isEmpty { Button("Clear") { selection = WindowGroupSelection() } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(edit.entry == nil ? "Create workspace" : "Save workspace") {
                    if let entry = library.save(title, windows: chosen, in: store, replacing: edit.entry) {
                        dismiss()
                        saved(entry)
                    } else { issue = "A window changed. Check the selection and try again." }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty || taken || title.count > 60)
            }.controlSize(.large)
        }
        .padding(24).frame(width: 880, height: 620)
        .preferredColorScheme(.dark)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func label(_ source: Source) -> String { WorkflowLibrary.label(source, in: store) }

    private var prompt: String {
        guard let entry = edit.entry else { return "Click the windows you want in it." }
        if entry.windows.isEmpty {
            return "Choose its windows once more. It had \(entry.count), saved before Skybridge remembered which apps they were."
        }
        let here = Set(library.resolve(entry, in: store).compactMap(\.bundleID))
        let away = entry.apps.filter { !here.contains($0.bundleID) }.map(\.name)
        if !away.isEmpty {
            return "Not open now: " + Reopening.list(away) + ". Saving leaves out what is not open. To keep it, cancel and click the workspace first."
        }
        return "Click windows to add or remove them."
    }
}

/// One window in the editor. The whole card is the checkbox.
private struct WorkspaceChoice: View {
    let source: Source
    let map: MapModel
    let name: String
    let icon: NSImage?
    let accent: Color
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        let edge = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: toggle) {
            VStack(spacing: 0) {
                Group {
                    if let frame = map.thumbnail(for: source) {
                        Image(decorative: frame.image, scale: 1).resizable().scaledToFit().padding(8)
                    } else {
                        AppIcon(image: icon, size: 56)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 130)
                HStack(spacing: 8) {
                    AppIcon(image: icon, size: 18)
                    Text(verbatim: name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(isSelected ? accent : .white.opacity(0.6))
                }
                .padding(.horizontal, 12).frame(height: 40).background(.white.opacity(0.06))
            }
            .background(.white.opacity(isSelected ? 0.12 : 0.04))
            .clipShape(edge)
            .overlay(edge.strokeBorder(isSelected ? accent : .white.opacity(0.16), lineWidth: isSelected ? 2.5 : 1))
            .contentShape(edge)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
