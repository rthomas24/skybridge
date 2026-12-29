import CoreGraphics
import Foundation

// The seams between the core and the three features. Each feature implements its
// protocols and registers them on `WorkspaceServices` from its `install(into:)` entry
// point. Nothing here generates pointer or keyboard input, and no protocol may be added
// that does: Skybridge is not a second input controller.

// MARK: Map

/// Finds windows. Implementations must not capture pixels and must report what they
/// cannot see rather than guess (there is no public API for Spaces).
public protocol WindowDiscovering: Sendable {
    func discoverWindows() async throws -> [DiscoveredWindow]
}

public enum CaptureAuthorization: Hashable, Sendable {
    case notDetermined, denied, authorized
}

/// One frame of a source, in memory only.
public struct ThumbnailFrame: @unchecked Sendable {
    public let sourceID: SourceID
    public let image: CGImage
    public let capturedAt: Date
    /// The size of the window itself, in points, when it was looked up for this frame. A
    /// stream keeps the shape it started with, so the picture alone cannot tell of a resize.
    public let windowSize: CGSize?
    public init(sourceID: SourceID, image: CGImage, capturedAt: Date, windowSize: CGSize? = nil) {
        self.sourceID = sourceID
        self.image = image
        self.capturedAt = capturedAt
        self.windowSize = windowSize
    }
}

/// Owns capture. Callers must check `PrivacyPolicy.mayShowPixels(of:)` first; an
/// implementation must also refuse excluded sources itself.
@MainActor
public protocol CaptureControlling: AnyObject {
    var mode: CaptureMode { get }
    var authorization: CaptureAuthorization { get }
    /// Curated mode: present the system picker so the user chooses a window.
    /// Returns the window chosen, or nil if they cancelled.
    func pickWindow() async throws -> DiscoveredWindow?
    /// Full Map mode: ask for broad Screen Recording. Only on the user's explicit request.
    func requestFullMapAccess() async -> CaptureAuthorization
    /// Low-rate frames for a source the user has allowed. Ends when capture stops.
    func thumbnails(for source: Source) -> AsyncStream<ThumbnailFrame>
    /// One frame at reading size, for a lens.
    func captureStill(of source: Source) async throws -> ThumbnailFrame
    func stopCapture(of sourceID: SourceID)
    /// "Stop Skybridge capture": end every stream and drop every cached frame.
    func stopAllCapture()
}

/// A proposed grouping of windows into a task. Only a suggestion until the user confirms.
public struct TaskSuggestion: Hashable, Sendable {
    public var name: String
    public var sourceIDs: [SourceID]
    public init(name: String, sourceIDs: [SourceID]) {
        self.name = name
        self.sourceIDs = sourceIDs
    }
}

public protocol TaskGroupSuggesting: Sendable {
    func suggestTasks(for sources: [Source], existing: [WorkTask]) -> [TaskSuggestion]
}

// MARK: Lenses

/// Anything that holds imagery in memory. The shell calls `purgeAll` on "stop capture",
/// task close, screen lock and permission revocation. Imagery is never written to disk.
@MainActor
public protocol EphemeralImageHolding: AnyObject {
    func purgeAll()
    func purge(sourceID: SourceID)
}

@MainActor
public protocol ExcerptCapturing: AnyObject {
    /// Takes a snapshot of `region` of the source. The image stays in the implementation's
    /// in-memory store, keyed by the returned excerpt's ID.
    func captureExcerpt(of source: Source, locator: SourceLocator) async throws -> Excerpt
    func image(for excerptID: ExcerptID) -> CGImage?
}

// MARK: Navigation

public enum ActivationResult: Hashable, Sendable {
    /// Asked and then observed frontmost.
    case activated
    /// Asked; could not confirm it came forward.
    case requestedUnconfirmed
    /// Skybridge cannot raise it. Tell the user where it is so they can reveal it by hand.
    case manualRevealNeeded(reason: String)
    case sourceUnavailable
}

/// Brings a source's window forward. Takes an `AuthorizedCommand`, so it cannot be driven
/// by anything other than Skybridge's own chrome.
@MainActor
public protocol WindowActivating: AnyObject {
    func activate(_ source: Source, authorizedBy command: AuthorizedCommand) async -> ActivationResult
}

/// Watches for anything that should flip the strip to "needs recheck", and gathers focus
/// evidence on request. Must work, honestly, without Accessibility: in that case it
/// reports `.windowList` evidence, which can never support "active".
@MainActor
public protocol FocusEvidenceProviding: AnyObject {
    var events: AsyncStream<InvalidationEvent> { get }
    func checkFocus(for target: TargetDescriptor) async -> FocusEvidence
}

/// The live status strip: a `StatusStateMachine` wired to real events.
@MainActor
public protocol StatusControlling: AnyObject {
    func setIntendedTarget(_ target: TargetDescriptor?)
    /// The explicit "Recheck target" control.
    func recheck() async
}

// MARK: Persistence

public protocol WorkspacePersisting: Sendable {
    func load() throws -> WorkspaceSnapshot?
    func save(_ snapshot: WorkspaceSnapshot) throws
}
