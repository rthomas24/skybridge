import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeLenses

@Suite struct LensFreshnessRulesTests {
    let captured = Date(timeIntervalSince1970: 1_800_000_000)
    var threshold: TimeInterval { LensFreshnessRules.agingThreshold }

    func evaluate(_ stored: Freshness, _ availability: SourceAvailability?, after seconds: TimeInterval) -> Freshness {
        LensFreshnessRules.evaluate(
            stored: stored, capturedAt: captured, availability: availability,
            now: captured.addingTimeInterval(seconds))
    }

    @Test func aFreshSnapshotOfALiveSourceStaysASnapshot() {
        #expect(evaluate(.snapshot, .available, after: 0) == .snapshot)
        #expect(evaluate(.snapshot, .notOnScreen, after: threshold - 1) == .snapshot)
    }

    @Test func aSnapshotAgesIntoStaleAtTheThreshold() {
        let agedAt = captured.addingTimeInterval(threshold)
        #expect(evaluate(.snapshot, .available, after: threshold) == .stale(since: agedAt))
        // The time it went stale does not drift as `now` moves on.
        #expect(evaluate(.snapshot, .available, after: threshold * 5) == .stale(since: agedAt))
    }

    @Test func aSourceThatIsGoneOrPausedMakesTheSnapshotStaleNow() {
        let now = captured.addingTimeInterval(30)
        for availability in [SourceAvailability.disconnected, .paused, .unavailable(reason: "x")] {
            #expect(evaluate(.snapshot, availability, after: 30) == .stale(since: now))
        }
        #expect(evaluate(.snapshot, nil, after: 30) == .stale(since: now))
        // Gone and old: the earlier of the two moments.
        #expect(evaluate(.snapshot, .disconnected, after: threshold + 60)
            == .stale(since: captured.addingTimeInterval(threshold)))
    }

    @Test func staleAndAnchorLostNeverHealThemselves() {
        let since = captured.addingTimeInterval(5)
        #expect(evaluate(.stale(since: since), .available, after: 6) == .stale(since: since))
        #expect(evaluate(.stale(since: since), .disconnected, after: threshold * 2) == .stale(since: since))
        #expect(evaluate(.anchorLost, .available, after: 1) == .anchorLost)
        #expect(evaluate(.anchorLost, .disconnected, after: threshold * 2) == .anchorLost)
    }

    @Test func nothingHereClaimsToBeLive() {
        #expect(evaluate(.live, .available, after: 1) == .snapshot)
        #expect(evaluate(.live, .paused, after: 1) == .stale(since: captured.addingTimeInterval(1)))
    }

    @Test func aClockThatWentBackwardsDoesNotMakeASnapshotStale() {
        #expect(evaluate(.snapshot, .available, after: -3600) == .snapshot)
    }
}

@Suite struct LensFreshnessTextTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    // 2026-12-19 09:14:02 UTC
    let captured = Date(timeIntervalSince1970: 1_797_671_642)

    func describe(_ freshness: Freshness, _ availability: SourceAvailability?, after seconds: TimeInterval) -> LensFreshnessText {
        LensFreshnessText.describe(
            effective: freshness, capturedAt: captured, availability: availability,
            now: captured.addingTimeInterval(seconds), calendar: calendar)
    }

    @Test func snapshotShowsTimeAndAgeInWords() {
        let text = describe(.snapshot, .available, after: 185)
        #expect(text.kind == .snapshot)
        #expect(text.headline == "Snapshot · 09:14:02 · 3 min ago")
        #expect(text.detail == nil)
    }

    @Test func staleSaysSinceWhenAndWhy() {
        let since = captured.addingTimeInterval(40)
        let gone = describe(.stale(since: since), .disconnected, after: 65)
        #expect(gone.kind == .stale)
        #expect(gone.headline == "STALE since 09:14:42 · Snapshot · 09:14:02 · 1 min ago")
        #expect(gone.detail?.contains("source window is gone") == true)

        let aged = describe(.stale(since: captured.addingTimeInterval(600)), .available, after: 700)
        #expect(aged.headline.hasPrefix("STALE since 09:24:02"))
        #expect(aged.detail?.contains("not rechecked for over 10 min") == true)

        let returned = describe(.stale(since: since), .available, after: 65)
        #expect(returned.detail?.contains("marked stale earlier") == true)

        #expect(describe(.stale(since: since), .paused, after: 65).detail?.contains("minimised") == true)
        #expect(describe(.stale(since: since), nil, after: 65).detail?.contains("no longer in the workspace") == true)
    }

    @Test func anchorLostIsSpelledOut() {
        let text = describe(.anchorLost, .available, after: 10)
        #expect(text.kind == .anchorLost)
        #expect(text.headline.hasPrefix("ANCHOR LOST · Snapshot · 09:14:02"))
        #expect(text.detail?.contains("old snapshot") == true)
    }

    @Test func agesAndOtherDays() {
        #expect(LensFreshnessText.ageText(from: captured, now: captured) == "0 s ago")
        #expect(LensFreshnessText.ageText(from: captured, now: captured.addingTimeInterval(59.9)) == "59 s ago")
        #expect(LensFreshnessText.ageText(from: captured, now: captured.addingTimeInterval(3_900)) == "1 h 5 min ago")
        #expect(LensFreshnessText.ageText(from: captured, now: captured.addingTimeInterval(90_000)) == "1 d 1 h ago")
        #expect(LensFreshnessText.ageText(from: captured, now: captured.addingTimeInterval(-5))
            == "time is ahead of this Mac's clock")
        let nextDay = captured.addingTimeInterval(86_400)
        #expect(LensFreshnessText.timeText(captured, now: nextDay, calendar: calendar) == "19 Dec 09:14:02")
        #expect(LensFreshnessText.timeText(captured, now: captured, calendar: calendar) == "09:14:02")
    }
}

@Suite struct LensLocatorTextTests {
    @Test func withoutALabelTheLensIsDescribedByWindowRegionAndTimeOnly() {
        let regions = [
            UnitRect.full, UnitRect(x: 0.12, y: 0.4, width: 0.5, height: 0.2),
            UnitRect(x: 0, y: 0.06, width: 1, height: 0.04), UnitRect(x: 0.18, y: 0.18, width: 0.06, height: 0.04),
        ]
        let invented = ["page", "p.", "row", "cell", "col", "line", "§", "section", "sheet", "tab", "paragraph"]
        for region in regions {
            for label in [nil, "", "   ", "\n\t"] as [String?] {
                let line = LensLocatorText.describe(
                    locator: SourceLocator(region: region, userLabel: label), alias: "Signed plan",
                    capturedAtText: "09:14:02")
                #expect(!line.isUserLabel)
                #expect(line.text.hasPrefix("Signed plan · "))
                #expect(line.text.hasSuffix(" · captured 09:14:02"))
                for word in invented {
                    #expect(!line.text.lowercased().contains(word), "\(line.text) invents \(word)")
                }
            }
        }
        #expect(LensLocatorText.regionDescription(.full) == "whole window")
        #expect(LensLocatorText.regionDescription(UnitRect(x: 0.12, y: 0.4, width: 0.5, height: 0.2))
            == "region 12–62% across, 40–60% down")
    }

    @Test func aTypedLabelIsShownAsTypedOnOneLine() {
        let line = LensLocatorText.describe(
            locator: SourceLocator(region: .full, userLabel: "  p. 6 ·\n§4  "), alias: "Signed plan",
            capturedAtText: "09:14:02")
        #expect(line == LensLocatorText.Line(text: "p. 6 · §4", isUserLabel: true))
        #expect(LensLocatorText.sanitizedLabel(String(repeating: "x", count: 500))?.count == 80)
        #expect(LensLocatorText.sanitizedLabel(nil) == nil)
    }
}
