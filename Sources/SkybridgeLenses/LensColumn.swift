import SkybridgeCore
import SwiftUI

/// The reference column beside the real app in Work. Read only: it shows what was cited and
/// when, and holds no control that touches a lens, a source or the target.
struct LensColumn: View {
    let store: WorkspaceStore
    let service: LensCaptureService?

    /// The compared sources when there are any, otherwise the current task's sources.
    private var sources: [Source] {
        let compared = store.comparedSourceIDs.compactMap(store.source)
        if !compared.isEmpty { return compared }
        return store.currentTask.map(store.sources(in:)) ?? []
    }

    var body: some View {
        let lenses = sources.flatMap { source in
            store.excerpts(for: source.id).map { (source: source, excerpt: $0) }
        }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("REFERENCES · READ ONLY").font(LensFont.heading)
                Text("Snapshots for reading. Nothing here checks or changes the edit target.")
                    .font(LensFont.label).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if store.sourcesHidden {
                    Label("Sources hidden — pictures are not drawn.", systemImage: "eye.slash")
                        .font(LensFont.labelStrong).fixedSize(horizontal: false, vertical: true)
                    Button("Show sources") { store.sourcesHidden = false }
                        .buttonStyle(LensButtonStyle())
                }
            }
            .padding(12)
            Divider()
            if lenses.isEmpty {
                Text("No lenses yet. Capture them in Compare.")
                    .font(LensFont.label).padding(12)
                Spacer(minLength: 0)
            } else {
                GeometryReader { geometry in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(lenses, id: \.excerpt.id) { lens in
                                LensFacts(
                                    store: store, service: service, excerpt: lens.excerpt,
                                    source: lens.source, availableWidth: max(geometry.size.width - 44, 120),
                                    enlarged: false)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.25)))
                            }
                        }
                        .padding(12)
                    }
                }
            }
        }
        .frame(minWidth: 260, idealWidth: 320, maxWidth: 380, maxHeight: .infinity, alignment: .topLeading)
        .modifier(FreshnessKeeper(store: store, service: service))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("References, read only")
    }
}
