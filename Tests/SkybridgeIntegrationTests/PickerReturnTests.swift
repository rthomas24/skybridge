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
            #expect(check.action(frontPID: 101, ordered: [grid, chosen], gridIsKey: true) == .wait)
            #expect(check.action(frontPID: 101, ordered: [chosen, grid, other], gridIsKey: true) == .raise)
            #expect(check.action(frontPID: 202, ordered: [grid, chosen], gridIsKey: false) == .raise)
            #expect(check.action(frontPID: 101, ordered: [grid, other, chosen], gridIsKey: true) == .wait)
        }
    }

    @Test func ignoresUnrelatedFocusAndReusedIDs() {
        let check = PickerReturn(source: external, gridID: grid.windowID, skybridgePID: grid.processID)
        #expect(check.action(frontPID: 303, ordered: [external, grid], gridIsKey: false) == .stop)
        let reused = WindowBinding(processID: 303, windowID: external.windowID)
        #expect(check.action(frontPID: 101, ordered: [reused, grid], gridIsKey: true) == .wait)
        #expect(check.action(frontPID: 101, ordered: [internalDraft, grid], gridIsKey: true) == .wait)
    }
}
