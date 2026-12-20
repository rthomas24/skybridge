import SkybridgeCore
import SwiftUI

/// Entry points the app shell calls. The names and signatures are the contract with the
/// shell.
public enum LensesFeature {
    /// Register excerpt capture and the in-memory image store on `store.services`.
    /// Safe to call more than once.
    @MainActor
    public static func install(into store: WorkspaceStore) {
        if store.services.excerpts is LensCaptureService { return }
        let service = LensCaptureService(store: store)
        store.services.excerpts = service
        store.services.imageHolders.append(service.images)
    }

    /// The service `install(into:)` registered, if it was.
    @MainActor
    static func service(in store: WorkspaceStore) -> LensCaptureService? {
        store.services.excerpts as? LensCaptureService
    }
}

/// The Compare view: readable excerpts side by side.
public struct CompareFeatureView: View {
    private let store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        CompareScreen(store: store, service: LensesFeature.service(in: store))
    }
}

/// A narrow column of the current task's lenses, for embedding beside the real app in Work.
public struct LensColumnView: View {
    private let store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        LensColumn(store: store, service: LensesFeature.service(in: store))
    }
}
