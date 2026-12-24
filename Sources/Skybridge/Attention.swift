import AppKit
import ApplicationServices
import SkybridgeCore
import SkybridgeMap
import SwiftUI

/// Something that may need the person, or an assistant watching the screen, to act.
/// A signal names an app and a fixed reason only. Window and tab titles are written by
/// other people, so their text never appears in a signal.
struct AttentionSignal: Equatable, Identifiable {
    enum Reason: Equatable {
        /// The app's Dock icon carries a badge. Definite.
        case badge(String)
        /// An unread count in the title went up. Definite.
        case count(Int)
        /// The picture was changing for a while and then went still. A guess.
        case settled
    }
    let key: String
    let appName: String
    let reason: Reason
    var id: String { key }

    var isGuess: Bool { reason == .settled }
    var text: String {
        switch reason {
        case .badge(let label): "\(appName) · badge \(label)"
        case .count(let count): "\(appName) · \(count) new"
        case .settled: "\(appName) · may be done"
        }
    }
}

/// The rules, with no system calls, so they can be tested exactly.
struct AttentionEngine {
    /// Changing for at least this long counts as busy.
    static let busyFor: TimeInterval = 5
    /// Still for this long after being busy counts as settled.
    static let stillFor: TimeInterval = 4
    /// A pause this long ends a busy stretch.
    static let gap: TimeInterval = 3

    private(set) var signals: [AttentionSignal] = []
    private var badges: [String: String] = [:]
    private var counts: [String: Int] = [:]
    private var busySince: [String: Date] = [:]
    private var lastChange: [String: Date] = [:]

    /// The unread count a title carries, such as "(3) Inbox" or "Inbox (3)". Only the
    /// number is ever taken from a title.
    static func count(in title: String) -> Int {
        guard let open = title.firstIndex(of: "("), let close = title[open...].firstIndex(of: ")") else { return 0 }
        let digits = title[title.index(after: open)..<close]
        guard !digits.isEmpty, digits.count <= 4, digits.allSatisfy(\.isASCII), let value = Int(digits) else { return 0 }
        return value
    }

    /// A title with its count removed: the same tab keeps one key while its count changes.
    static func stem(of title: String) -> String {
        guard count(in: title) > 0, let open = title.firstIndex(of: "("),
              let close = title[open...].firstIndex(of: ")") else { return title }
        var text = title
        text.removeSubrange(open...close)
        return text.trimmingCharacters(in: .whitespaces)
    }

    private mutating func raise(_ key: String, _ app: String, _ reason: AttentionSignal.Reason) {
        signals.removeAll { $0.key == key }
        signals.append(AttentionSignal(key: key, appName: app, reason: reason))
    }

    mutating func clear(_ key: String) {
        signals.removeAll { $0.key == key }
        busySince[key] = nil
    }

    mutating func clearAll() {
        signals = []
        busySince = [:]
    }

    /// Dock badges, by app key. A new or changed badge raises a signal unless the app is
    /// in front. A badge that goes away withdraws its signal.
    mutating func observe(badges current: [String: (app: String, label: String)], front: Set<String>) {
        for (key, badge) in current where badges[key] != badge.label {
            if !front.contains(key) { raise(key, badge.app, .badge(badge.label)) }
        }
        for key in badges.keys where current[key] == nil { signals.removeAll { $0.key == key } }
        for key in front { signals.removeAll { $0.key == key && $0.reason != .settled } }
        badges = current.mapValues(\.label)
    }

    /// A window or tab title. The first sighting sets the baseline; only a rise signals.
    mutating func observe(title: String, key: String, app: String, isFront: Bool) {
        let count = Self.count(in: title)
        defer { counts[key] = count }
        if isFront { clear(key); return }
        guard let before = counts[key] else { return }
        if count > before { raise(key, app, .count(count)) }
        else if count == 0, before > 0 { signals.removeAll { $0.key == key && $0.reason != .settled } }
    }

    /// One look at a preview: did the picture change since the last look?
    mutating func observe(changed: Bool, key: String, app: String, isFront: Bool, now: Date) {
        if isFront { clear(key); lastChange[key] = nil; return }
        if changed {
            if let last = lastChange[key], now.timeIntervalSince(last) > Self.gap { busySince[key] = nil }
            if busySince[key] == nil { busySince[key] = now }
            lastChange[key] = now
            // Moving again: an earlier guess that it was done no longer holds.
            signals.removeAll { $0.key == key && $0.reason == .settled }
        } else if let began = busySince[key], let last = lastChange[key],
                  last.timeIntervalSince(began) >= Self.busyFor, now.timeIntervalSince(last) >= Self.stillFor {
            busySince[key] = nil
            if !signals.contains(where: { $0.key == key }) { raise(key, app, .settled) }
        }
    }

    /// Forget anything about windows, tabs or apps that are gone.
    mutating func keep(only keys: Set<String>) {
        signals.removeAll { !keys.contains($0.key) }
        counts = counts.filter { keys.contains($0.key) }
        busySince = busySince.filter { keys.contains($0.key) }
        lastChange = lastChange.filter { keys.contains($0.key) }
    }
}

/// Gathers the live readings and feeds the engine. Uses only what Skybridge already has:
/// the previews it draws, the titles it shows, and, with Accessibility, Dock badges.
@MainActor @Observable
final class Attention {
    static let shared = Attention()
    private var engine = AttentionEngine()
    private(set) var signals: [AttentionSignal] = []
    @ObservationIgnored private var pictures: [String: [UInt8]] = [:]
    @ObservationIgnored var changed: (Int) -> Void = { _ in }

    static func key(_ source: Source) -> String { "window:" + source.id.description }
    static func key(app pid: Int32) -> String { "app:\(pid)" }
    static func key(_ tab: BrowserTab) -> String { "tab:\(tab.processID):" + AttentionEngine.stem(of: tab.title) }

    func signal(for source: Source) -> AttentionSignal? {
        let own = Self.key(source), app = source.binding.map { Self.key(app: $0.processID) }
        return signals.first { $0.key == own } ?? signals.first { $0.key == app }
    }

    func signal(for tab: BrowserTab) -> AttentionSignal? {
        let key = Self.key(tab)
        return signals.first { $0.key == key }
    }

    func acknowledge(_ source: Source) {
        engine.clear(Self.key(source))
        if let pid = source.binding?.processID { engine.clear(Self.key(app: pid)) }
        publish()
    }

    func acknowledge(_ tab: BrowserTab) { engine.clear(Self.key(tab)); publish() }
    func acknowledge(key: String) { engine.clear(key); publish() }
    func clearAll() { engine.clearAll(); pictures = [:]; publish() }

    private func publish() {
        guard signals != engine.signals else { return }
        signals = engine.signals
        changed(signals.count)
    }

    /// One pass, about once a second while previews run.
    func scan(previews: [Source], map: MapModel, tabs: [BrowserTab], apps: [NSRunningApplication], now: Date = .now) {
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let own = ProcessInfo.processInfo.processIdentifier
        // While the grid itself is in front the person is looking at every preview, so
        // nothing counts as "in front" and signals keep collecting.
        let front = frontPID == own ? nil : frontPID
        var keys = Set<String>()

        for source in previews {
            guard let binding = source.binding else { continue }
            let key = Self.key(source)
            keys.insert(key)
            let isFront = binding.processID == front
            if let title = source.windowTitle?.displayText(maxLength: 200) {
                engine.observe(title: title, key: key, app: source.appName, isFront: isFront)
            }
            if let frame = map.thumbnail(for: source), let picture = Self.sample(frame.image) {
                let moved = pictures[key].map { Self.differs($0, picture) } ?? false
                pictures[key] = picture
                engine.observe(changed: moved, key: key, app: source.appName, isFront: isFront, now: now)
            }
        }
        for tab in tabs {
            let key = Self.key(tab)
            keys.insert(key)
            engine.observe(title: tab.title, key: key, app: tab.appName,
                           isFront: tab.isSelected && tab.processID == front)
        }
        var badges: [String: (app: String, label: String)] = [:]
        for (pid, badge) in Self.dockBadges(apps: apps) {
            badges[Self.key(app: pid)] = badge
        }
        for app in apps { keys.insert(Self.key(app: app.processIdentifier)) }
        engine.observe(badges: badges, front: front.map { [Self.key(app: $0)] } ?? [])
        engine.keep(only: keys)
        pictures = pictures.filter { keys.contains($0.key) }
        publish()
    }

    // MARK: Readings

    /// A 16 × 16 grey thumbnail: enough to tell "still" from "changing", too coarse to
    /// read. It is compared with the next one and then dropped; nothing is stored.
    static func sample(_ image: CGImage) -> [UInt8]? {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }

    /// True when enough of the picture moved to matter. A blinking cursor does not.
    static func differs(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return true }
        var moved = 0
        for index in a.indices where abs(Int(a[index]) - Int(b[index])) > 10 { moved += 1 }
        return moved >= 3
    }

    /// Dock badges through Accessibility. Empty without it; never prompts.
    static func dockBadges(apps: [NSRunningApplication]) -> [Int32: (app: String, label: String)] {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return [:] }
        func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
        }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.3)
        var found: [Int32: (app: String, label: String)] = [:]
        for list in copy(root, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            for item in copy(list, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                guard let label = copy(item, "AXStatusLabel") as? String, !label.isEmpty,
                      let url = copy(item, kAXURLAttribute) as? URL,
                      let app = apps.first(where: { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL })
                else { continue }
                // A badge is short by nature; keep it that way whatever the app wrote.
                let safe = String(label.filter { $0.isNumber || $0 == "•" || $0 == "+" }.prefix(5))
                found[app.processIdentifier] = (app.localizedName ?? "App", safe.isEmpty ? "•" : safe)
            }
        }
        return found
    }
}

/// The attention row: one button per signal. One click opens the window and clears it.
struct AttentionBar: View {
    let open: (AttentionSignal) -> Void
    private let model = Attention.shared
    static let tint = Color(red: 1, green: 0.78, blue: 0.28)

    var body: some View {
        if !model.signals.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Label("Needs attention", systemImage: "bell.badge.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(Self.tint)
                    ForEach(model.signals) { signal in
                        Button { open(signal) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: signal.isGuess ? "questionmark.circle" : "exclamationmark.circle.fill")
                                Text(verbatim: signal.text).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            }
                            .foregroundStyle(.black).padding(.horizontal, 11).frame(height: 28)
                            .background(Self.tint.opacity(signal.isGuess ? 0.7 : 1), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(signal.isGuess ? "A guess: this window was busy and has gone still." : "Open it")
                        .accessibilityLabel("Needs attention: " + signal.text + (signal.isGuess ? " (a guess)" : ""))
                    }
                    Button("Clear") { model.clearAll() }.buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
                }.padding(.horizontal, 2)
            }.frame(height: 32)
        }
    }
}
