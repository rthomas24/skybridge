import CoreGraphics
import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeNavigation

@Suite struct FocusEvidenceDeciderTests {
    func assess(_ reading: FocusReading, expected: String? = nil) -> FocusAssessment {
        FocusEvidenceDecider.assess(
            reading, expectedDocument: expected.map(UntrustedText.init), checkedAt: t0)
    }

    @Test func everythingAgreeingEstablishesEveryFact() {
        let result = assess(Fixture.reading())
        #expect(result.shortfall == nil)
        #expect(result.evidence.method == .accessibility)
        #expect(result.evidence.facts == Fixture.fullFacts)
        #expect(result.evidence.supportsActive(now: t0))
        #expect(result.observed.document == UntrustedText("Launch — Internal"))
        #expect(result.observed.field == UntrustedText("Body"))
        #expect(result.observed.selection == UntrustedText("240 seats"))
        #expect(result.documentIdentity == UntrustedText("file:///launch-internal.rtf"))
    }

    @Test func anInsertionPointCountsAsAReadSelection() {
        var reading = Fixture.reading()
        reading.accessibility?.focusedElement = Fixture.body(selected: nil)
        let result = assess(reading)
        #expect(result.shortfall == nil)
        #expect(result.observed.selectionLength == 0)
        #expect(result.observed.selection == nil)
    }

    @Test func withoutAccessibilityOnlyAppAndWindowFactsAreEverReported() {
        for state in [AccessibilityState.optedOut, .notGranted, .available] {
            let result = assess(Fixture.reading(state: state, accessibility: nil))
            #expect(result.evidence.method == .windowList)
            #expect(result.evidence.facts == [.appInstance, .window, .windowFrontmost])
            #expect(!result.evidence.supportsActive(now: t0))
            #expect(result.shortfall != nil)
        }
        #expect(assess(Fixture.reading(state: .optedOut, accessibility: nil)).shortfall == .accessibilityOff)
        #expect(assess(Fixture.reading(state: .notGranted, accessibility: nil)).shortfall
            == .accessibilityNotGranted)
        #expect(assess(Fixture.reading(state: .available, accessibility: nil)).shortfall
            == .accessibilityReadFailed)
    }

    @Test func appNotInFrontEstablishesNothing() {
        let own = assess(Fixture.reading(list: Fixture.goodList(front: Fixture.ownPID)))
        #expect(own.shortfall == .skybridgeInFront)
        #expect(own.evidence.facts.isEmpty)
        let other = assess(Fixture.reading(list: Fixture.goodList(front: Fixture.otherPID)))
        #expect(other.shortfall == .otherAppInFront)
        #expect(other.evidence.facts.isEmpty)
        #expect(assess(Fixture.reading(list: Fixture.goodList(front: nil))).shortfall == .otherAppInFront)

        // The window list says the target is in front; Accessibility disagrees.
        var reading = Fixture.reading()
        reading.accessibility?.focusedApplicationPID = Fixture.otherPID
        #expect(assess(reading).shortfall == .otherAppInFront)
        #expect(!assess(reading).evidence.facts.contains(.window))
    }

    @Test func goneProcessOrWindow() {
        var list = Fixture.goodList()
        list.targetProcessRunning = false
        #expect(assess(Fixture.reading(list: list)).shortfall == .targetNotRunning)
        list = Fixture.goodList()
        list.targetWindowExists = false
        #expect(assess(Fixture.reading(list: list)).shortfall == .targetWindowGone)
        #expect(assess(Fixture.reading(list: list)).evidence.facts.isEmpty)
    }

    @Test func contradictoryOrIncompleteReadingsNeverEstablishFocus() {
        func reject(_ change: (inout FocusReading) -> Void) {
            var reading = Fixture.reading()
            change(&reading)
            let result = assess(reading)
            #expect(result.shortfall != nil)
            #expect(!result.evidence.supportsActive(now: t0))
        }
        reject { $0.windowList.targetWindowOnScreen = false }
        reject { $0.windowList.targetWindowOnScreen = nil }
        reject { $0.windowList.targetWindowIsTopmostOfApp = false }
        reject { $0.windowList.targetWindowIsTopmostOfApp = nil }
        reject { $0.accessibility?.windows = [] }
        reject { $0.accessibility?.windows[0].document = UntrustedText("another file") }
        reject { $0.accessibility?.focusedWindow?.isMinimized = true }
        reject { $0.accessibility?.focusedElement?.isEnabled = nil }
        reject { $0.accessibility?.focusedElement?.topLevelRole = nil }
        reject { $0.accessibility?.focusedElement?.selectedRangeLocation = -1 }
        reject { $0.accessibility?.focusedElement?.selectedRangeLength = Int.max }
    }

    @Test func aDifferentFocusedWindowIsNotTheTarget() {
        var reading = Fixture.reading()
        let other = Fixture.window(frame: Fixture.otherFrame, title: "Launch — Press", document: "file:///press.rtf")
        reading.accessibility?.windows.append(other)
        reading.accessibility?.focusedWindow = other
        let result = assess(reading)
        #expect(result.shortfall == .windowNotFocused)
        #expect(result.evidence.facts == [.appInstance])
    }

    @Test func twoWindowsInTheSamePlaceAreAmbiguous() {
        var reading = Fixture.reading()
        reading.accessibility?.windows.append(
            Fixture.window(title: "Launch — Press", document: "file:///press.rtf"))
        let result = assess(reading)
        #expect(result.shortfall == .windowAmbiguous)
        #expect(!result.evidence.facts.contains(.window))
    }

    @Test func sameTitleDocumentsWithNothingElseToTellThemApart() {
        var reading = Fixture.reading()
        let first = Fixture.window(title: "Untitled", document: nil)
        let second = Fixture.window(frame: Fixture.otherFrame, title: "Untitled", document: nil)
        reading.accessibility?.windows = [first, second]
        reading.accessibility?.focusedWindow = first
        let result = assess(reading)
        #expect(result.shortfall == .documentAmbiguous)
        #expect(!result.evidence.facts.contains(.document))
        #expect(!result.evidence.supportsActive(now: t0))

        // Same title but different files: the file reference tells them apart.
        let a = Fixture.window(title: "Launch", document: "file:///a/Launch.rtf")
        let b = Fixture.window(frame: Fixture.otherFrame, title: "Launch", document: "file:///b/Launch.rtf")
        reading.accessibility?.windows = [a, b]
        reading.accessibility?.focusedWindow = a
        #expect(assess(reading).shortfall == nil)

        // The same file open in two windows is still ambiguous.
        let c = Fixture.window(frame: Fixture.otherFrame, title: "Launch", document: "file:///a/Launch.rtf")
        reading.accessibility?.windows = [a, c]
        #expect(assess(reading).shortfall == .documentAmbiguous)
    }

    @Test func unreadableOrChangedDocument() {
        var reading = Fixture.reading()
        let blank = Fixture.window(title: "  ", document: nil)
        reading.accessibility?.windows = [blank]
        reading.accessibility?.focusedWindow = blank
        #expect(assess(reading).shortfall == .documentUnreadable)

        #expect(assess(Fixture.reading(), expected: "file:///launch-internal.rtf").shortfall == nil)
        let changed = assess(Fixture.reading(), expected: "file:///something-else.rtf")
        #expect(changed.shortfall == .documentChanged)
        #expect(!changed.evidence.facts.contains(.document))
    }

    @Test func sheetsDialogsAndModalWindowsBlockEverythingPastTheApp() {
        var variants: [AXWindowReading] = [
            Fixture.window(hasSheet: true),
            Fixture.window(hasSheet: nil),
            Fixture.window(role: "AXSheet", subrole: nil),
            Fixture.window(subrole: "AXDialog"),
            Fixture.window(subrole: "AXSystemDialog"),
            Fixture.window(isModal: true),
            Fixture.window(subrole: "AXFloatingWindow", isModal: nil),
        ]
        variants.append(Fixture.window(frame: Fixture.otherFrame, role: "AXSheet", subrole: nil))
        for window in variants {
            var reading = Fixture.reading()
            reading.accessibility?.windows = [window]
            reading.accessibility?.focusedWindow = window
            let result = assess(reading)
            #expect(result.shortfall == .modalPresent, "\(window)")
            #expect(result.evidence.facts == [.appInstance])
        }
        // A standard window that does not report the modal attribute at all still passes.
        var reading = Fixture.reading()
        let plain = Fixture.window(isModal: nil)
        reading.accessibility?.windows = [plain]
        reading.accessibility?.focusedWindow = plain
        #expect(assess(reading).shortfall == nil)
    }

    @Test func controlsThatAreNotTheDocumentBody() {
        func with(_ change: (inout AXElementReading) -> Void) -> FocusAssessment {
            var reading = Fixture.reading()
            var element = Fixture.body()
            change(&element)
            reading.accessibility?.focusedElement = element
            return assess(reading)
        }
        #expect(with { $0.subrole = "AXSearchField"; $0.role = "AXTextField" }.shortfall == .searchField)
        #expect(with { $0.role = "AXButton" }.shortfall == .controlNotEditable)
        #expect(with { $0.role = nil }.shortfall == .controlNotEditable)
        #expect(with { $0.isEnabled = false }.shortfall == .controlNotEditable)
        #expect(with { $0.isValueSettable = false }.shortfall == .controlNotEditable)
        #expect(with { $0.isValueSettable = nil }.shortfall == .controlNotEditable)
        #expect(with { $0.windowFrame = Fixture.otherFrame }.shortfall == .controlInOtherWindow)
        #expect(with { $0.windowFrame = nil }.shortfall == .controlInOtherWindow)
        #expect(with { $0.topLevelRole = "AXSheet" }.shortfall == .controlInOtherWindow)
        for result in [
            with { $0.subrole = "AXSearchField" }, with { $0.role = "AXButton" },
            with { $0.windowFrame = nil },
        ] {
            #expect(result.evidence.facts == [.appInstance, .window, .windowFrontmost, .document])
            #expect(result.observed.field == nil)
            #expect(result.observed.selection == nil)
        }

        var reading = Fixture.reading()
        reading.accessibility?.focusedElement = nil
        #expect(assess(reading).shortfall == .noFocusedControl)
    }

    @Test func aKnownFieldWithAnUnknownSelectionIsNotActive() {
        var reading = Fixture.reading()
        reading.accessibility?.focusedElement?.selectedRangeLength = nil
        let result = assess(reading)
        #expect(result.shortfall == .selectionUnreadable)
        #expect(result.evidence.facts.contains(.editableControl))
        #expect(!result.evidence.facts.contains(.selection))
        #expect(!result.evidence.supportsActive(now: t0))
    }

    @Test func aSecureFieldIsAHandoffAndNothingOfItIsKept() {
        var reading = Fixture.reading()
        // Even if a reader wrongly supplied these, the decision keeps none of them.
        var secure = Fixture.body(role: "AXTextField", subrole: "AXSecureTextField", selected: "hunter2")
        secure.label = UntrustedText("Password")
        reading.accessibility?.focusedElement = secure
        let result = assess(reading)
        #expect(result.shortfall == .secureField)
        #expect(!result.evidence.facts.contains(.editableControl))
        #expect(!result.evidence.facts.contains(.selection))
        #expect(result.observed.field == nil)
        #expect(result.observed.selection == nil)
        #expect(result.observed.selectionLength == nil)
    }

    @Test func framesAreComparedWithASmallTolerance() {
        #expect(FocusEvidenceDecider.framesMatch(Fixture.frame, Fixture.frame.offsetBy(dx: 0.5, dy: -0.5)))
        #expect(!FocusEvidenceDecider.framesMatch(Fixture.frame, Fixture.frame.offsetBy(dx: 3, dy: 0)))
        #expect(!FocusEvidenceDecider.framesMatch(nil, Fixture.frame))
    }

    /// Every shortfall leaves evidence that cannot support "active", and every one has
    /// words for the strip.
    @Test func noShortfallEverSupportsActive() {
        var seen: Set<FocusShortfall> = []
        var generator = SeededGenerator(seed: 0x5EED)
        for _ in 0..<5_000 {
            let reading = RandomReading.make(using: &generator)
            let result = FocusEvidenceDecider.assess(reading, expectedDocument: nil, checkedAt: t0)
            if let shortfall = result.shortfall {
                seen.insert(shortfall)
                #expect(!result.evidence.supportsActive(now: t0))
                #expect(!shortfall.note.isEmpty)
            } else {
                #expect(result.evidence.supportsActive(now: t0))
                #expect(RandomReading.isTrulyTheTarget(reading))
            }
            if reading.accessibility == nil {
                #expect(result.evidence.method == .windowList)
                #expect(result.evidence.facts.isSubset(of: [.appInstance, .window, .windowFrontmost]))
            }
        }
        #expect(seen.count >= 12)
    }
}

/// Random raw readings, and an independent statement of when they describe the target.
enum RandomReading {
    static func make(using generator: inout SeededGenerator) -> FocusReading {
        func chance(_ oneIn: Int) -> Bool { Int.random(in: 0..<oneIn, using: &generator) == 0 }
        var list = Fixture.goodList()
        if chance(6) { list.frontmostPID = [Fixture.ownPID, Fixture.otherPID, nil].randomElement(using: &generator)! }
        if chance(15) { list.targetProcessRunning = false }
        if chance(15) { list.targetWindowExists = false }
        if chance(10) { list.targetWindowOnScreen = false }

        let state: AccessibilityState = chance(6) ? (chance(2) ? .optedOut : .notGranted) : .available
        guard state == .available, !chance(12) else {
            return FocusReading(windowList: list, accessibilityState: state, accessibility: nil)
        }

        var window = Fixture.window()
        if chance(8) { window.hasSheet = chance(2) ? true : nil }
        if chance(12) { window.isModal = chance(2) ? true : nil }
        if chance(12) { window.subrole = ["AXDialog", "AXFloatingWindow", nil].randomElement(using: &generator)! }
        if chance(12) { window.role = "AXSheet" }
        if chance(12) { window.document = nil }
        if chance(12) { window.title = nil }
        if chance(10) { window.frame = chance(2) ? Fixture.otherFrame : nil }

        var windows = [window]
        if chance(4) {
            var second = Fixture.window(frame: Fixture.otherFrame, title: "Launch — Press", document: "file:///press.rtf")
            if chance(3) { second.document = window.document; second.title = window.title }
            if chance(4) { second.frame = Fixture.frame }
            windows.append(second)
        }

        var element: AXElementReading? = Fixture.body()
        if chance(10) { element = nil }
        if chance(8) { element?.subrole = ["AXSearchField", "AXSecureTextField"].randomElement(using: &generator)! }
        if chance(10) { element?.role = ["AXButton", "AXWebArea", nil].randomElement(using: &generator)! }
        if chance(12) { element?.isEnabled = false }
        if chance(12) { element?.isValueSettable = chance(2) ? false : nil }
        if chance(10) { element?.windowFrame = chance(2) ? Fixture.otherFrame : nil }
        if chance(12) { element?.topLevelRole = "AXSheet" }
        if chance(10) { element?.selectedRangeLength = nil }
        if chance(12) { element?.selectedRangeLocation = nil }

        var accessibility = AccessibilityReading(
            focusedApplicationPID: Fixture.targetPID, windows: windows,
            focusedWindow: chance(8) ? windows.last : window, focusedElement: element)
        if chance(12) { accessibility.focusedApplicationPID = chance(2) ? Fixture.otherPID : nil }
        if chance(15) { accessibility.focusedWindow = nil }
        return FocusReading(windowList: list, accessibilityState: state, accessibility: accessibility)
    }

    /// Written separately from the decider, as a statement of the requirement.
    static func isTrulyTheTarget(_ reading: FocusReading) -> Bool {
        let list = reading.windowList
        guard list.targetProcessRunning, list.targetWindowExists, list.frontmostPID == list.targetPID,
              let ax = reading.accessibility, ax.focusedApplicationPID == list.targetPID,
              let window = ax.focusedWindow, let element = ax.focusedElement
        else { return false }
        let inPlace = ax.windows.filter { $0.frame == Fixture.frame }.count
        let identity = window.document ?? window.title
        let sameDocument = ax.windows.filter { ($0.document ?? $0.title) == identity }.count
        return list.targetWindowOnScreen == true && list.targetWindowIsTopmostOfApp == true
            && window.frame == Fixture.frame && inPlace == 1
            && window.role == "AXWindow" && window.hasSheet == false
            && (window.isModal == false || (window.isModal == nil && window.subrole == "AXStandardWindow"))
            && window.subrole != "AXDialog"
            && identity != nil && sameDocument <= 1
            && element.role == "AXTextArea" && element.subrole == nil
            && element.isEnabled == true && element.isValueSettable == true
            && element.windowFrame == Fixture.frame && element.topLevelRole == "AXWindow"
            && element.selectedRangeLength != nil && element.selectedRangeLocation != nil
    }
}
