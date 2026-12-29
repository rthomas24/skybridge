import AppKit
import ApplicationServices

/// Asks macOS and other apps for the facts behind the signals: the window list, Dock
/// badges, and whether a question is open. Runs away from the main thread, because an app
/// that is busy can take its time. Reads roles and frames, never the words of a question.
actor AttentionReader {
    struct App: Sendable {
        var pid: Int32
        var name: String
        var path: String?
        var bundleID: String?
    }
    struct Window: Equatable, Sendable {
        var pid: Int32
        var id: UInt32
        var owner: String
        var layer: Int
        var bounds: CGRect
        var alpha: Double
    }
    struct Reading: Sendable {
        /// Front to back, on screen only.
        var windows: [Window] = []
        /// By Dock item. Nil when the Dock was not asked or did not answer, which is not
        /// the same as having no badges.
        var badges: [String: AttentionEngine.Badge]?
        var running: Set<String> = []
        var prompts: [AttentionEngine.Prompt] = []
        var promptOwners: [String: Int32] = [:]
    }
    private struct Known {
        var windows: Set<UInt32>
        var isOpen: Bool
        var window: UInt32?
        var at: Date
    }

    /// The parts of macOS that ask on behalf of the system: permission requests, password
    /// and Touch ID requests, and warnings about opening an app.
    static let systemPrompters: Set<String> = [
        "UserNotificationCenter", "universalAccessAuthWarn", "SecurityAgent", "coreautha", "CoreServicesUIAgent",
    ]
    /// An app whose windows did not change is asked again only this often.
    static let recheck: TimeInterval = 6

    private var known: [Int32: Known] = [:]
    private var bundleIDs: [String: String] = [:]

    func read(_ apps: [App]) -> Reading {
        var reading = Reading(windows: Self.windowList())
        for window in reading.windows where Self.isSystemPrompt(window) && Self.isPartOfMacOS(window.pid) {
            let key = "system:\(window.pid):\(window.id)"
            reading.prompts.append(.init(key: key, app: "macOS", window: nil))
            reading.promptOwners[key] = window.pid
        }
        guard AXIsProcessTrusted() else {
            // Without Accessibility there is nothing to read, and older answers are void.
            known = [:]
            reading.badges = [:]
            return reading
        }
        (reading.badges, reading.running) = dockBadges(apps)
        let byApp = Dictionary(grouping: reading.windows, by: \.pid)
        known = known.filter { entry in apps.contains { $0.pid == entry.key } }
        for app in apps {
            let windows = byApp[app.pid] ?? []
            let ids = Set(windows.map(\.id))
            let last = known[app.pid]
            let now = Date()
            // Every sheet and alert is a window of its own, so a change in the window list is
            // the cue to ask. An open question is watched on every pass.
            if last == nil || last!.isOpen || last!.windows != ids || now.timeIntervalSince(last!.at) >= Self.recheck {
                if let answer = Self.question(in: app.pid, windows: windows) {
                    known[app.pid] = Known(windows: ids, isOpen: answer.isOpen, window: answer.window, at: now)
                }
                // No answer: the app is busy. Keep what was known and ask again next time.
            }
            if let state = known[app.pid], state.isOpen {
                let key = "prompt:\(app.pid)"
                reading.prompts.append(.init(key: key, app: app.name, window: state.window))
                reading.promptOwners[key] = app.pid
            }
        }
        return reading
    }

    static func isSystemPrompt(_ window: Window) -> Bool {
        systemPrompters.contains(window.owner) && window.alpha > 0
            && window.bounds.width >= 200 && window.bounds.height >= 80
    }

    /// Any app can call its process "SecurityAgent". Only macOS can run one from /System.
    static func isPartOfMacOS(_ pid: Int32) -> Bool {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        return String(cString: path).hasPrefix("/System/")
    }

    static func windowList() -> [Window] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let id = info[kCGWindowNumber as String] as? UInt32,
                  let box = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: box) else { return nil }
            return Window(pid: pid, id: id, owner: info[kCGWindowOwnerName as String] as? String ?? "",
                          layer: info[kCGWindowLayer as String] as? Int ?? 0, bounds: bounds,
                          alpha: info[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    // MARK: Accessibility

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        // The limit belongs to one element, not to the app it came from.
        AXUIElementSetMessagingTimeout(element, 0.3)
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero, size = CGSize.zero
        guard let position = copy(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = copy(element, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static let webDialogs: Set<String> = ["AXApplicationDialog", "AXApplicationAlertDialog"]

    /// Whether an app has a sheet or a modal alert open, and on which window. Nil when the
    /// app did not answer.
    static func question(in pid: Int32, windows: [Window]) -> (isOpen: Bool, window: UInt32?)? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        guard status == .success else { return status == .noValue || status == .attributeUnsupported ? (false, nil) : nil }
        for window in axElements(value) ?? [] {
            if copy(window, kAXModalAttribute) as? Bool == true { return (true, nil) }
            let box = frame(window)
            for child in (axElements(copy(window, kAXChildrenAttribute)) ?? []).prefix(80) {
                if copy(child, kAXRoleAttribute) as? String == kAXSheetRole {
                    return (true, box.flatMap { box in windows.first { near($0.bounds, box) }?.id })
                }
                // Chrome and its relatives draw their own alerts and permission requests. Each is
                // a small window that never calls itself modal, but its content says "dialog".
                if let kind = copy(child, kAXSubroleAttribute) as? String, webDialogs.contains(kind) {
                    let under = box.flatMap { box in
                        windows.first { $0.bounds.width > box.width && $0.bounds.height > box.height
                            && $0.bounds.contains(CGPoint(x: box.midX, y: box.midY)) }
                    }
                    return (true, under?.id)
                }
            }
        }
        return (false, nil)
    }

    /// Where an app's attached dialogs are. Nil when it cannot be asked or did not answer.
    static func sheets(of pid: Int32) -> [CGRect]? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard let windows = axElements(copy(app, kAXWindowsAttribute)) else { return nil }
        return windows.flatMap { window in
            (axElements(copy(window, kAXChildrenAttribute)) ?? []).prefix(80)
                .filter { copy($0, kAXRoleAttribute) as? String == kAXSheetRole }.compactMap(frame)
        }
    }

    private static func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2
            && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }

    /// Every badge in the Dock, running app or not. Nil badges when the Dock did not answer.
    private func dockBadges(_ apps: [App]) -> ([String: AttentionEngine.Badge]?, Set<String>) {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return (nil, []) }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.3)
        guard let lists = axElements(Self.copy(root, kAXChildrenAttribute)), !lists.isEmpty else { return (nil, []) }
        var found: [String: AttentionEngine.Badge] = [:]
        for list in lists {
            guard let items = axElements(Self.copy(list, kAXChildrenAttribute)) else { return (nil, []) }
            for item in items {
                var value: CFTypeRef?
                AXUIElementSetMessagingTimeout(item, 0.3)
                let status = AXUIElementCopyAttributeValue(item, "AXStatusLabel" as CFString, &value)
                if status == .cannotComplete || status == .invalidUIElement { return (nil, []) }
                guard let label = value as? String, !label.isEmpty,
                      let url = Self.copy(item, kAXURLAttribute) as? URL else { continue }
                let path = url.standardizedFileURL.path
                // A badge is short by nature; keep it that way whatever the app wrote.
                let safe = String(label.filter { $0.isNumber || $0 == "•" || $0 == "+" }.prefix(5))
                let app = app(at: path, among: apps)
                found[app?.path ?? path] = .init(key: app.map { "app:\($0.pid)" }, app: app?.name ?? "",
                                                 label: safe.isEmpty ? "•" : safe)
            }
        }
        return (found, Set(apps.compactMap(\.path)))
    }

    /// The Dock can name an app by another path than the running app does, as with Safari.
    private func app(at path: String, among apps: [App]) -> App? {
        if let exact = apps.first(where: { $0.path == path }) { return exact }
        if bundleIDs[path] == nil { bundleIDs[path] = Bundle(path: path)?.bundleIdentifier ?? "" }
        let same = apps.filter { $0.bundleID == bundleIDs[path] }
        return same.count == 1 ? same[0] : nil
    }
}
