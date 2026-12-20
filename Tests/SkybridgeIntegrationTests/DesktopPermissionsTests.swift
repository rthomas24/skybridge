import Testing
@testable import Skybridge

@Suite struct DesktopPermissionsTests {
    @Test(arguments: [false, true], [false, true])
    func grantsAreIndependent(screen: Bool, control: Bool) {
        let access = DesktopAccess.check(screen: { screen }, control: { control })
        #expect(access.allows(.screen) == screen)
        #expect(access.allows(.control) == control)
        #expect(access.status(.screen) == (screen ? "Allowed" : "Access needed"))
        #expect(access.status(.control) == (control ? "Allowed" : "Access needed"))
    }

    @Test func recheckReadsChangesAndRevocation() {
        var screen = false
        var control = true
        func snapshot() -> DesktopAccess {
            DesktopAccess.check(screen: { screen }, control: { control })
        }
        #expect(snapshot() == DesktopAccess(screenRecording: false, accessibility: true))
        screen = true
        control = false
        #expect(snapshot() == DesktopAccess(screenRecording: true, accessibility: false))
    }

    @Test func eachRouteTargetsItsOwnSettingsPane() {
        #expect(DesktopAccess.Scope.screen.settingsURL.query == "Privacy_ScreenCapture")
        #expect(DesktopAccess.Scope.control.settingsURL.query == "Privacy_Accessibility")
        for scope in DesktopAccess.Scope.allCases {
            #expect(scope.settingsURL.scheme == "x-apple.systempreferences")
        }
    }
}
