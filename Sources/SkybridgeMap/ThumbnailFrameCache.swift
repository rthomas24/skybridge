import CoreGraphics
import Foundation
import Observation
import SkybridgeCore

/// Holds the newest thumbnail of each source, in memory only. There is no code path from
/// here to disk: frames are replaced as newer ones arrive and dropped on purge.
@MainActor
@Observable
public final class ThumbnailFrameCache: EphemeralImageHolding {
    private var frames: [SourceID: ThumbnailFrame] = [:]

    public init() {}

    public var count: Int { frames.count }
    public var sourceIDs: Set<SourceID> { Set(frames.keys) }

    /// Keeps `frame` if it is newer than what is held for its source. Returns whether it
    /// was kept. An older frame that arrives late is dropped.
    @discardableResult
    public func store(_ frame: ThumbnailFrame) -> Bool {
        if let held = frames[frame.sourceID], held.capturedAt > frame.capturedAt { return false }
        frames[frame.sourceID] = frame
        return true
    }

    public func frame(for sourceID: SourceID) -> ThumbnailFrame? {
        frames[sourceID]
    }

    public func purgeAll() {
        frames.removeAll()
    }

    public func purge(sourceID: SourceID) {
        frames.removeValue(forKey: sourceID)
    }
}
