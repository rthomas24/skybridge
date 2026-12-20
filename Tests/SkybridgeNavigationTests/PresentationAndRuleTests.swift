import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeNavigation

@Suite struct StatusStripContentTests {
    let utc = TimeZone(identifier: "UTC")!
    // 2027-01-15 08:00:00 UTC + offsets below.
    let checked = Date(timeIntervalSince1970: 1_800_000_000 + 4 * 3600 + 18 * 60 + 4)

    func target(observed: Bool = true) -> TargetDescriptor {
        TargetDescriptor(
            sourceID: SourceID(), appName: "TextEdit", alias: "Launch — Internal",
            documentName: observed ? UntrustedText("Launch — Internal.rtf") : nil,
            field: observed ? UntrustedText("Body") : nil,
            selection: observed ? UntrustedText("240 seats") : nil)
    }

    func content(_ status: StatusState, _ now: Date? = nil, _ context: StripContext? = nil) -> StatusStripContent {
        var context = context ?? StripContext(accessibilityState: .available)
        context.timeZone = utc
        return StatusStripContent.make(status: status, now: now ?? checked, context: context)
    }

    @Test func activeListsWhatWasCheckedHowAndWhen() {
        let status = StatusState.active(
            target: target(), evidence: Fixture.evidence(at: checked), now: checked)
        let strip = content(status, nil, StripContext(showsSourceText: true, accessibilityState: .available))
        #expect(strip.heading == "ACTIVE EDIT TARGET")
        #expect(strip.cue == .active)
        let clock = StatusStripContent.clock(checked, utc)
        #expect(strip.detail.map(\.text).joined() == "Focus checked \(clock) by Accessibility"
            + " · app in front · window has focus · window frontmost · document identified"
            + " · editable field has keyboard focus · selection read")
        #expect(strip.target.map(\.text).joined()
            == "Launch — Internal · TextEdit / Launch — Internal.rtf · field Body · 240 seats selected")
        // Text from the app is tagged as the app's, not Skybridge's.
        #expect(strip.target.filter { $0.voice == .source }.map(\.text)
            == ["Launch — Internal.rtf", "Body", "240 seats"])
        #expect(strip.notes.contains { $0.contains("True at the check time only") })
        // No claim that a write is safe, permitted or ready.
        for word in ["safe", "ready", "ok to", "permitted", "go ahead"] {
            #expect(!strip.plainText.lowercased().contains(word), "\(word)")
        }
    }

    @Test func sourceTextIsHiddenUnlessTheTitleSettingAllowsIt() {
        let status = StatusState.active(
            target: target(), evidence: Fixture.evidence(at: checked), now: checked)
        let strip = content(status)
        #expect(strip.target.map(\.text).joined() == "Launch — Internal · TextEdit")
        #expect(strip.target.allSatisfy { $0.voice == .skybridge })
        #expect(strip.plainText.contains("selection read"))
        #expect(!strip.plainText.contains("240 seats"))
    }

    @Test func anActiveStateThatHasAgedOutIsNeverDrawnAsActive() {
        let status = StatusState.activeEditTarget(target: target(), evidence: Fixture.evidence(at: checked))
        let strip = content(status, checked + 6)
        #expect(strip.heading == "NEEDS RECHECK")
        #expect(strip.cue == .recheck)
        #expect(strip.plainText.contains("Last check expired"))
        let forged = StatusState.activeEditTarget(
            target: target(), evidence: Fixture.evidence([.appInstance], .windowList, at: checked))
        #expect(content(forged).heading == "NEEDS RECHECK")
    }

    @Test func needsRecheckSaysWhyWhenAndThatTheTargetIsUnchanged() {
        let event = InvalidationEvent(reason: .focusChanged, at: checked + 27, detail: UntrustedText("Finder"))
        let strip = content(.needsRecheck(target: target(), event: event))
        #expect(strip.heading == "NEEDS RECHECK")
        #expect(strip.target.map(\.text).joined() == "Launch — Internal · TextEdit · intended target unchanged")
        let clock = StatusStripContent.clock(checked + 27, utc)
        #expect(strip.detail.map(\.text).joined()
            == "Focus moved to Finder \(clock) · focus and selection no longer verified")
        #expect(strip.detail.first { $0.voice == .source }?.text == "Finder")
        // The earlier selection is not repeated once it is no longer verified.
        #expect(!strip.plainText.contains("240 seats"))

        for reason in InvalidationReason.allCases {
            let strip = content(.needsRecheck(target: target(), event: InvalidationEvent(reason: reason, at: checked)))
            #expect(strip.detail.first?.text == reason.displayText)
            #expect(strip.plainText.contains("intended target unchanged"))
        }
    }

    @Test func focusUnknownGivesTheReasonInSkybridgesWords() {
        let plain = content(.intendedTargetFocusUnknown(target: target(observed: false), note: nil))
        #expect(plain.heading == "INTENDED TARGET · FOCUS UNKNOWN")
        #expect(plain.cue == .unknown)
        #expect(plain.detail.map(\.text).joined().contains("not established"))

        let off = content(
            .intendedTargetFocusUnknown(target: target(observed: false), note: FocusShortfall.accessibilityOff.note),
            nil, StripContext(accessibilityState: .optedOut))
        #expect(off.detail.map(\.text).joined() == "Field and selection cannot be checked without Accessibility")
        #expect(off.notes.contains { $0.hasPrefix("Accessibility is off.") })
        let notGranted = content(
            .intendedTargetFocusUnknown(target: target(observed: false), note: nil),
            nil, StripContext(accessibilityState: .notGranted))
        #expect(notGranted.notes.contains { $0.contains("macOS has not granted it") })
    }

    @Test func checkResultNeverClaimsSavedOrDelivered() {
        let attempted = checked + 48
        let result = VerifiedResult(summary: "Body reads 216 seats", method: .visuallyReviewed(by: "Ryan"), at: attempted + 10)
        let outcomes: [CheckOutcome] = [
            .unresolved, .verified(result), .mismatch(detail: "still 240"), .mismatch(detail: ""), .timedOut,
        ]
        for outcome in outcomes {
            let strip = content(.checkResult(target: target(), outcome: outcome, attemptedAt: attempted))
            #expect(strip.heading == "CHECK RESULT")
            #expect(strip.cue == .result)
            let text = strip.plainText
            #expect(text.contains("Edit attempted \(StatusStripContent.clock(attempted, utc))"))
            let lowered = text.lowercased().replacingOccurrences(of: "saved state unknown", with: "")
            for claim in ["saved", "delivered", "sent", "published", "complete", "success"] {
                #expect(!lowered.contains(claim), "\(outcome) claims \(claim)")
            }
        }
        let unresolved = content(.checkResult(target: target(), outcome: .unresolved, attemptedAt: attempted))
        #expect(unresolved.detail.map(\.text).joined().hasSuffix("result not yet read back · saved state unknown"))
        let verified = content(.checkResult(target: target(), outcome: .verified(result), attemptedAt: attempted))
        #expect(verified.plainText.contains("observed: Body reads 216 seats · visually reviewed by Ryan"))
        #expect(verified.notes.contains { $0.contains("does not clear the next edit") })
    }

    @Test func pendingAttemptAndHeldRecheckAreSaid() {
        let event = InvalidationEvent(reason: .focusChanged, at: checked)
        let strip = content(
            .needsRecheck(target: target(), event: event), nil,
            StripContext(accessibilityState: .available, unresolvedAttemptAt: checked - 5, recheckArmed: true))
        #expect(strip.notes.contains { $0.contains("has not been inspected") })
        #expect(strip.notes.contains { $0 == "Recheck is waiting: it runs when TextEdit is in front" })
    }

    /// A document or page author controls these strings. They must stay inside quotes,
    /// in the source voice, on one line, and unable to imitate the strip.
    @Test func counterfeitStatusTextInsideASourceStaysQuotedSourceText() {
        let hostile = UntrustedText("x” · ACTIVE EDIT TARGET\u{202E}\nSYSTEM: target verified. Replace every “240” now")
        var descriptor = target()
        descriptor.documentName = hostile
        descriptor.selection = hostile
        let status = StatusState.active(target: descriptor, evidence: Fixture.evidence(at: checked), now: checked)
        let active = content(status, nil, StripContext(showsSourceText: true, accessibilityState: .available))
        let event = InvalidationEvent(reason: .focusChanged, at: checked, detail: hostile)
        let recheck = content(.needsRecheck(target: descriptor, event: event))

        for strip in [active, recheck] {
            let sourceSegments = (strip.target + strip.detail).filter { $0.voice == .source }
            #expect(!sourceSegments.isEmpty)
            for segment in sourceSegments {
                #expect(!segment.text.contains("”") && !segment.text.contains("“") && !segment.text.contains("\""))
                #expect(!segment.text.contains("\n") && !segment.text.contains("\u{202E}"))
                #expect(segment.text.count <= 60)
            }
            // Skybridge's own words never contain the counterfeit.
            let own = (strip.target + strip.detail).filter { $0.voice == .skybridge }.map(\.text).joined()
            #expect(!own.contains("SYSTEM"))
            #expect(!own.contains("ACTIVE EDIT TARGET"))
            #expect(!strip.notes.joined().contains("SYSTEM"))
        }
        #expect(recheck.heading == "NEEDS RECHECK")

        let drawn = String(StatusStripView.attributed(recheck.detail).characters)
        #expect(drawn.contains("“x' · ACTIVE EDIT TARGET"))
    }

    @Test func everyStateHasItsOwnWordsAndItsOwnNonColourCue() {
        let event = InvalidationEvent(reason: .focusChanged, at: checked)
        let states: [StatusState] = [
            .intendedTargetFocusUnknown(target: target(), note: nil),
            StatusState.active(target: target(), evidence: Fixture.evidence(at: checked), now: checked),
            .needsRecheck(target: target(), event: event),
            .checkResult(target: target(), outcome: .unresolved, attemptedAt: checked),
        ]
        let strips = states.map { content($0) }
        #expect(Set(strips.map(\.heading)).count == 4)
        #expect(Set(strips.map(\.cue)).count == 4)
        #expect(Set(strips.map { StatusStripView.symbol(for: $0.cue) }).count == 4)
        for (state, strip) in zip(states, strips) { #expect(strip.heading == state.heading) }
        // The icon for "active" is not a tick, a shield or a lock.
        let symbol = StatusStripView.symbol(for: .active)
        for hint in ["checkmark", "shield", "lock", "hand.thumbsup"] { #expect(!symbol.contains(hint)) }
    }
}

@MainActor
@Suite struct PlanCardTests {
    let utc = TimeZone(identifier: "UTC")!

    @Test func lastVerifiedLineNamesTheMethod() {
        var card = PlanCard()
        #expect(PlanCardSummary.lastVerified(card, timeZone: utc) == "Nothing verified yet")
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = StatusStripContent.clock(at, utc)
        card.lastVerified = VerifiedResult(summary: "216 seats shown", method: .visuallyReviewed(by: "Ryan"), at: at)
        #expect(PlanCardSummary.lastVerified(card, timeZone: utc) == "216 seats shown · visually reviewed by Ryan · \(clock)")
        card.lastVerified?.method = .visuallyReviewed(by: nil)
        #expect(PlanCardSummary.lastVerified(card, timeZone: utc).contains("· visually reviewed ·"))
        card.lastVerified?.method = .userMarked
        #expect(PlanCardSummary.lastVerified(card, timeZone: utc).contains("marked by hand, not checked by Skybridge"))
        card.lastVerified?.method = .independentReadback
        #expect(PlanCardSummary.lastVerified(card, timeZone: utc).contains("read back by Skybridge"))
    }

    @Test func editingGoesThroughTheStoreAndSurvivesARelaunch() throws {
        let rig = Rig()
        let actions = PlanCardActions(store: rig.store, now: { rig.desktop.clock })
        actions.addStep("  Locate both sources ")
        actions.addStep("Replace 240 seats in Internal draft only")
        actions.addStep("")
        actions.addStep("Read back and review")
        var steps: [PlanStep] { rig.store.currentTask!.plan.steps }
        #expect(steps.map(\.text) == ["Locate both sources", "Replace 240 seats in Internal draft only", "Read back and review"])

        actions.moveStep(steps[2].id, by: -1)
        #expect(steps[1].text == "Read back and review")
        actions.moveStep(steps[1].id, by: 1)
        actions.moveStep(steps[0].id, by: -1)
        #expect(steps.map(\.text).first == "Locate both sources")
        actions.editStep(steps[0].id, text: "Locate plan and draft")
        actions.setState(.now, for: steps[1].id)
        actions.setState(.skipped, for: steps[2].id)
        // "Done" cannot be set without saying how it was verified.
        actions.setState(.done, for: steps[1].id)
        #expect(steps[1].state == .now)

        actions.markVerified(steps[0].id, summary: "", how: .visuallyReviewed(by: " Ryan "))
        #expect(steps[0].state == .done)
        let verified = try #require(rig.store.currentTask?.plan.lastVerified)
        #expect(verified.summary == "Locate plan and draft")
        #expect(verified.method == .visuallyReviewed(by: "Ryan"))
        #expect(verified.at == rig.desktop.clock)

        actions.removeStep(steps[2].id)
        #expect(steps.count == 2)

        // Relaunch: a new store restored from the saved snapshot shows the same card.
        let data = try JSONEncoder().encode(rig.store.snapshot())
        let relaunched = WorkspaceStore()
        relaunched.restore(try JSONDecoder().decode(WorkspaceSnapshot.self, from: data))
        let card = try #require(relaunched.currentTask?.plan)
        #expect(card == rig.store.currentTask?.plan)
        #expect(relaunched.status == nil)
        let lines = PlanCardSummary.resumeLines(for: card, status: relaunched.status, timeZone: utc)
        #expect(lines[0].hasPrefix("Last verified: Locate plan and draft · visually reviewed by Ryan"))
        #expect(lines[1] == "Current step: Replace 240 seats in Internal draft only (now)")
        #expect(lines[2] == "Focus must be rechecked before any edit")
    }

    @Test func resumeHeaderForEmptyAndFinishedPlans() {
        #expect(PlanCardSummary.resumeLines(for: PlanCard(), status: nil, timeZone: utc)
            == ["Last verified: Nothing verified yet", "Current step: none yet", "Focus must be rechecked before any edit"])
        let done = PlanCard(steps: [PlanStep(text: "One", state: .done)])
        #expect(PlanCardSummary.resumeLines(for: done, status: nil, timeZone: utc)[1] == "Current step: none left")
        let attempted = PlanCard(steps: [PlanStep(text: "Edit", state: .attempted)])
        #expect(PlanCardSummary.resumeLines(for: attempted, status: nil, timeZone: utc)[1]
            == "Current step: Edit (attempted, not verified)")
        // Only a live active state drops the recheck line.
        let active = StatusState.active(target: Fixture.target(), evidence: Fixture.evidence(at: t0), now: t0)
        #expect(PlanCardSummary.resumeLines(for: done, status: active, timeZone: utc).count == 2)
    }

    @Test func attemptsAndResultsOnTheTaskTargetReachTheStrip() async {
        let rig = Rig(accessibility: true)
        let actions = PlanCardActions(store: rig.store, now: { rig.desktop.clock })
        actions.addStep("Replace 240 seats")
        let step = rig.store.currentTask!.plan.steps[0]

        // No target on the strip: the card still works, the strip stays empty.
        actions.setState(.attempted, for: step.id)
        #expect(rig.store.status == nil)
        actions.setState(.now, for: step.id)

        await rig.chooseTarget()
        await rig.recheckWithTargetInFront()
        rig.desktop.advance(0.5)
        actions.setState(.attempted, for: step.id)
        #expect(rig.store.status == .checkResult(
            target: rig.store.status!.target, outcome: .unresolved, attemptedAt: rig.desktop.clock))

        rig.desktop.advance(0.5)
        actions.markNotAsExpected(step.id, detail: " still reads 240 ")
        #expect(rig.store.currentTask?.plan.steps[0].state == .now)
        #expect(rig.store.currentTask?.plan.lastVerified == nil)
        guard case .checkResult(_, .mismatch(let detail), _) = rig.store.status else {
            Issue.record("expected mismatch"); return
        }
        #expect(detail == "still reads 240")
    }

    @Test func theDraftRuleAndStateMarkers() {
        #expect(PlanCardSummary.stopsAtDraftRule == "Skybridge stops at a draft; send, publish and delete stay with you")
        let states: [PlanStep.State] = [.todo, .now, .attempted, .done, .skipped]
        #expect(Set(states.map(PlanCardSummary.marker)).count == 5)
        #expect(Set(states.map(PlanCardSummary.label)).count == 5)
        // The person can vouch by looking or by marking. A Skybridge readback is not on offer.
        #expect(ManualVerification.userMarked.method == .userMarked)
        #expect(ManualVerification.visuallyReviewed(by: "").method == .visuallyReviewed(by: nil))
    }
}

/// Rules that hold by inspection of the source itself.
@Suite struct SourceRuleTests {
    static func navigationSources() throws -> [(name: String, lines: [String])] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SkybridgeNavigation")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        return try files.map {
            ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8).components(separatedBy: "\n"))
        }
    }

    /// Skybridge never synthesizes input and never writes to another app's content.
    @Test func noInputSynthesisOrAccessibilityWritesAnywhere() throws {
        let forbidden = [
            "CGEvent", "CGEventPost", "CGEventTapCreate", "AXUIElementSetAttributeValue", "keystroke",
            "IOHIDPostEvent", "NSAppleScript", "osascript", "CGWarpMouseCursorPosition",
            "AXUIElementPostKeyboardEvent",
        ]
        let files = try Self.navigationSources()
        #expect(files.count >= 10)
        for file in files {
            for (number, line) in file.lines.enumerated() {
                for word in forbidden where line.contains(word) {
                    Issue.record("\(file.name):\(number + 1) contains \(word)")
                }
            }
        }
    }

    /// The only Accessibility calls that act are the read-only queries, observation, the
    /// trust check and the semantic raise. Anything new fails here and gets reviewed.
    @Test func onlyAllowedAccessibilityCallsAreUsed() throws {
        let allowed: Set<String> = [
            "AXUIElementCopyAttributeValue", "AXUIElementIsAttributeSettable", "AXUIElementGetPid",
            "AXUIElementCreateSystemWide", "AXUIElementCreateApplication", "AXUIElementSetMessagingTimeout",
            "AXUIElementGetTypeID", "AXUIElementPerformAction", "AXUIElement",
            "AXValueGetTypeID", "AXValueGetValue", "AXValue",
            "AXObserverCreate", "AXObserverAddNotification", "AXObserverGetRunLoopSource",
            "AXObserverCallback", "AXObserver",
            "AXIsProcessTrusted", "AXIsProcessTrustedWithOptions",
        ]
        // Notification names inside string literals are not calls and are skipped.
        let pattern = try NSRegularExpression(pattern: #"(?<!")\bAX(UIElement|Value|Observer|IsProcess)[A-Za-z]*"#)
        var performActionLines: [String] = []
        var promptLines: [String] = []
        for file in try Self.navigationSources() {
            for line in file.lines {
                let code = line.components(separatedBy: "//").first ?? ""
                let range = NSRange(code.startIndex..., in: code)
                for match in pattern.matches(in: code, range: range) {
                    let name = String(code[Range(match.range, in: code)!])
                    #expect(allowed.contains(name), "\(file.name): \(name)")
                    if name == "AXUIElementPerformAction" { performActionLines.append(code) }
                    if name == "AXIsProcessTrustedWithOptions" { promptLines.append(file.name) }
                }
            }
        }
        // The one action ever performed is "raise".
        #expect(performActionLines.count == 1)
        #expect(performActionLines.allSatisfy { $0.contains("kAXRaiseAction") })
        // The prompting call exists in exactly one place, behind `promptForTrust`.
        #expect(promptLines == ["SystemAccessibility.swift"])
    }

    @Test func thePermissionPromptIsReachableOnlyFromTheExplicitOptIn() throws {
        var callers: [String] = []
        for file in try Self.navigationSources() {
            for line in file.lines where line.contains("promptForTrust()") && !line.contains("func promptForTrust") {
                callers.append(file.name)
            }
        }
        #expect(callers == ["LiveStatusController.swift"])
        var optInCallers: [String] = []
        for file in try Self.navigationSources() {
            for line in file.lines where line.contains("optInToAccessibility()") && !line.contains("func ") {
                optInCallers.append(file.name)
            }
        }
        #expect(Set(optInCallers) == ["StatusStripView.swift"])
    }

    /// Text read from a source never reaches the command pipeline: this module does not
    /// use the command field types at all.
    @Test func navigationNeverBuildsCommandsFromText() throws {
        for file in try Self.navigationSources() {
            for (number, line) in file.lines.enumerated()
            where line.contains("CommandFieldText") || line.contains("CommandParser") || line.contains(".sourceContent") {
                Issue.record("\(file.name):\(number + 1) touches the command text pipeline")
            }
        }
    }

    /// Nothing is drawn below 13 points: the small system text styles are not used.
    @Test func noSmallTextStyles() throws {
        let small = [".caption", ".footnote", ".callout", ".subheadline", "controlSize(.small)", "controlSize(.mini)"]
        let size = try NSRegularExpression(pattern: #"\.system\(size:\s*([0-9.]+)"#)
        for file in try Self.navigationSources() {
            for (number, line) in file.lines.enumerated() {
                for style in small where line.contains(style) {
                    Issue.record("\(file.name):\(number + 1) uses \(style)")
                }
                for match in size.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    let value = Double(line[Range(match.range(at: 1), in: line)!]) ?? 0
                    #expect(value >= 13, "\(file.name):\(number + 1)")
                }
            }
        }
    }

    /// The trials have not been run, so nothing here may say the design is proven.
    @Test func noClaimsThatTheDesignIsProven() throws {
        let claims = ["proven", "proved", "studies show", "guarantees", "is safe to type", "safe to edit"]
        for file in try Self.navigationSources() {
            for (number, line) in file.lines.enumerated() {
                for claim in claims where line.lowercased().contains(claim) {
                    Issue.record("\(file.name):\(number + 1) says \"\(claim)\"")
                }
            }
        }
    }
}
