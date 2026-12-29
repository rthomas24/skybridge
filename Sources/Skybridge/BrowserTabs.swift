import AppKit
import ApplicationServices
import SwiftUI

/// One tab of a Chromium browser window, as its tab strip reports it.
struct BrowserTab: Identifiable, Equatable {
    let processID: Int32
    let appName: String
    /// Position of the window in the app's own window list, then of the tab in its strip.
    let window: Int
    let index: Int
    let title: String
    let isSelected: Bool
    /// Where the tab is, from the upper left corner of its window.
    var place: CGRect?
    var id: String { "\(processID).\(window).\(index)" }
}

/// What the tab reader needs from an accessibility element. The live tree and the tests
/// both provide it, so finding tabs is checked without a browser.
struct TabStripNode {
    var role: String
    var subrole: String?
    var title: String?
    var selected = false
    var frame: CGRect?
    var children: () -> [TabStripNode] = { [] }
}

enum TabStrip {
    /// Chromium browsers put their tabs in one tab group per window. Only Chrome is tested.
    static let browsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "org.chromium.Chromium",
        "com.brave.Browser", "com.microsoft.edgemac",
    ]
    static let maxDepth = 9
    static let maxNodes = 400

    /// The page's title. Chrome adds how much memory the page uses, which changes all the time.
    static func plain(_ title: String?) -> String {
        (title ?? "").replacingOccurrences(of: #" - (High memory|Memory) usage - [\d.,]+ [KMG]B$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The tabs of one window, in strip order, or none if it has no tab strip. Page
    /// content is never entered: the search stops at the web area.
    static func tabs(in window: TabStripNode) -> [(title: String, selected: Bool, frame: CGRect?)] {
        var visited = 0
        func search(_ node: TabStripNode, _ depth: Int) -> [TabStripNode]? {
            visited += 1
            guard depth <= maxDepth, visited <= maxNodes, node.role != "AXWebArea" else { return nil }
            if node.role == "AXTabGroup" {
                let tabs = node.children().filter { $0.role == "AXRadioButton" && $0.subrole == "AXTabButton" }
                if !tabs.isEmpty { return tabs }
            }
            for child in node.children() {
                if let found = search(child, depth + 1) { return found }
            }
            return nil
        }
        return (search(window, 0) ?? []).map { tab in
            let title = plain(tab.title)
            return (title.isEmpty ? "Untitled tab" : title, tab.selected, tab.frame)
        }
    }
}

/// Reads and switches browser tabs through Accessibility. Read-only except for the tab's
/// own "press" action and the window's "raise" action. No Apple Events, no extra
/// permission, no keyboard or pointer events. Titles stay in memory and are never saved.
@MainActor @Observable
final class BrowserTabs {
    static let shared = BrowserTabs()
    private(set) var tabs: [BrowserTab] = []
    /// The same tabs in the person's order, for the tab lists.
    private(set) var rows: [TabRow] = []
    /// True when a supported browser is running but Accessibility is not allowed.
    private(set) var needsAccess = false

    /// The windows the tabs were read from.
    @ObservationIgnored private(set) var strips: [BrowserStrip] = []
    /// Called when a reading is done.
    @ObservationIgnored var afterReading: (() -> Void)?

    @ObservationIgnored private var order = TabOrder()
    @ObservationIgnored private var reading = false
    /// Goes up when the tabs are cleared, so a reading already under way is thrown away.
    @ObservationIgnored private var epoch = 0

    /// Browsers can take tens of milliseconds to describe their tab strips, so they are
    /// asked off the main thread, one reading at a time. `tabs` follows when it is done.
    func refresh(apps: [NSRunningApplication]) {
        let browsers = apps.filter { TabStrip.browsers.contains($0.bundleIdentifier ?? "") }
            .map { (pid: $0.processIdentifier, name: $0.localizedName ?? "Browser") }
        guard !browsers.isEmpty else { epoch += 1; update([], needsAccess: false); return }
        guard AXIsProcessTrusted() else { epoch += 1; update([], needsAccess: true); return }
        guard !reading else { return }
        reading = true
        let started = epoch
        Task {
            let found = await Task.detached(priority: .utility) { Self.read(browsers) }.value
            reading = false
            guard started == epoch else { return }
            strips = found.strips
            update(found.tabs, rows: order.follow(found.tabs), needsAccess: false)
            afterReading?()
        }
    }

    /// A fresh reading of one browser, without showing it.
    static func readAgain(_ browser: (pid: Int32, name: String)) async -> [BrowserTab] {
        await Task.detached(priority: .utility) { read([browser]).tabs }.value
    }

    private nonisolated static func read(_ browsers: [(pid: Int32, name: String)]) -> (tabs: [BrowserTab], strips: [BrowserStrip]) {
        var found: [BrowserTab] = []
        var strips: [BrowserStrip] = []
        for app in browsers {
            for (number, window) in windows(of: app.pid).enumerated() {
                let frame = frame(window)
                if let frame { strips.append(BrowserStrip(processID: app.pid, window: number, frame: frame)) }
                for (index, tab) in TabStrip.tabs(in: node(window)).enumerated() {
                    found.append(BrowserTab(processID: app.pid, appName: app.name, window: number,
                                            index: index, title: tab.title, isSelected: tab.selected,
                                            place: tab.frame.flatMap { tab in
                                                frame.map { tab.offsetBy(dx: -$0.minX, dy: -$0.minY) }
                                            }))
                }
            }
        }
        return (found, strips)
    }

    func clear() { epoch += 1; strips = []; TabIcons.shared.clear(); update([], needsAccess: false) }

    /// The person dragged a tab to another place in the list. The browser keeps its own order.
    func reorder(_ keys: [Int]) {
        order.arrange(keys)
        rows = Reorder.sort(rows, by: keys, key: \.id)
    }

    /// Clearing the list keeps the person's order, for when the tabs are read again.
    private func update(_ next: [BrowserTab], rows ordered: [TabRow] = [], needsAccess access: Bool) {
        if tabs != next { tabs = next }
        if rows != ordered { rows = ordered }
        if needsAccess != access { needsAccess = access }
    }

    /// Where a tab is now, given the titles in each window. Browsers list their front
    /// window first, so a tab's place changes when another window comes forward. A tab that
    /// is not where it was is found by its title, if only one tab has it.
    nonisolated static func locate(_ tab: BrowserTab, in titles: [[String]]) -> (window: Int, index: Int)? {
        func same(_ title: String) -> Bool { title == tab.title || (title.isEmpty && tab.title == "Untitled tab") }
        if titles.indices.contains(tab.window), titles[tab.window].indices.contains(tab.index),
           same(titles[tab.window][tab.index]) { return (tab.window, tab.index) }
        let matches = titles.enumerated().flatMap { window, row in
            row.indices.filter { same(row[$0]) }.map { (window: window, index: $0) }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Selects the tab and brings its window forward. The tab is looked up again and must
    /// still carry the same title, so a strip that changed never opens the wrong page.
    func activate(_ tab: BrowserTab) -> Bool {
        guard AXIsProcessTrusted(), let found = Self.find(tab) else { return false }
        let window = found.window
        guard AXUIElementPerformAction(found.strip[found.index], kAXPressAction as CFString) == .success
        else { return false }
        if (Self.copy(window, kAXMinimizedAttribute) as? NSNumber)?.boolValue == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        if let app = NSRunningApplication(processIdentifier: tab.processID) { Foreground.bring(app) }
        return true
    }

    // MARK: Live tree

    /// The tab as it is now, with its window and the other tabs there.
    static func find(_ tab: BrowserTab) -> (window: AXUIElement, strip: [AXUIElement], index: Int)? {
        let windows = windows(of: tab.processID)
        let strips = windows.map { tabElements(in: $0) ?? [] }
        let titles = strips.map { strip in strip.map { TabStrip.plain(string($0, kAXTitleAttribute)) } }
        return locate(tab, in: titles).map { (windows[$0.window], strips[$0.window], $0.index) }
    }

    /// Nil once the window has closed.
    static func strip(of window: AXUIElement) -> [AXUIElement]? { tabElements(in: window) }

    static func isSelected(_ tab: AXUIElement) -> Bool { (copy(tab, kAXValueAttribute) as? NSNumber)?.boolValue == true }

    /// The one window that is not among `old`, once it shows its single tab.
    static func newWindow(of processID: Int32, besides old: [AXUIElement]) -> AXUIElement? {
        let hits = windows(of: processID).filter { window in !old.contains { CFEqual($0, window) } }
        guard hits.count == 1, let window = hits.first, tabElements(in: window)?.count == 1 else { return nil }
        return window
    }

    nonisolated static func windows(of pid: Int32) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        return (axElements(copy(app, kAXWindowsAttribute)) ?? []).filter {
            string($0, kAXSubroleAttribute) == kAXStandardWindowSubrole
        }
    }

    private nonisolated static func node(_ element: AXUIElement) -> TabStripNode {
        let role = string(element, kAXRoleAttribute) ?? ""
        let isTab = role == "AXRadioButton"
        return TabStripNode(
            role: role, subrole: string(element, kAXSubroleAttribute),
            title: isTab ? string(element, kAXTitleAttribute) : nil,
            selected: isTab && (copy(element, kAXValueAttribute) as? NSNumber)?.boolValue == true,
            frame: isTab ? frame(element) : nil,
            children: { (axElements(copy(element, kAXChildrenAttribute)) ?? []).map(node) })
    }

    private nonisolated static func tabElements(in window: AXUIElement) -> [AXUIElement]? {
        var visited = 0
        func search(_ element: AXUIElement, _ depth: Int) -> [AXUIElement]? {
            visited += 1
            let role = string(element, kAXRoleAttribute)
            guard depth <= TabStrip.maxDepth, visited <= TabStrip.maxNodes, role != "AXWebArea" else { return nil }
            let children = axElements(copy(element, kAXChildrenAttribute)) ?? []
            if role == "AXTabGroup" {
                let tabs = children.filter {
                    string($0, kAXRoleAttribute) == "AXRadioButton" && string($0, kAXSubroleAttribute) == "AXTabButton"
                }
                if !tabs.isEmpty { return tabs }
            }
            for child in children {
                if let found = search(child, depth + 1) { return found }
            }
            return nil
        }
        return search(window, 0)
    }

    private nonisolated static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        // The limit belongs to one element, not to the app it came from.
        AXUIElementSetMessagingTimeout(element, 0.3)
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    nonisolated static func frame(_ element: AXUIElement) -> CGRect? {
        var rect = CGRect.zero
        guard let value = copy(element, "AXFrame"), CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(unsafeBitCast(value, to: AXValue.self), .cgRect, &rect) else { return nil }
        return rect
    }

    private nonisolated static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        copy(element, attribute) as? String
    }
}

/// Every open tab as a one-click button: a strip in the main view, and in Stack a list that
/// the person can drag into another order.
struct BrowserTabStrip: View {
    let compact: Bool
    let open: (BrowserTab) -> Void
    let allowAccess: () -> Void
    /// Only in the switcher beside the stage, where tabs can be dragged onto it.
    var split: SplitControls?
    private let model = BrowserTabs.shared

    var body: some View {
        if model.needsAccess {
            Button(action: allowAccess) {
                Label("Allow Accessibility to show browser tabs", systemImage: "rectangle.stack.badge.plus")
                    .font(.callout.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.white.opacity(0.1), in: Capsule())
            }.buttonStyle(.plain)
        } else if !model.rows.isEmpty {
            if compact {
                GeometryReader { proxy in
                    ReorderList(items: model.rows, frames: Self.frames(count: model.rows.count, width: proxy.size.width),
                                size: proxy.size, scrolls: true, indicators: false, moved: model.reorder, exit: exit) { row, clicks in
                        chip(row.tab) { clicks.click { open(row.tab) } }
                            .contextMenu {
                                if let split, split.canAdd { Button("Add to split") { split.addTab(row.tab) } }
                            }
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Label("\(model.rows.count) tabs", systemImage: "rectangle.stack")
                            .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(model.rows) { row in chip(row.tab) { open(row.tab) } }
                    }.padding(.horizontal, 2)
                }
                .frame(maxHeight: 34)
            }
        }
    }

    private var exit: ReorderExit<Int>? {
        split.map { split in
            @MainActor func tab(_ id: Int) -> BrowserTab? { model.rows.first { $0.id == id }?.tab }
            return ReorderExit(carry: { tab($0).map(split.carryTab) ?? false }, drop: { tab($0).map(split.dropTab) }, ended: split.cancel)
        }
    }

    /// One row of 28 points for each tab, 4 apart.
    static func frames(count: Int, width: CGFloat) -> [CGRect] {
        (0..<count).map { CGRect(x: 0, y: CGFloat($0) * 32, width: width, height: 28) }
    }

    func chip(_ tab: BrowserTab, press: @escaping () -> Void) -> some View {
        Button(action: press) {
            HStack(spacing: 6) {
                if let icon = TabIcons.shared.icon(for: tab) ?? AppIcons.shared.icon(processID: tab.processID, name: tab.appName) {
                    AppIcon(image: icon, size: 16)
                } else {
                    Image(systemName: "globe").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
                }
                Text(verbatim: String(tab.title.prefix(80))).font(.system(size: 12, weight: .medium))
                    .lineLimit(1).truncationMode(.tail)
                if compact { Spacer(minLength: 0) }
                if tab.isSelected {
                    Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(DesktopBackdrop.currentAccent)
                }
            }
            .padding(.horizontal, 10).frame(height: 28)
            .frame(maxWidth: compact ? .infinity : 220, alignment: .leading)
            .background(.white.opacity(tab.isSelected ? 0.2 : 0.09), in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                if let signal = Attention.shared.signal(for: tab) {
                    AttentionRing(signal: signal, cornerRadius: 9, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open this tab in \(tab.appName)")
        .accessibilityLabel((Attention.shared.signal(for: tab) != nil ? "Needs attention: " : "")
                            + "Open tab \(String(tab.title.prefix(80))) in \(tab.appName)")
        .accessibilityAddTraits(tab.isSelected ? .isSelected : [])
    }
}
