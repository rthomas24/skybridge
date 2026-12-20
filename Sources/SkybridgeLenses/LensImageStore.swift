import CoreGraphics
import Foundation
import Observation
import SkybridgeCore

/// Every picture the Lenses feature holds, in memory only. Nothing here is `Codable` and
/// nothing is ever written to disk.
///
/// Three kinds of picture live here, and a purge clears all of them:
/// - the cropped excerpt of each lens, keyed by `ExcerptID`;
/// - a recapture waiting beside its cited snapshot for the user to compare;
/// - the one full-window still the user is dragging a region over, kept only until they
///   create the lens or cancel.
@MainActor
@Observable
public final class LensImageStore: EphemeralImageHolding {
    struct Picture {
        let sourceID: SourceID
        let image: CGImage
        let capturedAt: Date
        /// Pixels per point assumed for the capture, used only to size the drawing.
        let backingScale: CGFloat
        var pixelSize: PixelSize { PixelSize(width: image.width, height: image.height) }
    }

    struct PendingStill {
        let sourceID: SourceID
        let image: CGImage
        let capturedAt: Date
    }

    private var pictures: [ExcerptID: Picture] = [:]
    private var candidates: [ExcerptID: Picture] = [:]
    private(set) var pendingStill: PendingStill?

    /// The pixel size of the whole frame each lens was cut from. Two numbers, not imagery,
    /// so a purge keeps them: they let a recapture notice that the window was resized.
    @ObservationIgnored private var frameSizes: [ExcerptID: PixelSize] = [:]
    @ObservationIgnored private var purgeAllCount = 0
    @ObservationIgnored private var purgeCounts: [SourceID: Int] = [:]

    public init() {}

    // MARK: EphemeralImageHolding

    public func purgeAll() {
        pictures.removeAll()
        candidates.removeAll()
        pendingStill = nil
        purgeAllCount += 1
    }

    public func purge(sourceID: SourceID) {
        pictures = pictures.filter { $0.value.sourceID != sourceID }
        candidates = candidates.filter { $0.value.sourceID != sourceID }
        if pendingStill?.sourceID == sourceID { pendingStill = nil }
        purgeCounts[sourceID, default: 0] += 1
    }

    // MARK: Reading

    public func image(for excerptID: ExcerptID) -> CGImage? { pictures[excerptID]?.image }
    func picture(for excerptID: ExcerptID) -> Picture? { pictures[excerptID] }
    func candidate(for excerptID: ExcerptID) -> Picture? { candidates[excerptID] }
    func frameSize(for excerptID: ExcerptID) -> PixelSize? { frameSizes[excerptID] }

    /// How many pictures of any kind are held. Zero after `purgeAll`.
    public var heldPictureCount: Int {
        pictures.count + candidates.count + (pendingStill == nil ? 0 : 1)
    }

    /// Changes whenever imagery for this source is purged. A capture that was in flight
    /// across a purge compares tokens and throws its frame away.
    struct PurgeToken: Equatable {
        let all: Int
        let source: Int
    }

    func purgeToken(for sourceID: SourceID) -> PurgeToken {
        PurgeToken(all: purgeAllCount, source: purgeCounts[sourceID, default: 0])
    }

    // MARK: Writing (the capture service only)

    func setPicture(_ picture: Picture, frameSize: PixelSize, for excerptID: ExcerptID) {
        pictures[excerptID] = picture
        frameSizes[excerptID] = frameSize
        candidates[excerptID] = nil
    }

    func setCandidate(_ picture: Picture?, for excerptID: ExcerptID) {
        candidates[excerptID] = picture
    }

    func setPendingStill(_ still: PendingStill?) {
        pendingStill = still
    }

    /// Drops everything about one lens, including its frame size.
    func forget(_ excerptID: ExcerptID) {
        pictures[excerptID] = nil
        candidates[excerptID] = nil
        frameSizes[excerptID] = nil
    }
}
