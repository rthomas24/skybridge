import AppKit
import ApplicationServices
import SkybridgeCore

/// Lets one tab stand beside others in a split. A tab shares its window with other tabs, so it
/// first gets a window of its own, through the browser's own "Move Tab to New Window". When it
/// leaves the split it goes back to the window it came from, through the tab's own menu.
///
/// Only Accessibility is used: no Apple Events, no extra permission, no keyboard or pointer
/// events. Nothing is saved.
@MainActor
final class TabLoans {
    private struct Loan {
        let tab: AXUIElementBox
        let home: AXUIElementBox
        /// The same window in the window list, if it could be told apart there.
        let listed: WindowBinding?
    }

    static let shared = TabLoans()
    private var loans: [WindowBinding: Loan] = [:]
    var windows: [WindowBinding] { Array(loans.keys) }
    func holds(_ window: WindowBinding) -> Bool { loans[window] != nil }

    /// The window now belongs to a saved workspace, so it stays as it is.
    func keep(_ window: WindowBinding) { loans[window] = nil }

    /// Gives the tab a window of its own and returns that. A tab that is alone in its window
    /// already has one.
    func lend(_ tab: BrowserTab) async throws -> WindowBinding {
        let system = LiveSiloSystem()
        func open() -> [WindowBinding] { system.rows().map(\.binding).filter { $0.processID == tab.processID } }
        guard AXIsProcessTrusted() else { throw TileFailure("Allow Accessibility to split the screen with a tab.") }
        guard let found = BrowserTabs.find(tab) else {
            throw TileFailure("Couldn’t find that tab. It may have closed or moved.")
        }
        guard found.strip.count > 1 else {
            guard let window = Self.binding(of: found.window, in: system, processID: tab.processID) else {
                throw TileFailure("\(tab.appName) has windows that Skybridge can’t tell apart. Move one of them and try again.")
            }
            return window
        }
        guard let app = NSRunningApplication(processIdentifier: tab.processID) else {
            throw TileFailure("\(tab.appName) is no longer open.")
        }
        let before = Set(open()), old = BrowserTabs.windows(of: tab.processID)
        let selected = found.strip.first { BrowserTabs.isSelected($0) }
        let element = found.strip[found.index]
        let listed = Self.binding(of: found.window, in: system, processID: tab.processID)
        AXUIElementPerformAction(element, kAXPressAction as CFString)
        AXUIElementSetAttributeValue(found.window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(found.window, kAXRaiseAction as CFString)
        // The browser takes menu commands only while it is the front app.
        Foreground.bring(app)
        let refusal = TileFailure("\(tab.appName) did not move that tab to its own window, so it can’t be shown beside another.")
        guard await Self.wait({ app.isActive && BrowserTabs.isSelected(element) }),
              let command = Self.command(TabMenu.toNewWindow, of: tab.processID),
              await Self.wait({ Self.copy(command, kAXEnabledAttribute) as? Bool == true }),
              AXUIElementPerformAction(command, kAXPressAction as CFString) == .success else { throw refusal }
        var fresh: [WindowBinding] = []
        guard await Self.wait(looks: 100, { fresh = open().filter { !before.contains($0) }; return fresh.count == 1 }),
              let window = fresh.first else { throw refusal }
        // The window it left goes back to the page it was showing.
        if let selected, !CFEqual(selected, element) { AXUIElementPerformAction(selected, kAXPressAction as CFString) }
        // The browser describes its new window a moment after showing it.
        var own: AXUIElement?
        if await Self.wait({ own = BrowserTabs.newWindow(of: tab.processID, besides: old); return own != nil }), let own {
            loans[window] = Loan(tab: AXUIElementBox(own), home: AXUIElementBox(found.window), listed: listed)
        }
        return window
    }

    /// Puts the tab back into the window it came from, as its last tab. False if it stays in
    /// its own window: the old one closed or cannot be told apart, or the person has opened
    /// more tabs beside it.
    @discardableResult func giveBack(_ window: WindowBinding) async -> Bool {
        guard let loan = loans.removeValue(forKey: window) else { return true }
        let own = loan.tab.element, home = loan.home.element
        guard let strip = BrowserTabs.strip(of: own), let homeStrip = BrowserTabs.strip(of: home) else {
            // Nothing to put back if the tab was closed.
            return BrowserTabs.strip(of: own) == nil
        }
        guard strip.count == 1, let tab = strip.first else { return false }
        let title = Self.copy(home, kAXTitleAttribute) as? String ?? ""
        let selected = homeStrip.first { BrowserTabs.isSelected($0) }
        AXUIElementSetMessagingTimeout(tab, 0.1)
        // The menu is open once this returns, or while it is still waiting for an answer.
        AXUIElementPerformAction(tab, kAXShowMenuAction as CFString)
        var menu: AXUIElement?
        guard await Self.wait({ menu = Self.menu(near: tab, own, window.processID); return menu != nil }), let menu else { return false }
        let submenu = Self.children(menu).first { Self.title($0) == TabMenu.toOtherWindow }
        let choices = submenu.map { Self.children($0).flatMap(Self.children) } ?? []
        guard let index = TabMenu.home(among: choices.map(Self.title), window: title, tabs: homeStrip.count),
              AXUIElementPerformAction(choices[index], kAXPressAction as CFString) == .success else {
            AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            return false
        }
        guard await Self.wait({ (BrowserTabs.strip(of: home)?.count ?? 0) > homeStrip.count }) else { return false }
        if let selected {
            let system = LiveSiloSystem(), app = NSRunningApplication(processIdentifier: window.processID)
            await PageReturn.show(raise: {
                AXUIElementPerformAction(home, kAXRaiseAction as CFString)
                if let app, !app.isActive { Foreground.bring(app) }
            }, select: {
                AXUIElementPerformAction(selected, kAXPressAction as CFString)
            }, isUp: { loan.listed == nil || system.rows().first?.binding == loan.listed })
        }
        return true
    }

    // MARK: Accessibility

    private static func wait(looks: Int = 40, _ ready: () -> Bool) async -> Bool {
        for _ in 0..<looks {
            if ready() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return ready()
    }

    private static func binding(of window: AXUIElement, in system: LiveSiloSystem, processID: Int32) -> WindowBinding? {
        guard let frame = BrowserTabs.frame(window) else { return nil }
        let title = copy(window, kAXTitleAttribute) as? String
        var hits = system.neighbors().filter { $0.binding.processID == processID && TileGrid.matches($0.frame, frame) }.map(\.binding)
        if hits.count > 1 { hits = hits.filter { LiveSiloSystem.same(title, LiveSiloSystem.title($0) ?? "") } }
        return hits.count == 1 ? hits[0] : nil
    }

    private static func command(_ name: String, of processID: Int32) -> AXUIElement? {
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let bar = copy(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        for heading in children(unsafeBitCast(bar, to: AXUIElement.self)) where title(heading) == TabMenu.heading {
            return children(heading).flatMap(children).first { title($0) == name }
        }
        return nil
    }

    /// The menu that is open for the tab. Pages are never searched.
    private static func menu(near tab: AXUIElement, _ window: AXUIElement, _ processID: Int32) -> AXUIElement? {
        var visited = 0
        func search(_ element: AXUIElement, _ depth: Int) -> AXUIElement? {
            visited += 1
            let role = copy(element, kAXRoleAttribute) as? String
            guard depth <= 12, visited <= 500, role != "AXWebArea", role != kAXMenuBarRole else { return nil }
            let below = children(element)
            if role == kAXMenuRole { return below.contains { title($0) == TabMenu.toOtherWindow || title($0) == TabMenu.toNewWindow } ? element : nil }
            for child in below { if let found = search(child, depth + 1) { return found } }
            return nil
        }
        return search(tab, 0) ?? search(window, 0)
            ?? children(AXUIElementCreateApplication(processID)).filter { copy($0, kAXRoleAttribute) as? String != kAXWindowRole }
                .lazy.compactMap { search($0, 0) }.first
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] { copy(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private static func title(_ element: AXUIElement) -> String { copy(element, kAXTitleAttribute) as? String ?? "" }
    private static func copy(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }
}

private struct AXUIElementBox {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }
}

/// Shows the page a window had before a tab came back to it. Chrome does not draw the page of
/// a window that is covered: it stays black, also in Skybridge's preview, until the window is
/// next in view. Seen live: Chrome brings the window up up to half a second after it is asked,
/// and sometimes not at all. So this asks again until the window is in front, and only then
/// gives the page time to be drawn.
enum PageReturn {
    static let drawing: Duration = .milliseconds(300)
    static let look: Duration = .milliseconds(20)
    /// Asks again this often, and gives up after so many looks: a page that stays black is
    /// better than a split that stands still.
    static let again = 15, looks = 75

    @MainActor static func show(raise: () -> Void, select: () -> Void, isUp: () -> Bool,
                                pause: (Duration) async -> Void = { try? await Task.sleep(for: $0) }) async {
        raise()
        select()
        for count in 1...looks where !isUp() {
            await pause(look)
            if count % again == 0, !isUp() { raise() }
        }
        await pause(drawing)
    }
}

/// The browser's own menus. Seen in Chrome 159 in English; in another language the commands
/// are not found and the tab is left alone.
enum TabMenu {
    static let heading = "Tab"
    static let toNewWindow = "Move Tab to New Window"
    static let toOtherWindow = "Move Tab to Another Window"

    /// Which entry of the list of windows is the one with this title and number of tabs. The
    /// entries read "Page" or "Page and 2 Other Tabs". Nil unless exactly one fits.
    static func home(among entries: [String], window title: String, tabs: Int) -> Int? {
        let hits = entries.indices.filter { index in
            var page = entries[index]
            var others = 0
            if let end = page.range(of: #" and \d+ Other Tabs?$"#, options: .regularExpression) {
                others = Int(page[end].filter(\.isNumber)) ?? 0
                page.removeSubrange(end)
            }
            // A long title is cut short in the menu.
            if page.hasSuffix("…") { page.removeLast() }
            return !page.isEmpty && others == tabs - 1 && title.hasPrefix(page)
        }
        return hits.count == 1 ? hits[0] : nil
    }
}
