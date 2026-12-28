import Testing
import SkybridgeCore
@testable import SkybridgeMap

@MainActor @Suite struct MixedCaptureTests {
    @Test func broadAccessLossPreservesOnlyPrivatePickerStreams() async throws {
        let h = Harness()
        h.model.applyDiscovered([window(1), window(2)])
        let broad = h.store.sources[0]
        await h.model.enableFullMap()
        h.model.allowPixels(for: broad.id)
        await h.settle()
        h.backend.pickerResult = window(2)
        let picked = try #require(await h.model.pickWindow())
        await h.settle()
        #expect(h.backend.startModes == [.fullMap, .curated])
        let source = try #require(h.store.source(picked))
        _ = try await h.capture.captureStill(of: source)
        // Each stream also asks for one still as it starts. The explicit one comes last.
        #expect(h.backend.stillModes.last == .curated)
        h.backend.broadAccessResult = .denied
        await h.model.enableFullMap()
        await h.settle()
        #expect(h.capture.mode == .curated)
        #expect(h.store.privacy.captureMode == .curated)
        #expect(!h.capture.isStreaming(broad.id))
        #expect(h.capture.isStreaming(picked))
        #expect(h.backend.stopRequests == [broad.id])
        #expect(h.capture.refusal(for: source) == nil)
        #expect(h.backend.startRequests.count == 2)
    }

    @Test func pickerAfterStopNeverResumesPreviousGroup() async throws {
        let h = Harness()
        h.model.applyDiscovered([window(1), window(2)])
        await h.model.enableFullMap()
        h.model.allowPixels(for: h.store.sources[0].id)
        await h.settle()
        h.store.stopCaptureAndPurge()
        h.backend.pickerResult = window(2)
        let picked = try #require(await h.model.pickWindow())
        await h.settle()
        #expect(h.capture.mode == .curated)
        #expect(h.capture.isStreaming(picked))
        #expect(h.capture.activeStreamCount == 1)
        #expect(h.backend.startModes == [.fullMap, .curated])
        #expect(h.backend.broadAccessRequests == 1)
    }
}
