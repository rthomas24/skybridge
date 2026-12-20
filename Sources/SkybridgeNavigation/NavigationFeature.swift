import SkybridgeCore
import SwiftUI

/// Entry points the app shell calls. The names and signatures are the contract with the
/// shell.
public enum NavigationFeature {
    /// Registers the activator, focus evidence and status controller on `store.services`.
    ///
    /// Nothing here asks for a permission. Accessibility stays off until the user opts in
    /// from the status strip.
    @MainActor
    public static func install(into store: WorkspaceStore) {
        install(into: store, environment: .live())
    }

    @MainActor
    @discardableResult
    static func install(
        into store: WorkspaceStore, environment: NavigationEnvironment
    ) -> LiveStatusController {
        let provider = LiveFocusEvidenceProvider(
            environment: environment,
            source: { [weak store] id in store?.source(id) },
            privacy: { [weak store] in store?.privacy ?? .default })
        let controller = LiveStatusController(
            store: store, provider: provider, environment: environment)
        let activator = CallsignActivator(
            environment: environment, privacy: { [weak store] in store?.privacy ?? .default })
        // Bringing a window forward moves focus: the strip hears about it first.
        activator.onFocusDisturbed = { [weak controller] event in controller?.invalidate(event) }

        store.services.focusEvidence = provider
        store.services.status = controller
        store.services.activator = activator
        controller.start()
        return controller
    }
}

/// Shared text sizes. Nothing in the Navigation views is drawn smaller than 13 points.
enum NavStyle {
    static let body = Font.system(size: 13)
    static let bodyStrong = Font.system(size: 13, weight: .semibold)
    static let heading = Font.system(size: 14, weight: .bold, design: .monospaced)
    static let callsign = Font.system(size: 13, weight: .bold, design: .monospaced)
    static let title = Font.system(size: 15, weight: .semibold)
}

/// A callsign as a solid label. Skybridge's own text, drawn outside any source content.
struct NavCallsignBadge: View {
    let callsign: Callsign

    var body: some View {
        Text(callsign.rawValue)
            .font(NavStyle.callsign)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .accessibilityLabel("Callsign \(callsign.spoken)")
    }
}

extension WorkspaceStore {
    /// The Navigation feature's controller, when it is the one installed.
    var navigationController: LiveStatusController? {
        services.status as? LiveStatusController
    }
}
