import CoreGraphics
import Foundation
import SkybridgeCore
import Testing
@testable import Skybridge

@Suite struct SplitTabTests {
    @Test func theOldWindowIsFoundInTheBrowsersMenu() {
        let menu = ["New Window", "", "Trial page Gamma and 1 Other Tab", "Notes", "Notes and 12 Other Tabs"]
        #expect(TabMenu.home(among: menu, window: "Trial page Gamma - Google Chrome", tabs: 2) == 2)
        #expect(TabMenu.home(among: menu, window: "Notes - Google Chrome", tabs: 1) == 3)
        #expect(TabMenu.home(among: menu, window: "Notes - Google Chrome – Work", tabs: 13) == 4)
        #expect(TabMenu.home(among: ["A very long pa… and 1 Other Tab"], window: "A very long page - Google Chrome", tabs: 2) == 0)
    }

    @Test func aWindowThatCannotBeToldApartIsNotChosen() {
        #expect(TabMenu.home(among: ["Notes", "Notes"], window: "Notes - Google Chrome", tabs: 1) == nil)
        #expect(TabMenu.home(among: ["New Window", "", "Other"], window: "Notes - Google Chrome", tabs: 1) == nil)
        #expect(TabMenu.home(among: [], window: "", tabs: 1) == nil)
    }

    /// A browser that draws a page only while its window is in view, as Chrome does. It
    /// brings the window up late, or only when asked again.
    @MainActor @Test(arguments: [(0, 1), (400, 1), (500, 2), (0, 3)]) func theOldPageIsDrawnBeforeItsWindowIsCoveredAgain(late: Int, asks: Int) async {
        var clock = Duration.zero, asked = 0, up: Duration?, inView = Duration.zero, selected = false
        func isUp() -> Bool { up.map { $0 <= clock } ?? false }
        await PageReturn.show(raise: {
            asked += 1
            if asked == asks { up = clock + .milliseconds(late) }
        }, select: { selected = true }, isUp: isUp, pause: { time in
            clock += time
            if let up, up < clock { inView = clock - up }
        })
        // Only now does the split or the grid cover the window.
        #expect(selected && isUp() && inView >= .milliseconds(280))
    }

    @MainActor @Test func aWindowThatNeverComesUpDoesNotHoldTheSplit() async {
        var clock = Duration.zero, asked = 0
        await PageReturn.show(raise: { asked += 1 }, select: {}, isUp: { false }, pause: { clock += $0 })
        #expect(clock <= .seconds(2) && asked <= 6)
    }

    @Test func theMemoryNoteIsNotPartOfATitle() {
        #expect(TabStrip.plain("Trial page Alpha - Memory usage - 17.0 MB") == "Trial page Alpha")
        #expect(TabStrip.plain("Big - High memory usage - 1.2 GB") == "Big")
        #expect(TabStrip.plain(" Memory usage - a guide ") == "Memory usage - a guide")
        #expect(TabStrip.plain(nil) == "")
    }

    @MainActor @Test func aSavedSplitIsRecognizedUntilItsWindowsChange() throws {
        let suite = "SplitTabTests.saved"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore()
        for id in 1...3 as ClosedRange<UInt32> {
            store.addSource(from: DiscoveredWindow(binding: WindowBinding(processID: 5, windowID: id, displayID: 7), appName: "Fixture",
                                                   bundleID: "test.fixture", title: UntrustedText("Page"), isOnScreen: true))
        }
        for source in store.sources { store.updateSource(source.id) { $0.availability = .available } }
        let sources = store.sources
        let library = WorkflowLibrary(defaults: defaults)
        #expect(library.save(library.suggestedName, windows: [sources[1], sources[0]], in: store) != nil)
        let windows = sources.compactMap { $0.binding?.window }
        #expect(library.holding([windows[0], windows[1]])?.name == "Workspace 1")
        #expect(library.holding(windows) == nil && library.holding([windows[0]]) == nil && library.holding([]) == nil)
    }
}
