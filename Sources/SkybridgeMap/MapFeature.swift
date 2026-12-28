import SkybridgeCore
import SwiftUI

/// Entry points the app shell calls. The names and signatures are the contract with the
/// shell.
public enum MapFeature {
    @MainActor private static var models: [ObjectIdentifier: MapModel] = [:]

    /// Registers discovery, capture and grouping on `store.services`, and the thumbnail
    /// cache among the image holders the shell purges on stop, lock and sleep.
    ///
    /// Installing does not look at the screen, start a stream or ask for a permission.
    @MainActor
    public static func install(
        into store: WorkspaceStore, discovery: any WindowDiscovering = SystemWindowDiscovery()
    ) {
        guard model(for: store) == nil else { return }
        install(into: store, backend: ScreenCaptureKitBackend(), discovery: discovery)
    }

    /// The same, with the operating-system pieces supplied. Tests use this with fakes.
    @MainActor
    @discardableResult
    public static func install(
        into store: WorkspaceStore, backend: any CaptureBackend,
        discovery: any WindowDiscovering,
        grouper: any TaskGroupSuggesting = HeuristicTaskGrouper()
    ) -> MapModel {
        models = models.filter { $0.value.store != nil }

        let frames = ThumbnailFrameCache()
        let capture = MapCaptureController(
            backend: backend,
            policy: { [weak store] in store?.privacy ?? .default },
            currentSource: { [weak store] id in store?.source(id) })
        store.services.discovery = discovery
        store.services.capture = capture
        store.services.grouping = grouper
        store.services.imageHolders.append(frames)

        let model = MapModel(
            store: store, discovery: discovery, capture: capture, frames: frames, grouper: grouper)
        models[ObjectIdentifier(store)] = model
        return model
    }

    /// The Map's state for a store, once installed.
    @MainActor
    public static func model(for store: WorkspaceStore) -> MapModel? {
        guard let model = models[ObjectIdentifier(store)], model.store === store else { return nil }
        return model
    }
}

/// The Map view: every discoverable window, grouped into tasks, in stable positions.
public struct MapFeatureView: View {
    private let store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        if let model = MapFeature.model(for: store) {
            MapRootView(model: model, store: store)
        } else {
            ContentUnavailableView(
                "Map", systemImage: "square.grid.3x3",
                description: Text("The Map feature is not installed."))
        }
    }
}
