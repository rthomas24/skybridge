import Testing
@testable import Skybridge

@MainActor @Suite struct TabForwardTests {
    private func tab(_ title: String, window: Int, index: Int) -> BrowserTab {
        BrowserTab(processID: 5, appName: "Browser", window: window, index: index, title: title, isSelected: false)
    }

    @Test func aTabIsFoundWhereItWasOrByItsTitle() {
        let titles = [["Mail", "News"], ["News", "Video", ""]]
        #expect(BrowserTabs.locate(tab("News", window: 1, index: 0), in: titles).map { [$0.window, $0.index] } == [1, 0])
        // Its window came forward, so the browser now lists it first.
        #expect(BrowserTabs.locate(tab("Video", window: 0, index: 1), in: titles).map { [$0.window, $0.index] } == [1, 1])
        #expect(BrowserTabs.locate(tab("Untitled tab", window: 1, index: 2), in: titles).map { [$0.window, $0.index] } == [1, 2])
    }

    @Test func aTabThatIsGoneOrCouldBeTwoIsNotGuessed() {
        let titles = [["Mail", "News"], ["News", "Video"]]
        #expect(BrowserTabs.locate(tab("Bank", window: 0, index: 0), in: titles) == nil)
        #expect(BrowserTabs.locate(tab("News", window: 1, index: 1), in: titles) == nil)
        #expect(BrowserTabs.locate(tab("Mail", window: 3, index: 0), in: []) == nil)
    }

    @Test func theBrowserIsAskedAgainUntilItIsInFront() async {
        var asked = 0
        let late = await Foreground.arrives(looks: 10, wanted: { true }, isFront: { asked == 1 }, again: { asked += 1 }, pause: {})
        #expect(late && asked == 1)
        let never = await Foreground.arrives(looks: 10, wanted: { true }, isFront: { false }, again: { asked += 1 }, pause: {})
        #expect(!never && asked == 2)
    }

    @Test func anotherClickEndsTheWait() async {
        var looks = 0, asked = 0
        let arrived = await Foreground.arrives(looks: 10, wanted: { looks < 3 }, isFront: { looks += 1; return false },
                                               again: { asked += 1 }, pause: {})
        #expect(!arrived && looks == 3 && asked == 0)
    }
}
