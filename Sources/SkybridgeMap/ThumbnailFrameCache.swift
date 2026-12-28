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
        var frame: ThumbnailFrame
        init(_ frame: ThumbnailFrame) { self.frame = frame }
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
        if let slot = slots[sourceID] { return slot.frame }
        // Nothing yet: watch for the first frame to arrive.
        _ = membership
        return nil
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
