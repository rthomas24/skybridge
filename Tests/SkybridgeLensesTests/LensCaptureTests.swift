import CoreGraphics
import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeLenses

@MainActor
@Suite struct LensCaptureTests {
    let region = UnitRect(x: 0.2, y: 0.25, width: 0.3, height: 0.5)

    // MARK: Creating

    @Test func installRegistersCaptureAndTheImageHolderOnce() {
        let store = WorkspaceStore()
        LensesFeature.install(into: store)
        LensesFeature.install(into: store)
        let service = store.services.excerpts as? LensCaptureService
        #expect(service != nil)
        #expect(store.services.imageHolders.count == 1)
        #expect(store.services.imageHolders.first === service?.images)
    }

    @Test func aLensKeepsOnlyTheCropAndHonestMetadata() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(
            of: source.id, locator: SourceLocator(region: region, userLabel: " p. 6 · §4 "))

        #expect(world.store.excerpts == [excerpt])
        #expect(excerpt.sourceID == source.id)
        #expect(excerpt.locator == SourceLocator(region: region, userLabel: "p. 6 · §4"))
        #expect(excerpt.capturedAt == world.capture.capturedAt)
        #expect(excerpt.freshness == .snapshot)
        #expect(excerpt.text == nil)

        let image = try #require(world.store.services.excerpts?.image(for: excerpt.id))
        #expect(image.width == 30 && image.height == 40)
        let corner = SyntheticImage.pixel(image, x: 0, y: 0)
        #expect(corner.r == 20 && corner.g == 20)
        #expect(world.service.images.heldPictureCount == 1)
        #expect(world.service.images.frameSize(for: excerpt.id) == PixelSize(width: 100, height: 80))

        await world.settle()
        #expect(world.capture.framesMade == 1)
        #expect(world.capture.counter.released == 1, "the full frame must be released")
    }

    @Test func theProtocolMethodReturnsAnExcerptWithoutAddingIt() async throws {
        let world = World()
        let source = world.addSource()
        let excerpts: any ExcerptCapturing = world.service
        let excerpt = try await excerpts.captureExcerpt(of: source, locator: SourceLocator(region: .full))
        #expect(world.store.excerpts.isEmpty)
        #expect(excerpt.locator.userLabel == nil)
        #expect(excerpts.image(for: excerpt.id)?.width == 100)
    }

    @Test func anInvalidRegionNeverReachesCapture() async {
        let world = World()
        let source = world.addSource()
        await #expect(throws: LensCaptureError.invalidRegion) {
            try await world.service.addLens(
                of: source.id, locator: SourceLocator(region: UnitRect(x: 0.8, y: 0, width: 0.5, height: 1)))
        }
        #expect(world.capture.stillRequests.isEmpty)
        #expect(world.store.excerpts.isEmpty)
        #expect(world.service.images.heldPictureCount == 0)
    }

    @Test func draggingARegionOverAStillCreatesTheLensAndDropsTheStill() async throws {
        let world = World()
        let source = world.addSource()
        await world.service.beginSelection(for: source.id)

        let selection = try #require(world.service.selection)
        #expect(selection.sourceID == source.id)
        #expect(selection.replacing == nil)
        #expect(selection.suggestedRegion == nil)
        #expect(world.service.images.pendingStill?.image.width == 100)
        #expect(world.store.excerpts.isEmpty, "nothing is cited until the user selects a region")

        // An invalid region leaves the selection open to try again.
        #expect(throws: LensCaptureError.invalidRegion) {
            try world.service.commitSelection(region: UnitRect(x: 0, y: 0, width: 0, height: 0), label: nil)
        }
        #expect(world.service.selection != nil)

        let excerpt = try world.service.commitSelection(region: region, label: "row 18")
        #expect(world.store.excerpts == [excerpt])
        #expect(excerpt.locator == SourceLocator(region: region, userLabel: "row 18"))
        #expect(excerpt.capturedAt == world.capture.capturedAt)
        #expect(world.service.selection == nil)
        #expect(world.service.images.pendingStill == nil)
        #expect(world.service.images.heldPictureCount == 1)
        #expect(world.service.image(for: excerpt.id)?.width == 30)
        await world.settle()
        #expect(world.capture.counter.released == 1)
    }

    @Test func cancellingASelectionKeepsNothing() async {
        let world = World()
        let source = world.addSource()
        await world.service.beginSelection(for: source.id)
        world.service.cancelSelection()
        #expect(world.service.selection == nil)
        #expect(world.service.images.heldPictureCount == 0)
        #expect(world.store.excerpts.isEmpty)
        await world.settle()
        #expect(world.capture.counter.released == 1)
    }

    // MARK: Privacy

    @Test func captureIsNeverAskedForSourcesThatMayNotShowPixels() async {
        let world = World()
        let notConsented = world.addSource(alias: "Draft", windowID: 2, consent: false)
        let excluded = world.addSource(alias: "Vault", bundle: "com.1password.1password", windowID: 3)
        let unknownApp = world.addSource(alias: "Mystery", bundle: nil, windowID: 4)
        let nameOnly = world.addSource(alias: "Calendar", windowID: 5, availability: .nameOnly)
        let gone = world.addSource(alias: "Closed", windowID: 6, availability: .disconnected)

        for source in [notConsented, excluded, unknownApp, nameOnly, gone] {
            #expect(!world.store.privacy.mayShowPixels(of: source))
            await #expect(throws: LensCaptureError.pixelsNotAllowed) {
                try await world.service.addLens(of: source.id, locator: SourceLocator(region: .full))
            }
            await #expect(throws: LensCaptureError.pixelsNotAllowed) {
                try await world.service.captureExcerpt(of: source, locator: SourceLocator(region: .full))
            }
            await world.service.beginSelection(for: source.id)
            #expect(world.service.notices[source.id] == LensCaptureError.pixelsNotAllowed.message)
            #expect(world.service.selection == nil)
        }
        #expect(world.capture.stillRequests.isEmpty)
        #expect(world.store.excerpts.isEmpty)
        #expect(world.service.images.heldPictureCount == 0)
    }

    @Test func aStaleCopyOfASourceCannotBypassWithdrawnConsent() async {
        let world = World()
        let consented = world.addSource()
        world.store.setPixelConsent(.aliasOnly, for: consented.id)
        // `consented` is a value copied while pixels were still allowed.
        #expect(consented.pixelConsent == .pixelsAllowed)
        await #expect(throws: LensCaptureError.pixelsNotAllowed) {
            try await world.service.captureExcerpt(of: consented, locator: SourceLocator(region: .full))
        }
        #expect(world.capture.stillRequests.isEmpty)
    }

    @Test func missingOrFailingCaptureGivesAnHonestNoPictureState() async {
        let world = World()
        let source = world.addSource()

        world.capture.shouldThrow = true
        await #expect(throws: LensCaptureError.captureFailed) {
            try await world.service.addLens(of: source.id, locator: SourceLocator(region: .full))
        }
        await world.service.beginSelection(for: source.id)
        #expect(world.service.notices[source.id] == LensCaptureError.captureFailed.message)

        world.capture.shouldThrow = false
        world.capture.answerForSource = SourceID()
        await #expect(throws: LensCaptureError.captureFailed) {
            try await world.service.addLens(of: source.id, locator: SourceLocator(region: .full))
        }

        world.store.services.capture = nil
        await #expect(throws: LensCaptureError.captureUnavailable) {
            try await world.service.addLens(of: source.id, locator: SourceLocator(region: .full))
        }
        await world.service.beginSelection(for: source.id)
        #expect(world.service.notices[source.id] == LensCaptureError.captureUnavailable.message)

        #expect(world.store.excerpts.isEmpty)
        #expect(world.service.selection == nil)
        #expect(world.service.images.heldPictureCount == 0)
    }

    @Test func aStillThatArrivesAfterConsentWasWithdrawnOrImageryPurgedIsDiscarded() async {
        let world = World()
        let source = world.addSource()

        world.capture.duringCapture = { world.store.setPixelConsent(.aliasOnly, for: source.id) }
        await #expect(throws: LensCaptureError.clearedDuringCapture) {
            try await world.service.addLens(of: source.id, locator: SourceLocator(region: .full))
        }

        world.store.setPixelConsent(.pixelsAllowed, for: source.id)
        world.capture.duringCapture = { world.store.stopCaptureAndPurge() }
        await #expect(throws: LensCaptureError.clearedDuringCapture) {
            try await world.service.addLens(of: source.id, locator: SourceLocator(region: .full))
        }
        await world.service.beginSelection(for: source.id)
        #expect(world.service.selection == nil)

        #expect(world.store.excerpts.isEmpty)
        #expect(world.service.images.heldPictureCount == 0)
        await world.settle()
        #expect(world.capture.counter.released == world.capture.framesMade)
    }

    // MARK: Purging

    @Test func purgeAllClearsEveryPictureButKeepsTheCitation() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region, userLabel: "p. 6"))
        _ = await world.service.recapture(excerpt.id)            // a comparison candidate
        let other = world.addSource(alias: "Revision", windowID: 2)
        await world.service.beginSelection(for: other.id)        // a full-window still
        #expect(world.service.images.heldPictureCount == 3)

        world.service.images.purgeAll()

        #expect(world.service.images.heldPictureCount == 0)
        #expect(world.service.image(for: excerpt.id) == nil)
        #expect(world.service.images.candidate(for: excerpt.id) == nil)
        #expect(world.service.images.pendingStill == nil)
        #expect(world.store.excerpts == [excerpt], "metadata stays so the lens can say what was cited")
        #expect(LensPictureState.evaluate(
            source: world.store.source(source.id), hasImage: false, sourcesHidden: false,
            policy: world.store.privacy) == .cleared)
        // The orphaned selection is closed on the next refresh, with a notice.
        world.service.refreshFreshness(now: world.capture.capturedAt)
        #expect(world.service.selection == nil)
        #expect(world.service.notices[other.id] != nil)
        await world.settle()
        #expect(world.capture.counter.released == world.capture.framesMade)
    }

    @Test func purgeBySourceLeavesOtherSourcesAlone() async throws {
        let world = World()
        let plan = world.addSource()
        let revision = world.addSource(alias: "Revision", windowID: 2)
        let a = try await world.service.addLens(of: plan.id, locator: SourceLocator(region: region))
        let b = try await world.service.addLens(of: revision.id, locator: SourceLocator(region: region))
        await world.service.beginSelection(for: plan.id)

        world.service.images.purge(sourceID: plan.id)

        #expect(world.service.image(for: a.id) == nil)
        #expect(world.service.images.pendingStill == nil)
        #expect(world.service.image(for: b.id) != nil)
        #expect(world.service.images.heldPictureCount == 1)
    }

    @Test func theStoresOwnPurgePathsLeaveNoPicture() async throws {
        let world = World()
        let plan = world.addSource()
        let revision = world.addSource(alias: "Revision", windowID: 2)
        let draft = world.addSource(alias: "Draft", windowID: 3)
        let a = try await world.service.addLens(of: plan.id, locator: SourceLocator(region: region))
        let b = try await world.service.addLens(of: revision.id, locator: SourceLocator(region: region))
        let c = try await world.service.addLens(of: draft.id, locator: SourceLocator(region: region))

        world.store.removeSource(plan.id)
        #expect(world.service.image(for: a.id) == nil)
        #expect(!world.store.excerpts.contains(a))

        world.store.setPixelConsent(.aliasOnly, for: revision.id)
        #expect(world.service.image(for: b.id) == nil)
        #expect(LensPictureState.evaluate(
            source: world.store.source(revision.id), hasImage: false, sourcesHidden: false,
            policy: world.store.privacy) == .pixelsNotAllowed)

        #expect(world.service.image(for: c.id) != nil)
        world.store.stopCaptureAndPurge()
        #expect(world.service.image(for: c.id) == nil)
        #expect(world.service.images.heldPictureCount == 0)
        #expect(world.store.sourcesHidden)

        await world.settle()
        #expect(world.capture.counter.released == world.capture.framesMade)
    }

    @Test func stopCommandFromChromePurgesLensPictures() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region))
        await world.store.perform(.stopCapture, origin: .chrome(control: "test.stop"))
        #expect(world.service.image(for: excerpt.id) == nil)
    }

    @Test func removingALensDropsItsPicture() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region))
        world.service.removeLens(excerpt.id)
        #expect(world.store.excerpts.isEmpty)
        #expect(world.service.images.heldPictureCount == 0)
        #expect(world.service.images.frameSize(for: excerpt.id) == nil)
    }

    // MARK: Recapture and anchors

    @Test func aSecondSourceCannotTakeOverTheRegionEditor() async throws {
        let world = World()
        let first = world.addSource()
        let second = world.addSource(windowID: 2)
        await world.service.beginSelection(for: first.id)
        await world.service.beginSelection(for: second.id)
        #expect(world.capture.stillRequests == [first.id])
        let lens = try world.service.commitSelection(region: region, label: nil)
        #expect(lens.sourceID == first.id)
        await world.service.beginSelection(for: second.id)
        #expect(world.service.selection?.sourceID == second.id)
    }

    @Test func failedRetryCannotPromoteAnOlderCandidate() async throws {
        let world = World()
        let source = world.addSource()
        let lens = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region))
        world.capture.capturedAt.addTimeInterval(20)
        #expect(await world.service.recapture(lens.id) == .comparisonReady)
        world.capture.shouldThrow = true
        #expect(await world.service.recapture(lens.id) == nil)
        #expect(world.service.images.candidate(for: lens.id) == nil)
        world.service.replaceWithCurrent(lens.id)
        #expect(world.store.excerpts == [lens])
    }

    @Test func recaptureIsHeldForComparisonUntilTheUserReplaces() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region, userLabel: "row 18"))
        let cited = try #require(world.service.image(for: excerpt.id))

        let later = world.capture.capturedAt.addingTimeInterval(120)
        world.capture.capturedAt = later
        #expect(await world.service.recapture(excerpt.id) == .comparisonReady)

        // Nothing about the cited lens changed.
        #expect(world.store.excerpts == [excerpt])
        #expect(world.service.image(for: excerpt.id) === cited)
        let candidate = try #require(world.service.images.candidate(for: excerpt.id))
        #expect(candidate.capturedAt == later)
        #expect(candidate.pixelSize == PixelSize(width: 30, height: 40))

        world.service.keepCited(excerpt.id)
        #expect(world.service.images.candidate(for: excerpt.id) == nil)
        #expect(world.store.excerpts == [excerpt])

        _ = await world.service.recapture(excerpt.id)
        let second = try #require(world.service.images.candidate(for: excerpt.id))
        world.service.replaceWithCurrent(excerpt.id)
        let replaced = try #require(world.store.excerpts.first)
        #expect(replaced.id == excerpt.id)
        #expect(replaced.capturedAt == later)
        #expect(replaced.freshness == .snapshot)
        #expect(replaced.locator == excerpt.locator)
        #expect(world.service.image(for: excerpt.id) === second.image)
        #expect(world.service.image(for: excerpt.id) !== cited)
        #expect(world.service.images.candidate(for: excerpt.id) == nil)
        #expect(world.service.images.heldPictureCount == 1)
    }

    @Test func replacingAStaleSnapshotMakesItASnapshotAgain() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region))
        let muchLater = world.capture.capturedAt.addingTimeInterval(3600)
        world.service.refreshFreshness(now: muchLater)
        #expect(world.store.excerpts.first?.freshness
            == .stale(since: excerpt.capturedAt.addingTimeInterval(LensFreshnessRules.agingThreshold)))

        world.capture.capturedAt = muchLater
        _ = await world.service.recapture(excerpt.id)
        #expect(world.store.excerpts.first?.freshness != .snapshot, "stale until the user replaces it")
        world.service.replaceWithCurrent(excerpt.id)
        world.service.refreshFreshness(now: muchLater.addingTimeInterval(1))
        #expect(world.store.excerpts.first?.freshness == .snapshot)
    }

    @Test func aResizedWindowLosesTheAnchorAndNeverRelabelsNewPixels() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region, userLabel: "row 18"))
        let cited = try #require(world.service.image(for: excerpt.id))

        world.capture.frameSize = PixelSize(width: 100, height: 60)
        world.capture.capturedAt = excerpt.capturedAt.addingTimeInterval(60)
        #expect(await world.service.recapture(excerpt.id) == .anchorLost)

        let marked = try #require(world.store.excerpts.first)
        #expect(marked.freshness == .anchorLost)
        #expect(marked.capturedAt == excerpt.capturedAt, "the old snapshot keeps its own time")
        #expect(marked.locator == excerpt.locator)
        #expect(world.service.image(for: excerpt.id) === cited, "the picture is still the old one")
        #expect(world.service.images.candidate(for: excerpt.id) == nil)

        // The user is asked to select again, with nothing carried over silently.
        let selection = try #require(world.service.selection)
        #expect(selection.replacing == excerpt.id)
        #expect(selection.suggestedRegion == nil)
        #expect(selection.prefilledLabel.isEmpty)
        #expect(selection.previousLabel == "row 18")
        #expect(selection.note?.hasPrefix("ANCHOR LOST") == true)

        // Cancelling leaves it marked.
        world.service.cancelSelection()
        #expect(world.store.excerpts.first?.freshness == .anchorLost)
        world.service.refreshFreshness(now: excerpt.capturedAt.addingTimeInterval(61))
        #expect(world.store.excerpts.first?.freshness == .anchorLost)

        // Resizing back does not restore the content that was at the old coordinates.
        world.capture.frameSize = PixelSize(width: 100, height: 80)
        #expect(await world.service.recapture(excerpt.id) == .anchorLost)
        let retry = try #require(world.service.selection)
        #expect(retry.suggestedRegion == nil)
        #expect(retry.prefilledLabel.isEmpty)
        #expect(world.service.images.candidate(for: excerpt.id) == nil)
        world.service.cancelSelection()
        world.capture.frameSize = PixelSize(width: 100, height: 60)

        // Selecting again replaces picture, region, label and time together.
        _ = await world.service.recapture(excerpt.id)
        let newRegion = UnitRect(x: 0, y: 0, width: 0.5, height: 0.5)
        try world.service.commitSelection(region: newRegion, label: "row 21")
        let reselected = try #require(world.store.excerpts.first)
        #expect(world.store.excerpts.count == 1)
        #expect(reselected.id == excerpt.id)
        #expect(reselected.freshness == .snapshot)
        #expect(reselected.locator == SourceLocator(region: newRegion, userLabel: "row 21"))
        #expect(reselected.capturedAt == world.capture.capturedAt)
        #expect(world.service.image(for: excerpt.id)?.height == 30)
        #expect(world.service.images.frameSize(for: excerpt.id) == PixelSize(width: 100, height: 60))
    }

    @Test func recaptureAfterAPurgeAsksForTheRegionInsteadOfReplacingUnseen() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region, userLabel: "p. 6"))
        world.store.stopCaptureAndPurge()
        #expect(world.store.source(source.id)?.pixelConsent == .aliasOnly)
        world.store.setPixelConsent(.pixelsAllowed, for: source.id)

        world.capture.capturedAt = excerpt.capturedAt.addingTimeInterval(30)
        #expect(await world.service.recapture(excerpt.id) == .needsRegionSelection)
        #expect(world.store.excerpts == [excerpt])
        #expect(world.service.image(for: excerpt.id) == nil)
        let selection = try #require(world.service.selection)
        #expect(selection.replacing == excerpt.id)
        #expect(selection.suggestedRegion == region)
        #expect(selection.prefilledLabel == "p. 6")
    }

    @Test func afterARelaunchLensesKeepMetadataButNoPictureAndAreStale() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region, userLabel: "p. 6"))
        let saved = world.store.snapshot()

        let relaunched = World()
        relaunched.store.restore(saved)
        #expect(relaunched.store.excerpts == [excerpt])
        #expect(relaunched.service.image(for: excerpt.id) == nil)
        let now = excerpt.capturedAt.addingTimeInterval(5)
        relaunched.service.refreshFreshness(now: now)
        #expect(relaunched.store.excerpts.first?.freshness == .stale(since: now))
        #expect(LensPictureState.evaluate(
            source: relaunched.store.source(source.id), hasImage: false, sourcesHidden: false,
            policy: relaunched.store.privacy) == .pixelsNotAllowed)

        // Reconnected: the frame size at capture is unknown, so the old label is not prefilled.
        relaunched.store.setPixelConsent(.pixelsAllowed, for: source.id)
        relaunched.store.updateSource(source.id) { $0.availability = .available }
        #expect(await relaunched.service.recapture(excerpt.id) == .needsRegionSelection)
        let selection = try #require(relaunched.service.selection)
        #expect(selection.suggestedRegion == region)
        #expect(selection.prefilledLabel.isEmpty)
        #expect(selection.previousLabel == "p. 6")
    }

    @Test func recaptureRespectsPrivacyToo() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region))
        world.store.setPixelConsent(.aliasOnly, for: source.id)
        #expect(await world.service.recapture(excerpt.id) == nil)
        #expect(world.capture.stillRequests.count == 1)
        #expect(world.service.notices[source.id] == LensCaptureError.pixelsNotAllowed.message)
        #expect(world.service.images.heldPictureCount == 0)
    }

    // MARK: Freshness in the store

    @Test func aSourceThatGoesAwayMarksItsLensesStaleOnceAndItSticks() async throws {
        let world = World()
        let source = world.addSource()
        let excerpt = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region))
        let noticed = excerpt.capturedAt.addingTimeInterval(20)

        world.service.refreshFreshness(now: noticed)
        #expect(world.store.excerpts.first?.freshness == .snapshot)

        world.store.updateSource(source.id) { $0.availability = .disconnected }
        world.service.refreshFreshness(now: noticed)
        world.service.refreshFreshness(now: noticed.addingTimeInterval(50))
        #expect(world.store.excerpts.first?.freshness == .stale(since: noticed))
        // The old snapshot may still be drawn, labelled stale, as a record of what was cited.
        #expect(LensPictureState.evaluate(
            source: world.store.source(source.id), hasImage: true, sourcesHidden: false,
            policy: world.store.privacy) == .picture)

        world.store.updateSource(source.id) { $0.availability = .available }
        world.service.refreshFreshness(now: noticed.addingTimeInterval(60))
        #expect(world.store.excerpts.first?.freshness == .stale(since: noticed))
    }

    // MARK: What is drawn

    @Test func picturesAreDrawnOnlyWhenAllowedAndNotHidden() {
        let world = World()
        let allowed = world.addSource()
        let notConsented = world.addSource(alias: "Draft", windowID: 2, consent: false)
        let excluded = world.addSource(alias: "Vault", bundle: "com.1password.1password", windowID: 3)
        let nameOnly = world.addSource(alias: "Calendar", windowID: 4, availability: .nameOnly)
        let policy = world.store.privacy
        func state(_ source: Source?, image: Bool = true, hidden: Bool = false) -> LensPictureState {
            LensPictureState.evaluate(source: source, hasImage: image, sourcesHidden: hidden, policy: policy)
        }
        #expect(state(allowed) == .picture)
        #expect(state(allowed, hidden: true) == .sourcesHidden)
        #expect(state(allowed, image: false) == .cleared)
        #expect(state(notConsented) == .pixelsNotAllowed)
        #expect(state(excluded) == .pixelsNotAllowed)
        #expect(state(nameOnly) == .pixelsNotAllowed)
        #expect(state(nil) == .pixelsNotAllowed)
        // Not being allowed outranks being hidden: the reason shown is the lasting one.
        #expect(state(excluded, hidden: true) == .pixelsNotAllowed)
    }

    // MARK: Persistence

    @Test func theSavedSnapshotHoldsNoImageData() async throws {
        let world = World()
        let source = world.addSource()
        _ = try await world.service.addLens(of: source.id, locator: SourceLocator(region: region, userLabel: "p. 6 · §4"))
        _ = try await world.service.addLens(of: source.id, locator: SourceLocator(region: .full))

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(world.store.snapshot())
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let excerpts = try #require(json["excerpts"] as? [[String: Any]])
        #expect(excerpts.count == 2)
        let allowedKeys: Set<String> = ["id", "sourceID", "locator", "capturedAt", "freshness", "text"]
        for excerpt in excerpts {
            #expect(Set(excerpt.keys).isSubset(of: allowedKeys))
            let locator = try #require(excerpt["locator"] as? [String: Any])
            #expect(Set(locator.keys).isSubset(of: ["region", "userLabel"]))
        }
        // Two 8,000-pixel frames were captured; the whole workspace is far smaller than one.
        #expect(data.count < 4_000)
        let text = try #require(String(data: data, encoding: .utf8)).lowercased()
        for marker in ["image", "png", "tiff", "jpeg", "base64", "bitmap", "cgimage"] {
            #expect(!text.contains(marker), "snapshot mentions \(marker)")
        }
    }
}

/// The module must not contain the means to break the hard rules, even unused.
@Suite struct LensesSourceRuleTests {
    @Test func noInputSynthesisClipboardDiskOrCommandParsingInThisModule() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SkybridgeLenses")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        #expect(files.count >= 5)
        let forbidden = [
            "CGEvent", "NSEvent.", "IOHID", "NSPasteboard", "UIPasteboard", "CommandFieldText",
            "CommandParser", ".sourceContent", "write(to", "CGImageDestination", "FileManager",
            "FileHandle", "URLSession", "NSURLConnection", "UserDefaults", "tiffRepresentation",
            "ScreenCaptureKit", "CGWindowListCreateImage", "SCStream",
        ]
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for word in forbidden {
                #expect(!source.contains(word), "\(file.lastPathComponent) contains \(word)")
            }
        }
    }
}
