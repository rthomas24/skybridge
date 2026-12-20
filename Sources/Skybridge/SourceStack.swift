import SwiftUI
import SkybridgeCore
import SkybridgeMap

struct SourceStack: View {
    let store: WorkspaceStore
    let map: MapModel
    let sources: [Source]
    let current: SourceID?
    let open: (Source) -> Void
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: back) {
                Label(current == nil ? "Unconfirmed · Back to grid" : "Back to grid", systemImage: "arrow.backward")
                    .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).frame(height: 46).contentShape(Rectangle())
            }
            if sources.count > 5 {
                ScrollView { rows }
            } else { rows }
            Spacer(minLength: 8)
        }
        .buttonStyle(.plain)
        .frame(width: 280, height: CGFloat(54 + min(5, sources.count) * 62))
        .background(.black.opacity(0.46), in: RoundedRectangle(cornerRadius: 22))
        .desktopGlass(RoundedRectangle(cornerRadius: 22))
        .preferredColorScheme(.dark)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(sources) { original in
                if let source = connected(original) {
                    row(source)
                } else {
                    Label("Window unavailable", systemImage: "macwindow")
                        .foregroundStyle(.secondary).frame(height: 62)
                }
            }
        }.padding(.horizontal, 8)
    }

    private func connected(_ original: Source) -> Source? {
        guard let source = store.source(original.id), source.binding != nil,
              source.binding == original.binding, !store.privacy.isExcluded(source) else { return nil }
        return source
    }

    private func row(_ source: Source) -> some View {
        let selected = current == source.id
        let hidden = store.sourcesHidden || map.capture.isStopped || !store.privacy.mayShowPixels(of: source)
        let title = WindowLabel.name(for: source, among: store.sources, policy: store.privacy, hidden: hidden)
        return Button {
            if let latest = connected(source) { open(latest) }
        } label: {
            HStack(spacing: 9) {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    let freshness = map.freshness(for: source, now: tick.date)
                    if !hidden, !freshness.isPaused, let frame = map.thumbnail(for: source) {
                        Image(decorative: frame.image, scale: 1).resizable().scaledToFit()
                    } else {
                        Image(systemName: freshness.isPaused ? "pause.circle" : "macwindow")
                            .font(.title3).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 66, height: 42)
                .background(.black.opacity(0.3)).clipShape(RoundedRectangle(cornerRadius: 7))
                Text(verbatim: title).font(.system(size: 13, weight: .medium))
                    .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.mint) }
            }
            .padding(.horizontal, 8).frame(height: 56)
            .background(selected ? Color.mint.opacity(0.16) : .white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 13))
            .contentShape(Rectangle())
        }
        .frame(height: 62)
        .help(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
