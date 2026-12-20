import SkybridgeCore
import SwiftUI

/// Entry points the app shell calls. The Map feature replaces the bodies; the names and
/// signatures are the contract with the shell.
public enum MapFeature {
    /// Register discovery, capture and grouping on `store.services`.
    @MainActor
    public static func install(into store: WorkspaceStore) {}
}

/// The Map view: every discoverable window, grouped into tasks, in stable positions.
public struct MapFeatureView: View {
    private let store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        ContentUnavailableView(
            "Map", systemImage: "square.grid.3x3",
            description: Text("The Map feature is not installed yet."))
    }
}
