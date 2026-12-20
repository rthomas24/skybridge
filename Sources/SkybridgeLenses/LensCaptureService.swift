import AppKit
import CoreGraphics
import Foundation
import Observation
import SkybridgeCore

public enum LensCaptureError: Error, Equatable, Sendable {
    /// The source is excluded, not consented, or has no live window.
    case pixelsNotAllowed
    /// No capture service is installed.
    case captureUnavailable
    /// The capture service threw, or returned a frame for another source.
    case captureFailed
    /// Imagery was cleared, or consent withdrawn, while the still was being taken.
    case clearedDuringCapture
    case invalidRegion
    case unknownSource
    case unknownLens

    /// Plain words for Skybridge's own chrome. Never includes text from a source.
    public var message: String {
        switch self {
        case .pixelsNotAllowed:
            return "No picture available: pixels are not allowed for this source."
        case .captureUnavailable:
            return "No picture available: capture is not installed or not running."
        case .captureFailed:
            return "No picture available: the capture did not return a picture."
        case .clearedDuringCapture:
            return "No picture kept: imagery was cleared while the still was being taken."
        case .invalidRegion:
            return "That region is not inside the window. Select it again."
        case .unknownSource:
            return "That source is no longer in the workspace."
        case .unknownLens:
            return "That lens no longer exists."
        }
    }
}

/// A full-window still waiting for the user to drag a region over it.
/// The picture itself is `LensImageStore.pendingStill`.
public struct PendingRegionSelection: Equatable, Sendable {
    public var sourceID: SourceID
    /// The lens this selection will replace, or nil for a new lens.
    public var replacing: ExcerptID?
    public var capturedAt: Date
    var framePixelSize: PixelSize
    /// The earlier region, offered as a starting point only when nothing says the window
    /// changed size.
    public var suggestedRegion: UnitRect?
    /// The label to start the field with. Empty unless the window is known unchanged.
    public var prefilledLabel: String
    /// The earlier label, shown as a reminder when it is not prefilled.
    public var previousLabel: String?
    /// Why the user is being asked to select again, in Skybridge's words.
    public var note: String?
}

public enum RecaptureOutcome: Equatable, Sendable {
    /// A current crop of the same region is held beside the cited snapshot.
    case comparisonReady
    /// The window changed size. The lens is marked anchor lost and a selection is open.
    case anchorLost
    /// There was no cited picture to compare with. A selection is open.
    case needsRegionSelection
}

/// Captures lenses. The only route to pixels is `store.services.capture`, and only for
/// sources the privacy policy allows.
@MainActor
@Observable
public final class LensCaptureService: ExcerptCapturing {
    public let images: LensImageStore
    public private(set) var selection: PendingRegionSelection?
    /// The last capture problem for each source, in Skybridge's words.
    public private(set) var notices: [SourceID: String] = [:]
    public private(set) var busySourceIDs: Set<SourceID> = []

    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private let backingScale: @MainActor () -> CGFloat

    /// - Parameter backingScale: Pixels per point assumed for captured frames. The capture
    ///   protocol does not report it, so the main display's scale is the default.
    public init(
        store: WorkspaceStore, images: LensImageStore? = nil,
        backingScale: @escaping @MainActor () -> CGFloat = { NSScreen.main?.backingScaleFactor ?? 2 }
    ) {
        self.store = store
        self.images = images ?? LensImageStore()
        self.backingScale = backingScale
    }

    // MARK: ExcerptCapturing

    /// Captures one still, keeps the crop and returns the excerpt. The excerpt is not added
    /// to the store: the caller does that with `store.addExcerpt`, or uses `addLens`.
    public func captureExcerpt(of source: Source, locator: SourceLocator) async throws -> Excerpt {
        guard RegionCropping.pixelRect(for: locator.region, in: PixelSize(width: 1, height: 1)) != nil
        else { throw LensCaptureError.invalidRegion }
        let frame = try await acquireFrame(of: source.id)
        return try makeExcerpt(from: frame, locator: locator)
    }

    public func image(for excerptID: ExcerptID) -> CGImage? {
        images.image(for: excerptID)
    }

    // MARK: Creating lenses

    /// Captures a lens of `region` and adds it to the workspace.
    @discardableResult
    public func addLens(of sourceID: SourceID, locator: SourceLocator) async throws -> Excerpt {
        guard let store, let source = store.source(sourceID) else {
            throw LensCaptureError.unknownSource
        }
        let excerpt = try await captureExcerpt(of: source, locator: locator)
        store.addExcerpt(excerpt)
        return excerpt
    }

    /// Takes a still for the user to drag a region over. Problems are recorded in `notices`.
    public func beginSelection(for sourceID: SourceID) async {
        await withBusy(sourceID) {
            let frame = try await self.acquireFrame(of: sourceID)
            self.openSelection(frame: frame, replacing: nil, verdict: nil)
        }
    }

    /// Cuts the selected region out of the pending still and discards the rest of it.
    @discardableResult
    public func commitSelection(region: UnitRect, label: String?) throws -> Excerpt {
        guard let selection, let store else { throw LensCaptureError.unknownSource }
        guard let still = images.pendingStill, still.sourceID == selection.sourceID else {
            notices[selection.sourceID] = LensCaptureError.clearedDuringCapture.message
            cancelSelection()
            throw LensCaptureError.clearedDuringCapture
        }
        guard let source = store.source(selection.sourceID) else {
            cancelSelection()
            throw LensCaptureError.unknownSource
        }
        guard LensPictureState.mayDrawStoredPicture(of: source, policy: store.privacy) else {
            cancelSelection()
            throw LensCaptureError.pixelsNotAllowed
        }
        let frame = ThumbnailFrame(sourceID: still.sourceID, image: still.image, capturedAt: still.capturedAt)
        let locator = SourceLocator(region: region, userLabel: label)

        // An invalid region throws here and leaves the selection open to try again.
        let excerpt: Excerpt
        if let id = selection.replacing, store.excerpts.contains(where: { $0.id == id }) {
            excerpt = try makeExcerpt(from: frame, locator: locator, id: id)
            store.updateExcerpt(id) { existing in
                existing.locator = excerpt.locator
                existing.capturedAt = excerpt.capturedAt
                existing.freshness = .snapshot
                // Text read from the old picture says nothing about the new one.
                existing.text = nil
            }
        } else {
            excerpt = try makeExcerpt(from: frame, locator: locator)
            store.addExcerpt(excerpt)
        }
        cancelSelection()
        return excerpt
    }

    /// Ends the selection and drops the full-window still.
    public func cancelSelection() {
        images.setPendingStill(nil)
        selection = nil
    }

    // MARK: Recapture

    /// Takes a current still for an existing lens. The cited snapshot is never replaced
    /// here: the user compares and chooses, or selects the region again.
    @discardableResult
    public func recapture(_ excerptID: ExcerptID) async -> RecaptureOutcome? {
        guard let store, let excerpt = store.excerpts.first(where: { $0.id == excerptID }) else {
            return nil
        }
        var outcome: RecaptureOutcome?
        await withBusy(excerpt.sourceID) {
            // A failed retry must not leave the earlier comparison available for citation.
            self.images.setCandidate(nil, for: excerptID)
            let frame = try await self.acquireFrame(of: excerpt.sourceID)
            // The lens may have been removed while the still was being taken.
            guard let current = store.excerpts.first(where: { $0.id == excerptID }) else {
                throw LensCaptureError.unknownLens
            }
            let size = PixelSize(width: frame.image.width, height: frame.image.height)
            let verdict = AnchorCheck.evaluate(reference: self.images.frameSize(for: excerptID), current: size)
            // Returning to the original dimensions does not restore a lost anchor.
            if current.freshness == .anchorLost {
                self.openSelection(frame: frame, replacing: current, verdict: nil)
                self.selection?.note = "ANCHOR LOST. The window changed size earlier. Select the region again."
                outcome = .anchorLost
                return
            }
            switch verdict {
            case .geometryChanged:
                store.updateExcerpt(excerptID) { $0.freshness = .anchorLost }
                self.openSelection(frame: frame, replacing: current, verdict: verdict)
                outcome = .anchorLost
            case .matches where self.images.picture(for: excerptID) != nil:
                guard let crop = RegionCropping.crop(frame.image, to: current.locator.region) else {
                    throw LensCaptureError.invalidRegion
                }
                self.images.setCandidate(
                    LensImageStore.Picture(
                        sourceID: current.sourceID, image: crop, capturedAt: frame.capturedAt,
                        backingScale: self.backingScale()),
                    for: excerptID)
                outcome = .comparisonReady
            case .matches, .unknownReference:
                self.openSelection(frame: frame, replacing: current, verdict: verdict)
                outcome = .needsRegionSelection
            }
        }
        return outcome
    }

    /// "Replace cited snapshot with current": the compared recapture becomes the lens.
    public func replaceWithCurrent(_ excerptID: ExcerptID) {
        guard let store, let candidate = images.candidate(for: excerptID),
              let frameSize = images.frameSize(for: excerptID),
              store.excerpts.contains(where: { $0.id == excerptID }) else { return }
        images.setPicture(candidate, frameSize: frameSize, for: excerptID)
        store.updateExcerpt(excerptID) { excerpt in
            excerpt.capturedAt = candidate.capturedAt
            excerpt.freshness = .snapshot
            excerpt.text = nil
        }
    }

    /// "Keep cited snapshot": drop the recapture.
    public func keepCited(_ excerptID: ExcerptID) {
        images.setCandidate(nil, for: excerptID)
    }

    // MARK: Editing and removing

    public func setLabel(_ label: String?, for excerptID: ExcerptID) {
        store?.updateExcerpt(excerptID) { $0.locator.userLabel = LensLocatorText.sanitizedLabel(label) }
    }

    public func removeLens(_ excerptID: ExcerptID) {
        if selection?.replacing == excerptID { cancelSelection() }
        images.forget(excerptID)
        store?.removeExcerpt(excerptID)
    }

    public func clearNotice(for sourceID: SourceID) {
        notices[sourceID] = nil
    }

    // MARK: Freshness

    /// Writes the freshness rules' verdicts back to the store so they are saved.
    public func refreshFreshness(now: Date) {
        guard let store else { return }
        for excerpt in store.excerpts {
            let effective = LensFreshnessRules.evaluate(
                stored: excerpt.freshness, capturedAt: excerpt.capturedAt,
                availability: store.source(excerpt.sourceID)?.availability, now: now)
            if effective != excerpt.freshness {
                store.updateExcerpt(excerpt.id) { $0.freshness = effective }
            }
        }
        // A selection whose still was purged has nothing left to select from.
        if let selection, images.pendingStill?.sourceID != selection.sourceID {
            notices[selection.sourceID] = LensCaptureError.clearedDuringCapture.message
            self.selection = nil
        }
    }

    // MARK: Internals

    /// The single place a still is requested. Checks the policy before asking and again
    /// after, because consent can be withdrawn, or everything purged, while it is awaited.
    private func acquireFrame(of sourceID: SourceID) async throws -> ThumbnailFrame {
        guard let store else { throw LensCaptureError.captureUnavailable }
        guard let source = store.source(sourceID) else { throw LensCaptureError.unknownSource }
        guard store.privacy.mayShowPixels(of: source) else { throw LensCaptureError.pixelsNotAllowed }
        guard let capture = store.services.capture else { throw LensCaptureError.captureUnavailable }
        let token = images.purgeToken(for: sourceID)
        let frame: ThumbnailFrame
        do {
            frame = try await capture.captureStill(of: source)
        } catch {
            throw LensCaptureError.captureFailed
        }
        guard frame.sourceID == sourceID, frame.image.width > 0, frame.image.height > 0 else {
            throw LensCaptureError.captureFailed
        }
        guard images.purgeToken(for: sourceID) == token, let after = store.source(sourceID),
              store.privacy.mayShowPixels(of: after) else {
            throw LensCaptureError.clearedDuringCapture
        }
        return frame
    }

    /// Crops, stores only the crop and builds the metadata. The frame is not kept.
    private func makeExcerpt(
        from frame: ThumbnailFrame, locator: SourceLocator, id: ExcerptID = ExcerptID()
    ) throws -> Excerpt {
        guard let crop = RegionCropping.crop(frame.image, to: locator.region) else {
            throw LensCaptureError.invalidRegion
        }
        images.setPicture(
            LensImageStore.Picture(
                sourceID: frame.sourceID, image: crop, capturedAt: frame.capturedAt,
                backingScale: backingScale()),
            frameSize: PixelSize(width: frame.image.width, height: frame.image.height), for: id)
        return Excerpt(
            id: id, sourceID: frame.sourceID,
            locator: SourceLocator(
                region: locator.region, userLabel: LensLocatorText.sanitizedLabel(locator.userLabel)),
            capturedAt: frame.capturedAt, freshness: .snapshot)
    }

    private func openSelection(frame: ThumbnailFrame, replacing excerpt: Excerpt?, verdict: AnchorVerdict?) {
        let size = PixelSize(width: frame.image.width, height: frame.image.height)
        let previousLabel = LensLocatorText.sanitizedLabel(excerpt?.locator.userLabel)
        var pending = PendingRegionSelection(
            sourceID: frame.sourceID, replacing: excerpt?.id, capturedAt: frame.capturedAt,
            framePixelSize: size, suggestedRegion: nil, prefilledLabel: "",
            previousLabel: previousLabel, note: nil)
        switch verdict {
        case nil:
            break
        case .matches:
            // Same window size and the picture was only cleared: offer the old region and
            // label as a starting point. The user still confirms against the still.
            pending.suggestedRegion = excerpt?.locator.region
            pending.prefilledLabel = previousLabel ?? ""
            pending.note = "The picture of this lens was cleared. The earlier region is outlined. "
                + "Check that it still shows the same content before replacing."
        case .unknownReference:
            pending.suggestedRegion = excerpt?.locator.region
            pending.note = "Skybridge cannot tell whether the window changed since this lens was "
                + "captured. The earlier region is outlined as a starting point only."
        case .geometryChanged(let from, let to):
            pending.note = "ANCHOR LOST. The window was \(from.width) × \(from.height) pixels at capture "
                + "and is \(to.width) × \(to.height) now, so the earlier region may show different "
                + "content. Select the region again."
        }
        images.setPendingStill(LensImageStore.PendingStill(
            sourceID: frame.sourceID, image: frame.image, capturedAt: frame.capturedAt))
        selection = pending
    }

    private func withBusy(_ sourceID: SourceID, _ work: @MainActor () async throws -> Void) async {
        // Both new lenses and recaptures may need the one region editor. Reserve it
        // before awaiting a still so late frames cannot replace another selection.
        guard busySourceIDs.isEmpty, selection == nil else { return }
        busySourceIDs.insert(sourceID)
        notices[sourceID] = nil
        defer { busySourceIDs.remove(sourceID) }
        do {
            try await work()
        } catch let error as LensCaptureError {
            notices[sourceID] = error.message
        } catch {
            notices[sourceID] = LensCaptureError.captureFailed.message
        }
    }
}
