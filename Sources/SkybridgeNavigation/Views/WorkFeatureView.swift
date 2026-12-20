import SkybridgeCore
import SwiftUI

/// The Work view: the task's target, its plan card and the lens column.
///
/// The real app's window is not embedded, mirrored or imitated here. Edits happen in the
/// real app, by the person or the agent; Skybridge forwards no input to it. Nothing in
/// this view marks the target as ready to type into: that is the status strip's job, and
/// only in words.
public struct WorkFeatureView<Lenses: View>: View {
    private let store: WorkspaceStore
    private let lenses: Lenses

    public init(store: WorkspaceStore, @ViewBuilder lenses: () -> Lenses) {
        self.store = store
        self.lenses = lenses()
    }

    public var body: some View {
        if let task = store.currentTask {
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        WorkTargetSection(store: store, task: task)
                        PlanCardView(store: store)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                lenses
                    .frame(minWidth: 260, idealWidth: 340, maxWidth: 420, maxHeight: .infinity)
            }
            .onAppear { store.navigationController?.syncWithCurrentTask() }
            .onChange(of: store.currentTaskID) { store.navigationController?.syncWithCurrentTask() }
        } else {
            ContentUnavailableView(
                "No task", systemImage: "macwindow",
                description: Text("Choose a task on the Map, or type its callsign, to work on it."))
        }
    }
}

/// Choosing the task's target and bringing it forward.
struct WorkTargetSection: View {
    let store: WorkspaceStore
    let task: WorkTask

    var body: some View {
        let sources = store.sources(in: task)
        let target = task.targetSourceID.flatMap(store.source)
        VStack(alignment: .leading, spacing: 8) {
            Text("TARGET").font(NavStyle.heading)
            if sources.isEmpty {
                Text("This task has no sources yet. Add windows to it on the Map.")
                    .foregroundStyle(.secondary)
            }
            ForEach(sources) { source in
                row(for: source, isTarget: source.id == task.targetSourceID)
            }

            if let target {
                HStack(spacing: 10) {
                    Button("Bring target forward") {
                        run(.go(target.callsign), "work.bringTargetForward")
                    }
                    .controlSize(.large)
                    Text("Edits happen in \(target.appName) itself. Skybridge does not type or click there.")
                        .foregroundStyle(.secondary)
                }
                if store.status?.kind != .activeEditTarget {
                    Text("Focus is not established. Look at \(target.appName) before typing.")
                        .font(NavStyle.bodyStrong)
                }
            } else if !sources.isEmpty {
                Text("No target chosen. Choose the one source edits are meant for.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(NavStyle.body)
    }

    private func row(for source: Source, isTarget: Bool) -> some View {
        let excluded = store.privacy.isExcluded(source)
        return HStack(spacing: 10) {
            NavCallsignBadge(callsign: source.callsign)
            Text(store.privacy.displayName(for: source)).font(NavStyle.bodyStrong)
            Text(source.appName).foregroundStyle(.secondary)
            if isTarget {
                Text("INTENDED TARGET").font(NavStyle.callsign)
            } else if excluded {
                Text("Excluded").foregroundStyle(.secondary)
            } else {
                Button("Set as target") { run(.setTarget(source.callsign), "work.setTarget") }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private func run(_ command: Command, _ control: String) {
        Task { await store.perform(command, origin: .chrome(control: control)) }
    }
}
