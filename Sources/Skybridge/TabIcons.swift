import AppKit
import SkybridgeCore
import SkybridgeMap

/// Cuts a website's icon out of a picture of its browser window. Chrome draws each site's
/// icon at the left end of its tab, and says where the tab is.
enum TabIconCrop {
    static let side: CGFloat = 16
    /// From the left end of a tab to its icon, in Chrome.
    static let inset: CGFloat = 20
    /// Space around the icon that shows the tab's own color.
    static let border: CGFloat = 2
    /// Narrower tabs drop or move the icon.
    static let minimumWidth: CGFloat = 72

    /// The icon with its border, in pixels of a picture of the window. `tab` is measured
    /// from the window's upper left corner. Nil for a tab this layout does not describe.
    static func rect(tab: CGRect, window: CGSize, image: CGSize) -> CGRect? {
        guard fits(image: image, window: window),
              tab.width >= minimumWidth, (28...60).contains(tab.height),
              tab.minX >= 0, tab.minY >= 0, tab.maxX <= window.width + 1, tab.maxY <= window.height else { return nil }
        let scale = image.width / window.width
        let all = side + border * 2
        let top = tab.minY + ((tab.height - 1 - side) / 2).rounded() - border
        return CGRect(x: ((tab.minX + inset - border) * scale).rounded(), y: (max(0, top) * scale).rounded(),
                      width: (all * scale).rounded(), height: (all * scale).rounded())
    }

    /// False for a picture of another shape, which is not of this window as it is now.
    static func fits(image: CGSize, window: CGSize) -> Bool {
        guard window.width > 0, window.height > 0, image.width > 0 else { return false }
        let scale = image.width / window.width
        return abs(image.height - window.height * scale) <= max(3, scale * 3)
    }

    /// Tabs down the side of the window have their icons elsewhere.
    static func isRow(_ tabs: [CGRect]) -> Bool {
        tabs.allSatisfy { abs($0.minY - tabs[0].minY) <= 1 }
    }

    /// The icon without the tab's color behind it, or nil if there is nothing there.
    static func cut(_ picture: CGImage, _ rect: CGRect) -> CGImage? {
        guard let part = picture.cropping(to: rect) else { return nil }
        let width = part.width, height = part.height
        guard width >= 10, height >= 10,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let back = (0..<3).map { Int(bytes[$0]) }
        var drawn = 0
        for pixel in 0..<(width * height) {
            let at = pixel * 4
            let far = (0..<3).map { abs(Int(bytes[at + $0]) - back[$0]) }.max() ?? 0
            // Clear at the tab's color, solid a little way from it, soft in between.
            let alpha = min(1, max(0, Double(far - 8) / 40))
            if alpha > 0.5 { drawn += 1 }
            for channel in 0..<3 { bytes[at + channel] = UInt8(Double(bytes[at + channel]) * alpha) }
            bytes[at + 3] = UInt8(255 * alpha)
        }
        guard drawn * 20 >= width * height else { return nil }
        let inner = CGFloat(width) * border / (side + border * 2)
        return context.makeImage()?.cropping(to: CGRect(x: 0, y: 0, width: width, height: height)
            .insetBy(dx: inner.rounded(), dy: inner.rounded()))
    }
}

/// A browser window as its tabs were read.
struct BrowserStrip: Equatable {
    let processID: Int32
    let window: Int
    /// In Accessibility coordinates.
    let frame: CGRect
}

/// Each website's icon for the tab lists. It comes from the picture of the browser window
/// that the person already lets Skybridge take: no site or service is contacted, no browser
/// file is read, and the icons stay in memory. A window that may not be shown gives none.
@MainActor @Observable
final class TabIcons {
    static let shared = TabIcons()

    private struct Slot { let title: String, icon: NSImage }
    private struct Visit { var tabs: [BrowserTab], at: TimeInterval, again: Bool }
    private var slots: [String: Slot] = [:]
    @ObservationIgnored private var visits: [WindowBinding: Visit] = [:]
    @ObservationIgnored private var busy = false
    /// Goes up when the icons are cleared, so a picture on its way is thrown away.
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private let now: () -> TimeInterval
    /// A page can load its icon after its title, so look once more this much later.
    static let settle: TimeInterval = 4
    static let refresh: TimeInterval = 60

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) { self.now = now }

    func icon(for tab: BrowserTab) -> NSImage? {
        guard let slot = slots[tab.id], slot.title == tab.title else { return nil }
        return slot.icon
    }

    func clear() {
        epoch += 1
        visits = [:]
        if !slots.isEmpty { slots = [:] }
    }

    /// Which window a strip belongs to. Nil unless exactly one window fits.
    static func match(_ strip: BrowserStrip, selected: String?, sources: [Source],
                      windows: [StackNeighbor]) -> Source? {
        let places = Set(windows.filter { $0.binding.processID == strip.processID && TileGrid.matches($0.frame, strip.frame) }
            .map(\.binding))
        let found = sources.filter { $0.binding.map { places.contains($0.window) } == true }
        if places.count <= 1 { return found.first }
        guard let selected, !selected.isEmpty else { return nil }
        let named = found.filter { $0.windowTitle?.displayText(maxLength: 200).hasPrefix(selected) == true }
        return named.count == 1 ? named[0] : nil
    }

    /// Called after every reading of the tabs. Takes a picture only when a window's tabs
    /// have changed, once more shortly after, and then once a minute.
    func look(tabs: [BrowserTab], strips: [BrowserStrip], sources: [Source], windows: [StackNeighbor],
              picture: @escaping (Source) async -> CGImage?,
              reread: @escaping () async -> [BrowserTab]) async {
        carry(to: tabs, strips: strips, sources: sources, windows: windows)
        guard !busy else { return }
        busy = true
        defer { busy = false }
        for strip in strips {
            let row = Self.row(tabs, strip)
            let places = row.compactMap(\.place)
            guard !row.isEmpty, places.count == row.count, TabIconCrop.isRow(places),
                  let source = Self.match(strip, selected: row.first(where: \.isSelected)?.title,
                                          sources: sources, windows: windows),
                  let binding = source.binding?.window else { continue }
            let time = now()
            var again = true
            if let last = visits[binding] {
                // Titles that change all the time do not get a picture each time.
                let same = Self.content(last.tabs) == Self.content(row)
                let wait = same ? (last.again ? Self.settle : Self.refresh) : 1
                guard time - last.at >= wait else { continue }
                again = !same
            }
            visits[binding] = Visit(tabs: row, at: time, again: again)
            let started = epoch
            guard let image = await picture(source) else { continue }
            // The tabs may have moved while the picture was taken. Then it is of no use.
            let after = await reread()
            guard started == epoch else { return }
            guard Self.layout(Self.row(after, strip)) == Self.layout(row) else { visits[binding] = nil; continue }
            let size = CGSize(width: image.width, height: image.height)
            // A picture from before the window was resized says nothing about its tabs now.
            guard TabIconCrop.fits(image: size, window: strip.frame.size) else {
                visits[binding]?.again = true
                continue
            }
            let rects = row.map { tab in
                tab.place.flatMap { TabIconCrop.rect(tab: $0, window: strip.frame.size, image: size) }
            }
            // Reading a captured picture is slow enough to be felt, so not on the main thread.
            let cuts = await Task.detached(priority: .utility) {
                rects.map { $0.flatMap { TabIconCrop.cut(image, $0) } }
            }.value
            guard started == epoch else { return }
            for (tab, cut) in zip(row, cuts) {
                slots[tab.id] = cut.map {
                    Slot(title: tab.title, icon: NSImage(cgImage: $0, size: NSSize(width: 16, height: 16)))
                }
            }
        }
    }

    /// Moves icons along with tabs that changed place, and drops those of tabs that closed
    /// or whose window may no longer be shown.
    private func carry(to tabs: [BrowserTab], strips: [BrowserStrip], sources: [Source], windows: [StackNeighbor]) {
        guard !slots.isEmpty else { return }
        let allowed = Set(strips.filter { strip in
            let row = Self.row(tabs, strip)
            // A window that is minimized or on another Space has no place to compare.
            let seen = windows.contains { $0.binding.processID == strip.processID && TileGrid.matches($0.frame, strip.frame) }
            return !seen || Self.match(strip, selected: row.first(where: \.isSelected)?.title,
                                       sources: sources, windows: windows) != nil
        }.map { "\($0.processID).\($0.window)" })
        let titles = Dictionary(grouping: tabs) { "\($0.processID) \($0.title)" }
        let known = Dictionary(grouping: slots) { "\($0.key.prefix { $0 != "." }) \($0.value.title)" }
        var next: [String: Slot] = [:]
        for tab in tabs where allowed.contains("\(tab.processID).\(tab.window)") {
            let key = "\(tab.processID) \(tab.title)"
            if let slot = slots[tab.id], slot.title == tab.title { next[tab.id] = slot }
            else if titles[key]?.count == 1, let old = known[key], old.count == 1 { next[tab.id] = old[0].value }
        }
        if next.count != slots.count || next.contains(where: { slots[$0.key]?.icon !== $0.value.icon }) { slots = next }
    }

    private static func row(_ tabs: [BrowserTab], _ strip: BrowserStrip) -> [BrowserTab] {
        tabs.filter { $0.processID == strip.processID && $0.window == strip.window }
    }

    /// What must hold still while a picture is taken. Which tab is selected may change.
    private static func layout(_ row: [BrowserTab]) -> [String] { row.map { "\($0.title) \($0.place ?? .null)" } }

    private static func content(_ row: [BrowserTab]) -> [String] { row.map(\.title) }
}
