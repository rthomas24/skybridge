import SkybridgeCore
import SwiftUI

/// Sizes and type used across the Map. Nothing is drawn smaller than 13 pt.
enum MapStyle {
    static let body = Font.system(size: 13)
    static let label = Font.system(size: 13, weight: .semibold)
    static let alias = Font.system(size: 15, weight: .bold)
    static let heading = Font.system(size: 17, weight: .bold)
    static let badge = Font.system(size: 15, weight: .bold, design: .monospaced)
    static let tileSize = CGSize(width: 224, height: 252)
    static let thumbnailHeight: CGFloat = 84
    static let gap: CGFloat = 10
}

/// A labelled, bordered button big enough to hit without care. Pressed state is shown by
/// a heavier border as well as a tint.
struct MapButtonStyle: ButtonStyle {
    var isSelected = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: isSelected ? .bold : .medium))
            .underline(isSelected)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.2 : (isSelected ? 0.14 : 0.06))))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.primary.opacity(isSelected ? 0.7 : 0.35),
                                  lineWidth: configuration.isPressed || isSelected ? 2 : 1))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}

struct MapCallsignBadge: View {
    let callsign: Callsign

    var body: some View {
        Text(callsign.rawValue)
            .font(MapStyle.badge)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .accessibilityLabel("Callsign \(callsign.spoken)")
    }
}

struct MapRootView: View {
    @Bindable var model: MapModel
    let store: WorkspaceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MapControlBar(model: model, store: store)
            Divider()
            if !model.suggestions.isEmpty {
                SuggestionStrip(model: model, store: store)
                Divider()
            }
            HStack(alignment: .top, spacing: 0) {
                TaskGridView(model: model, store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                UnassignedIndexView(model: model, store: store)
                    .frame(width: MapStyle.tileSize.width + 32)
            }
        }
        .task {
            // Limited polling: the public window list has no change notification.
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .onChange(of: model.layoutFingerprint) {
            model.storeChanged()
        }
    }
}

// MARK: Control bar

private struct MapControlBar: View {
    @Bindable var model: MapModel
    let store: WorkspaceStore
    @State private var explainsFullMap = false
    @State private var newTaskName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Capture").font(MapStyle.label)
                Button(model.capture.mode == .curated ? "✓ Curated" : "Curated") {
                    model.useCuratedMode()
                }
                .buttonStyle(MapButtonStyle(isSelected: model.capture.mode == .curated))
                .accessibilityLabel("Curated capture")
                .accessibilityAddTraits(model.capture.mode == .curated ? .isSelected : [])

                Button(model.capture.mode == .fullMap ? "✓ Full Map" : "Full Map…") {
                    if model.capture.mode != .fullMap { explainsFullMap = true }
                }
                .buttonStyle(MapButtonStyle(isSelected: model.capture.mode == .fullMap))
                .accessibilityLabel("Full Map capture")
                .accessibilityAddTraits(model.capture.mode == .fullMap ? .isSelected : [])

                Button("Pick a window…") { Task { await model.pickWindow() } }
                    .buttonStyle(MapButtonStyle())
                Button(model.isRefreshing ? "Refreshing…" : "Refresh") {
                    Task {
                        await model.refresh()
                        model.retryFailedStreams()
                    }
                }
                .buttonStyle(MapButtonStyle())

                Spacer(minLength: 12)

                TextField("Search names, apps, callsigns", text: $model.searchText)
                    .textFieldStyle(.roundedBorder)
                    .font(MapStyle.body)
                    .frame(minWidth: 180, maxWidth: 280)
                    .accessibilityLabel("Search the Map")
                if model.isSearching {
                    Text("\(model.matchCount) found").font(MapStyle.body)
                    Button("Clear") { model.searchText = "" }.buttonStyle(MapButtonStyle())
                }
            }

            HStack(spacing: 8) {
                Text(modeSummary).font(MapStyle.body).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                if model.capture.isStopped {
                    Label("Capture stopped", systemImage: "stop.circle").font(MapStyle.label)
                    Button("Resume capture") { model.resumeCapture() }.buttonStyle(MapButtonStyle())
                }
                if store.sourcesHidden {
                    Label("Pictures hidden", systemImage: "eye.slash").font(MapStyle.label)
                    Button("Show pictures") { model.showSources() }.buttonStyle(MapButtonStyle())
                }
                if model.removedCount > 0 {
                    Button("Restore removed (\(model.removedCount))") {
                        model.restoreRemoved()
                        Task { await model.refresh() }
                    }
                    .buttonStyle(MapButtonStyle())
                }
                TextField("New task name", text: $newTaskName)
                    .textFieldStyle(.roundedBorder)
                    .font(MapStyle.body)
                    .frame(width: 150)
                    .onSubmit(createTask)
                Button("New task", action: createTask)
                    .buttonStyle(MapButtonStyle())
                    .disabled(newTaskName.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if let notice = model.notice {
                HStack(spacing: 8) {
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(MapStyle.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Dismiss") { model.notice = nil }.buttonStyle(MapButtonStyle())
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .alert("Turn on Full Map?", isPresented: $explainsFullMap) {
            Button("Turn on Full Map") { Task { await model.enableFullMap() } }
            Button("Stay Curated", role: .cancel) {}
        } message: {
            Text("""
                Full Map needs the broad Screen Recording permission for Skybridge. macOS may \
                ask you for it now. With it, Skybridge can capture any window whose pixels you \
                allow, without the window picker.

                Anything Skybridge shows is visible to any agent or screen share that is \
                watching this screen. Pictures still appear only for sources you allow, and \
                excluded apps are never captured.
                """)
        }
    }

    private var modeSummary: String {
        let streams = model.capture.activeStreamCount
        let count = streams == 1 ? "1 window is being captured." : "\(streams) windows are being captured."
        switch model.capture.mode {
        case .curated:
            return "Curated: names for every window; pictures only for windows you pick. \(count)"
        case .fullMap:
            return "Full Map: pictures for any source you allow. Anything shown here is visible to an agent watching the screen. \(count)"
        }
    }

    private func createTask() {
        if model.createTask(named: newTaskName) != nil { newTaskName = "" }
    }
}

// MARK: Suggestions

/// Suggested groupings. Drawn with a dashed outline and the words "Suggested task" so
/// they cannot be mistaken for tasks; nothing here is a task until Confirm is pressed.
private struct SuggestionStrip: View {
    let model: MapModel
    let store: WorkspaceStore

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: MapStyle.gap) {
                ForEach(model.suggestions) { suggestion in
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Suggested task · not a task until you confirm",
                              systemImage: "questionmark.square.dashed")
                            .font(MapStyle.label)
                        Text(suggestion.name).font(MapStyle.alias).lineLimit(1)
                        Text(members(of: suggestion))
                            .font(MapStyle.body).foregroundStyle(.secondary).lineLimit(2)
                        HStack(spacing: 8) {
                            Button("Confirm") { model.confirm(suggestion) }
                                .buttonStyle(MapButtonStyle())
                            Button("Dismiss") { model.dismiss(suggestion) }
                                .buttonStyle(MapButtonStyle())
                        }
                    }
                    .padding(10)
                    .frame(width: 330, alignment: .leading)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.primary.opacity(0.6),
                                          style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                    .accessibilityElement(children: .contain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func members(of suggestion: PendingSuggestion) -> String {
        let sources = suggestion.sourceIDs.compactMap(store.source)
        guard !sources.isEmpty else { return "No windows yet" }
        return sources.map { "\($0.callsign.rawValue) \(store.privacy.displayName(for: $0))" }
            .joined(separator: " · ")
    }
}

// MARK: Task neighbourhoods

private struct TaskGridView: View {
    let model: MapModel
    let store: WorkspaceStore

    var body: some View {
        let grid = model.layoutEngine.taskGrid
        let rows = grid.rowCount(for: model.layout.taskSlots.values)
        ScrollView([.horizontal, .vertical]) {
            if rows == 0 {
                Text("No tasks yet. Confirm a suggestion, or name a new task above and assign windows to it with Edit….")
                    .font(MapStyle.body).foregroundStyle(.secondary)
                    .frame(width: 420, alignment: .leading)
                    .padding(16)
            } else {
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 16) {
                    ForEach(0..<rows, id: \.self) { row in
                        GridRow {
                            ForEach(0..<grid.columns, id: \.self) { column in
                                cell(MapSlot(column: column, row: row))
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    @ViewBuilder
    private func cell(_ slot: MapSlot) -> some View {
        let width = MapStyle.tileSize.width * CGFloat(model.layoutEngine.tileGrid.columns)
            + MapStyle.gap * CGFloat(model.layoutEngine.tileGrid.columns - 1) + 20
        if let taskID = model.layout.taskID(at: slot), let task = store.task(taskID) {
            NeighbourhoodView(model: model, store: store, task: task)
                .frame(width: width, alignment: .topLeading)
        } else {
            // A gap is kept as a gap: nothing moves over to fill it.
            Color.clear.frame(width: width, height: 1).accessibilityHidden(true)
        }
    }
}

private struct NeighbourhoodView: View {
    let model: MapModel
    let store: WorkspaceStore
    let task: WorkTask
    @State private var isEditing = false
    @State private var draftName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    Task { await model.activate(task.callsign, control: "map.task") }
                } label: {
                    HStack(spacing: 8) {
                        MapCallsignBadge(callsign: task.callsign)
                        Text(task.name).font(MapStyle.heading).lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open task \(task.callsign.spoken), \(task.name)")
                if store.currentTaskID == task.id {
                    Text("· current").font(MapStyle.label)
                }
                Spacer(minLength: 4)
                Button("Edit…") {
                    draftName = task.name
                    isEditing = true
                }
                .buttonStyle(MapButtonStyle())
                .popover(isPresented: $isEditing, arrowEdge: .bottom) { editor }
            }
            SlotGridView(model: model, store: store, neighbourhood: .task(task.id))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.3)))
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Task \(task.callsign.rawValue)").font(MapStyle.label)
            TextField("Task name", text: $draftName)
                .textFieldStyle(.roundedBorder).font(MapStyle.body).frame(width: 240)
                .onSubmit(rename)
            HStack(spacing: 8) {
                Button("Save name", action: rename).buttonStyle(MapButtonStyle())
                Button("Delete task") {
                    isEditing = false
                    model.deleteTask(task.id)
                }
                .buttonStyle(MapButtonStyle())
            }
            Text("Deleting a task keeps its windows; they return to Unassigned.")
                .font(MapStyle.body).foregroundStyle(.secondary)
                .frame(width: 240, alignment: .leading)
        }
        .padding(14)
    }

    private func rename() {
        model.renameTask(task.id, to: draftName)
        isEditing = false
    }
}

/// The tiles of one neighbourhood, each in its fixed cell. Empty cells stay empty.
struct SlotGridView: View {
    let model: MapModel
    let store: WorkspaceStore
    let neighbourhood: NeighbourhoodID

    var body: some View {
        let grid = model.layoutEngine.grid(for: neighbourhood)
        let slots = model.layout.sourceSlots[neighbourhood] ?? [:]
        let rows = grid.rowCount(for: slots.values)
        if rows == 0 {
            Text("No windows here yet.").font(MapStyle.body).foregroundStyle(.secondary)
                .frame(width: MapStyle.tileSize.width, alignment: .leading)
        } else {
            Grid(alignment: .topLeading, horizontalSpacing: MapStyle.gap, verticalSpacing: MapStyle.gap) {
                ForEach(0..<rows, id: \.self) { row in
                    GridRow {
                        ForEach(0..<grid.columns, id: \.self) { column in
                            let slot = MapSlot(column: column, row: row)
                            if let id = model.layout.sourceID(at: slot, in: neighbourhood),
                               let source = store.source(id) {
                                SourceTileView(model: model, store: store, source: source)
                                    .opacity(model.matchesSearch(source) ? 1 : 0.3)
                            } else {
                                Color.clear
                                    .frame(width: MapStyle.tileSize.width, height: MapStyle.tileSize.height)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: Unassigned index

/// Windows that belong to no task. While a search is typed, only matching windows are
/// listed here; clearing the search puts every tile back in its own cell.
private struct UnassignedIndexView: View {
    let model: MapModel
    let store: WorkspaceStore

    var body: some View {
        let slots = model.layout.sourceSlots[.unassigned] ?? [:]
        VStack(alignment: .leading, spacing: 8) {
            Text("Unassigned · \(slots.count)").font(MapStyle.heading)
                .padding(.horizontal, 16).padding(.top, 12)
            ScrollView(.vertical) {
                if model.isSearching {
                    let grid = model.layoutEngine.unassignedGrid
                    let matches = slots
                        .sorted { grid.index(of: $0.value) < grid.index(of: $1.value) }
                        .compactMap { store.source($0.key) }
                        .filter(model.matchesSearch)
                    VStack(alignment: .leading, spacing: MapStyle.gap) {
                        if matches.isEmpty {
                            Text("No unassigned window matches.")
                                .font(MapStyle.body).foregroundStyle(.secondary)
                        }
                        ForEach(matches) { source in
                            SourceTileView(model: model, store: store, source: source)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 12)
                } else {
                    SlotGridView(model: model, store: store, neighbourhood: .unassigned)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
