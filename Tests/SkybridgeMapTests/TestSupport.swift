import CoreGraphics
import Foundation
import SkybridgeCore
@testable import SkybridgeMap

/// A tiny in-memory image. Never written anywhere.
func testImage(width: Int = 2, height: Int = 2) -> CGImage {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return context.makeImage()!
}

func window(
    _ id: UInt32, pid: Int32 = 100, app: String = "TextEdit",
    bundle: String? = "com.apple.TextEdit", title: String? = nil, onScreen: Bool? = true,
    minimized: Bool? = nil
) -> DiscoveredWindow {
    DiscoveredWindow(
        binding: WindowBinding(processID: pid, windowID: id), appName: app, bundleID: bundle,
        title: title.map(UntrustedText.init), isOnScreen: onScreen, isMinimized: minimized)
}

/// Stands in for ScreenCaptureKit. Records every request so tests can prove what was, and
/// was not, asked for. Touches no system API.
@MainActor
final class FakeCaptureBackend: CaptureBackend {
    var preflight: CaptureAuthorization = .notDetermined
    var broadAccessResult: CaptureAuthorization = .authorized
    var holdPicker = false
    var pickerError: Error?
    private var pending: CheckedContinuation<DiscoveredWindow?, Never>?
    func cancelPicker() {
        pending?.resume(returning: nil)
        pending = nil
    }

    var pickerResult: DiscoveredWindow?
    var pickerExclusions: [[String]] = []
    var picked: Set<UInt32> = []
    var startFails = false
    var beforeReply: (() -> Void)?

    var broadAccessRequests = 0
    var startRequests: [CaptureTarget] = []
    var startModes: [CaptureMode] = []
    var stillModes: [CaptureMode] = []
    var stillRequests: [CaptureTarget] = []
    var stopRequests: [SourceID] = []
    var stopAllCount = 0
    var handlers: [SourceID: @MainActor (CaptureEvent) -> Void] = [:]

    func preflightAuthorization() -> CaptureAuthorization { preflight }

    func requestBroadAccess() async -> CaptureAuthorization {
        broadAccessRequests += 1
        beforeReply?()
        return broadAccessResult
    }

    func presentPicker(excludedBundleIDs: [String]) async throws -> DiscoveredWindow? {
        pickerExclusions.append(excludedBundleIDs)
        if let pickerError { throw pickerError }
        if holdPicker { return await withCheckedContinuation { pending = $0 } }
        beforeReply?()
        if let pickerResult { picked.insert(pickerResult.binding.windowID) }
        return pickerResult
    }

    func hasPickedContent(windowID: UInt32) -> Bool { picked.contains(windowID) }
    func forgetPickedContent(windowID: UInt32) { picked.remove(windowID) }

    func startStream(
        for target: CaptureTarget, mode: CaptureMode, settings: ThumbnailSettings,
        onEvent: @escaping @MainActor (CaptureEvent) -> Void
    ) async throws {
        startRequests.append(target)
        startModes.append(mode)
        if startFails { throw CaptureError.windowNotShareable }
        handlers[target.sourceID] = onEvent
    }

    func stopStream(sourceID: SourceID) {
        stopRequests.append(sourceID)
        handlers.removeValue(forKey: sourceID)
    }

    func stopAll() {
        stopAllCount += 1
        handlers.removeAll()
        picked.removeAll()
    }

    func captureStill(
        of target: CaptureTarget, mode: CaptureMode, maxPixelSize: CGSize
    ) async throws -> CGImage {
        stillRequests.append(target)
        stillModes.append(mode)
        await holdStill?()
        beforeReply?()
        return testImage()
    }

    /// Keeps a still from returning until the test lets it.
    var holdStill: (() async -> Void)?

    /// Delivers an event as a live stream would, even after a stop, to model late frames.
    var lateHandlers: [SourceID: @MainActor (CaptureEvent) -> Void] = [:]
}

final class FakeDiscovery: WindowDiscovering, @unchecked Sendable {
    private let lock = NSLock()
    private var _windows: [DiscoveredWindow]
    init(_ windows: [DiscoveredWindow] = []) { _windows = windows }
    var windows: [DiscoveredWindow] {
        get { lock.lock(); defer { lock.unlock() }; return _windows }
        set { lock.lock(); _windows = newValue; lock.unlock() }
    }
    func discoverWindows() async throws -> [DiscoveredWindow] { windows }
}

/// A store with the Map installed on fakes.
@MainActor
struct Harness {
    let store = WorkspaceStore()
    let backend = FakeCaptureBackend()
    let discovery = FakeDiscovery()
    let model: MapModel

    init() {
        model = MapFeature.install(into: store, backend: backend, discovery: discovery)
    }

    var capture: MapCaptureController { model.capture }

    /// Lets queued main-actor tasks (stream start, consumers) run.
    func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(20))
        for _ in 0..<20 { await Task.yield() }
    }
}

/// A small deterministic generator so property-style tests are repeatable.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var z = state
        z ^= z >> 33
        z = z &* 0xFF51_AFD7_ED55_8CCD
        z ^= z >> 33
        return z
    }
}
