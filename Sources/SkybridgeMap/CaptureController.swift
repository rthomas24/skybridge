import CoreGraphics
import Foundation
import Observation
import SkybridgeCore

/// What a stream is asked to capture.
public struct CaptureTarget: Hashable, Sendable {
    public var sourceID: SourceID
    public var binding: WindowBinding
    public var bundleID: String?

    public init(sourceID: SourceID, binding: WindowBinding, bundleID: String?) {
        self.sourceID = sourceID
        self.binding = binding
        self.bundleID = bundleID
    }
}

/// Thumbnails are for finding, not reading: small, and no faster than that takes.
public struct ThumbnailSettings: Hashable, Sendable {
    /// Longest edges of the output, in pixels.
    public var maxPixelSize: CGSize
    /// Frames per second at most, between 1 and 15. macOS sends none while nothing changes.
    public var framesPerSecond: Int

    public init(maxPixelSize: CGSize = CGSize(width: 480, height: 320), framesPerSecond: Int = 2) {
        self.maxPixelSize = maxPixelSize
        self.framesPerSecond = min(15, max(1, framesPerSecond))
    }

    /// For a window with a watched part: sharp enough to read small text in the crop, and
    /// slower to make up for it.
    public static let watched = ThumbnailSettings(maxPixelSize: CGSize(width: 2560, height: 1600), framesPerSecond: 5)
}

/// What a running stream reports.
public enum CaptureEvent: @unchecked Sendable {
    case frame(CGImage, capturedAt: Date)
    /// The stream is alive and the content did not change.
    case idle(at: Date)
    /// The system suspended updates (for example the window was minimised).
    case suspended(at: Date)
    case stopped(reason: String?)
}

public enum CaptureError: Error, Hashable, Sendable {
    case refused(CaptureRefusal)
    case pickerBusy
    case pickerTimedOut
    case pickerLimit
    /// The picker returned something that is not exactly one identifiable window.
    case pickedContentNotIdentified
    /// The user picked a window of an excluded app. Nothing is kept.
    case pickedExcludedApp
    case windowNotShareable
    case backend(String)

    public var displayText: String {
        switch self {
        case .refused(.excluded): return "That app is excluded and is never captured."
        case .refused(.noConsent): return "Pixels are not allowed for that source."
        case .refused(.captureStopped): return "Capture is stopped."
        case .refused(.notPicked): return "Pick that window first."
        case .refused(.notAuthorized): return "Screen Recording is not granted."
        case .refused: return "That source has no window to capture."
        case .pickerTimedOut:
            return "No window was received within 30 seconds. Dismiss any open macOS picker, then try Add a window again."
        case .pickerLimit:
            return "Remove a preview before adding another. Skybridge supports up to 12 live windows."
        case .pickerBusy: return "The window picker is already open."
        case .pickedContentNotIdentified:
            return "Skybridge could not tell which single window was picked. Nothing was shared."
        case .pickedExcludedApp:
            return "That app is excluded. Nothing was shared."
        case .windowNotShareable: return "macOS did not offer that window for capture."
        case .backend(let text): return text
        }
    }
}

/// The operating-system side of capture. The real one wraps ScreenCaptureKit; tests use a
/// fake so that no test ever asks macOS for screen content or a permission.
///
/// A backend holds no policy. `MapCaptureController` decides what may be captured and only
/// then calls it.
@MainActor
public protocol CaptureBackend: AnyObject {
    /// The current Screen Recording state, read without prompting.
    func preflightAuthorization() -> CaptureAuthorization
    /// Asks macOS for broad Screen Recording access. May show a system prompt.
    func requestBroadAccess() async -> CaptureAuthorization
    /// Shows the system window picker. Returns nil if the user cancels.
    func presentPicker(excludedBundleIDs: [String]) async throws -> DiscoveredWindow?
    /// End only the pending picker operation, resuming presentPicker with nil.
    func cancelPicker()
    /// Whether the user has picked this window in the system picker this session.
    func hasPickedContent(windowID: UInt32) -> Bool
    func forgetPickedContent(windowID: UInt32)
    func startStream(
        for target: CaptureTarget, mode: CaptureMode, settings: ThumbnailSettings,
        onEvent: @escaping @MainActor (CaptureEvent) -> Void
    ) async throws
    func stopStream(sourceID: SourceID)
    /// Ends every stream and forgets every picked window.
    func stopAll()
    func captureStill(
        of target: CaptureTarget, mode: CaptureMode, maxPixelSize: CGSize
    ) async throws -> CGImage
    /// The window's size right now, in points, or nil when it cannot be told.
    func windowSize(of windowID: UInt32) -> CGSize?
}

public extension CaptureBackend {
    func windowSize(of windowID: UInt32) -> CGSize? { nil }
}

/// Owns capture for the whole app and is the one place the privacy rules are enforced
/// before any pixels are requested.
///
/// - Curated mode (the default): a source can be captured only after the user picked its
///   window in the system picker.
/// - Full Map mode: entered only through `requestFullMapAccess()`, which the Map calls
///   from an explicit control. It never switches by itself, and a saved preference does
///   not turn it back on at launch.
/// - In both modes the backend is asked for nothing unless the source is not excluded and
///   the user allowed its pixels (`PrivacyPolicy.mayShowPixels`).
/// - After `stopAllCapture()` nothing starts again until the user resumes or picks.
@MainActor
@Observable
public final class MapCaptureController: CaptureControlling {
    public enum StreamState: Hashable, Sendable {
        case starting
        case running
        case failed(String)
    }

    public private(set) var mode: CaptureMode = .curated
    public private(set) var authorization: CaptureAuthorization
    /// True after "stop capture" until the user resumes.
    public private(set) var isStopped = false
    public private(set) var streamStates: [SourceID: StreamState] = [:]

    @ObservationIgnored public var settings = ThumbnailSettings()
    /// Whether part of this window is being watched. Read when its stream starts and for
    /// each of its frames.
    @ObservationIgnored public var isWatched: (Source) -> Bool = { _ in false }
    @ObservationIgnored private let backend: any CaptureBackend
    @ObservationIgnored private let policy: () -> PrivacyPolicy
    @ObservationIgnored private let currentSource: (SourceID) -> Source?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var continuations: [SourceID: AsyncStream<ThumbnailFrame>.Continuation] = [:]
    @ObservationIgnored private var streamModes: [SourceID: CaptureMode] = [:]
    @ObservationIgnored private var generations: [SourceID: Int] = [:]
    @ObservationIgnored private var lastSignals: [SourceID: Date] = [:]
    @ObservationIgnored private var suspended: Set<SourceID> = []
    // A stop invalidates even suspended prompts and stills that finish after a resume.
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var starts: [SourceID: Task<Void, Never>] = [:]
    @ObservationIgnored private var nextGeneration = 0

    /// - Parameters:
    ///   - policy: The live privacy policy. Read at every decision, never cached.
    ///   - currentSource: The store's current copy of a source, so a stale value passed by
    ///     a caller cannot carry consent that has since been revoked.
    public init(
        backend: any CaptureBackend, policy: @escaping () -> PrivacyPolicy,
        currentSource: @escaping (SourceID) -> Source?, now: @escaping () -> Date = Date.init
    ) {
        self.backend = backend
        self.policy = policy
        self.currentSource = currentSource
        self.now = now
        self.authorization = backend.preflightAuthorization()
    }

    static let pickerLimit = 12
    var pickerTimeout: Duration = .seconds(30)
    private var pickerID: UUID?
    public var isPicking: Bool { pickerID != nil }

    public func cancelPicking() {
        guard isPicking else { return }
        pickerID = nil
        backend.cancelPicker()
    }

    public var activeStreamCount: Int { continuations.count }

    public func isStreaming(_ sourceID: SourceID) -> Bool {
        continuations[sourceID] != nil
    }

    /// When the stream for a source last reported anything at all.
    public func lastSignal(for sourceID: SourceID) -> Date? { lastSignals[sourceID] }

    public func isSuspended(_ sourceID: SourceID) -> Bool { suspended.contains(sourceID) }

    public func hasPicked(_ source: Source) -> Bool {
        guard let binding = source.binding else { return false }
        return backend.hasPickedContent(windowID: binding.windowID)
    }

    /// Drops the pick for one window, so Curated capture of it needs a new pick.
    public func forgetPick(windowID: UInt32) {
        backend.forgetPickedContent(windowID: windowID)
    }

    /// Why this source may not be captured right now, or nil if it may. Every path that
    /// reaches the backend goes through here first.
    public func refusal(for source: Source) -> CaptureRefusal? {
        if isStopped { return .captureStopped }
        guard let current = currentSource(source.id) else { return .unknownSource }
        let policy = policy()
        if policy.isExcluded(current) { return .excluded }
        guard current.pixelConsent == .pixelsAllowed else { return .noConsent }
        guard policy.mayShowPixels(of: current), let binding = current.binding else {
            return .noLiveWindow
        }
        switch route(for: current) {
        case .curated:
            return backend.hasPickedContent(windowID: binding.windowID) ? nil : .notPicked
        case .fullMap:
            return authorization == .authorized ? nil : .notAuthorized
        }
    }

    /// A picker filter remains authoritative even while other windows use broad access.
    private func route(for source: Source) -> CaptureMode {
        hasPicked(source) ? .curated : mode
    }

    // MARK: CaptureControlling

    public func pickWindow() async throws -> DiscoveredWindow? {
        let policy = policy()
        guard !isPicking else { throw CaptureError.pickerBusy }
        guard activeStreamCount < Self.pickerLimit else { throw CaptureError.pickerLimit }
        try Task.checkCancellation()
        let id = UUID()
        pickerID = id
        var expired = false
        let timeout = Task { @MainActor [weak self, delay = pickerTimeout] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.pickerID == id else { return }
            expired = true
            self.backend.cancelPicker()
        }
        defer {
            timeout.cancel()
            if pickerID == id { pickerID = nil }
        }
        let requestedSession = session
        var excluded = Array(policy.excludedBundleIDs).sorted()
        if let own = Bundle.main.bundleIdentifier { excluded.append(own) }
        let response: DiscoveredWindow?
        do {
            response = try await withTaskCancellationHandler {
                try await backend.presentPicker(excludedBundleIDs: excluded)
            } onCancel: {
                Task { @MainActor [weak self] in
                    guard self?.pickerID == id else { return }
                    self?.cancelPicking()
                }
            }
        } catch {
            guard pickerID == id, !Task.isCancelled else { return nil }
            throw error
        }
        guard pickerID == id, requestedSession == session, !Task.isCancelled else {
            if let response { backend.forgetPickedContent(windowID: response.binding.windowID) }
            return nil
        }
        // A real reply may have won the continuation race just before the watchdog.
        guard let window = response else {
            if expired { throw CaptureError.pickerTimedOut }
            return nil
        }
        // The picker is asked to leave excluded apps out, but the rule is checked here too.
        if self.policy().isExcluded(bundleID: window.bundleID) {
            backend.forgetPickedContent(windowID: window.binding.windowID)
            throw CaptureError.pickedExcludedApp
        }
        // Picking a window is an explicit request to capture, so it ends a "stopped" state.
        if isStopped { mode = .curated }
        isStopped = false
        return window
    }

    public func requestFullMapAccess() async -> CaptureAuthorization {
        let requestedSession = session
        let result = await backend.requestBroadAccess()
        guard requestedSession == session else { return .notDetermined }
        authorization = result
        if result == .authorized {
            mode = .fullMap
            isStopped = false
        } else {
            mode = .curated
            // A lost broad grant cannot invalidate an independent picker share.
            for id in streamModes.compactMap({ $0.value == .fullMap ? $0.key : nil }) {
                stopCapture(of: id)
            }
        }
        return result
    }

    /// Back to Curated. Every stream ends; only windows picked in the system picker can
    /// start again.
    public func useCuratedMode() {
        cancelPicking()
        session += 1
        guard mode != .curated else { return }
        endAllStreams()
        mode = .curated
    }

    /// Explicit "Resume capture" after a stop.
    public func resumeCapture() {
        isStopped = false
    }

    public func thumbnails(for source: Source) -> AsyncStream<ThumbnailFrame> {
        guard refusal(for: source) == nil, let current = currentSource(source.id),
              let binding = current.binding
        else {
            return AsyncStream { $0.finish() }
        }
        // One stream per source: a second request replaces the first.
        stopCapture(of: source.id)

        let sourceID = source.id
        nextGeneration += 1
        let generation = nextGeneration
        generations[sourceID] = generation
        streamStates[sourceID] = .starting

        let (stream, continuation) = AsyncStream<ThumbnailFrame>.makeStream(
            bufferingPolicy: .bufferingNewest(1))
        continuations[sourceID] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generations[sourceID] == generation else { return }
                self.stopCapture(of: sourceID)
            }
        }

        let target = CaptureTarget(sourceID: sourceID, binding: binding, bundleID: current.bundleID)
        let mode = route(for: current)
        streamModes[sourceID] = mode
        let settings = isWatched(current) ? .watched : settings
        starts[sourceID] = Task { @MainActor [weak self] in
            guard let self, self.generations[sourceID] == generation else { return }
            defer {
                if self.generations[sourceID] == generation { self.starts[sourceID] = nil }
            }
            guard self.refusal(for: current) == nil else {
                self.stopCapture(of: sourceID)
                return
            }
            self.seed(target, mode: mode, generation: generation, size: settings.maxPixelSize)
            do {
                try await self.backend.startStream(for: target, mode: mode, settings: settings) {
                    [weak self] event in
                    self?.handle(event, sourceID: sourceID, generation: generation)
                }
                if self.generations[sourceID] == generation {
                    if self.streamStates[sourceID] == .starting {
                        self.streamStates[sourceID] = .running
                    }
                } else {
                    // Stopped while it was starting: make sure the backend lets go, unless
                    // a newer stream for the same source has taken its place.
                    if self.generations[sourceID] == nil {
                        self.backend.stopStream(sourceID: sourceID)
                    }
                }
            } catch {
                guard self.generations[sourceID] == generation else { return }
                self.stopCapture(of: sourceID)
                self.streamStates[sourceID] = .failed(MapCaptureController.describe(error))
            }
        }
        return stream
    }

    /// A stream sends a frame when the picture changes, so a window that is sitting still
    /// can leave its tile empty for a long time. One still, asked for as the stream
    /// starts, fills the tile at once. It is dropped if a live frame got there first or
    /// if anything about the source changed meanwhile.
    private func seed(_ target: CaptureTarget, mode: CaptureMode, generation: Int, size: CGSize) {
        let sourceID = target.sourceID
        Task { @MainActor [weak self] in
            guard let self,
                  let image = try? await self.backend.captureStill(of: target, mode: mode, maxPixelSize: size),
                  self.generations[sourceID] == generation, self.lastSignals[sourceID] == nil,
                  let continuation = self.continuations[sourceID],
                  let source = self.currentSource(sourceID), self.refusal(for: source) == nil
            else { return }
            let at = self.now()
            self.lastSignals[sourceID] = at
            continuation.yield(ThumbnailFrame(sourceID: sourceID, image: image, capturedAt: at,
                                              windowSize: self.watchedSize(of: source)))
        }
    }

    public func captureStill(of source: Source) async throws -> ThumbnailFrame {
        if let refusal = refusal(for: source) { throw CaptureError.refused(refusal) }
        guard let current = currentSource(source.id), let binding = current.binding else {
            throw CaptureError.refused(.noLiveWindow)
        }
        let target = CaptureTarget(sourceID: source.id, binding: binding, bundleID: current.bundleID)
        let requestedSession = session
        let before = backend.windowSize(of: binding.windowID)
        let image = try await backend.captureStill(
            of: target, mode: route(for: current), maxPixelSize: CGSize(width: 2400, height: 1600))
        // Consent may have been withdrawn while the still was being taken.
        if let refusal = refusal(for: source) { throw CaptureError.refused(refusal) }
        guard requestedSession == session else { throw CaptureError.refused(.captureStopped) }
        // Resized while the still was being taken: its shape cannot be trusted.
        let size = backend.windowSize(of: binding.windowID)
        return ThumbnailFrame(sourceID: source.id, image: image, capturedAt: now(), windowSize: size == before ? size : nil)
    }

    public func stopCapture(of sourceID: SourceID) {
        starts.removeValue(forKey: sourceID)?.cancel()
        streamModes.removeValue(forKey: sourceID)
        let wasKnown = generations.removeValue(forKey: sourceID) != nil
        lastSignals.removeValue(forKey: sourceID)
        suspended.remove(sourceID)
        streamStates.removeValue(forKey: sourceID)
        if let continuation = continuations.removeValue(forKey: sourceID) {
            continuation.finish()
        }
        if wasKnown { backend.stopStream(sourceID: sourceID) }
    }

    public func stopAllCapture() {
        cancelPicking()
        session += 1
        endAllStreams()
        // Also forgets the windows picked in Curated mode: after a stop, sharing a window
        // again takes a new, explicit pick.
        backend.stopAll()
        isStopped = true
    }

    // MARK: Internals

    private func endAllStreams() {
        for sourceID in Array(generations.keys) { stopCapture(of: sourceID) }
        streamStates.removeAll()
        lastSignals.removeAll()
        suspended.removeAll()
    }

    private func handle(_ event: CaptureEvent, sourceID: SourceID, generation: Int) {
        // Late callbacks from a stream that has been stopped or replaced are dropped.
        guard generations[sourceID] == generation, let continuation = continuations[sourceID]
        else { return }
        // Re-check on every frame: consent, exclusion and "stop" take effect at once, even
        // if a frame was already on its way.
        guard let source = currentSource(sourceID), refusal(for: source) == nil else {
            stopCapture(of: sourceID)
            return
        }
        switch event {
        case .frame(let image, let capturedAt):
            lastSignals[sourceID] = capturedAt
            suspended.remove(sourceID)
            if streamStates[sourceID] != .running { streamStates[sourceID] = .running }
            continuation.yield(ThumbnailFrame(sourceID: sourceID, image: image, capturedAt: capturedAt,
                                              windowSize: watchedSize(of: source)))
        case .idle(let at):
            lastSignals[sourceID] = at
            suspended.remove(sourceID)
        case .suspended:
            suspended.insert(sourceID)
        case .stopped(let reason):
            stopCapture(of: sourceID)
            // Even a clean system stop must not silently restart on the next refresh.
            streamStates[sourceID] = .failed(reason?.isEmpty == false ? reason! : "Sharing ended. Choose the window again.")
        }
    }

    /// Looked up only for watched windows, so other previews cost nothing extra.
    private func watchedSize(of source: Source) -> CGSize? {
        guard isWatched(source), let binding = source.binding else { return nil }
        return backend.windowSize(of: binding.windowID)
    }

    static func describe(_ error: Error) -> String {
        if let error = error as? CaptureError { return error.displayText }
        return error.localizedDescription
    }
}
