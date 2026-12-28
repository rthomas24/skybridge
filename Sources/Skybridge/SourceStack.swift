import SwiftUI
import SkybridgeCore
import SkybridgeMap

/// The floating Stack: a live, resizable grid of the group. Every cell keeps updating
/// while another app is in front, and the cells re-flow to fill whatever size it is given.
struct SourceStack: View {
    let store: WorkspaceStore
    let map: MapModel
    let sources: [Source]
    let current: SourceID?
    /// The last window asked for is still open but could not be confirmed in front.
    var unconfirmed = false
    /// False while a saved subset is shown, so other previews do not join it.
    var includesNewWindows = true
    let open: (Source) -> Void
    var openTab: (BrowserTab) -> Void = { _ in }
    let back: () -> Void

    static let header: CGFloat = 46
    static let minimumSize = CGSize(width: 200, height: 150)
    /// Refresh at the capture rate so the pictures move, not tick once a second.
    static let refreshInterval: TimeInterval = 0.25

    /// Room for the tab list: every tab if few, otherwise a scrolling third or so.
    static func tabListHeight(count: Int) -> CGFloat {
        min(CGFloat(count) * 32, 200)
    }

    /// Space kept to the menu bar, the Dock and the edge of the screen.
    static let margin: CGFloat = 24

    /// Where the Stack opens: upper right of the area clear of the menu bar and Dock.
    static func initialFrame(count: Int, in area: CGRect) -> CGRect {
        let size = initialSize(count: count, available: area.size)
        return CGRect(x: area.maxX - size.width - 12, y: area.maxY - size.height - margin,
                      width: size.width, height: size.height)
    }

    /// The size the Stack opens at before the person resizes it.
    static func initialSize(count: Int, available: CGSize) -> CGSize {
        let rows = CGFloat(max(1, count))
        let height = min(available.height - margin * 2, header + 12 + rows * 150)
        return CGSize(width: min(300, available.width), height: max(minimumSize.height, height))
    }

    /// Cells that fill `size`. Below a readable height the list scrolls instead.
    static func cells(count: Int, in size: CGSize) -> (frames: [CGRect], scrolls: Bool) {
        let frames = DesktopLayout.frames(count: count, in: size, focus: false, gap: 8)
        guard let first = frames.first, first.height < 58 else { return (frames, false) }
        let height: CGFloat = 76
        return ((0..<count).map { CGRect(x: 0, y: CGFloat($0) * (height + 8), width: size.width, height: height) }, true)
    }

    /// The group as opened, without windows that have closed since, plus windows that
    /// started previewing since. A minimized or hidden window is still open and stays.
    var members: [Source] {
        var result = sources.filter { connected($0) != nil }
        guard includesNewWindows, !map.capture.isStopped else { return result }
        for source in store.sources where source.binding != nil && source.pixelConsent == .pixelsAllowed
            && !store.privacy.isExcluded(source) && !result.contains(where: { $0.id == source.id }) {
            result.append(source)
        }
        return result
    }

    var body: some View {
        let items = members
        VStack(spacing: 0) {
            Button(action: back) {
                Label(unconfirmed ? "Unconfirmed · Back to grid" : "Back to grid", systemImage: "arrow.backward")
                    .font(.headline).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).frame(height: Self.header).contentShape(Rectangle())
            }
            if items.isEmpty {
                Text("No open windows").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { GeometryReader { proxy in
                let layout = Self.cells(count: items.count, in: proxy.size)
                let grid = ZStack(alignment: .topLeading) {
                    ForEach(Array(items.prefix(layout.frames.count).enumerated()), id: \.element.id) { index, original in
                        let box = layout.frames[index]
                        cell(original)
                            .frame(width: max(1, box.width), height: max(1, box.height))
                            .offset(x: box.minX, y: box.minY)
                    }
                }
                .frame(width: proxy.size.width,
                       height: layout.scrolls ? (layout.frames.last?.maxY ?? 0) : proxy.size.height,
                       alignment: .topLeading)
                if layout.scrolls { ScrollView { grid } } else { grid }
            }
            .padding(.horizontal, 8).padding(.bottom, 8) }
            if !BrowserTabs.shared.tabs.isEmpty {
                // Browser tabs share the Stack: a list under the previews, one click each.
                BrowserTabStrip(compact: true, open: openTab, allowAccess: {})
                    .frame(maxHeight: Self.tabListHeight(count: BrowserTabs.shared.tabs.count))
                    .padding(.horizontal, 8).padding(.bottom, 8)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.46), in: RoundedRectangle(cornerRadius: 22))
        .desktopGlass(RoundedRectangle(cornerRadius: 22))
        .preferredColorScheme(.dark)
    }

    private func connected(_ original: Source) -> Source? {
        guard let source = store.source(original.id), source.binding != nil,
              source.binding == original.binding, !store.privacy.isExcluded(source) else { return nil }
        return source
    }

    @ViewBuilder private func cell(_ original: Source) -> some View {
        if let source = connected(original) { live(source) }
    }

    private func live(_ source: Source) -> some View {
        let selected = current == source.id
        let hidden = store.sourcesHidden || map.capture.isStopped || !store.privacy.mayShowPixels(of: source)
        let title = WindowLabel.name(for: source, among: store.sources, policy: store.privacy, hidden: hidden)
        let edge = RoundedRectangle(cornerRadius: 13)
        return Button {
            if let latest = connected(source) { open(latest) }
        } label: {
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.32)
                TimelineView(.periodic(from: .now, by: Self.refreshInterval)) { tick in
                    let paused = map.freshness(for: source, now: tick.date).isPaused
                    if !hidden, let frame = map.thumbnail(for: source) {
                        Image(decorative: frame.image, scale: 1).resizable().interpolation(.medium)
                            .scaledToFit().opacity(paused ? 0.4 : 1)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .overlay { if paused { Image(systemName: "pause.circle.fill").font(.title2) } }
                    } else {
                        Image(systemName: paused ? "pause.circle" : "macwindow")
                            .font(.title3).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(.bottom, 24)
                HStack(spacing: 6) {
                    Text(verbatim: title).font(.system(size: 12, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(DesktopBackdrop.currentAccent) }
                }
                .padding(.horizontal, 8).frame(height: 24)
                .background(selected ? DesktopBackdrop.currentAccent.opacity(0.22) : .black.opacity(0.5))
            }
            .clipShape(edge)
            .overlay(edge.strokeBorder(selected ? DesktopBackdrop.currentAccent : .white.opacity(0.14), lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                if let signal = Attention.shared.signal(for: source) {
                    AttentionRing(signal: signal, cornerRadius: 13)
                    AttentionDot(signal: signal).padding(6)
                }
            }
            .contentShape(Rectangle())
        }
        .help(title)
        .accessibilityLabel((Attention.shared.signal(for: source) != nil ? "Needs attention: " : "") + title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
