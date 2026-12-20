import SkybridgeCore
import Testing
@testable import Skybridge

@Suite struct PickerReturnTests {
    let grid = WindowBinding(processID: 101, windowID: 1)
    let external = WindowBinding(processID: 202, windowID: 2)
    let internalDraft = WindowBinding(processID: 202, windowID: 3)

    @Test func consecutivePicksRecoverEvenAfterAnInitiallySuccessfulReturn() {
        for chosen in [external, internalDraft, external] {
            let other = chosen == external ? internalDraft : external
            let check = PickerReturn(source: chosen, gridID: grid.windowID, skybridgePID: grid.processID)
            #expect(check.action(frontPID: 101, ordered: [grid, chosen], gridIsKey: true) == .ready)
            #expect(check.action(frontPID: 101, ordered: [chosen, grid, other], gridIsKey: true) == .raise)
            #expect(check.action(frontPID: 202, ordered: [grid, chosen], gridIsKey: false) == .raise)
            #expect(check.action(frontPID: 101, ordered: [grid, other, chosen], gridIsKey: true) == .ready)
        }
    }

    @Test func transientPickerHostThenSourceNeedsActivationEvenWithGridAboveIt() {
        let check = PickerReturn(source: external, gridID: grid.windowID, skybridgePID: grid.processID)
        let samples: [Int32?] = [nil, 303, 202, 101, 101]
        let actions = samples.enumerated().map { index, pid in
            check.action(frontPID: pid, ordered: [grid, external], gridIsKey: index == 4)
        }
        #expect(actions == [.yieldFocus, .yieldFocus, .raise, .raise, .ready])
    }

    @Test func ignoresUnrelatedFocusAndReusedIDs() {
        let check = PickerReturn(source: external, gridID: grid.windowID, skybridgePID: grid.processID)
        #expect(check.action(frontPID: 303, ordered: [external, grid], gridIsKey: false) == .yieldFocus)
        let reused = WindowBinding(processID: 303, windowID: external.windowID)
        #expect(check.action(frontPID: 101, ordered: [reused, grid], gridIsKey: true) == .wait)
        #expect(check.action(frontPID: 101, ordered: [internalDraft, grid], gridIsKey: true) == .wait)
    }
}

@Suite struct PickerActivationTests {
    @Test func sustainedPickerHostAllowsOneAttemptOnly() {
        var handoff = PickerReturn.Activation(initialPID: 303)
        let attempt = handoff.shouldReopen(frontPID: 303, active: false, userActed: false)
        #expect(attempt)
        let skip = handoff.shouldReopen(frontPID: 303, active: false, userActed: false)
        #expect(!skip)
    }

    @Test func noReopenAfterInputActivationOrAppSwitch() {
        for (pid, active, input) in [(Int32(303), true, false), (303, false, true), (404, false, false)] {
            var handoff = PickerReturn.Activation(initialPID: 303)
            let skip = handoff.shouldReopen(frontPID: pid, active: active, userActed: input)
            #expect(!skip)
        }
    }

    @MainActor @Test func titlesAfterStopRequireAVisibleOrExplicitChoice() {
        let store = WorkspaceStore()
        let source = store.addSource(from: DiscoveredWindow(
            binding: WindowBinding(processID: 20, windowID: 3), appName: "Fixture",
            bundleID: "test.local", title: UntrustedText("External")))
        store.setPixelConsent(.pixelsAllowed, for: source.id)
        store.stopDesktopPreviews()
        #expect(!store.desktopTitlesVisible)
        store.desktopTitlesVisible = true
        #expect(WorkflowLibrary.label(source, in: store).contains("External"))
        store.stopDesktopPreviews()
        #expect(store.desktopTitlesVisible)
        store.stopCaptureAndPurge()
        #expect(!store.desktopTitlesVisible)
        store.setPixelConsent(.pixelsAllowed, for: source.id)
        store.desktopTitlesVisible = true
        #expect(store.sourcesHidden)
    }
}
