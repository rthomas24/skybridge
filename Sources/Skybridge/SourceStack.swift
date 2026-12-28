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
    /// The person's order, read afresh each time, and where a new one goes after a drag.
    var order: () -> [String] = { [] }
    var reorder: ([String]) -> Void = { _ in }
    /// Only in the switcher beside the stage, where cards can be dragged onto it.
    var split: SplitControls?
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
    /// started previewing since, in the person's order. A minimized or hidden window is
    /// still open and stays.
    var members: [Source] {
        var result = sources.filter { connected($0) != nil }
        if includesNewWindows, !map.capture.isStopped {
            for source in store.sources where source.binding != nil && source.pixelConsent == .pixelsAllowed
                && !store.privacy.isExcluded(source) && !result.contains(where: { $0.id == source.id }) {
                result.append(source)
            }
        }
        return Reorder.sort(result, by: order()) { $0.id.description }
    }

    var body: some View {
        let items = members
        VStack(spacing: 0) {
            Button(action: back) {
                Label(unconfirmed ? "Unconfirmed · Back to grid" : "Back to grid", systemImage: "arrow.backward")
                    .font(.headline).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).frame(height: Self.header).contentShape(Rectangle())
            }
            if let split { SplitRow(controls: split) }
            if items.isEmpty {
                Text("No open windows").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { GeometryReader { proxy in
                let layout = Self.cells(count: items.count, in: proxy.size)
                ReorderList(items: items, frames: layout.frames, size: proxy.size, scrolls: layout.scrolls,
                            moved: { reorder($0.map(\.description)) }, exit: exit, cell: cell)
            }
            .padding(.horizontal, 8).padding(.bottom, 8) }
            if !BrowserTabs.shared.tabs.isEmpty {
                // Browser tabs share the Stack: a list under the previews, one click each.
                BrowserTabStrip(compact: true, open: openTab, allowAccess: {}, split: split)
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

    private var exit: ReorderExit<SourceID>? {
        split.map { split in
            ReorderExit(carry: { id in store.source(id).flatMap(connected).map(split.carry) ?? false },
                        drop: { id in store.source(id).flatMap(connected).map(split.drop) }, ended: split.cancel)
        }
    }

    private func connected(_ original: Source) -> Source? {
        guard let source = store.source(original.id), source.binding != nil,
              source.binding == original.binding, !store.privacy.isExcluded(source) else { return nil }
        return source
    }

    @ViewBuilder private func cell(_ original: Source, clicks: ReorderClicks) -> some View {
        if let source = connected(original) {
            if let split { splitting(source, split, clicks) } else { live(source, clicks) }
        }
    }

    /// The card with its way out of the split, and the same steps without a drag.
    private func splitting(_ source: Source, _ split: SplitControls, _ clicks: ReorderClicks) -> some View {
        let inside = split.members.contains(source.id)
        let offersAdding = split.canAdd && !(inside && split.showing) && current != source.id
        return live(source, clicks)
            .overlay(alignment: .topLeading) {
                if inside {
                    Button { clicks.click { split.takeOut(source) } } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                            .frame(width: 20, height: 20).background(.black.opacity(0.7), in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.3)))
                            .padding(5).contentShape(Rectangle())
                    }
                    .help("Take out of the split")
                    .accessibilityLabel("Take " + source.appName + " out of the split")
                }
            }
            .contextMenu {
                if offersAdding { Button("Add to split") { split.add(source) } }
                if inside { Button("Take out of the split") { split.takeOut(source) } }
            }
    }

    private func live(_ source: Source, _ clicks: ReorderClicks) -> some View {
        let selected = current == source.id
        let hidden = store.sourcesHidden || map.capture.isStopped || !store.privacy.mayShowPixels(of: source)
        let title = WindowLabel.name(for: source, among: store.sources, policy: store.privacy, hidden: hidden)
        let edge = RoundedRectangle(cornerRadius: 13)
        return Button {
            clicks.click { if let latest = connected(source) { open(latest) } }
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
                    AppIcon(image: AppIcons.shared.icon(for: source, policy: store.privacy), size: 16)
                    Text(verbatim: title).font(.system(size: 12, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(DesktopBackdrop.currentAccent) }
                }
                .padding(.horizontal, 8).frame(height: 24)
                .background(selected ? DesktopBackdrop.currentAccent.opacity(0.22) : .black.opacity(0.5))
            }
            .clipShape(edge)
            .overlay(edge.strokeBorder(selected ? DesktopBackdrop.currentAccent
                : split?.members.contains(source.id) == true ? DesktopBackdrop.currentAccent.opacity(0.5) : .white.opacity(0.14),
                                       lineWidth: selected ? 2 : 1))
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
