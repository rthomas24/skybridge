import Foundation
import Testing
@testable import Skybridge

@Suite struct SkydiveWatchTests {
    @MainActor @Test func skybridgeOpensWithSkydiveOnlyWhenAsked() throws {
        let suite = "Skydive.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let choice = SkydiveChoice(defaults: defaults)
        #expect(!choice.opens)
        choice.opens = true
        #expect(SkydiveChoice(defaults: defaults).opens)
        choice.opens = false
        #expect(!SkydiveChoice(defaults: defaults).opens)
    }

    @Test func eachTimeSkydiveIsTurnedOnCountsOnce() {
        let begin = ContinuousClock.now
        var starts = SkydiveStarts(listening: false)
        let first = starts.update(listening: true, at: begin)
        let repeated = starts.update(listening: true, at: begin + .seconds(1))
        let stop = starts.update(listening: false, at: begin + .seconds(5))
        let second = starts.update(listening: true, at: begin + .seconds(30))
        #expect(first)
        #expect(!repeated)
        #expect(!stop)
        #expect(second)
    }

    @Test func aConversationThatIsAlreadyGoingIsNotAStart() {
        let begin = ContinuousClock.now
        var starts = SkydiveStarts(listening: true)
        let same = starts.update(listening: true, at: begin)
        _ = starts.update(listening: false, at: begin + .seconds(1))
        let next = starts.update(listening: true, at: begin + .seconds(10))
        #expect(!same)
        #expect(next)
    }

    @Test func aShortBreakInTheMicrophoneIsNotANewStart() {
        let begin = ContinuousClock.now
        var starts = SkydiveStarts(listening: true)
        _ = starts.update(listening: false, at: begin)
        let headphones = starts.update(listening: true, at: begin + .milliseconds(700))
        #expect(!headphones)
    }

    @Test func openingNeverDisturbsSomeoneUsingSkybridge() {
        func opens(away: Bool = false, grid: Bool = false, stage: Bool = false, stack: Bool = false,
                   arranged: Bool = false) -> Bool {
            SkydiveOpening.opens(away: away, gridInFront: grid, onStage: stage, stacked: stack, arranged: arranged)
        }
        #expect(opens())
        #expect(!opens(away: true))
        #expect(!opens(grid: true))
        #expect(!opens(stage: true))
        #expect(!opens(stack: true))
        #expect(!opens(arranged: true))
    }
}
