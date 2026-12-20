import Foundation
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

@MainActor @Suite struct DesktopAccessGuideTests {
    @Test(arguments: DesktopAccess.Scope.allCases)
    func explicitRequestOnlyPromptsForChosenScope(_ scope: DesktopAccess.Scope) {
        var requests: [DesktopAccess.Scope] = []
        var routes: [URL] = []
        let guide = DesktopAccessGuide(check: { DesktopAccess() },
            request: { requests.append($0) }, open: { routes.append($0); return true })
        guide.refresh()
        guide.refresh()
        #expect(requests.isEmpty && routes.isEmpty)
        guide.allow(scope)
        guide.refresh()
        guide.allow(scope)
        #expect(requests == [scope])
        #expect(!guide.access.allows(scope))
        #expect(routes.isEmpty)
        guide.settings(scope)
        #expect(routes == [scope.settingsURL])
        #expect(guide.manualRoute == nil)
    }

    @Test func asynchronousGrantIsObservedWithoutPromptingAgain() {
        var current = DesktopAccess(screenRecording: true)
        var requests: [DesktopAccess.Scope] = []
        let guide = DesktopAccessGuide(check: { current }, request: { requests.append($0) },
                                       open: { _ in false })
        guide.allow(.screen)
        #expect(requests.isEmpty)
        guide.allow(.control)
        #expect(!guide.ready)
        guide.settings(.control)
        #expect(guide.manualRoute == .control)
        current.accessibility = true
        guide.refresh()
        #expect(guide.ready)
        #expect(guide.manualRoute == nil)
        current.screenRecording = false
        guide.refresh()
        #expect(!guide.ready)
        #expect(requests == [.control])
    }
}
