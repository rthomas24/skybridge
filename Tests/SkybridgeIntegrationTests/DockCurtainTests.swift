import CoreGraphics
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

    @Test func onlyTheScreenEdgeAsksForTheDockAndLeavingHidesIt() {
        let left = CGRect(x: 0, y: 0, width: 80, height: 1050), right = CGRect(x: 1840, y: 0, width: 80, height: 1050)
        let bottom = CGRect(x: 0, y: 0, width: 1920, height: 70)
        func shows(_ now: Bool, _ x: CGFloat, _ y: CGFloat, _ area: CGRect) -> Bool {
            DockCurtainRule.shows(now, pointer: CGPoint(x: x, y: y), area: area, display: display)
        }
        #expect(!shows(false, 900, 40, bottom) && shows(false, 900, 1, bottom))
        #expect(shows(true, 900, 80, bottom) && !shows(true, 900, 120, bottom))
        #expect(!shows(false, 40, 500, left) && shows(false, 0, 500, left))
        #expect(!shows(false, 1880, 500, right) && shows(false, 1919, 500, right))
        // The edge of another display below or beside this one is not this Dock.
        #expect(!shows(false, 900, -200, bottom))
    }
}
