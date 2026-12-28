import AppKit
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
}
