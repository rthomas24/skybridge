import CoreGraphics
import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeLenses

/// Counts how many synthetic frames have had their pixel memory released.
final class ReleaseCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var released: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

enum SyntheticImage {
    /// A frame whose pixel at (x, y), origin top-left, is (R: x, G: y, B: 200).
    /// Built in memory from raw bytes; nothing is read from or written to disk.
    static func make(width: Int, height: Int, counter: ReleaseCounter? = nil) -> CGImage {
        precondition(width <= 255 && height <= 255)
        let count = width * height * 4
        let bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                bytes[offset] = UInt8(x)
                bytes[offset + 1] = UInt8(y)
                bytes[offset + 2] = 200
                bytes[offset + 3] = 255
            }
        }
        let info = counter.map { Unmanaged.passRetained($0).toOpaque() }
        let provider = CGDataProvider(
            dataInfo: info, data: bytes, size: count,
            releaseData: { info, data, _ in
                if let info {
                    Unmanaged<ReleaseCounter>.fromOpaque(info).takeRetainedValue().increment()
                }
                UnsafeMutableRawPointer(mutating: data).deallocate()
            })!
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// The (R, G) of the pixel at (x, y), origin top-left.
    static func pixel(_ image: CGImage, x: Int, y: Int) -> (r: Int, g: Int) {
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        buffer.withUnsafeMutableBytes { raw in
            let context = CGContext(
                data: raw.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let offset = (y * image.width + x) * 4
        return (Int(buffer[offset]), Int(buffer[offset + 1]))
    }
}

struct FakeCaptureFailure: Error {}

/// Stands in for the Map feature's capture. Returns synthetic frames and records every
/// request, so tests can prove it was never asked.
@MainActor
final class FakeCapture: CaptureControlling {
    var mode: CaptureMode = .curated
    var authorization: CaptureAuthorization = .authorized
    var frameSize = PixelSize(width: 100, height: 80)
    var capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
    var shouldThrow = false
    var answerForSource: SourceID?
    var duringCapture: (() -> Void)?
    let counter = ReleaseCounter()
    private(set) var stillRequests: [SourceID] = []
    private(set) var framesMade = 0

    func pickWindow() async throws -> DiscoveredWindow? { nil }
    func requestFullMapAccess() async -> CaptureAuthorization { .denied }
    func thumbnails(for source: Source) -> AsyncStream<ThumbnailFrame> { AsyncStream { $0.finish() } }
    func stopCapture(of sourceID: SourceID) {}
    func stopAllCapture() {}

    func captureStill(of source: Source) async throws -> ThumbnailFrame {
        stillRequests.append(source.id)
        await Task.yield()
        duringCapture?()
        if shouldThrow { throw FakeCaptureFailure() }
        framesMade += 1
        return ThumbnailFrame(
            sourceID: answerForSource ?? source.id,
            image: SyntheticImage.make(width: frameSize.width, height: frameSize.height, counter: counter),
            capturedAt: capturedAt)
    }
}

@MainActor
struct World {
    let store = WorkspaceStore()
    let capture = FakeCapture()
    let service: LensCaptureService
    let taskID: TaskID

    init() {
        service = LensCaptureService(store: store, backingScale: { 2 })
        store.services.excerpts = service
        store.services.imageHolders.append(service.images)
        store.services.capture = capture
        taskID = store.addTask(name: "Launch").id
    }

    /// A consented, available source: the only kind that may be captured.
    @discardableResult
    func addSource(
        alias: String = "Signed plan", bundle: String? = "com.apple.Preview", windowID: UInt32 = 1,
        consent: Bool = true, availability: SourceAvailability = .available
    ) -> Source {
        let window = DiscoveredWindow(
            binding: WindowBinding(processID: 10, windowID: windowID), appName: "Preview",
            bundleID: bundle, title: UntrustedText("Launch plan (signed).pdf"))
        let source = store.addSource(from: window, alias: alias, in: taskID)
        if consent { store.setPixelConsent(.pixelsAllowed, for: source.id) }
        if store.source(source.id)?.availability != .excluded {
            store.updateSource(source.id) { $0.availability = availability }
        }
        return store.source(source.id)!
    }

    /// Lets autoreleased frames go before a test asserts they were released.
    func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }
}
