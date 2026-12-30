import AppKit
import SkybridgeCore
import SkybridgeLenses
import SkybridgeMap

/// A part of one window that the person wants to keep an eye on, such as a price or the
/// status of a build.
struct WatchTile: Identifiable, Equatable {
    let id: UUID
    let sourceID: SourceID
    /// The very window the box was drawn on. Another window of the same source is not it.
    let window: WindowBinding
    var region: UnitRect
    /// The window's size when the box was drawn. At another size the same box covers
    /// something else.
    var windowSize: CGSize
    var name: String
}

/// The box being drawn. Holds a picture of the whole window until it is done.
@MainActor @Observable
final class WatchDraft {
    let source: Source
    let still: CGImage
    let windowSize: CGSize
    let replacing: UUID?
    var region: UnitRect?
    var name: String

    init(source: Source, still: CGImage, windowSize: CGSize, replacing: UUID?, name: String) {
        self.source = source
        self.still = still
        self.windowSize = windowSize
        self.replacing = replacing
        self.name = name
    }
}

/// The part of a frame inside the box, copied out so the rest of the frame can go.
struct WatchCrop: @unchecked Sendable {
    let image: CGImage
    private let pixels: CFData

    /// How far a colour has to move, out of 255, and for how many pixels, to count. One
    /// digit of small text is well above it.
    static let tolerance = 24
    static let enough = 6

    init?(_ frame: CGImage, region: UnitRect) {
        guard let crop = RegionCropping.crop(frame, to: region), let pixels = crop.dataProvider?.data else { return nil }
        image = crop
        self.pixels = pixels
    }

    /// Whether what is inside the box looks different. The outermost two pixels are left out:
    /// there, a scaled picture mixes in what is just outside the box.
    func differs(from other: WatchCrop) -> Bool {
        let width = image.width, height = image.height, row = image.bytesPerRow
        // Drawn at another resolution. That says nothing about the window.
        guard other.image.width == width, other.image.height == height, other.image.bytesPerRow == row,
              let a = CFDataGetBytePtr(pixels), let b = CFDataGetBytePtr(other.pixels),
              CFDataGetLength(pixels) >= row * (height - 1) + width * 4,
              CFDataGetLength(other.pixels) >= row * (height - 1) + width * 4 else { return false }
        let across = width > 8 ? 2 : 0, down = height > 8 ? 2 : 0
        var moved = 0
        for y in down..<(height - down) {
            let start = y * row + across * 4, count = (width - across * 2) * 4
            guard memcmp(a + start, b + start, count) != 0 else { continue }
            for x in stride(from: start, to: start + count, by: 4)
            where (0..<3).contains(where: { abs(Int(a[x + $0]) - Int(b[x + $0])) > Self.tolerance }) {
                moved += 1
                if moved >= Self.enough { return true }
            }
        }
        return false
    }
}

/// What a tile can honestly show right now.
enum WatchState {
    case live(CGImage)
    /// The window is minimised or its preview has gone quiet: an older picture.
    case paused(CGImage)
    case starting, resized, closed
    case off

    /// Said on the tile in place of a picture.
    var message: String? {
        switch self {
        case .live, .paused: nil
        case .starting: "Starting…"
        case .resized: "Window changed size, choose the area again"
        case .closed: "Window closed"
        case .off: "Preview is off"
        }
    }
}

/// The parts of windows the person watches. A tile is a crop of the preview Skybridge
/// already captures, so it follows the same consent and stops with it. Nothing here is
/// written to disk: tiles last until Skybridge quits.
@MainActor @Observable
final class WatchTiles: EphemeralImageHolding {
    static let shared = WatchTiles()

    /// One tile's picture, observed by itself, so a change redraws that tile only.
    @Observable
    final class Picture {
        fileprivate(set) var image: CGImage?
        fileprivate(set) var changedAt: Date?
        fileprivate(set) var resized = false
        /// What the next frames are compared with: the crop at the last change.
        @ObservationIgnored fileprivate var baseline: WatchCrop?
        /// Goes up when the picture is taken away, so a crop already under way is dropped.
        @ObservationIgnored fileprivate var round = 0

        fileprivate func hide(resized: Bool) {
            round += 1
            if image != nil { image = nil }
            if self.resized != resized { self.resized = resized }
        }
        fileprivate func forget() {
            hide(resized: false)
            baseline = nil
            changedAt = nil
        }
    }

    private(set) var tiles: [WatchTile] = []
    private(set) var draft: WatchDraft?
    @ObservationIgnored private var pictures: [UUID: Picture] = [:]
    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private weak var map: MapModel?
    @ObservationIgnored private var waiting: [SourceID: ThumbnailFrame] = [:]
    @ObservationIgnored private var working: Set<SourceID> = []
    /// The window size a stream was last started again for, so that it is tried once.
    @ObservationIgnored private var refitted: [SourceID: CGSize] = [:]
    /// Goes up with every request and purge, so a late still is not shown.
    @ObservationIgnored private var request = 0
    @ObservationIgnored let now: () -> Date

    init(now: @escaping () -> Date = Date.init) { self.now = now }

    func attach(to store: WorkspaceStore, map: MapModel) {
        self.store = store
        self.map = map
        map.capture.isWatched = { [weak self] source in self?.watches(source) ?? false }
        map.accepted = { [weak self] in self?.take($0) }
        store.services.imageHolders.append(self)
    }

    private func watches(_ source: Source) -> Bool {
        tiles.contains { $0.sourceID == source.id && $0.window == source.binding?.window }
    }

    // MARK: Choosing the area

    /// Takes a picture of the window to draw the box on. Returns what went wrong, if anything.
    func choose(on source: Source, replacing tile: UUID? = nil) async -> String? {
        guard let map else { return nil }
        request += 1
        let request = request
        let frame = try? await map.capture.captureStill(of: source)
        guard request == self.request else { return nil }
        guard let frame, let size = frame.windowSize, Self.fills(frame.image, size),
              let current = store?.source(source.id) else {
            return "Couldn’t take a picture of that window. Try again."
        }
        let old = tiles.first { $0.id == tile }
        draft = WatchDraft(source: current, still: frame.image, windowSize: size, replacing: old?.id,
                           name: old.map { $0.name == current.appName ? "" : $0.name } ?? "")
        return nil
    }

    func cancel() {
        request += 1
        draft = nil
    }

    func commit() {
        guard let draft, let region = draft.region, region.isValid, let window = draft.source.binding?.window else { return }
        self.draft = nil
        let typed = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let tile = WatchTile(id: draft.replacing ?? UUID(), sourceID: draft.source.id, window: window, region: region,
                             windowSize: draft.windowSize, name: typed.isEmpty ? draft.source.appName : String(typed.prefix(40)))
        pictures[tile.id]?.forget()
        pictures[tile.id] = Picture()
        if let index = tiles.firstIndex(where: { $0.id == tile.id }) { tiles[index] = tile } else { tiles.append(tile) }
        // The still is already old. A stream that starts again takes a new picture at once.
        refitted[tile.sourceID] = nil
        map?.restartStream(of: tile.sourceID)
    }

    func remove(_ id: UUID) {
        guard let tile = tiles.first(where: { $0.id == id }) else { return }
        tiles.removeAll { $0.id == id }
        pictures.removeValue(forKey: id)?.forget()
        // Back to the ordinary preview once nothing in the window is watched.
        if !tiles.contains(where: { $0.sourceID == tile.sourceID }) { map?.restartStream(of: tile.sourceID) }
    }

    // MARK: Pictures

    func picture(of tile: WatchTile) -> Picture? { pictures[tile.id] }

    func state(of tile: WatchTile) -> WatchState {
        guard let store, let map, let picture = pictures[tile.id], let source = store.source(tile.sourceID),
              source.binding?.window == tile.window else { return .closed }
        guard !store.sourcesHidden, map.capture.refusal(for: source) == nil else { return .off }
        if case .failed = map.capture.streamStates[source.id] { return .off }
        if picture.resized { return .resized }
        guard let image = picture.image else { return .starting }
        return map.freshness(for: source, now: Date()).isPaused ? .paused(image) : .live(image)
    }

    func isCovered(_ tile: WatchTile) -> Bool {
        guard let map, let source = store?.source(tile.sourceID) else { return false }
        return map.isCovered(source)
    }

    static func sameSize(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1 }

    /// A stream that started before a resize puts the window into a picture of the old
    /// shape, with empty bands. Allows for sizes rounded to even pixels.
    static func fills(_ image: CGImage, _ window: CGSize) -> Bool {
        guard window.width > 0, window.height > 0 else { return false }
        let scale = CGFloat(image.width) / window.width
        return abs(CGFloat(image.height) - window.height * scale) <= 2 + 2 * window.height / window.width
    }

    /// Every new frame of a preview comes through here, after the rules let it in.
    func take(_ frame: ThumbnailFrame) {
        let watched = tiles.filter { $0.sourceID == frame.sourceID }
        guard !watched.isEmpty else { return }
        guard let size = frame.windowSize, Self.fills(frame.image, size) else {
            waiting[frame.sourceID] = nil
            for tile in watched {
                pictures[tile.id]?.hide(resized: frame.windowSize.map { !Self.sameSize($0, tile.windowSize) } ?? false)
            }
            // Only a tile that belongs to this size needs a picture that fits.
            if let size = frame.windowSize, refitted[frame.sourceID] != size,
               watched.contains(where: { Self.sameSize($0.windowSize, size) }) {
                refitted[frame.sourceID] = size
                map?.restartStream(of: frame.sourceID)
            }
            return
        }
        refitted[frame.sourceID] = nil
        for tile in watched where !Self.sameSize(size, tile.windowSize) { pictures[tile.id]?.hide(resized: true) }
        waiting[frame.sourceID] = frame
        work(on: frame.sourceID)
    }

    private struct Job: @unchecked Sendable {
        let id: UUID, region: UnitRect, picture: Picture, round: Int, baseline: WatchCrop?
    }

    /// Cutting out and comparing happen off the main thread, one frame of a window at a time.
    /// A frame that arrives meanwhile waits, and only the newest one does.
    private func work(on sourceID: SourceID) {
        guard !working.contains(sourceID), let frame = waiting.removeValue(forKey: sourceID),
              let size = frame.windowSize else { return }
        let jobs = tiles.compactMap { tile -> Job? in
            guard tile.sourceID == sourceID, Self.sameSize(size, tile.windowSize), let picture = pictures[tile.id] else { return nil }
            return Job(id: tile.id, region: tile.region, picture: picture, round: picture.round, baseline: picture.baseline)
        }
        guard !jobs.isEmpty else { return }
        working.insert(sourceID)
        Task {
            let crops = await Task.detached(priority: .utility) {
                jobs.map { job -> (crop: WatchCrop, changed: Bool)? in
                    guard let crop = WatchCrop(frame.image, region: job.region) else { return nil }
                    return (crop, job.baseline.map(crop.differs) ?? false)
                }
            }.value
            working.remove(sourceID)
            for (job, result) in zip(jobs, crops) {
                // Chosen again, removed or cleared meanwhile: this crop is nobody's any more.
                guard let result, pictures[job.id] === job.picture, job.picture.round == job.round else { continue }
                show(result.crop, changed: result.changed, in: job.picture)
            }
            work(on: sourceID)
        }
    }

    private func show(_ crop: WatchCrop, changed: Bool, in picture: Picture) {
        let rescaled = picture.baseline.map { $0.image.width != crop.image.width || $0.image.height != crop.image.height } ?? true
        if picture.resized { picture.resized = false }
        // The baseline stays until something counts as a change, so slow changes add up.
        if changed || rescaled { picture.baseline = crop }
        picture.image = crop.image
        if changed { picture.changedAt = now() }
    }

    // MARK: EphemeralImageHolding

    func purgeAll() {
        cancel()
        waiting = [:]
        pictures.values.forEach { $0.forget() }
    }

    func purge(sourceID: SourceID) {
        if draft?.source.id == sourceID { cancel() }
        waiting[sourceID] = nil
        for tile in tiles where tile.sourceID == sourceID { pictures[tile.id]?.forget() }
    }
}
