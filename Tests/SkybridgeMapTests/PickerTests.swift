import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeMap

@MainActor @Suite struct PickerTests {
    @Test func missingSecondCallbackTimesOutWithoutStoppingFirstAndRetryWorks() async throws {
        let h = Harness()
        h.backend.pickerResult = window(1)
        let first = try #require(await h.model.pickWindow())
        await h.settle()
        h.backend.holdPicker = true
        h.capture.pickerTimeout = .milliseconds(10)
        #expect(await h.model.pickWindow() == nil)
        #expect(!h.model.isPicking)
        #expect(h.model.notice == CaptureError.pickerTimedOut.displayText)
        #expect(h.capture.isStreaming(first))
        #expect(h.backend.picked == [1])
        #expect(h.backend.broadAccessRequests == 0)
        #expect(h.backend.stopAllCount == 0)

        h.backend.holdPicker = false
        h.backend.pickerResult = window(2)
        let second = try #require(await h.model.pickWindow())
        await h.settle()
        #expect(h.model.notice == nil)
        #expect(h.capture.isStreaming(first))
        #expect(h.capture.isStreaming(second))
        #expect(h.backend.startRequests.count == 2)
    }

    @Test func manualCancelAndTaskCancelBothReleasePicker() async throws {
        for taskCancel in [false, true] {
            let h = Harness()
            h.backend.holdPicker = true
            let pending = Task { await h.model.pickWindow() }
            await h.settle()
            #expect(h.model.isPicking)
            #expect(await h.model.pickWindow() == nil)
            #expect(h.backend.pickerExclusions.count == 1)
            if taskCancel { pending.cancel() } else { h.model.cancelPicking() }
            #expect(await pending.value == nil)
            #expect(!h.model.isPicking)
            #expect(h.backend.stopAllCount == 0)
            #expect(h.model.notice == nil)
            h.backend.holdPicker = false
            h.backend.pickerResult = window(1)
            #expect(await h.model.pickWindow() != nil)
        }
    }

    @Test func stopReleasesPickerAndStartFailureAllowsRetry() async {
        let h = Harness()
        h.backend.holdPicker = true
        let pending = Task { await h.model.pickWindow() }
        await h.settle()
        h.store.stopCaptureAndPurge()
        #expect(await pending.value == nil)
        #expect(!h.model.isPicking)
        #expect(h.capture.isStopped)

        h.backend.holdPicker = false
        h.backend.pickerError = CaptureError.backend("Picker failed")
        #expect(await h.model.pickWindow() == nil)
        #expect(h.model.notice == "Picker failed")
        #expect(!h.model.isPicking)
        h.backend.pickerError = nil
        h.backend.pickerResult = window(2)
        #expect(await h.model.pickWindow() != nil)
        #expect(h.model.notice == nil)
    }

    @Test func systemStopClearsOldPictureAndRequiresExplicitRecovery() async throws {
        let h = Harness()
        h.backend.pickerResult = window(7)
        let id = try #require(await h.model.pickWindow())
        await h.settle()
        let deliver = try #require(h.backend.handlers[id])
        deliver(.frame(testImage(), capturedAt: Date()))
        await h.settle()
        #expect(h.model.frames.count == 1)
        deliver(.stopped(reason: nil))
        await h.settle()
        h.model.syncCapture()
        await h.settle()
        #expect(h.model.frames.count == 0)
        #expect(!h.capture.isStreaming(id))
        #expect(h.backend.startRequests.count == 1)
        #expect(await h.model.pickWindow() == id)
        await h.settle()
        #expect(h.capture.isStreaming(id))
    }

    @Test func cancelledReplyCannotShareAWindow() async {
        let h = Harness()
        h.backend.pickerResult = window(3)
        h.backend.beforeReply = { [weak model = h.model] in model?.cancelPicking() }
        #expect(await h.model.pickWindow() == nil)
        #expect(h.store.sources.isEmpty)
        #expect(h.backend.picked.isEmpty)
    }
}
