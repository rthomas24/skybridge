import Foundation

/// A rectangle in unit coordinates (0…1) within a window, origin top-left.
public struct UnitRect: Codable, Hashable, Sendable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
    public static let full = UnitRect(x: 0, y: 0, width: 1, height: 1)
    public var isValid: Bool {
        width > 0 && height > 0 && x >= 0 && y >= 0 && x + width <= 1.000001
            && y + height <= 1.000001
    }
}

/// Where in a source an excerpt came from.
public struct SourceLocator: Codable, Hashable, Sendable {
    /// The part of the window that was selected. Always known.
    public var region: UnitRect
    /// A locator the user typed, such as "p. 6 · §4" or "row 18". Skybridge never invents
    /// a page or a cell: without this, the excerpt is described by window, region and time.
    public var userLabel: String?
    public init(region: UnitRect, userLabel: String? = nil) {
        self.region = region
        self.userLabel = userLabel
    }
}

public enum Freshness: Codable, Hashable, Sendable {
    /// A still, true as of its capture time. The default for a cropped excerpt.
    case snapshot
    /// An updating view the user asked for.
    case live
    /// The source is known to have changed or stopped delivering since capture.
    case stale(since: Date)
    /// The source scrolled, resized or navigated; the region may no longer show the same
    /// content. Never silently relabel the new pixels.
    case anchorLost
}

/// A lens: a readable piece of a source, with where it came from and when.
/// The picture itself lives in memory only (see `EphemeralImageHolding`) and is not here.
public struct Excerpt: Identifiable, Codable, Hashable, Sendable {
    public let id: ExcerptID
    public var sourceID: SourceID
    public var locator: SourceLocator
    public var capturedAt: Date
    public var freshness: Freshness
    /// Text read from the excerpt, if any. Untrusted, and possibly misread: show the
    /// original region for anything that matters.
    public var text: UntrustedText?

    public init(
        id: ExcerptID = ExcerptID(), sourceID: SourceID, locator: SourceLocator,
        capturedAt: Date, freshness: Freshness = .snapshot, text: UntrustedText? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.locator = locator
        self.capturedAt = capturedAt
        self.freshness = freshness
        self.text = text
    }
}
