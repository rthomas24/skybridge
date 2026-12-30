import CoreGraphics
import Foundation
import Observation
import SkybridgeCore

/// Holds the newest thumbnail of each source, in memory only. There is no code path from
/// here to disk: frames are replaced as newer ones arrive and dropped on purge.
@MainActor
@Observable
public final class ThumbnailFrameCache: EphemeralImageHolding {
    /// One source's newest frame. Each is observed by itself, so a new frame redraws the
    /// one tile that shows it and not every tile on screen.
    @Observable
    final class Slot {
        var frame: ThumbnailFrame { didSet { note() } }
        /// The same frame, for a reader that has no use for being told about the next one.
        @ObservationIgnored private(set) var latest: ThumbnailFrame
        /// Changes only when the window gets another shape.
        private(set) var size: CGSize
        init(_ frame: ThumbnailFrame) {
            self.frame = frame
            latest = frame
            size = CGSize(width: frame.image.width, height: frame.image.height)
        }
        private func note() {
            latest = frame
            let now = CGSize(width: frame.image.width, height: frame.image.height)
            if size != now { size = now }
        }
    }

    @ObservationIgnored private var slots: [SourceID: Slot] = [:]
    /// Changes when a source gains its first frame or loses its last, never for a newer
    /// frame of a source that already has one.
    private var membership = 0

    public init() {}

    public var count: Int {
        _ = membership
        return slots.count
    }

    public var sourceIDs: Set<SourceID> {
        _ = membership
        return Set(slots.keys)
    }

    /// Keeps `frame` if it is newer than what is held for its source. Returns whether it
    /// was kept. An older frame that arrives late is dropped.
    @discardableResult
    public func store(_ frame: ThumbnailFrame) -> Bool {
        if let slot = slots[frame.sourceID] {
            if slot.frame.capturedAt > frame.capturedAt { return false }
            slot.frame = frame
        } else {
            slots[frame.sourceID] = Slot(frame)
            membership += 1
        }
        return true
    }

    public func frame(for sourceID: SourceID) -> ThumbnailFrame? {
        // Watched by every reader, so a first frame and a purge are both seen at once.
        _ = membership
        return slots[sourceID]?.frame
    }

    /// The newest frame, without watching for newer ones. A first frame and a purge are seen.
    public func latest(for sourceID: SourceID) -> ThumbnailFrame? {
        _ = membership
        return slots[sourceID]?.latest
    }

    /// The size in pixels of a source's pictures, watched instead of the pictures.
    public func size(for sourceID: SourceID) -> CGSize? {
        _ = membership
        return slots[sourceID]?.size
    }

    public func purgeAll() {
        guard !slots.isEmpty else { return }
        slots.removeAll()
        membership += 1
    }

    public func purge(sourceID: SourceID) {
        guard slots.removeValue(forKey: sourceID) != nil else { return }
        membership += 1
    }
}
