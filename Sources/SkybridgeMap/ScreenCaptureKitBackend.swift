import AppKit
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import SkybridgeCore
import VideoToolbox

/// The ScreenCaptureKit side of capture: the system picker, one small `SCStream` per
/// window, and single stills. Public APIs only. Frames stay in memory; nothing here
/// writes a file, and nothing here generates input.
///
/// It holds no policy. `MapCaptureController` checks exclusion, consent and mode before
/// every call that reaches this type.
@MainActor
final class ScreenCaptureKitBackend: NSObject, CaptureBackend {
    private final class StreamBox {
        let stream: SCStream
        let output: StreamOutput
        init(stream: SCStream, output: StreamOutput) {
            self.stream = stream
            self.output = output
        }
    }

    private let windowList: any WindowListProviding
    /// Filters returned by the system picker, by window ID. Session only.
    private var pickedFilters: [UInt32: (filter: SCContentFilter, window: DiscoveredWindow)] = [:]
    /// Windows from `SCShareableContent`, filled only in Full Map mode.
    private var shareableWindows: [UInt32: SCWindow] = [:]
    private var streams: [SourceID: StreamBox] = [:]
    private var pickerContinuation: CheckedContinuation<SCContentFilter?, Error>?
    private var observer: PickerObserver?
    private var presentationID: UUID?
    private let sampleQueue = DispatchQueue(label: "skybridge.map.thumbnails", qos: .utility)

    init(windowList: any WindowListProviding = QuartzWindowListProvider()) {
        self.windowList = windowList
    }

    // MARK: Authorization

    func preflightAuthorization() -> CaptureAuthorization {
        // Reads the current state. Does not prompt.
        CGPreflightScreenCaptureAccess() ? .authorized : .notDetermined
    }

    func requestBroadAccess() async -> CaptureAuthorization {
        do {
            // Asking for shareable content is what makes macOS show the Screen Recording
            // prompt when the grant is missing.
            try await refreshShareableWindows()
            return .authorized
        } catch {
            return .denied
        }
    }

    private func refreshShareableWindows() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(
            true, onScreenWindowsOnly: false)
        shareableWindows = Dictionary(
            content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Picker

    func presentPicker(excludedBundleIDs: [String]) async throws -> DiscoveredWindow? {
        guard pickerContinuation == nil else { throw CaptureError.pickerBusy }
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = .singleWindow
        configuration.excludedBundleIDs = excludedBundleIDs
        configuration.allowsChangingSelectedContent = false
        picker.defaultConfiguration = configuration
        // The SDK documents this as a gate on new (unassociated) picker UI.
        // Never rely on an implicit default when another capture already exists.
        picker.maximumStreamCount = MapCaptureController.pickerLimit
        let id = UUID()
        presentationID = id
        defer { if presentationID == id { presentationID = nil } }
        let request = PickerObserver(id: id) { [weak self] token, result in
            guard let self, self.observer?.id == token else { return }
            self.finishPicker(result)
        }
        observer = request
        let filter = try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<SCContentFilter?, Error>) in
            pickerContinuation = continuation
            picker.add(request)
            picker.isActive = true
            picker.present(using: .window)
        }
        guard presentationID == id, !Task.isCancelled, let filter else { return nil }
        let window = try identify(filter)
        pickedFilters[window.binding.windowID] = (filter, window)
        return window
    }

    /// Works out which single window a picker filter refers to.
    private func identify(_ filter: SCContentFilter) throws -> DiscoveredWindow {
        if #available(macOS 15.2, *) {
            let windows = filter.includedWindows
            guard windows.count == 1, let window = windows.first,
                  let app = window.owningApplication
            else { throw CaptureError.pickedContentNotIdentified }
            let title = window.title ?? ""
            return DiscoveredWindow(
                binding: WindowBinding(processID: app.processID, windowID: window.windowID),
                appName: app.applicationName.isEmpty ? "Unknown app" : app.applicationName,
                bundleID: app.bundleIdentifier.isEmpty ? nil : app.bundleIdentifier,
                title: title.isEmpty ? nil : UntrustedText(title),
                isOnScreen: window.isOnScreen, isMinimized: nil)
        }
        // macOS 14.0 to 15.1 do not say which window a filter holds. Match the filter's
        // rectangle against the public window list and accept only a single exact match.
        let rect = filter.contentRect
        let matches = WindowFilter().discoveredWindows(from: windowList.windowList().filter {
            abs($0.bounds.width - rect.width) <= 1 && abs($0.bounds.height - rect.height) <= 1
                && abs($0.bounds.minX - rect.minX) <= 1 && abs($0.bounds.minY - rect.minY) <= 1
        })
        guard matches.count == 1 else { throw CaptureError.pickedContentNotIdentified }
        return matches[0]
    }

    func hasPickedContent(windowID: UInt32) -> Bool {
        pickedFilters[windowID] != nil
    }

    func forgetPickedContent(windowID: UInt32) {
        pickedFilters.removeValue(forKey: windowID)
    }

    func cancelPicker() {
        // No public dismiss API. End our wait and detach without tearing down
        // another window's active stream or its filter.
        presentationID = nil
        finishPicker(.success(nil))
    }

    private func finishPicker(_ result: Result<SCContentFilter?, Error>) {
        guard let continuation = pickerContinuation else { return }
        pickerContinuation = nil
        if let observer { SCContentSharingPicker.shared.remove(observer) }
        observer = nil
        continuation.resume(with: result)
    }

    // MARK: Streams

    private func filter(for target: CaptureTarget, mode: CaptureMode) async throws -> SCContentFilter {
        let windowID = target.binding.windowID
        switch mode {
        case .curated:
            guard let pick = pickedFilters[windowID],
                  pick.window.binding.processID == target.binding.processID,
                  pick.window.bundleID == target.bundleID else {
                throw CaptureError.refused(.notPicked)
            }
            return pick.filter
        case .fullMap:
            if shareableWindows[windowID] == nil { try await refreshShareableWindows() }
            guard let window = shareableWindows[windowID], let owner = window.owningApplication,
                  owner.processID == target.binding.processID,
                  owner.bundleIdentifier == target.bundleID else {
                throw CaptureError.windowNotShareable
            }
            return SCContentFilter(desktopIndependentWindow: window)
        }
    }

    private static func configuration(
        for filter: SCContentFilter, window: CGSize?, fitting maxPixelSize: CGSize
    ) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        // The kept window description goes out of date when the window is resized, and a
        // picture made with it has the old shape.
        let content = window ?? filter.contentRect.size
        let scale = CGFloat(filter.pointPixelScale)
        let native = CGSize(
            width: max(1, content.width * max(1, scale)),
            height: max(1, content.height * max(1, scale)))
        let ratio = min(1, maxPixelSize.width / native.width, maxPixelSize.height / native.height)
        configuration.width = max(2, Int((native.width * ratio).rounded()) / 2 * 2)
        configuration.height = max(2, Int((native.height * ratio).rounded()) / 2 * 2)
        configuration.scalesToFit = true
        configuration.showsCursor = false
        configuration.capturesAudio = false
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.ignoreShadowsSingleWindow = true
        return configuration
    }

    func startStream(
        for target: CaptureTarget, mode: CaptureMode, settings: ThumbnailSettings,
        onEvent: @escaping @MainActor (CaptureEvent) -> Void
    ) async throws {
        let filter = try await currentFilter(for: target, mode: mode)
        try Task.checkCancellation()
        let configuration = ScreenCaptureKitBackend.configuration(
            for: filter, window: windowSize(of: target.binding.windowID), fitting: settings.maxPixelSize)
        configuration.minimumFrameInterval = CMTime(
            value: 1, timescale: CMTimeScale(settings.framesPerSecond))
        // macOS draws every picture into one of these buffers and cannot reuse one while its
        // picture is still held: by the cache, on screen, waiting or being cropped. With all
        // of them held the stream stops for good.
        configuration.queueDepth = 5

        let output = StreamOutput(onEvent: onEvent)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: sampleQueue)
        let box = StreamBox(stream: stream, output: output)

        if let previous = streams[target.sourceID] { end(previous) }
        streams[target.sourceID] = box
        do {
            try await stream.startCapture()
        } catch {
            if streams[target.sourceID] === box { streams.removeValue(forKey: target.sourceID) }
            box.output.invalidate()
            throw error
        }
        // Stopped or replaced while starting.
        if streams[target.sourceID] !== box { end(box) }
    }

    func stopStream(sourceID: SourceID) {
        guard let box = streams.removeValue(forKey: sourceID) else { return }
        end(box)
    }

    func stopAll() {
        let all = Array(streams.values)
        streams.removeAll()
        all.forEach(end)
        pickedFilters.removeAll()
        shareableWindows.removeAll()
        presentationID = nil
        finishPicker(.success(nil))
        SCContentSharingPicker.shared.isActive = false
    }

    private func end(_ box: StreamBox) {
        // No further frames are delivered from this stream, even if stopping takes a moment.
        box.output.invalidate()
        let stream = box.stream
        Task { try? await stream.stopCapture() }
    }

    func windowSize(of windowID: UInt32) -> CGSize? {
        let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]])?.first
        return (info?[kCGWindowBounds as String] as? NSDictionary)
            .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }?.size
    }

    /// The filter for a window, looked up again if the window was resized since.
    private func currentFilter(for target: CaptureTarget, mode: CaptureMode) async throws -> SCContentFilter {
        let filter = try await filter(for: target, mode: mode)
        guard mode == .fullMap, let size = windowSize(of: target.binding.windowID),
              abs(size.width - filter.contentRect.width) > 1 || abs(size.height - filter.contentRect.height) > 1
        else { return filter }
        try await refreshShareableWindows()
        return try await self.filter(for: target, mode: mode)
    }

    func captureStill(
        of target: CaptureTarget, mode: CaptureMode, maxPixelSize: CGSize
    ) async throws -> CGImage {
        let filter = try await currentFilter(for: target, mode: mode)
        try Task.checkCancellation()
        let configuration = ScreenCaptureKitBackend.configuration(
            for: filter, window: windowSize(of: target.binding.windowID), fitting: maxPixelSize)
        return try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: configuration)
    }
}

/// One observer per presentation. Ignore changes to existing streams and callbacks
/// already queued for a previous presentation, even if a retry is now underway.
private final class PickerObserver: NSObject, SCContentSharingPickerObserver, @unchecked Sendable {
    let id: UUID
    let complete: @MainActor (UUID, Result<SCContentFilter?, Error>) -> Void

    init(id: UUID, complete: @escaping @MainActor (UUID, Result<SCContentFilter?, Error>) -> Void) {
        self.id = id
        self.complete = complete
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        guard stream == nil else { return }
        DispatchQueue.main.async { self.complete(self.id, .success(nil)) }
    }

    func contentSharingPicker(
        _ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?
    ) {
        guard stream == nil else { return }
        DispatchQueue.main.async { self.complete(self.id, .success(filter)) }
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        let message = "macOS could not start the window picker. Try Add a window again. " + error.localizedDescription
        DispatchQueue.main.async { self.complete(self.id, .failure(CaptureError.backend(message))) }
    }
}

/// Receives sample buffers on the capture queue, turns complete frames into `CGImage`s in
/// memory and hands them to the main actor in order.
private final class StreamOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let onEvent: @MainActor (CaptureEvent) -> Void
    private let lock = NSLock()
    private var isValid = true

    init(onEvent: @escaping @MainActor (CaptureEvent) -> Void) {
        self.onEvent = onEvent
    }

    func invalidate() {
        lock.lock()
        isValid = false
        lock.unlock()
    }

    private var valid: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isValid
    }

    private func send(_ event: CaptureEvent) {
        guard valid else { return }
        let onEvent = onEvent
        DispatchQueue.main.async { [weak self] in
            guard let self, self.valid else { return }
            MainActor.assumeIsolated { onEvent(event) }
        }
    }

    func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, sampleBuffer.isValid else { return }
        let now = Date()
        let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        let rawStatus = attachments?.first?[.status] as? Int
        let status = rawStatus.flatMap(SCFrameStatus.init(rawValue:))

        switch status {
        case .complete?, .started?:
            guard let pixelBuffer = sampleBuffer.imageBuffer else {
                send(.idle(at: now))
                return
            }
            var image: CGImage?
            VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &image)
            if let image {
                send(.frame(image, capturedAt: now))
            } else {
                send(.idle(at: now))
            }
        case .idle?:
            send(.idle(at: now))
        case .suspended?, .blank?:
            send(.suspended(at: now))
        case .stopped?:
            send(.stopped(reason: nil))
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        send(.stopped(reason: error.localizedDescription))
    }
}
