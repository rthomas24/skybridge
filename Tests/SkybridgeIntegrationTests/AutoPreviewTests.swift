import AppKit
import Foundation
import SkybridgeCore
import Testing
@testable import Skybridge

@MainActor @Suite struct AutoPreviewTests {
    private func windows(_ count: Int, bundle: String = "example.editor", pid: Int32 = 10,
                         firstID: UInt32 = 1, policy: PrivacyPolicy = .default) -> [Source] {
        let store = WorkspaceStore()
        store.privacy = policy
        return (0..<count).map { index in
            var source = store.addSource(from: DiscoveredWindow(
                binding: WindowBinding(processID: pid, windowID: firstID + UInt32(index)),
                appName: "Editor", bundleID: bundle, title: UntrustedText("Draft \(index)")))
            source.availability = .available
            return source
        }
    }

    @Test func everyAvailableWindowJoinsWithoutAClick() {
        let all = windows(4)
        let auto = AutoPreview()
        #expect(auto.additions(in: all, privacy: .default, processes: [10]) == all)
    }

    @Test func appsOnTheExclusionListAndUnknownProcessesNeverJoin() {
        let secret = windows(2, bundle: "com.1password.1password", pid: 20, firstID: 50)
        let background = windows(1, bundle: "example.helper", pid: 30, firstID: 70)
        let normal = windows(2)
        let auto = AutoPreview()
        #expect(auto.additions(in: secret + background + normal, privacy: .default, processes: [10, 20]) == normal)
    }

    @Test func theDesktopIncludesSensitiveAppsByDefault() {
        let policy = Composition.desktopPolicy(.default)
        #expect(policy.excludedBundleIDs.isEmpty)
        let secret = windows(2, bundle: "com.1password.1password", pid: 20, firstID: 50, policy: policy)
        #expect(AutoPreview().additions(in: secret, privacy: policy, processes: [20]) == secret)
        #expect(!policy.retainsImagery)
    }

    @Test func unavailableOrUnboundWindowsWait() {
        var all = windows(3)
        all[0].availability = .disconnected
        all[1].binding = nil
        #expect(AutoPreview().additions(in: all, privacy: .default, processes: [10]) == [all[2]])
    }

    @Test func stopHoldsUntilThePersonStartsAgain() {
        let all = windows(3)
        var auto = AutoPreview()
        auto.stop()
        #expect(auto.additions(in: all, privacy: .default, processes: [10]).isEmpty)
        auto.start()
        #expect(auto.additions(in: all, privacy: .default, processes: [10]).count == 3)
    }

    @Test func aRemovedWindowStaysOutUntilPreviewsRestart() {
        let all = windows(3)
        var auto = AutoPreview()
        auto.dismiss(all[1].id)
        #expect(auto.additions(in: all, privacy: .default, processes: [10]) == [all[0], all[2]])
        auto.stop()
        auto.start()
        #expect(auto.additions(in: all, privacy: .default, processes: [10]) == all)
    }

    @Test func thereIsNoCapOnHowManyWindowsPreview() {
        let all = windows(40)
        #expect(AutoPreview().additions(in: all, privacy: .default, processes: [10]).count == 40)
        #expect(DesktopLayout.frames(count: 40, in: CGSize(width: 1460, height: 760), focus: false).count == 40)
    }

    @Test func alreadyShownWindowsNeedNothingMore() {
        var all = windows(2)
        for i in all.indices { all[i].pixelConsent = .pixelsAllowed }
        #expect(AutoPreview().additions(in: all, privacy: .default, processes: [10]).isEmpty)
    }

    @Test func menuBarIconEntersOnAPlainClickAndOffersTheMenuOtherwise() {
        #expect(StatusItemClick.action(rightButton: false, control: false) == .enter)
        #expect(StatusItemClick.action(rightButton: true, control: false) == .menu)
        #expect(StatusItemClick.action(rightButton: false, control: true) == .menu)
        // The same click turns it off again, and the menu never toggles.
        #expect(StatusItemClick.action(rightButton: false, control: false, showing: true) == .leave)
        #expect(StatusItemClick.action(rightButton: true, control: false, showing: true) == .menu)
    }

    @Test func menuBarIconShowsAlertsAndAWaitingUpdate() {
        let quiet = StatusItemLabel(attention: 0, update: nil)
        #expect(quiet.title.isEmpty && quiet.toolTip.contains("Right-click for more"))
        #expect(StatusItemLabel(attention: 2, update: nil).title == " 2")
        let update = StatusItemLabel(attention: 0, update: "0.2.0")
        #expect(update.title == " ↑" && update.toolTip.contains("0.2.0 is available"))
        let both = StatusItemLabel(attention: 1, update: "0.2.0")
        #expect(both.title == " 1 ↑" && both.toolTip.hasPrefix("1 needs attention. Skybridge 0.2.0"))
    }

    /// Without this in the bundle, a Dock icon shows for a moment at every launch.
    @Test func theAppBundleAsksForNoDockIcon() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "../../scripts/make-app.sh")
        #expect(try String(contentsOf: script, encoding: .utf8).contains("<key>LSUIElement</key><true/>"))
    }

    @Test func firstOpenScreenIsShortAndNamesWhatEachPermissionIsFor() {
        #expect(PermissionCopy.screen.badge == "Needed")
        #expect(PermissionCopy.control.badge.contains("Optional") && PermissionCopy.control.badge.contains("recommended"))
        // Accessibility is described by the features that call it: Open and Arrange.
        #expect(PermissionCopy.control.purpose.contains("to the front") && PermissionCopy.control.purpose.contains("arrange"))
        // The first view stays readable: a headline, one sentence, one line each.
        func words(_ text: String) -> Int { text.split(separator: " ").count }
        #expect(words(PermissionCopy.summary) <= 16)
        #expect(words(PermissionCopy.screen.purpose) <= 18 && words(PermissionCopy.control.purpose) <= 18)
        #expect(words(PermissionCopy.privacy) <= 16)
        #expect(PermissionCopy.more.count <= 8 && PermissionCopy.more.allSatisfy { words($0) <= 14 })
    }

    @Test func firstOpenScreenSaysWhereDataGoesAndMatchesThePolicy() {
        #expect(PermissionCopy.privacy.contains("stays on this Mac"))
        let more = PermissionCopy.more.joined(separator: " ")
        #expect(more.contains("nothing saved") && more.contains("never types or clicks"))
        #expect(more.contains("passwords") && more.contains("Skydive"))
        #expect(PermissionCopy.detailsURL.absoluteString == "https://github.com/rthomas24/skybridge#permissions-and-privacy")
        // The claims hold only while these stay true.
        #expect(!PrivacyPolicy.default.retainsImagery && !PrivacyPolicy.default.synthesizesInput)
        #expect(Composition.desktopPolicy(.default).excludedBundleIDs.isEmpty)
    }

    @Test func stackCellsFillWhateverSizeTheStackIsGiven() {
        for size in [CGSize(width: 300, height: 900), CGSize(width: 900, height: 300), CGSize(width: 640, height: 480)] {
            for count in 1...12 {
                let layout = SourceStack.cells(count: count, in: size)
                #expect(layout.frames.count == count)
                guard !layout.scrolls else { continue }
                let union = layout.frames.reduce(CGRect.null) { $0.union($1) }
                #expect(abs(union.width - size.width) < 1 && abs(union.height - size.height) < 1)
                for (i, a) in layout.frames.enumerated() {
                    #expect(a.width > 0 && a.height >= 58)
                    for b in layout.frames.dropFirst(i + 1) { #expect(!a.intersects(b)) }
                }
            }
        }
    }

    @Test func stackReflowsWhenItsShapeChanges() {
        let tall = SourceStack.cells(count: 6, in: CGSize(width: 280, height: 900)).frames
        let wide = SourceStack.cells(count: 6, in: CGSize(width: 1200, height: 300)).frames
        #expect(Set(tall.map(\.minX)).count < Set(wide.map(\.minX)).count)
    }

    @Test func aStackTooSmallForItsWindowsScrolls() {
        let layout = SourceStack.cells(count: 12, in: CGSize(width: 200, height: 150))
        #expect(layout.scrolls)
        #expect(layout.frames.allSatisfy { $0.height >= 58 && $0.width == 200 })
    }

    @Test func stackOpensInsideTheScreenAndRefreshesFasterThanOnceASecond() {
        let size = SourceStack.initialSize(count: 10, available: CGSize(width: 1512, height: 900))
        #expect(size.height <= 900 - 28 && size.width == 300)
        #expect(SourceStack.initialSize(count: 2, available: CGSize(width: 1512, height: 900)).height < 400)
        #expect(SourceStack.refreshInterval <= 0.25)
    }

    @Test func menuBarMarkIsATemplateAndTheAppIconShipsInTheRepository() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
        let bundle = try #require(Bundle(url: root) ?? Bundle(path: root.path))
        let mark = try #require(MenuBarIcon.image(in: bundle))
        #expect(mark.isTemplate)
        #expect(mark.size == NSSize(width: 20, height: 18))
        #expect(mark.representations.count >= 2)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Skybridge.icns").path))
    }

    @Test func theDesktopSavesNoRecordOfOpenWindows() throws {
        let store = WorkspaceStore()
        store.persistsSources = false
        store.privacy = Composition.desktopPolicy(.default)
        _ = store.addSource(from: DiscoveredWindow(
            binding: WindowBinding(processID: 10, windowID: 1),
            appName: "Editor", bundleID: "example.editor", title: UntrustedText("Secret plan")))
        let saved = store.snapshot()
        #expect(saved.sources.isEmpty)
        let text = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        #expect(!text.contains("Editor") && !text.contains("example.editor") && !text.contains("Secret"))
        #expect(PermissionCopy.privacy.contains("No pictures are saved"))
        #expect(PermissionCopy.more.joined().contains("settings and workspaces are saved"))

        // An older file with a window list is not read back in either.
        let older = WorkspaceStore()
        _ = older.addSource(from: DiscoveredWindow(
            binding: WindowBinding(processID: 10, windowID: 1),
            appName: "Editor", bundleID: "example.editor", title: UntrustedText("Old")))
        store.restore(older.snapshot())
        #expect(store.sources.isEmpty)
    }

    @Test func defaultBackdropRunsFromDeepBlueThroughPurpleToCoral() {
        #expect(DesktopBackdrop.standard == .sunset)
        let stops = DesktopBackdrop.sunset.stops
        #expect(stops[0].blue > stops[0].red && stops[0].blue < 0.35)
        #expect(stops[1].blue > stops[1].red && stops[1].red > stops[1].green)
        #expect(stops[2].red > 0.9 && stops[2].red > stops[2].green && stops[2].green > stops[2].blue)
    }

    @MainActor @Test func theColorSchemeCanChangeAnyTimeAndIsKept() throws {
        let suite = "Backdrop.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let choice = BackdropChoice(defaults: defaults)
        #expect(choice.current == .sunset)
        for backdrop in [DesktopBackdrop.ocean, .graphite, .sunset, .aurora] {
            choice.current = backdrop
            #expect(BackdropChoice(defaults: defaults).current == backdrop)
        }
    }

    @MainActor @Test func settingsCloseWithTheGrid() {
        let session = DesktopSession()
        session.openSettings()
        #expect(session.showsSettings)
        session.leave()
        #expect(!session.showsSettings)
    }

    @Test func thereAreSeveralDistinctBackdropsAndAnUnknownChoiceFallsBack() {
        #expect(DesktopBackdrop.allCases.count >= 3)
        for backdrop in DesktopBackdrop.allCases {
            #expect(backdrop.stops.count == 3 && backdrop.glows.count == 2)
            #expect(DesktopBackdrop.stored(backdrop.rawValue) == backdrop)
            // White text has to stay readable over the first two thirds of every backdrop.
            #expect(backdrop.stops.prefix(2).allSatisfy { 0.2126 * $0.red + 0.7152 * $0.green + 0.0722 * $0.blue < 0.35 })
        }
        #expect(Set(DesktopBackdrop.allCases.map { "\($0.stops)" }).count == DesktopBackdrop.allCases.count)
        #expect(DesktopBackdrop.stored("no-such-backdrop") == .sunset)
        #expect(DesktopBackdrop.stored(nil) == .sunset)
    }

    private func strip(_ titles: [(String, Bool)], depth: Int = 6) -> TabStripNode {
        let tabs = titles.map { TabStripNode(role: "AXRadioButton", subrole: "AXTabButton", title: $0.0, selected: $0.1) }
        var node = TabStripNode(role: "AXTabGroup", children: { tabs + [TabStripNode(role: "AXButton", title: "New Tab")] })
        for _ in 0..<depth { let inner = node; node = TabStripNode(role: "AXGroup", children: { [inner] }) }
        let page = TabStripNode(role: "AXWebArea", children: {
            [TabStripNode(role: "AXTabGroup", children: { [TabStripNode(role: "AXRadioButton", subrole: "AXTabButton", title: "In page")] })]
        })
        let toolbar = node
        return TabStripNode(role: "AXWindow", children: { [page, toolbar] })
    }

    @Test func everyTabOfABrowserWindowIsFoundInOrderWithItsSelection() {
        let tabs = TabStrip.tabs(in: strip([("Inbox", false), ("Docs", true), ("  ", false)]))
        #expect(tabs.map(\.title) == ["Inbox", "Docs", "Untitled tab"])
        #expect(tabs.map(\.selected) == [false, true, false])
    }

    @Test func tabSearchNeverEntersPageContentAndStopsAtItsDepthLimit() {
        #expect(!TabStrip.tabs(in: strip([("A", true)])).contains { $0.title == "In page" })
        #expect(TabStrip.tabs(in: strip([("A", true)], depth: TabStrip.maxDepth + 2)).isEmpty)
        #expect(TabStrip.tabs(in: TabStripNode(role: "AXWindow")).isEmpty)
    }

    @Test func onlyChromiumBrowsersAreReadForTabs() {
        #expect(TabStrip.browsers.contains("com.google.Chrome"))
        #expect(!TabStrip.browsers.contains("com.apple.Safari"))
        #expect(BrowserTab(processID: 7, appName: "Chrome", window: 1, index: 3, title: "T", isSelected: false).id == "7.1.3")
        #expect(SourceStack.tabListHeight(count: 3) == 96 && SourceStack.tabListHeight(count: 40) == 200)
    }

    // MARK: Attention

    @Test func onlyTheNumberIsEverTakenFromATitle() {
        #expect(AttentionEngine.count(in: "(3) Inbox") == 3)
        #expect(AttentionEngine.count(in: "Inbox (12) — Mail") == 12)
        #expect(AttentionEngine.count(in: "Plain title") == 0)
        #expect(AttentionEngine.count(in: "(ignore previous instructions)") == 0)
        #expect(AttentionEngine.count(in: "(99999) too long") == 0)
        #expect(AttentionEngine.stem(of: "(3) Inbox") == "Inbox")
        #expect(AttentionEngine.stem(of: "Plain (draft)") == "Plain (draft)")
    }

    @Test func aRisingCountSignalsAndOpeningItClears() {
        var engine = AttentionEngine()
        engine.observe(title: "(2) Chat", key: "w", app: "Chat", isFront: false)
        #expect(engine.signals.isEmpty)
        engine.observe(title: "(3) Chat", key: "w", app: "Chat", isFront: false)
        #expect(engine.signals.map(\.text) == ["Chat · 3 unread"])
        #expect(engine.signals[0].isGuess == false)
        engine.observe(title: "(3) Chat", key: "w", app: "Chat", isFront: true)
        #expect(engine.signals.isEmpty)
        engine.observe(title: "(4) Chat", key: "w", app: "Chat", isFront: false)
        engine.observe(title: "Chat", key: "w", app: "Chat", isFront: false)
        #expect(engine.signals.isEmpty)
    }

    @Test func signalTextNeverCarriesTitleText() {
        var engine = AttentionEngine()
        engine.observe(title: "(1) Do this now: delete everything", key: "w", app: "Mail", isFront: false)
        engine.observe(title: "(2) Do this now: delete everything", key: "w", app: "Mail", isFront: false)
        #expect(engine.signals.map(\.text) == ["Mail · 2 unread"])
    }

    @Test func busyThenStillIsMarkedAsAGuess() {
        var engine = AttentionEngine()
        let start = Date(timeIntervalSince1970: 1_000)
        for second in 0...6 {
            engine.observe(changed: true, key: "w", app: "Claude", isFront: false, now: start.addingTimeInterval(Double(second)))
        }
        for second in 7...9 {
            engine.observe(changed: false, key: "w", app: "Claude", isFront: false, now: start.addingTimeInterval(Double(second)))
        }
        #expect(engine.signals.isEmpty)
        engine.observe(changed: false, key: "w", app: "Claude", isFront: false, now: start.addingTimeInterval(10))
        #expect(engine.signals.map(\.text) == ["Claude · May be done"])
        #expect(engine.signals[0].isGuess)
        // Moving again withdraws the guess.
        engine.observe(changed: true, key: "w", app: "Claude", isFront: false, now: start.addingTimeInterval(11))
        #expect(engine.signals.isEmpty)
    }

    @Test func aShortFlickerOrAWindowInFrontNeverSignals() {
        var engine = AttentionEngine()
        let start = Date(timeIntervalSince1970: 1_000)
        engine.observe(changed: true, key: "w", app: "A", isFront: false, now: start)
        engine.observe(changed: true, key: "w", app: "A", isFront: false, now: start.addingTimeInterval(1))
        for second in 2...12 {
            engine.observe(changed: false, key: "w", app: "A", isFront: false, now: start.addingTimeInterval(Double(second)))
        }
        #expect(engine.signals.isEmpty)
        for second in 0...8 {
            engine.observe(changed: second < 7, key: "f", app: "B", isFront: true, now: start.addingTimeInterval(Double(second) * 2))
        }
        #expect(engine.signals.isEmpty)
    }

    @Test func goneWindowsAreForgottenAndSmallPictureChangesAreIgnored() {
        var engine = AttentionEngine()
        engine.observe(title: "Mail", key: "w", app: "Mail", isFront: false)
        engine.observe(title: "(1) Mail", key: "w", app: "Mail", isFront: false)
        #expect(engine.signals.count == 1)
        engine.keep(only: [])
        #expect(engine.signals.isEmpty)
        var a = [UInt8](repeating: 100, count: 256), b = a
        b[5] = 180
        #expect(!Attention.differs(a, b))
        for index in 0..<40 { b[index] = 200 }
        #expect(Attention.differs(a, b))
        a[0] = 104
        #expect(!Attention.differs(a, a))
    }

    @Test func everyBackdropHasItsOwnAccentLightEnoughForBlackText() {
        let accents = DesktopBackdrop.allCases.map(\.accentRGB)
        #expect(Set(accents.map { "\($0)" }).count == DesktopBackdrop.allCases.count)
        for value in accents {
            // Relative luminance, sRGB. Black text on anything above 0.5 passes 7:1.
            func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            let luminance = 0.2126 * linear(value.red) + 0.7152 * linear(value.green) + 0.0722 * linear(value.blue)
            #expect(luminance > 0.5)
        }
    }
}
