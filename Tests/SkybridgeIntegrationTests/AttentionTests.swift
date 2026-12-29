import AppKit
import SwiftUI
import Testing
@testable import Skybridge

struct AttentionTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    /// Feeds Dock readings a second apart, as the app does.
    private struct Dock {
        var engine = AttentionEngine()
        var now = Date(timeIntervalSince1970: 1_000)
        mutating func look(_ badges: [String: String], running: Set<String> = ["Mail", "Settings"], front: Set<String> = []) {
            let current = Dictionary(uniqueKeysWithValues: badges.map { name, label in
                (name, AttentionEngine.Badge(key: running.contains(name) ? "app:" + name : nil, app: name, label: label))
            })
            engine.observe(badges: current, running: running, front: Set(front.map { "app:" + $0 }), now: now)
            now += 1
        }
        var texts: [String] { engine.signals.map(\.text) }
    }

    // MARK: Badges

    /// What happened on the Mac mini: a permission request started System Settings, whose
    /// Dock icon had carried a "1" for a long time.
    @Test func startingAnAppWithAnOldBadgeIsNotNews() {
        var dock = Dock()
        dock.look(["Settings": "1"], running: ["Mail"])
        dock.look(["Settings": "1"], running: ["Mail", "Settings"])
        for _ in 0..<20 { dock.look(["Settings": "1"]) }
        #expect(dock.texts.isEmpty)
    }

    /// The same, for an app that is only in the Dock while it runs.
    @Test func anAppThatBringsItsBadgeWithItIsNotNewsButALaterRiseIs() {
        var dock = Dock()
        dock.look([:], running: ["Mail"])
        dock.look([:], running: ["Mail", "Settings"])
        dock.look(["Settings": "1"])
        #expect(dock.texts.isEmpty)
        for _ in 0..<12 { dock.look(["Settings": "1"]) }
        dock.look(["Settings": "2"])
        #expect(dock.texts == ["Settings · 2 notifications"])
    }

    @Test func badgesAlreadyThereAtTheFirstLookAreNotNews() {
        var dock = Dock()
        dock.look(["Mail": "9"])
        dock.look(["Mail": "9"])
        #expect(dock.texts.isEmpty)
        dock.look(["Mail": "10"])
        #expect(dock.texts == ["Mail · 10 notifications"])
    }

    @Test func anOpenedBadgeStaysQuietUntilItRises() {
        var dock = Dock()
        dock.look([:])
        dock.look(["Mail": "1"])
        #expect(dock.texts == ["Mail · 1 notification"])
        dock.look(["Mail": "1"], front: ["Mail"])
        #expect(dock.texts.isEmpty)
        for _ in 0..<5 { dock.look(["Mail": "1"]) }
        #expect(dock.texts.isEmpty)
        dock.look(["Mail": "3"])
        #expect(dock.texts == ["Mail · 3 notifications"])
        // Some were read on another device.
        dock.look(["Mail": "2"])
        #expect(dock.texts == ["Mail · 2 notifications"])
        dock.engine.clear("app:Mail")
        dock.look(["Mail": "1"])
        #expect(dock.texts.isEmpty)
    }

    @Test func aBadgeThatGoesAwayWithdrawsItsAlertButAFlickerDoesNot() {
        var dock = Dock()
        dock.look([:])
        dock.look(["Mail": "1"])
        dock.engine.clear("app:Mail")
        // Blank for one look, then the same badge again: not news.
        dock.look([:])
        dock.look(["Mail": "1"])
        #expect(dock.texts.isEmpty)
        dock.look(["Mail": "2"])
        dock.look([:])
        #expect(dock.texts.count == 1)
        dock.look([:])
        #expect(dock.texts.isEmpty)
        // Really gone, so the next one is news.
        dock.look(["Mail": "1"])
        #expect(dock.texts == ["Mail · 1 notification"])
    }

    @Test func aBadgeWithoutANumberSignalsOnce() {
        var dock = Dock()
        dock.look([:])
        dock.look(["Mail": "•"])
        #expect(dock.texts == ["Mail · New activity"])
        dock.engine.clear("app:Mail")
        dock.look(["Mail": "•"])
        #expect(dock.texts.isEmpty)
        #expect(AttentionEngine.rises(from: "•", to: "1"))
        #expect(!AttentionEngine.rises(from: "3", to: "2"))
    }

    @Test func aBadgeIsNotShownForAnAppThatMayNotBeNamed() {
        var dock = Dock()
        dock.look([:])
        dock.look(["Secret": "4"])
        #expect(dock.texts.isEmpty)
    }

    // MARK: Questions

    @Test func aQuestionShowsUntilItIsAnswered() {
        var engine = AttentionEngine()
        let ask = AttentionEngine.Prompt(key: "prompt:1", app: "TextEdit", window: 7)
        engine.observe(prompts: [ask], front: [])
        #expect(engine.signals.map(\.text) == ["TextEdit · Waiting for your answer"])
        #expect(engine.signals[0].window == 7 && !engine.signals[0].isGuess)
        // Opening it is not answering it, and neither is tidying up windows.
        engine.clear("prompt:1")
        engine.keep(only: [])
        #expect(engine.signals.count == 1)
        // In front the person is looking at it. Left unanswered, it comes back.
        engine.observe(prompts: [ask], front: ["prompt:1"])
        #expect(engine.signals.isEmpty)
        engine.observe(prompts: [ask], front: [])
        #expect(engine.signals.count == 1)
        engine.observe(prompts: [], front: [])
        #expect(engine.signals.isEmpty)
    }

    @Test func aDismissedQuestionStaysAwayAndTheNextOneShows() {
        var engine = AttentionEngine()
        let ask = AttentionEngine.Prompt(key: "prompt:1", app: "TextEdit")
        engine.observe(prompts: [ask], front: [])
        engine.dismissAll()
        engine.observe(prompts: [ask], front: [])
        #expect(engine.signals.isEmpty)
        engine.observe(prompts: [], front: [])
        engine.observe(prompts: [ask], front: [])
        #expect(engine.signals.count == 1)
        // Stopping previews hides it without dismissing it.
        engine.clearAll()
        #expect(engine.signals.isEmpty)
        engine.observe(prompts: [ask], front: [])
        #expect(engine.signals.count == 1)
    }

    @Test func onlyRealSystemQuestionsCount() {
        func window(_ owner: String, _ size: CGSize = .init(width: 260, height: 300), alpha: Double = 1) -> AttentionReader.Window {
            .init(pid: 1, id: 1, owner: owner, layer: 0, bounds: .init(origin: .zero, size: size), alpha: alpha)
        }
        #expect(AttentionReader.isSystemPrompt(window("UserNotificationCenter")))
        #expect(AttentionReader.isSystemPrompt(window("SecurityAgent")))
        #expect(!AttentionReader.isSystemPrompt(window("UserNotificationCenter", .init(width: 1, height: 1))))
        #expect(!AttentionReader.isSystemPrompt(window("SecurityAgent", alpha: 0)))
        #expect(!AttentionReader.isSystemPrompt(window("System Settings")))
        #expect(!AttentionReader.isSystemPrompt(window("Notification Center")))
    }

    @Test func onlyAppleCanAskAsMacOS() throws {
        // This test runs from the project folder, whatever it might call itself.
        #expect(!AttentionReader.isPartOfMacOS(ProcessInfo.processInfo.processIdentifier))
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        if let finder { #expect(AttentionReader.isPartOfMacOS(finder.processIdentifier)) }
        #expect(!AttentionReader.isPartOfMacOS(-1))
    }

    @Test func onlyMacOSSaysWhetherTheScreenIsLocked() {
        #expect(AppDelegate.isLocked(["CGSSessionScreenIsLocked": 1]))
        #expect(!AppDelegate.isLocked(["CGSSessionScreenIsLocked": 0]) && !AppDelegate.isLocked([:]) && !AppDelegate.isLocked(nil))
    }

    @Test func clearingAlsoForgetsCounts() {
        var engine = AttentionEngine()
        engine.observe(title: "(1) Chat", key: "w", app: "Chat", isFront: false)
        engine.clearAll()
        // The first look afterwards is a new baseline, not news.
        engine.observe(title: "(5) Chat", key: "w", app: "Chat", isFront: false)
        #expect(engine.signals.isEmpty)
    }

    @MainActor @Test func aTabsKeyDoesNotHoldItsTitle() {
        func tab(_ title: String) -> BrowserTab { BrowserTab(processID: 5, appName: "Browser", window: 0, index: 0, title: title, isSelected: false) }
        let key = Attention.key(tab("(3) Private title"))
        #expect(!key.contains("Private") && key.hasPrefix("tab:"))
        #expect(key == Attention.key(tab("(4) Private title")) && key != Attention.key(tab("(3) Other")))
    }

    @Test func aListFromAnotherAppHoldsElementsOnly() {
        let element = AXUIElementCreateSystemWide()
        #expect(axElements([element, "text", 5] as CFArray)?.count == 1)
        #expect(axElements("text" as CFString) == nil && axElements(nil) == nil)
    }

    @Test func theSwitchesForMeasuringAreNotInOrdinaryBuilds() {
        setenv("SKYBRIDGE_BENCH", "/tmp/never", 1)
        defer { unsetenv("SKYBRIDGE_BENCH") }
        #expect(Developer.setting("SKYBRIDGE_BENCH") == nil)
    }

    // MARK: Titles and pictures

    @Test func aFallingCountUpdatesAndZeroClears() {
        var engine = AttentionEngine()
        for title in ["(1) Chat", "(5) Chat"] { engine.observe(title: title, key: "w", app: "Chat", isFront: false) }
        engine.observe(title: "(2) Chat", key: "w", app: "Chat", isFront: false)
        #expect(engine.signals.map(\.text) == ["Chat · 2 unread"])
        engine.observe(title: "Chat", key: "w", app: "Chat", isFront: false)
        #expect(engine.signals.isEmpty)
    }

    @Test func aPictureNobodyRefreshesIsNotDone() {
        var engine = AttentionEngine()
        for second in 0...6 {
            engine.observe(changed: true, key: "w", app: "A", isFront: false, now: start + Double(second))
        }
        engine.notWatching("w")
        for second in 7...20 {
            engine.observe(changed: false, key: "w", app: "A", isFront: false, now: start + Double(second))
        }
        #expect(engine.signals.isEmpty)
    }

    // MARK: Look

    @Test func whiteTextIsReadableOnBothEndsOfTheColour() {
        for value in [AttentionStyle.pinkRGB, AttentionStyle.violetRGB] {
            func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            let luminance = 0.2126 * linear(value.red) + 0.7152 * linear(value.green) + 0.0722 * linear(value.blue)
            #expect(1.05 / (luminance + 0.05) >= 4.5)
        }
    }

    /// Set SKYBRIDGE_RENDER to a folder to get pictures of the cards on every backdrop.
    @MainActor @Test func theCardsDrawOnEveryBackdrop() throws {
        let signals: [AttentionSignal] = [
            .init(key: "system:1:1", appName: "macOS", reason: .prompt),
            .init(key: "prompt:2", appName: "TextEdit", reason: .prompt),
            .init(key: "app:3", appName: "Messages", reason: .badge("3")),
            .init(key: "window:4", appName: "Terminal", reason: .settled),
        ]
        let paths = ["prompt:2": "/System/Applications/TextEdit.app", "app:3": "/System/Applications/Messages.app",
                     "window:4": "/System/Applications/Utilities/Terminal.app"]
        for backdrop in DesktopBackdrop.allCases {
            let view = VStack(spacing: 22) {
                AttentionCards(signals: signals, icon: { paths[$0.key].map { NSWorkspace.shared.icon(forFile: $0) } },
                               open: { _ in }, dismiss: { _ in }, dismissAll: {})
                HStack(spacing: 20) {
                    ForEach(signals.dropFirst()) { signal in
                        VStack(spacing: 0) {
                            HStack {
                                Text(signal.appName).font(.system(size: 14, weight: .semibold))
                                Spacer()
                                AttentionTag(signal: signal)
                            }.padding(.horizontal, 14).frame(height: 38).background(.white.opacity(0.07))
                            Color.black.opacity(0.35)
                        }
                        .frame(width: 330, height: 180).clipShape(RoundedRectangle(cornerRadius: 21))
                        .overlay { AttentionRing(signal: signal, cornerRadius: 21) }
                    }
                }
            }
            .padding(30).frame(width: 1120, height: 330).foregroundStyle(.white)
            .background(backdrop.gradient).environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            if let folder = ProcessInfo.processInfo.environment["SKYBRIDGE_RENDER"] {
                let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("attention-\(backdrop.rawValue).png"))
            }
        }
    }

    // MARK: Live

    /// Watches the real desktop and prints every change, for trying real apps by hand or from
    /// a script: SKYBRIDGE_LIVE_ATTENTION=<seconds> swift test --filter watchTheRealDesktop
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKYBRIDGE_LIVE_ATTENTION"] != nil))
    func watchTheRealDesktop() async throws {
        let seconds = Double(ProcessInfo.processInfo.environment["SKYBRIDGE_LIVE_ATTENTION"] ?? "") ?? 30
        let reader = AttentionReader()
        var engine = AttentionEngine(), shown: [String] = [], costs: [Double] = []
        let began = Date()
        while Date().timeIntervalSince(began) < seconds {
            // A test process has no main run loop, so NSWorkspace's own list never changes here.
            let pids = Set((CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? [])
                .compactMap { $0[kCGWindowOwnerPID as String] as? Int32 })
            let running = pids.compactMap { NSRunningApplication(processIdentifier: $0) }
            let apps = running.filter { $0.activationPolicy == .regular }.map {
                AttentionReader.App(pid: $0.processIdentifier, name: $0.localizedName ?? "", path: $0.bundleURL?.standardizedFileURL.path,
                                    bundleID: $0.bundleIdentifier)
            }
            let asked = Date()
            let reading = await reader.read(apps)
            costs.append(Date().timeIntervalSince(asked) * 1000)
            if let badges = reading.badges { engine.observe(badges: badges, running: reading.running, front: [], now: .now) }
            engine.observe(prompts: reading.prompts, front: [])
            let now = engine.signals.map { $0.text + ($0.window == nil ? "" : " [window]") }
            if now != shown {
                print("LIVE \(Date().formatted(.dateTime.hour().minute().second())) \(now)")
                shown = now
            }
            try await Task.sleep(for: .seconds(1))
        }
        let sorted = costs.sorted()
        print("LIVE cost ms: median \(Int(sorted[sorted.count / 2])) max \(Int(sorted.last ?? 0)) over \(costs.count) looks")
    }
}
