import AppKit
import SwiftUI
import Testing
@testable import Skybridge

@Suite struct DockCurtainTests {
    private let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    @Test func theAreaIsTheDockAndNeverTheMenuBar() {
        func area(_ visible: CGRect) -> CGRect? { DockCurtainRule.area(display: display, visible: visible) }
        #expect(area(CGRect(x: 0, y: 70, width: 1920, height: 980)) == CGRect(x: 0, y: 0, width: 1920, height: 70))
        #expect(area(CGRect(x: 80, y: 0, width: 1840, height: 1050)) == CGRect(x: 0, y: 0, width: 80, height: 1050))
        #expect(area(CGRect(x: 0, y: 0, width: 1840, height: 1050)) == CGRect(x: 1840, y: 0, width: 80, height: 1050))
        // Hidden by the person's own setting, or on another display.
        #expect(area(CGRect(x: 0, y: 0, width: 1920, height: 1050)) == nil)
    }

    @MainActor @Test func theDockHidesUnlessThePersonKeepsIt() throws {
        let suite = "Dock.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let choice = DockChoice(defaults: defaults)
        #expect(!choice.alwaysShows)
        choice.alwaysShows = true
        #expect(DockChoice(defaults: defaults).alwaysShows)
        #expect(DockChoice.bars(alwaysShows: false) == [.autoHideDock, .autoHideMenuBar])
        // macOS refuses to hide the menu bar while the Dock shows.
        #expect(DockChoice.bars(alwaysShows: true) == [])
    }

    @Test func theGridLeavesRoomForADockThatStays() {
        for clear in [CGRect(x: 0, y: 70, width: 1920, height: 980), CGRect(x: 80, y: 0, width: 1840, height: 1050),
                      CGRect(x: 0, y: 0, width: 1840, height: 1050)] {
            let hidden = DesktopArea.grid(display: display, clear: clear, showsDock: false)
            #expect(hidden.frame == display && hidden.insets == EdgeInsets())
            let shown = DesktopArea.grid(display: display, clear: clear, showsDock: true)
            // The background runs behind the Dock, and stops at the menu bar.
            #expect(shown.frame == CGRect(x: 0, y: 0, width: 1920, height: 1050))
            let content = CGRect(x: shown.frame.minX + shown.insets.leading, y: shown.frame.minY + shown.insets.bottom,
                                 width: shown.frame.width - shown.insets.leading - shown.insets.trailing,
                                 height: shown.frame.height - shown.insets.bottom - shown.insets.top)
            #expect(content == clear)
        }
    }

    /// Seen with the real Dock: over the strip but short of the edge, an icon's name showed
    /// by itself. The Dock and its labels must come and go together.
    @Test func reachingTheStripShowsTheDockAndLeavingHidesIt() {
        for (area, inside, near, away) in [
            (CGRect(x: 0, y: 0, width: 1920, height: 70), CGPoint(x: 900, y: 40), CGPoint(x: 900, y: 80), CGPoint(x: 900, y: 120)),
            (CGRect(x: 0, y: 0, width: 80, height: 1050), CGPoint(x: 40, y: 500), CGPoint(x: 95, y: 500), CGPoint(x: 130, y: 500)),
            (CGRect(x: 1840, y: 0, width: 80, height: 1050), CGPoint(x: 1880, y: 500), CGPoint(x: 1825, y: 500), CGPoint(x: 1790, y: 500)),
        ] {
            func shows(_ now: Bool, _ point: CGPoint) -> Bool { DockCurtainRule.shows(now, pointer: point, area: area) }
            #expect(shows(false, inside) && shows(true, inside))
            #expect(!shows(false, near) && shows(true, near))
            #expect(!shows(false, away) && !shows(true, away))
        }
        let bottom = CGRect(x: 0, y: 0, width: 1920, height: 70)
        #expect(DockCurtainRule.shows(false, pointer: CGPoint(x: 900, y: 0), area: bottom))
        // Another display below this one is not this Dock.
        #expect(!DockCurtainRule.shows(false, pointer: CGPoint(x: 900, y: -200), area: bottom))
    }

    /// Seen live: after the grid, the menu bar and Dock hid again whenever Skybridge became
    /// the active app, such as when dragging the Stack's edge.
    @Test func theGridIsClosedBeforeTheBarsComeBack() {
        var bars = GridBars()
        #expect(!bars.hidden && bars.finish() == nil)
        bars.willHide(from: [])
        #expect(bars.hidden)
        let before = bars.finish()
        // This is the moment the caller applies `before` and macOS reports a screen change.
        #expect(before == [] && !bars.hidden)
        #expect(bars.finish() == nil)
    }

    /// Seen live after "Back to grid": macOS kept the grid below a menu bar that was about to
    /// hide, so a strip of desktop showed on top and the bottom 30 points were off screen.
    @MainActor @Test func theGridFillsTheDisplayOnceTheMenuBarHasHidden() async {
        let below = display.offsetBy(dx: 0, dy: -30), short = Array(repeating: Duration.milliseconds(1), count: 8)
        var frame = below, barShows = true, sets = 0, reads = 0
        await GridFit.settle(looks: short) {
            reads += 1
            if reads == 4 { barShows = false }
            // Moved down once more, late.
            if reads == 6 { frame = below }
            return (frame, display)
        } set: { wanted in
            sets += 1
            frame = barShows ? below : wanted
        }
        #expect(frame == display && reads == 8)
        // Not touched while it already fits.
        #expect(sets == 5)

        // Leaving the grid ends it, so Stack keeps its own frame.
        var looksAfterLeaving = 0
        await GridFit.settle(looks: short) { looksAfterLeaving += 1; return nil } set: { _ in Issue.record("moved") }
        #expect(looksAfterLeaving == 1)
    }

    /// Seen live: arranged windows ran under the Dock, because macOS still reported it as
    /// hidden just after the grid closed.
    @Test func arrangedWindowsStayClearOfTheDockJustAfterTheGrid() throws {
        let visible = CGRect(x: 0, y: 65, width: 1920, height: 985)
        let area = DesktopArea.clear(display: display, reported: display, measured: (display, visible))
        #expect(area == visible)
        for count in 2...4 {
            let frames = try TileGrid.frames(count: count, visible: area, primaryHeight: display.height)
            #expect(frames.allSatisfy { $0.maxY <= display.height - visible.minY })
        }
        // A Dock that has grown since, and a display that was not measured.
        let taller = CGRect(x: 0, y: 90, width: 1920, height: 960)
        #expect(DesktopArea.clear(display: display, reported: taller, measured: (display, visible)) == taller)
        let other = CGRect(x: 1920, y: 0, width: 1000, height: 800)
        #expect(DesktopArea.clear(display: other, reported: other, measured: (display, visible)) == other)
    }
}
