import SkybridgeCore
import SwiftUI

/// Entry points the app shell calls. The Navigation feature replaces the bodies; the
/// names and signatures are the contract with the shell.
public enum NavigationFeature {
    /// Register the activator, focus evidence and status controller on `store.services`.
    @MainActor
    public static func install(into store: WorkspaceStore) {}
}

/// The status strip: plain text, one of four states. Hosted by the shell above every view.
public struct StatusStripView: View {
    private let store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        if let status = store.status {
            Text(status.heading).font(.headline).padding(8)
        }
    }
}

/// The plan card: editable steps plus the last verified result.
public struct PlanCardView: View {
    private let store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        EmptyView()
    }
}

/// The Work view: the target, its plan card and a slot for the lens column.
public struct WorkFeatureView<Lenses: View>: View {
    private let store: WorkspaceStore
    private let lenses: Lenses

    public init(store: WorkspaceStore, @ViewBuilder lenses: () -> Lenses) {
        self.store = store
        self.lenses = lenses()
    }

    public var body: some View {
        ContentUnavailableView(
            "Work", systemImage: "macwindow",
            description: Text("The Navigation feature is not installed yet."))
    }
}
