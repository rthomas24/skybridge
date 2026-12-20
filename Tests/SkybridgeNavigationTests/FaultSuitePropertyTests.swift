import CoreGraphics
import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeNavigation

/// The plan's stop rule for this tier: "the strip never shows a false active state in the
/// fault suite". This part drives thousands of random event sequences through the real
/// decision logic and the real state machine against a simulated desktop whose true state
/// is known, and checks the invariants after every single step.
@Suite struct FaultSuitePropertyTests {
    /// The simulated desktop: the ground truth the strip is judged against.
    struct World {
        enum Control: CaseIterable { case body, search, secure, button, none }
        var frontPID = Fixture.targetPID
        /// Which of the app's two windows has focus: 0 or 1.
        var focusedWindow = 0
        var sheetOpen = false
        var control = Control.body
        var selectionReadable = true
        var accessibilityOn = true
        var windowsOpen = [true, true]
        /// True when the two windows' documents cannot be told apart (while both are open).
        var twinDocuments = false

        static let frames = [Fixture.frame, Fixture.otherFrame]

        /// The requirement, stated directly: app, window, document, control and selection
        /// all really are the target's.
        func trulyMatches(window target: Int) -> Bool {
            frontPID == Fixture.targetPID && windowsOpen[target] && focusedWindow == target
                && !sheetOpen && !(twinDocuments && windowsOpen[0] && windowsOpen[1]) && control == .body && selectionReadable
                && accessibilityOn
        }

        /// What the system would report for a check of `target`, as raw readings.
        func reading(window target: Int) -> FocusReading {
            let list = WindowListReading(
                ownPID: Fixture.ownPID, targetPID: Fixture.targetPID, frontmostPID: frontPID,
                targetProcessRunning: true, targetWindowExists: windowsOpen[target],
                targetWindowOnScreen: true, targetWindowFrame: World.frames[target],
                targetWindowIsTopmostOfApp: focusedWindow == target)
            guard accessibilityOn else {
                return FocusReading(windowList: list, accessibilityState: .optedOut, accessibility: nil)
            }
            var windows: [AXWindowReading] = []
            for index in 0..<2 where windowsOpen[index] {
                windows.append(Fixture.window(
                    frame: World.frames[index],
                    title: twinDocuments ? "Untitled" : "Document \(index)",
                    document: twinDocuments ? nil : "file:///doc\(index).rtf",
                    hasSheet: sheetOpen && index == focusedWindow))
            }
            let focused = windowsOpen[focusedWindow]
                ? windows.first { $0.frame == World.frames[focusedWindow] } : nil
            var element: AXElementReading?
            switch control {
            case .body: element = Fixture.body(frame: World.frames[focusedWindow])
            case .search:
                element = Fixture.body(frame: World.frames[focusedWindow], role: "AXTextField", subrole: "AXSearchField")
            case .secure:
                element = Fixture.body(frame: World.frames[focusedWindow], role: "AXTextField", subrole: "AXSecureTextField")
            case .button: element = Fixture.body(frame: World.frames[focusedWindow], role: "AXButton")
            case .none: element = nil
            }
            if !selectionReadable { element?.selectedRangeLength = nil }
            return FocusReading(
                windowList: list, accessibilityState: .available,
                accessibility: AccessibilityReading(
                    focusedApplicationPID: frontPID, windows: windows, focusedWindow: focused,
                    focusedElement: element))
        }

        /// Changes one thing, as a person, the agent or the system might, and says what
        /// a watcher would report.
        mutating func disturb(using generator: inout SeededGenerator) -> InvalidationReason {
            switch Int.random(in: 0..<14, using: &generator) {
            case 0:
                frontPID = [Fixture.ownPID, Fixture.otherPID].randomElement(using: &generator)!
                return .focusChanged
            case 1:
                frontPID = Fixture.targetPID
                return .focusChanged
            case 2:
                focusedWindow = 1 - focusedWindow
                return .focusChanged
            case 3:
                sheetOpen.toggle()
                return .modalAppeared
            case 4:
                control = Control.allCases.randomElement(using: &generator)!
                return .focusChanged
            case 5:
                selectionReadable.toggle()
                return .selectionChanged
            case 6:
                accessibilityOn.toggle()
                return .permissionChanged
            case 7:
                let index = Int.random(in: 0..<2, using: &generator)
                windowsOpen[index].toggle()
                return .targetWindowClosed
            case 8:
                twinDocuments.toggle()
                return .documentChanged
            case 9:
                return [.displayChanged, .spaceChanged, .systemSleptOrLocked, .interruption]
                    .randomElement(using: &generator)!
            default:
                // Everything put right again. Still a change, so still an invalidation.
                self = World()
                return .focusChanged
            }
        }
    }

    struct PendingCheck {
        var assessment: FocusAssessment
        var sourceID: SourceID
    }

    @Test func neverAFalseActiveStateAcrossRandomEventSequences() {
        let sources = [SourceID(), SourceID()]
        let descriptors = sources.enumerated().map {
            TargetDescriptor(sourceID: $1, appName: "TextEdit", alias: "Document \($0)")
        }
        var activeObservations = 0
        var lateEvidenceRejected = 0
        var steps = 0

        for seed in 0..<1_000 {
            var generator = SeededGenerator(seed: UInt64(seed) &* 7919 &+ 1)
            var machine = NavigationStatusMachine()
            var world = World()
            var now = t0
            var targetIndex: Int? = nil
            var pending: [PendingCheck] = []
            /// The last moment anything happened that outdates earlier evidence.
            var lastDisturbance = t0

            func context(_ op: String) -> Comment { "seed \(seed) step \(steps) after \(op)" }

            for _ in 0..<60 {
                steps += 1
                // Time moves in uneven steps, sometimes not at all, so events and checks
                // can share a timestamp.
                let elapsed: TimeInterval = [0, 0, 0.05, 0.3, 1.2].randomElement(using: &generator)!
                if elapsed > 0 {
                    // Time only reaches the machine through a call; the live controller's
                    // expiry timer is that call.
                    now += elapsed
                    machine.tick(now: now)
                }
                let before = machine.state
                var op = ""

                switch Int.random(in: 0..<20, using: &generator) {
                case 0, 1, 2, 3:
                    op = "disturb"
                    let reason = world.disturb(using: &generator)
                    machine.invalidate(InvalidationEvent(reason: reason, at: now))
                    lastDisturbance = now
                    if let before {
                        #expect(machine.state?.kind == .needsRecheck, context(op))
                        #expect(machine.state?.target == before.target, context(op))
                    }
                case 4, 5, 6, 7, 8:
                    op = "start check"
                    if let targetIndex {
                        let assessment = FocusEvidenceDecider.assess(
                            world.reading(window: targetIndex), checkedAt: now)
                        pending.append(PendingCheck(assessment: assessment, sourceID: sources[targetIndex]))
                    }
                case 9, 10, 11, 12:
                    op = "deliver check"
                    if !pending.isEmpty {
                        // Any pending check, in any order: callbacks arrive late and shuffled.
                        let check = pending.remove(at: Int.random(in: 0..<pending.count, using: &generator))
                        let disposition = machine.apply(
                            evidence: check.assessment.evidence, observed: check.assessment.observed,
                            note: check.assessment.shortfall?.note, for: check.sourceID, now: now)
                        if disposition == .ignoredLate || disposition == .ignoredOtherTarget {
                            lateEvidenceRejected += 1
                            // Rejected evidence changes nothing, except that an aged-out
                            // active state is still expired by the call.
                            #expect(machine.state == before || machine.state?.kind == .needsRecheck, context(op))
                        }
                    }
                case 13:
                    op = "untagged late evidence"
                    // A callback that does not say which target it was for.
                    if let check = pending.popLast() {
                        machine.apply(evidence: check.assessment.evidence, now: now)
                    }
                case 14, 15:
                    op = "time passes"
                    now += Double.random(in: 0...7, using: &generator)
                    machine.tick(now: now)
                case 16:
                    op = "attempt"
                    machine.recordAttempt(now: now)
                    if before != nil {
                        lastDisturbance = now
                        #expect(machine.state?.kind == .checkResult, context(op))
                    }
                case 17:
                    op = "outcome"
                    let outcomes: [CheckOutcome] = [
                        .unresolved, .timedOut, .mismatch(detail: "not as expected"),
                        .verified(VerifiedResult(summary: "seen", method: .userMarked, at: now)),
                    ]
                    let hadAttempt = machine.unresolvedAttemptAt != nil
                    machine.recordOutcome(outcomes.randomElement(using: &generator)!, now: now)
                    if hadAttempt || before?.kind == .checkResult { lastDisturbance = now }
                    // An outcome never makes anything active, and never leaves needs-recheck.
                    #expect(machine.state?.kind != .activeEditTarget || before?.kind == .activeEditTarget, context(op))
                    if before?.kind == .needsRecheck { #expect(machine.state == before, context(op)) }
                case 18:
                    op = "choose target"
                    targetIndex = Int.random(in: 0..<2, using: &generator)
                    machine.setIntendedTarget(descriptors[targetIndex!], now: now)
                    lastDisturbance = now
                    #expect(machine.state?.kind == .intendedTargetFocusUnknown, context(op))
                default:
                    op = "clear target"
                    if Int.random(in: 0..<4, using: &generator) == 0 {
                        targetIndex = nil
                        machine.setIntendedTarget(nil, now: now)
                        lastDisturbance = now
                        #expect(machine.state == nil, context(op))
                    }
                }

                // The invariants, after every step.
                #expect(machine.state?.isHonest(now: now) ?? true, context(op))
                #expect((machine.state == nil) == (targetIndex == nil), context(op))
                if let targetIndex {
                    #expect(machine.state?.target.sourceID == sources[targetIndex], context(op))
                    #expect(machine.state?.target.alias == descriptors[targetIndex].alias, context(op))
                }
                if machine.unresolvedAttemptAt != nil {
                    #expect(machine.state?.kind != .activeEditTarget, context(op))
                }
                if case .activeEditTarget(_, let evidence) = machine.state, let targetIndex {
                    activeObservations += 1
                    #expect(world.trulyMatches(window: targetIndex), context(op))
                    #expect(evidence.method == .accessibility, context(op))
                    #expect(evidence.facts.isSuperset(of: FocusEvidence.requiredForActive), context(op))
                    #expect(evidence.checkedAt > lastDisturbance, context(op))
                    #expect(now.timeIntervalSince(evidence.checkedAt) <= machine.maxAge, context(op))
                    #expect(now >= evidence.checkedAt, context(op))
                }
            }
        }

        // The run must actually have exercised what it claims to.
        #expect(steps == 60_000)
        #expect(activeObservations > 500, "active was reached only \(activeObservations) times")
        #expect(lateEvidenceRejected > 500, "late evidence was rejected only \(lateEvidenceRejected) times")
    }
}
