import CoreGraphics
import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeMap

@MainActor @Suite struct CaptureGatingTests {
    /// Adds a live, non-excluded source.
    private func liveSource(_ h: Harness, id: UInt32 = 1) -> Source {
        h.model.applyDiscovered(h.store.sources.compactMap { s in
            s.binding.map { window($0.windowID) }
        } + [window(id)])
        return h.store.sources.first { $0.binding?.windowID == id }!
    }

    @Test func installRegistersEverythingAndAsksForNothing() {
        let h = Harness()
        #expect(h.store.services.discovery != nil)
        #expect(h.store.services.capture === h.capture)
        #expect(h.store.services.grouping != nil)
        #expect(h.store.services.imageHolders.contains { $0 === h.model.frames })
        #expect(MapFeature.model(for: h.store) === h.model)
        #expect(h.capture.mode == .curated)
        #expect(h.backend.broadAccessRequests == 0)
        #expect(h.backend.startRequests.isEmpty)
        #expect(h.backend.pickerExclusions.isEmpty)
    }

    @Test func noConsentMeansTheBackendIsNeverAsked() async {
        let h = Harness()
        let source = liveSource(h)
        h.backend.picked.insert(1)
        #expect(h.capture.refusal(for: source) == .noConsent)
        var frames = 0
        for await _ in h.capture.thumbnails(for: source) { frames += 1 }
        await h.settle()
        #expect(frames == 0)
        #expect(h.backend.startRequests.isEmpty)
        await #expect(throws: CaptureError.refused(.noConsent)) {
            _ = try await h.capture.captureStill(of: source)
        }
        #expect(h.backend.stillRequests.isEmpty)
    }

    @Test func excludedAppsNeverGetAStreamEvenIfAsked() async {
        let h = Harness()
        // A source that looks capturable in every way except that its app is excluded.
        var forged = h.store.addSource(from: window(5, app: "TextEdit"))
        h.store.updateSource(forged.id) {
            $0.availability = .available
            $0.pixelConsent = .pixelsAllowed
        }
        h.store.privacy.excludedBundleIDs.insert("com.apple.TextEdit")
        forged = h.store.source(forged.id)!
        h.backend.picked.insert(5)
        _ = await h.capture.requestFullMapAccess()

        for mode in [CaptureMode.fullMap, .curated] {
            if mode == .curated { h.capture.useCuratedMode() }
            #expect(h.capture.refusal(for: forged) == .excluded)
            for await _ in h.capture.thumbnails(for: forged) {}
            await #expect(throws: CaptureError.refused(.excluded)) {
                _ = try await h.capture.captureStill(of: forged)
            }
        }
        // The store also refuses to record consent for an excluded source.
        h.store.updateSource(forged.id) { $0.pixelConsent = .aliasOnly }
        h.store.setPixelConsent(.pixelsAllowed, for: forged.id)
        #expect(h.store.source(forged.id)?.pixelConsent == .aliasOnly)
        h.model.syncCapture()
        await h.settle()
        #expect(h.backend.startRequests.isEmpty)
        #expect(h.backend.stillRequests.isEmpty)
    }

    @Test func aStaleCopyOfASourceCannotCarryRevokedConsent() async {
        let h = Harness()
        let source = liveSource(h)
        h.backend.picked.insert(1)
        h.store.setPixelConsent(.pixelsAllowed, for: source.id)
        let consented = h.store.source(source.id)!
        h.store.setPixelConsent(.aliasOnly, for: source.id)
        for await _ in h.capture.thumbnails(for: consented) {}
        await h.settle()
        #expect(h.backend.startRequests.isEmpty)
    }

    @Test func curatedModeNeedsAPickAndFullMapNeedsTheGrant() async {
        let h = Harness()
        let source = liveSource(h)
        h.store.setPixelConsent(.pixelsAllowed, for: source.id)
        #expect(h.capture.refusal(for: source) == .notPicked)
        h.model.syncCapture()
        await h.settle()
        #expect(h.backend.startRequests.isEmpty)

        h.backend.broadAccessResult = .denied
        await h.model.enableFullMap()
        #expect(h.capture.mode == .curated)
        #expect(h.store.privacy.captureMode == .curated)
        #expect(h.model.notice != nil)
        #expect(h.backend.startRequests.isEmpty)

        h.backend.broadAccessResult = .authorized
        await h.model.enableFullMap()
        await h.settle()
        #expect(h.capture.mode == .fullMap)
        #expect(h.store.privacy.captureMode == .fullMap)
        #expect(h.backend.startRequests.isEmpty)
        h.store.setPixelConsent(.pixelsAllowed, for: source.id)
        h.model.syncCapture()
        await h.settle()
        #expect(h.backend.startRequests.map(\.sourceID) == [source.id])
        #expect(h.backend.startModes == [.fullMap])
    }

    @Test func fullMapIsNeverEnteredWithoutTheExplicitRequest() async {
        let h = Harness()
        // A saved preference for Full Map does not switch it on.
        h.store.privacy.captureMode = .fullMap
        h.backend.preflight = .authorized
        let source = liveSource(h)
        h.store.setPixelConsent(.pixelsAllowed, for: source.id)
        await h.model.refresh()
        await h.settle()
        #expect(h.capture.mode == .curated)
        #expect(h.store.privacy.captureMode == .curated)
        #expect(h.backend.broadAccessRequests == 0)
        #expect(h.backend.startRequests.isEmpty)
    }

    @Test func pickingAWindowConsentsStartsOneStreamAndDeliversFrames() async {
        let h = Harness()
        h.discovery.windows = [window(1), window(2)]
        await h.model.refresh()
        h.backend.pickerResult = window(2)
        await h.model.pickWindow()
        await h.settle()

        let picked = h.store.sources.first { $0.binding?.windowID == 2 }!
        #expect(h.store.sources.count == 2)
        #expect(picked.pixelConsent == .pixelsAllowed)
        #expect(h.backend.pickerExclusions.first?.contains("com.apple.MobileSMS") == true)
        #expect(h.backend.startRequests.map(\.sourceID) == [picked.id])
        #expect(h.backend.startModes == [.curated])
        #expect(h.capture.activeStreamCount == 1)

        // Repeated syncs do not start a second stream for the same source.
        h.model.syncCapture(); h.model.syncCapture()
        await h.settle()
        #expect(h.backend.startRequests.count == 1)

        let t0 = Date()
        h.backend.handlers[picked.id]?(.frame(testImage(), capturedAt: t0))
        h.backend.handlers[picked.id]?(.frame(testImage(width: 4), capturedAt: t0.addingTimeInterval(1)))
        await h.settle()
        #expect(h.model.frames.count == 1)
        #expect(h.model.thumbnail(for: picked)?.image.width == 4)
        // The other window was never captured.
        let other = h.store.sources.first { $0.binding?.windowID == 1 }!
        #expect(h.model.thumbnail(for: other) == nil)
    }

    @Test func aPickedWindowThatWasNotYetOnTheMapIsAdded() async {
        let h = Harness()
        h.backend.pickerResult = window(9, app: "Preview", bundle: "com.apple.Preview")
        await h.model.pickWindow()
        #expect(h.store.sources.count == 1)
        #expect(h.store.sources[0].pixelConsent == .pixelsAllowed)
        #expect(h.store.sources[0].availability == .available)
    }

    @Test func pickingAnExcludedAppSharesNothing() async {
        let h = Harness()
        h.backend.pickerResult = window(3, app: "Messages", bundle: "com.apple.MobileSMS")
        await h.model.pickWindow()
        await h.settle()
        #expect(h.backend.picked.isEmpty)
        #expect(h.store.sources.isEmpty)
        #expect(h.backend.startRequests.isEmpty)
        #expect(h.model.notice != nil)
    }

    @Test func cancellingThePickerChangesNothing() async {
        let h = Harness()
        h.backend.pickerResult = nil
        await h.model.pickWindow()
        #expect(h.store.sources.isEmpty)
        #expect(h.model.notice == nil)
    }

    @Test func revokingEndsTheStreamDropsTheFrameAndIgnoresLateFrames() async {
        let h = Harness()
        h.backend.pickerResult = window(1)
        await h.model.pickWindow()
        await h.settle()
        let source = h.store.sources[0]
        let handler = h.backend.handlers[source.id]!
        handler(.frame(testImage(), capturedAt: Date()))
        await h.settle()
        #expect(h.model.frames.count == 1)

        h.model.revokePixels(for: source.id)
        #expect(h.model.frames.count == 0)
        #expect(h.backend.stopRequests.contains(source.id))
        #expect(h.capture.activeStreamCount == 0)
        #expect(!h.backend.hasPickedContent(windowID: 1))

        // A frame that was already on its way is dropped.
        handler(.frame(testImage(), capturedAt: Date()))
        h.model.accept(ThumbnailFrame(sourceID: source.id, image: testImage(), capturedAt: Date()))
        await h.settle()
        #expect(h.model.frames.count == 0)
        #expect(h.model.thumbnail(for: h.store.source(source.id)!) == nil)
    }

    @Test func stopCaptureEndsEveryStreamDropsEveryFrameAndStaysStopped() async {
        let h = Harness()
        h.discovery.windows = [window(1), window(2), window(3)]
        await h.model.refresh()
        _ = await h.capture.requestFullMapAccess()
        for source in h.store.sources { h.model.allowPixels(for: source.id) }
        await h.settle()
        #expect(h.capture.activeStreamCount == 3)
        let handlers = h.backend.handlers
        for (id, handler) in handlers { handler(.frame(testImage(), capturedAt: Date())); _ = id }
        await h.settle()
        #expect(h.model.frames.count == 3)

        // The shell's "stop" command.
        let feedback = await h.store.perform(.stopCapture, origin: .chrome(control: "test"))
        #expect(feedback == .done("Skybridge capture stopped; imagery cleared"))
        await h.settle()
        #expect(h.capture.activeStreamCount == 0)
        #expect(h.capture.isStopped)
        #expect(h.backend.stopAllCount == 1)
        #expect(Set(h.backend.stopRequests) == Set(h.store.sources.map(\.id)))
        #expect(h.model.frames.count == 0)

        // Late frames, refreshes and syncs do not bring anything back.
        for handler in handlers.values { handler(.frame(testImage(), capturedAt: Date())) }
        let started = h.backend.startRequests.count
        await h.model.refresh()
        h.model.syncCapture()
        await h.settle()
        #expect(h.model.frames.count == 0)
        #expect(h.backend.startRequests.count == started)
        for source in h.store.sources { #expect(h.capture.refusal(for: source) == .captureStopped) }

        // Resume alone cannot re-share a previous group.
        h.model.resumeCapture()
        await h.settle()
        #expect(h.backend.startRequests.count == started)
        let chosen = h.store.sources[0]
        h.model.allowPixels(for: chosen.id)
        await h.settle()
        #expect(h.backend.startRequests.count == started + 1)
        #expect(h.store.sources.dropFirst().allSatisfy { $0.pixelConsent == .aliasOnly })
    }

    @Test func aWindowThatClosesLosesItsStreamAndPicture() async {
        let h = Harness()
        h.backend.pickerResult = window(1)
        await h.model.pickWindow()
        await h.settle()
        let source = h.store.sources[0]
        h.backend.handlers[source.id]?(.frame(testImage(), capturedAt: Date()))
        await h.settle()
        #expect(h.model.frames.count == 1)
        h.model.applyDiscovered([])
        await h.settle()
        #expect(h.store.source(source.id)?.availability == .disconnected)
        #expect(h.store.source(source.id)?.pixelConsent == .aliasOnly)
        #expect(h.backend.picked.isEmpty)
        await h.model.enableFullMap()
        h.model.applyDiscovered([window(1)])
        #expect(h.capture.activeStreamCount == 0)
        #expect(h.model.frames.count == 0)
    }

    @Test func removingASourcePurgesItAndKeepsItOffTheMap() async {
        let h = Harness()
        h.discovery.windows = [window(1), window(2)]
        await h.model.refresh()
        h.backend.pickerResult = window(1)
        await h.model.pickWindow()
        await h.settle()
        let source = h.store.sources.first { $0.binding?.windowID == 1 }!
        h.backend.handlers[source.id]?(.frame(testImage(), capturedAt: Date()))
        await h.settle()
        h.model.removeSource(source.id)
        await h.model.refresh()
        #expect(h.store.sources.count == 1)
        #expect(h.model.frames.count == 0)
        #expect(h.capture.activeStreamCount == 0)
        #expect(!h.store.callsigns.allIssued.isEmpty)
        h.model.restoreRemoved()
        await h.model.refresh()
        #expect(h.store.sources.count == 2)
        // The window comes back as a new source with a new callsign and no consent.
        let again = h.store.sources.first { $0.binding?.windowID == 1 }!
        #expect(again.callsign != source.callsign)
        #expect(again.pixelConsent == .aliasOnly)
    }

    @Test func hiddenSourcesDrawNoThumbnails() async {
        let h = Harness()
        h.backend.pickerResult = window(1)
        await h.model.pickWindow()
        await h.settle()
        let source = h.store.sources[0]
        h.backend.handlers[source.id]?(.frame(testImage(), capturedAt: Date()))
        await h.settle()
        #expect(h.model.thumbnail(for: source) != nil)
        h.store.sourcesHidden = true
        #expect(h.model.thumbnail(for: source) == nil)
        #expect(h.model.stateLine(for: source, now: Date()).text.contains("pictures hidden"))
        h.model.showSources()
        #expect(h.model.thumbnail(for: source) != nil)
    }

    @Test func aFailedStreamIsReportedAndNotRetriedUntilAsked() async {
        let h = Harness()
        h.backend.startFails = true
        h.backend.pickerResult = window(1)
        await h.model.pickWindow()
        await h.settle()
        let source = h.store.sources[0]
        #expect(h.backend.startRequests.count == 1)
        #expect(h.capture.activeStreamCount == 0)
        guard case .failed = h.capture.streamStates[source.id] else {
            Issue.record("expected a failed state"); return
        }
        #expect(h.model.stateLine(for: source, now: Date()).text.contains("no picture"))
        h.model.syncCapture()
        await h.settle()
        #expect(h.backend.startRequests.count == 1)
        h.backend.startFails = false
        h.model.retryFailedStreams()
        await h.settle()
        #expect(h.backend.startRequests.count == 2)
        #expect(h.capture.activeStreamCount == 1)
    }

    @Test func switchingBackToCuratedEndsStreamsForUnpickedWindows() async {
        let h = Harness()
        h.discovery.windows = [window(1), window(2)]
        await h.model.refresh()
        await h.model.enableFullMap()
        for source in h.store.sources { h.model.allowPixels(for: source.id) }
        await h.settle()
        #expect(h.capture.activeStreamCount == 2)
        for handler in h.backend.handlers.values { handler(.frame(testImage(), capturedAt: Date())) }
        await h.settle()
        #expect(h.model.frames.count == 2)
        h.model.useCuratedMode()
        await h.settle()
        #expect(h.capture.mode == .curated)
        #expect(h.capture.activeStreamCount == 0)
        #expect(h.model.frames.count == 0)
    }

    @Test func stopSupersedesPendingPrompts() async {
        let h = Harness()
        h.backend.beforeReply = { [weak capture = h.capture] in capture?.stopAllCapture() }
        h.backend.pickerResult = window(1)
        await h.model.pickWindow()
        #expect(h.capture.isStopped)
        #expect(h.backend.picked.isEmpty)
        #expect(h.store.sources.isEmpty)
        await h.model.enableFullMap()
        #expect(h.capture.isStopped)
        #expect(h.capture.mode == .curated)
        #expect(h.store.privacy.captureMode == .curated)
    }

    @Test func stopPreventsQueuedStartsAndInvalidatesStillsAcrossResume() async {
        let h = Harness()
        let source = liveSource(h)
        await h.model.enableFullMap()
        h.model.allowPixels(for: source.id)
        h.capture.stopAllCapture()
        await h.settle()
        #expect(h.backend.startRequests.isEmpty)
        h.capture.resumeCapture()
        h.backend.beforeReply = { [weak capture = h.capture] in
            capture?.stopAllCapture()
            capture?.resumeCapture()
        }
        await #expect(throws: CaptureError.refused(.captureStopped)) {
            _ = try await h.capture.captureStill(of: source)
        }
    }

    @Test func stillsAreGatedTheSameWay() async throws {
        let h = Harness()
        h.backend.pickerResult = window(1)
        await h.model.pickWindow()
        let source = h.store.sources[0]
        let still = try await h.capture.captureStill(of: source)
        #expect(still.sourceID == source.id)
        #expect(h.backend.stillRequests.count == 1)
        h.capture.stopAllCapture()
        await #expect(throws: CaptureError.refused(.captureStopped)) {
            _ = try await h.capture.captureStill(of: source)
        }
        #expect(h.backend.stillRequests.count == 1)
    }

    @Test func thumbnailSettingsStayLowRate() {
        #expect(ThumbnailSettings().framesPerSecond == 2)
        #expect(ThumbnailSettings(framesPerSecond: 60).framesPerSecond == 15)
        #expect(ThumbnailSettings(framesPerSecond: 0).framesPerSecond == 1)
    }
}

@MainActor @Suite struct FrameCacheTests {
    @Test func aNewFrameRedrawsOnlyItsOwnTile() {
        let cache = ThumbnailFrameCache()
        let a = SourceID(), b = SourceID()
        cache.store(ThumbnailFrame(sourceID: a, image: testImage(), capturedAt: Date()))
        cache.store(ThumbnailFrame(sourceID: b, image: testImage(), capturedAt: Date()))
        final class Flag: @unchecked Sendable { var hit = false }
        func watch(_ id: SourceID) -> Flag {
            let flag = Flag()
            withObservationTracking { _ = cache.frame(for: id) } onChange: { flag.hit = true }
            return flag
        }
        let tileA = watch(a), tileB = watch(b), waiting = watch(SourceID())
        cache.store(ThumbnailFrame(sourceID: a, image: testImage(), capturedAt: Date().addingTimeInterval(1)))
        #expect(tileA.hit)
        #expect(!tileB.hit)
        #expect(!waiting.hit)

        // A tile with no picture yet hears about its first one, and every tile about a purge.
        let empty = SourceID(), first = watch(empty), held = watch(b)
        cache.store(ThumbnailFrame(sourceID: empty, image: testImage(), capturedAt: Date()))
        #expect(first.hit)
        cache.purge(sourceID: b)
        #expect(held.hit)
        #expect(cache.frame(for: b) == nil)
    }

    @Test func keepsOnlyTheNewestFramePerSource() {
        let cache = ThumbnailFrameCache()
        let a = SourceID(), b = SourceID()
        let t = Date()
        #expect(cache.store(ThumbnailFrame(sourceID: a, image: testImage(), capturedAt: t)))
        #expect(cache.store(ThumbnailFrame(sourceID: a, image: testImage(width: 3), capturedAt: t.addingTimeInterval(1))))
        #expect(!cache.store(ThumbnailFrame(sourceID: a, image: testImage(width: 5), capturedAt: t)))
        #expect(cache.store(ThumbnailFrame(sourceID: b, image: testImage(), capturedAt: t)))
        #expect(cache.count == 2)
        #expect(cache.frame(for: a)?.image.width == 3)
    }

    @Test func purges() {
        let cache = ThumbnailFrameCache()
        let a = SourceID(), b = SourceID()
        cache.store(ThumbnailFrame(sourceID: a, image: testImage(), capturedAt: Date()))
        cache.store(ThumbnailFrame(sourceID: b, image: testImage(), capturedAt: Date()))
        cache.purge(sourceID: a)
        #expect(cache.frame(for: a) == nil)
        #expect(cache.frame(for: b) != nil)
        cache.purgeAll()
        #expect(cache.count == 0)
    }

    @Test func theStorePurgesTheCacheThroughTheImageHolderList() {
        let h = Harness()
        let id = SourceID()
        h.model.frames.store(ThumbnailFrame(sourceID: id, image: testImage(), capturedAt: Date()))
        h.store.stopCaptureAndPurge()
        #expect(h.model.frames.count == 0)
    }
}

@Suite struct FreshnessAndStateLineTests {
    let rule = FreshnessRule(liveWindow: 3, silenceMeansPaused: 6)
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func source(_ availability: SourceAvailability, consent: PixelConsent = .aliasOnly,
                        bundle: String? = "com.apple.TextEdit") -> Source {
        Source(callsign: Callsign("LR")!, alias: "Revision", appName: "TextEdit", bundleID: bundle,
               availability: availability, pixelConsent: consent,
               binding: WindowBinding(processID: 1, windowID: 1))
    }

    @Test @MainActor func aHiddenWindowIsNotCalledLive() async {
        let h = Harness()
        func window(_ id: UInt32, covered: Bool) -> DiscoveredWindow {
            DiscoveredWindow(binding: WindowBinding(processID: 1, windowID: id), appName: "Clock", bundleID: "com.example.clock",
                             isOnScreen: true, isCovered: covered)
        }
        h.model.applyDiscovered([window(1, covered: true), window(2, covered: false)])
        #expect(h.store.sources.map(h.model.isCovered) == [true, false])
        h.model.applyDiscovered([window(1, covered: false), window(2, covered: false)])
        #expect(!h.store.sources.contains(where: h.model.isCovered))

        var source = h.store.sources[0]
        source.pixelConsent = .pixelsAllowed
        func line(_ covered: Bool, _ freshness: FrameFreshness) -> String {
            SourceStateLine.make(for: source, policy: PrivacyPolicy(), refusal: nil, freshness: freshness,
                                 sourcesHidden: false, covered: covered).text
        }
        #expect(line(false, .live) == "On screen · live picture")
        #expect(line(true, .live) == "Behind another window · may be paused")
        #expect(line(true, .unchanged(age: 9)) == "Behind another window · may be paused")
        #expect(line(true, .paused(age: 9)).contains("paused"))
    }

    @Test func freshness() {
        #expect(rule.evaluate(frameAt: nil, lastSignalAt: nil, availability: .available, now: t0) == .noPicture)
        #expect(rule.evaluate(frameAt: t0, lastSignalAt: t0, availability: .available,
                              now: t0.addingTimeInterval(2)) == .live)
        // Still reporting, but no new picture: old, and said to be old.
        #expect(rule.evaluate(frameAt: t0, lastSignalAt: t0.addingTimeInterval(58), availability: .available,
                              now: t0.addingTimeInterval(60)) == .unchanged(age: 60))
        // The stream went quiet: never presented as current.
        #expect(rule.evaluate(frameAt: t0, lastSignalAt: t0.addingTimeInterval(1), availability: .available,
                              now: t0.addingTimeInterval(30)) == .paused(age: 30))
        // A minimised window is paused even if the last picture is one second old.
        #expect(rule.evaluate(frameAt: t0, lastSignalAt: t0, availability: .paused,
                              now: t0.addingTimeInterval(1)) == .paused(age: 1))
        #expect(rule.evaluate(frameAt: t0, lastSignalAt: t0, streamSuspended: true, availability: .notOnScreen,
                              now: t0.addingTimeInterval(1)) == .paused(age: 1))
    }

    @Test func ageText() {
        #expect(SourceStateLine.ageText(4.4) == "4 s")
        #expect(SourceStateLine.ageText(125) == "2 min")
        #expect(SourceStateLine.ageText(3600) == "1 h")
        #expect(SourceStateLine.ageText(3900) == "1 h 5 min")
    }

    private func line(_ source: Source, refusal: CaptureRefusal? = .noConsent,
                      freshness: FrameFreshness = .noPicture, hidden: Bool = false,
                      policy: PrivacyPolicy = .default) -> String {
        SourceStateLine.make(for: source, policy: policy, refusal: refusal, freshness: freshness,
                             sourcesHidden: hidden).text
    }

    @Test func everyStateIsWrittenInWords() {
        #expect(line(source(.available)) == "On screen · name only")
        #expect(line(source(.notOnScreen)) == "Not on screen · name only")
        #expect(line(source(.paused)) == "Paused · minimised · name only")
        #expect(line(source(.nameOnly)) == "Name only")
        #expect(line(source(.disconnected)) == "Disconnected · its window has gone")
        #expect(line(source(.unavailable(reason: "stream failed"))) == "Unavailable · stream failed")
        #expect(line(source(.excluded)).hasPrefix("Excluded"))
        #expect(line(source(.available, bundle: "com.apple.MobileSMS")).hasPrefix("Excluded"))
        #expect(line(source(.available, bundle: nil)).hasPrefix("Excluded"))
    }

    @Test func neverClaimsToKnowTheSpace() {
        for availability in [SourceAvailability.available, .notOnScreen, .paused, .nameOnly, .disconnected] {
            #expect(!line(source(availability)).lowercased().contains("space"))
        }
    }

    @Test func picturesAreLabelledWithTheirAge() {
        let allowed = source(.notOnScreen, consent: .pixelsAllowed)
        #expect(line(allowed, refusal: nil, freshness: .live) == "Not on screen · live picture")
        #expect(line(allowed, refusal: nil, freshness: .unchanged(age: 90))
            == "Not on screen · picture 1 min old, no change reported")
        #expect(line(allowed, refusal: nil, freshness: .paused(age: 600))
            == "Not on screen · paused · picture 10 min old")
        #expect(line(source(.paused, consent: .pixelsAllowed), refusal: nil, freshness: .paused(age: 45))
            == "Paused · minimised · picture 45 s old")
        #expect(line(allowed, refusal: .notPicked) == "Not on screen · pixels allowed, not picked yet")
        #expect(line(allowed, refusal: .captureStopped) == "Not on screen · capture stopped")
        #expect(line(allowed, refusal: nil) == "Not on screen · waiting for first picture")
        #expect(line(allowed, refusal: nil, freshness: .live, hidden: true) == "Not on screen · pictures hidden")
    }

    @MainActor @Test func aStillFillsTheTileBeforeAnyLiveFrame() async throws {
        let h = Harness()
        h.backend.pickerResult = window(1)
        await h.model.pickWindow()
        await h.settle()
        let source = h.store.sources[0]
        // The stream has sent nothing, as for a window whose picture is not changing.
        #expect(h.backend.stillRequests.map(\.sourceID) == [source.id])
        let still = try #require(h.model.thumbnail(for: source))
        // At the moment it was taken: a busy test run can take seconds to get here.
        #expect(h.model.freshness(for: source, now: still.capturedAt) == .live)

        // Like every picture, it goes the moment consent is withdrawn.
        h.model.revokePixels(for: source.id)
        await h.settle()
        #expect(h.model.frames.count == 0)
    }

    @MainActor @Test func aStillThatArrivesAfterALiveFrameIsDropped() async {
        let h = Harness()
        h.backend.pickerResult = window(1)
        var release: CheckedContinuation<Void, Never>?
        h.backend.holdStill = { await withCheckedContinuation { release = $0 } }
        await h.model.pickWindow()
        await h.settle()
        let source = h.store.sources[0]
        let live = Date().addingTimeInterval(-5)
        h.backend.handlers[source.id]?(.frame(testImage(), capturedAt: live))
        await h.settle()
        release?.resume()
        await h.settle()
        #expect(h.model.thumbnail(for: source)?.capturedAt == live)
    }

    @MainActor @Test func aMinimisedWindowShowsPausedAndTheAgeOfItsPicture() async {
        let h = Harness()
        h.backend.pickerResult = window(1)
        await h.model.pickWindow()
        await h.settle()
        var source = h.store.sources[0]
        // Later than the still taken as the stream started, as a live frame always is.
        let captured = Date().addingTimeInterval(1)
        h.backend.handlers[source.id]?(.frame(testImage(), capturedAt: captured))
        await h.settle()
        #expect(h.model.freshness(for: source, now: captured.addingTimeInterval(1)) == .live)

        h.model.applyDiscovered([window(1, minimized: true)])
        source = h.store.sources[0]
        #expect(source.availability == .paused)
        let later = captured.addingTimeInterval(120)
        #expect(h.model.freshness(for: source, now: later) == .paused(age: 120))
        #expect(h.model.stateLine(for: source, now: later).text == "Paused · minimised · picture 2 min old")

        // Not minimised as far as the window list says, but the stream went quiet.
        h.model.applyDiscovered([window(1, onScreen: false)])
        source = h.store.sources[0]
        #expect(h.model.freshness(for: source, now: later).isPaused)
        // And when the stream itself reports suspension.
        h.backend.handlers[source.id]?(.suspended(at: captured))
        #expect(h.model.freshness(for: source, now: captured.addingTimeInterval(1)).isPaused)
    }
}
