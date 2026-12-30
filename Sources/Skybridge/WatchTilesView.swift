import SkybridgeCore
import SkybridgeLenses
import SkybridgeMap
import SwiftUI

enum WatchStyle {
    static let pictureHeight: CGFloat = 104
    static let widths: ClosedRange<CGFloat> = 190...380
    /// A small box is enlarged to fill its tile, but not until it is a blur.
    static let enlargement: CGFloat = 3
    /// How long a change glows, in seconds.
    static let glow: TimeInterval = 1.6
    /// A covered window that changed this recently is clearly still drawing.
    static let quiet: TimeInterval = 5

    /// The size of the box in its own window, in points.
    static func natural(_ tile: WatchTile) -> CGSize {
        CGSize(width: tile.region.width * tile.windowSize.width, height: tile.region.height * tile.windowSize.height)
    }

    static func width(_ tile: WatchTile) -> CGFloat {
        let size = natural(tile)
        guard size.height > 0 else { return widths.lowerBound }
        return min(max(pictureHeight * size.width / size.height, widths.lowerBound), widths.upperBound).rounded()
    }

    /// The largest the crop may be drawn in this space.
    static func fit(_ tile: WatchTile, in space: CGSize) -> CGSize {
        let size = natural(tile)
        guard size.width > 0, size.height > 0 else { return .zero }
        let scale = min(space.width / size.width, space.height / size.height, enlargement)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    /// `covered`: another window hides this one, so its app may have stopped drawing.
    static func age(_ changedAt: Date?, now: Date, covered: Bool = false) -> String {
        if covered, changedAt.map({ now.timeIntervalSince($0) > quiet }) ?? true { return "Covered, may be paused" }
        guard let changedAt else { return "No change yet" }
        let age = now.timeIntervalSince(changedAt)
        return age < 2 ? "Changed just now" : "Changed \(SourceStateLine.ageText(age)) ago"
    }

    /// Full at the change, then fading. Without motion it stays the same and then goes.
    static func strength(_ changedAt: Date?, now: Date, still: Bool) -> Double {
        guard let changedAt else { return 0 }
        let age = max(0, now.timeIntervalSince(changedAt))
        guard age < glow else { return 0 }
        return still ? 1 : pow(1 - age / glow, 1.5)
    }
}

/// The row above the grid with every part of a window that is being watched.
struct WatchRow: View {
    let tiles: WatchTiles
    let store: WorkspaceStore
    let open: (Source) -> Void
    let choose: (Source, UUID?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !tiles.tiles.isEmpty {
            HStack(spacing: 14) {
                Label("Watching", systemImage: "viewfinder")
                    .font(.system(size: 14, weight: .semibold)).fixedSize()
                    .help("Parts of windows you chose. They last until Skybridge quits.")
                // Scrolls only once the tiles no longer fit.
                ViewThatFits(in: .horizontal) {
                    row
                    ScrollView(.horizontal, showsIndicators: false) { row }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .animation(reduceMotion ? nil : .spring(duration: 0.36, bounce: 0.08), value: tiles.tiles.map(\.id))
        }
    }

    private var row: some View {
        HStack(spacing: 14) {
            ForEach(tiles.tiles) { tile in
                WatchTileView(tile: tile, tiles: tiles, store: store, open: open, choose: choose)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
            }
        }.padding(6)
    }
}

private struct WatchTileView: View {
    let tile: WatchTile
    let tiles: WatchTiles
    let store: WorkspaceStore
    let open: (Source) -> Void
    let choose: (Source, UUID?) -> Void
    @State private var hovered = false

    var body: some View {
        // Once a second, for the time in words and to notice a preview that went quiet.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let state = tiles.state(of: tile)
            let source = store.source(tile.sourceID)
            let hidden = source.map(store.privacy.isExcluded) ?? false
            let name = hidden ? "Private window" : tile.name
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            VStack(spacing: 0) {
                Button { if let source { open(source) } } label: { picture(state).contentShape(Rectangle()) }
                    .allowsHitTesting(!state.isClosed)
                    .overlay {
                        if case .resized = state, let source {
                            VStack(spacing: 7) {
                                Text(WatchState.resized.message ?? "").font(.system(size: 12, weight: .medium))
                                    .multilineTextAlignment(.center).allowsHitTesting(false)
                                Button { choose(source, tile.id) } label: {
                                    Text("Choose again").font(.system(size: 12, weight: .semibold)).foregroundStyle(.black)
                                        .padding(.horizontal, 12).padding(.vertical, 5)
                                        .background(DesktopBackdrop.currentAccent, in: Capsule())
                                }
                            }.padding(.horizontal, 10)
                        }
                    }
                    .help(state.isClosed ? "Its window has closed" : "Open the real window")
                    .accessibilityLabel("Watching \(name). \(caption(state)). Open the real window.")
                footer(name, state, icon: source.flatMap { AppIcons.shared.icon(for: $0, policy: store.privacy) })
            }
            .frame(width: WatchStyle.width(tile))
            .desktopGlass(shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(hovered ? 0.46 : 0.16)))
            .overlay { if case .live = state { WatchGlow(tiles: tiles, tile: tile, shape: shape) } }
            .onHover { hovered = $0 }
        }
    }

    private func caption(_ state: WatchState) -> String {
        switch state {
        case .live: WatchStyle.age(tiles.picture(of: tile)?.changedAt, now: tiles.now(), covered: tiles.isCovered(tile))
        case .paused: "Paused · older picture"
        case .starting: "Starting…"
        case .resized: "Not live"
        case .closed, .off: "Not live"
        }
    }

    private func footer(_ name: String, _ state: WatchState, icon: NSImage?) -> some View {
        HStack(spacing: 8) {
            AppIcon(image: icon, size: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: name).font(.system(size: 13, weight: .semibold))
                Text(caption(state)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.78))
            }.lineLimit(1)
            Spacer(minLength: 4)
            Button { tiles.remove(tile.id) } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 24).background(.white.opacity(0.12), in: Circle()).contentShape(Circle())
            }
            .help("Stop watching this part").accessibilityLabel("Stop watching " + name)
        }
        .padding(.leading, 11).padding(.trailing, 8).frame(height: 44)
        .background(.white.opacity(0.07))
    }

    @ViewBuilder private func picture(_ state: WatchState) -> some View {
        ZStack {
            Color.black.opacity(0.28)
            switch state {
            case .live(let image): crop(image)
            case .paused(let image): crop(image).opacity(0.4)
            case .resized: EmptyView()
            default:
                Label(state.message ?? "", systemImage: state.isClosed ? "macwindow" : "viewfinder")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: WatchStyle.width(tile), height: WatchStyle.pictureHeight).clipped()
    }

    /// The crop as large as it fits.
    private func crop(_ image: CGImage) -> some View {
        let size = WatchStyle.fit(tile, in: CGSize(width: WatchStyle.width(tile), height: WatchStyle.pictureHeight))
        return Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: size.width, height: size.height)
    }
}

private extension WatchState {
    var isClosed: Bool { if case .closed = self { true } else { false } }
}

/// The accent edge that shows for a moment when the watched part changes.
private struct WatchGlow<S: InsettableShape>: View {
    let tiles: WatchTiles
    let tile: WatchTile
    let shape: S
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let changedAt = tiles.picture(of: tile)?.changedAt
        let resting = WatchStyle.strength(changedAt, now: tiles.now(), still: true) == 0
        TimelineView(.animation(minimumInterval: 1 / 20, paused: resting || reduceMotion)) { _ in
            let strength = WatchStyle.strength(changedAt, now: tiles.now(), still: reduceMotion)
            if strength > 0 {
                shape.strokeBorder(DesktopBackdrop.currentAccent, lineWidth: 3)
                    .shadow(color: DesktopBackdrop.currentAccent.opacity(0.9), radius: 7)
                    .opacity(strength)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A large picture of one window on which the person draws a box around the part to watch.
struct WatchAreaPicker: View {
    @Bindable var draft: WatchDraft
    /// What the grid calls the window.
    let window: String
    let cancel: () -> Void
    let watch: () -> Void
    private var accent: Color { DesktopBackdrop.currentAccent }

    var body: some View {
        ZStack {
            // Also keeps clicks from reaching the grid behind it.
            Color.black.opacity(0.86).ignoresSafeArea().contentShape(Rectangle()).onTapGesture {}
            VStack(spacing: 14) {
                VStack(spacing: 5) {
                    Text(draft.region == nil ? "Drag a box around the part to watch" : "Watch this part?")
                        .font(.system(size: 24, weight: .semibold))
                    Text(verbatim: window).font(.system(size: 14)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                }
                GeometryReader { space in
                    let size = Self.fit(draft.still, window: draft.windowSize, in: space.size)
                    still(size).frame(width: size.width, height: size.height)
                        .position(x: space.size.width / 2, y: space.size.height / 2)
                }
                controls
            }.padding(.horizontal, 40).padding(.vertical, 30)
        }
    }

    /// As large as fits, up to one and a half times the window's own size.
    static func fit(_ still: CGImage, window: CGSize, in space: CGSize) -> CGSize {
        guard window.width > 0, window.height > 0, space.width > 0, space.height > 0 else { return .zero }
        let scale = min(space.width / window.width, space.height / window.height, 1.5)
        return CGSize(width: window.width * scale, height: window.height * scale)
    }

    private func still(_ size: CGSize) -> some View {
        let box = draft.region.map {
            CGRect(x: $0.x * size.width, y: $0.y * size.height, width: $0.width * size.width, height: $0.height * size.height)
        }
        return ZStack(alignment: .topLeading) {
            Image(draft.still, scale: 1, label: Text("Picture of " + window)).resizable().interpolation(.high)
            // Everything outside the box steps back.
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                if let box { path.addRect(box) }
            }.fill(.black.opacity(box == nil ? 0 : 0.55), style: FillStyle(eoFill: true)).allowsHitTesting(false)
            if let box {
                // A dark line on both sides keeps the box visible on any content.
                RoundedRectangle(cornerRadius: 3).stroke(.black.opacity(0.75), lineWidth: 6)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(accent, lineWidth: 3))
                    .frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY).allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            if let region = RegionSelectionMath.unitRect(from: value.startLocation, to: value.location, in: size) {
                draft.region = region
            }
        })
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.3)))
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button("Cancel", action: cancel).padding(.horizontal, 10).padding(.vertical, 10)
            Button("Draw again") { draft.region = nil }.disabled(draft.region == nil).opacity(draft.region == nil ? 0.45 : 1)
            TextField("Name (optional)", text: $draft.name, prompt: Text("Name, or leave it as \(draft.source.appName)").foregroundStyle(.white.opacity(0.6)))
                .textFieldStyle(.plain).padding(.horizontal, 14).frame(width: 290, height: 38)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.25)))
            Button(action: watch) {
                Label("Watch this", systemImage: "viewfinder")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 18).padding(.vertical, 11).background(accent, in: RoundedRectangle(cornerRadius: 12))
            }
            .keyboardShortcut(.defaultAction)
            .disabled(draft.region == nil).opacity(draft.region == nil ? 0.45 : 1)
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.leading, 14).padding(.trailing, 7).padding(.vertical, 7)
        .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.16)))
    }
}
