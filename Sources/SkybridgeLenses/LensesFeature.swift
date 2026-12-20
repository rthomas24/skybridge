import SkybridgeCore
import SwiftUI

/// Entry points the app shell calls. The Lenses feature replaces the bodies; the names
/// and signatures are the contract with the shell.
public enum LensesFeature {
    /// Register excerpt capture and the in-memory image store on `store.services`.
    @MainActor
    public static func install(into store: WorkspaceStore) {}
}

/// The Compare view: readable excerpts side by side.
public struct CompareFeatureView: View {
    private let store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        ContentUnavailableView(
            "Compare", systemImage: "rectangle.split.2x1",
            description: Text("The Lenses feature is not installed yet."))
    }
}

/// A narrow column of the current task's lenses, for embedding beside the real app in Work.
public struct LensColumnView: View {
    private let store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        EmptyView()
    }
}
