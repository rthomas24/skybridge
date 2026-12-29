import AppKit
import SkybridgeCore
import SkybridgeMap

/// Something that may need the person, or an assistant watching the screen, to act.
/// A signal names an app and a fixed reason only. Window and tab titles are written by
/// other people, so their text never appears in a signal.
struct AttentionSignal: Equatable, Identifiable {
    enum Reason: Equatable {
        /// The app, or macOS itself, has a question open and waits for an answer. Definite.
        case prompt
        /// The app's Dock badge appeared or went up. Definite.
        case badge(String)
        /// An unread count in the title went up. Definite.
        case count(Int)
        /// The picture was changing for a while and then went still. A guess.
        case settled
    }
    let key: String
    let appName: String
    let reason: Reason
    /// The window a prompt is attached to, when that is known.
    var window: UInt32?
    var id: String { key }

    var isGuess: Bool { reason == .settled }
    /// Questions first, then news, then guesses.
    var rank: Int {
        switch reason {
        case .prompt: 0
        case .badge, .count: 1
        case .settled: 2
        }
    }
    var detail: String {
        switch reason {
        case .prompt: "Waiting for your answer"
        case .badge(let label): Int(label).map { $0 == 1 ? "1 notification" : "\($0) notifications" } ?? "New activity"
        case .count(let count): "\(count) unread"
        case .settled: "May be done"
        }
    }
    var text: String { appName + " · " + detail }
}

/// The rules, with no system calls, so they can be tested exactly.
struct AttentionEngine {
    /// Changing for at least this long counts as busy.
    static let busyFor: TimeInterval = 5
    /// Still for this long after being busy counts as settled.
    static let stillFor: TimeInterval = 4
    /// A pause this long ends a busy stretch.
    static let gap: TimeInterval = 3
    /// A badge an app shows this soon after it starts is an old one, not news.
    static let launchGrace: TimeInterval = 10

    /// A Dock item with a badge. `key` is nil when no running app may be named for it.
    struct Badge: Equatable {
        var key: String?
        var app: String
        var label: String
    }
    struct Prompt: Equatable {
        var key: String
        var app: String
        var window: UInt32?
    }

    private(set) var signals: [AttentionSignal] = []
    private var badges: [String: Badge]?
    private var missedOnce: Set<String> = []
    private var runningSince: [String: Date] = [:]
    private var dismissed: Set<String> = []
    private var prompts: Set<String> = []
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

    private mutating func raise(_ key: String, _ app: String, _ reason: AttentionSignal.Reason, window: UInt32? = nil) {
        let signal = AttentionSignal(key: key, appName: app, reason: reason, window: window)
        // Keep its place, so a changing number does not make the row jump.
        if let index = signals.firstIndex(where: { $0.key == key }) { signals[index] = signal }
        else { signals.append(signal) }
    }

    /// The person opened it. A question stays until it is answered: looking is not answering.
    mutating func clear(_ key: String) {
        signals.removeAll { $0.key == key && $0.reason != .prompt }
        busySince[key] = nil
    }

    /// The person waved it away. A question stays away until it closes; a later one shows.
    mutating func dismiss(_ key: String) {
        if prompts.contains(key) { dismissed.insert(key) }
        signals.removeAll { $0.key == key }
        busySince[key] = nil
    }

    mutating func dismissAll() {
        for signal in signals { dismiss(signal.key) }
        busySince = [:]
    }

    /// Watching stopped. Nothing is shown, and nothing counts as dismissed.
    mutating func clearAll() {
        signals = []
        busySince = [:]
        lastChange = [:]
        counts = [:]
    }

    /// Dock badges, by Dock item, including apps that are not running. Only a badge that
    /// appears or goes up is news. One that was there at the first look, or that belongs to
    /// an app that has only just started, is not: System Settings can carry a "1" for weeks.
    /// `running` holds the Dock items whose apps are running.
    mutating func observe(badges current: [String: Badge], running: Set<String>, front: Set<String>, now: Date) {
        runningSince = runningSince.filter { running.contains($0.key) }
        for item in running where runningSince[item] == nil {
            runningSince[item] = badges == nil ? .distantPast : now
        }
        defer {
            for key in front { signals.removeAll { $0.key == key && $0.reason != .prompt } }
        }
        guard let before = badges else { badges = current; return }
        var next = current
        for (item, badge) in current {
            let old = before[item]?.label
            guard old != badge.label, let key = badge.key else { continue }
            let started = runningSince[item] ?? now
            if Self.rises(from: old, to: badge.label) {
                if !front.contains(key), now.timeIntervalSince(started) >= Self.launchGrace {
                    raise(key, badge.app, .badge(badge.label))
                }
            } else if signals.contains(where: { $0.key == key }) {
                // Some were read elsewhere: say how many are left.
                raise(key, badge.app, .badge(badge.label))
            }
        }
        // Some apps blank their badge for a moment while they redraw it, so a badge is
        // gone only when two looks in a row miss it.
        var missed = Set<String>()
        for (item, badge) in before where current[item] == nil {
            if missedOnce.contains(item) || !running.contains(item) {
                if let key = badge.key { signals.removeAll { $0.key == key && $0.reason != .prompt } }
            } else {
                missed.insert(item)
                next[item] = badge
            }
        }
        missedOnce = missed
        badges = next
    }

    static func rises(from old: String?, to new: String) -> Bool {
        guard let old else { return true }
        if let a = Int(old), let b = Int(new) { return b > a }
        return old != new
    }

    /// Questions that are open right now. Each shows while it is open and its app is not in
    /// front, so one that is left unanswered comes back, and an answered one goes at once.
    mutating func observe(prompts current: [Prompt], front: Set<String>) {
        prompts = Set(current.map(\.key))
        dismissed.formIntersection(prompts)
        let shown = current.filter { !dismissed.contains($0.key) && !front.contains($0.key) }
        signals.removeAll { signal in signal.reason == .prompt && !shown.contains { $0.key == signal.key } }
        for prompt in shown { raise(prompt.key, prompt.app, .prompt, window: prompt.window) }
    }

    /// A window or tab title. The first sighting sets the baseline; only a rise signals.
    mutating func observe(title: String, key: String, app: String, isFront: Bool) {
        observe(count: Self.count(in: title), key: key, app: app, isFront: isFront)
    }

    mutating func observe(count: Int, key: String, app: String, isFront: Bool) {
        defer { counts[key] = count }
        if isFront { clear(key); return }
        guard let before = counts[key] else { return }
        if count > before { raise(key, app, .count(count)) }
        else if count < before, let signal = signals.first(where: { $0.key == key }), !signal.isGuess {
            if count == 0 { signals.removeAll { $0.key == key } } else { raise(key, app, .count(count)) }
        }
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

    /// The preview stopped updating. A picture nobody refreshes says nothing about the window.
    mutating func notWatching(_ key: String) {
        busySince[key] = nil
        lastChange[key] = nil
    }

    /// Forget anything about windows, tabs or apps that are gone. Questions have their own
    /// list and are withdrawn by it.
    mutating func keep(only keys: Set<String>) {
        signals.removeAll { $0.reason != .prompt && !keys.contains($0.key) }
        counts = counts.filter { keys.contains($0.key) }
        busySince = busySince.filter { keys.contains($0.key) }
        lastChange = lastChange.filter { keys.contains($0.key) }
    }
}

/// Gathers the live readings and feeds the engine. Uses only what Skybridge already has:
/// the previews it draws, the titles it shows, the window list, and, with Accessibility,
/// Dock badges and whether an app has a sheet or an alert open. It never reads what a
/// question says.
@MainActor @Observable
final class Attention {
    static let shared = Attention()
    private var engine = AttentionEngine()
    private(set) var signals: [AttentionSignal] = []
    @ObservationIgnored private var pictures: [String: [UInt8]] = [:]
    /// When the frame behind each entry of `pictures` was captured.
    @ObservationIgnored private var sampled: [String: Date] = [:]
    @ObservationIgnored private var sampling = false
    @ObservationIgnored private var owners: [String: Int32] = [:]
    @ObservationIgnored private var windowOrder: [AttentionReader.Window] = []
    @ObservationIgnored private let reader = AttentionReader()
    @ObservationIgnored private var reading = false
    /// Goes up when watching stops, so a reading already under way is thrown away.
    @ObservationIgnored private var watch = 0
    @ObservationIgnored var changed: (Int) -> Void = { _ in }

    static func key(_ source: Source) -> String { "window:" + source.id.description }
    static func key(app pid: Int32) -> String { "app:\(pid)" }
    static func key(prompt pid: Int32) -> String { "prompt:\(pid)" }
    /// Holds a number made from the title, not the title: keys outlive the list of tabs.
    /// Swift makes it differently on every launch.
    static func key(_ tab: BrowserTab) -> String { "tab:\(tab.processID):\(AttentionEngine.stem(of: tab.title).hashValue)" }

    func signal(for source: Source) -> AttentionSignal? {
        let own = Self.key(source)
        guard let binding = source.binding else { return signals.first { $0.key == own } }
        let app = Self.key(app: binding.processID), prompt = Self.key(prompt: binding.processID)
        return signals.first { $0.key == prompt && ($0.window == nil || $0.window == binding.windowID) }
            ?? signals.first { $0.key == own } ?? signals.first { $0.key == app }
    }

    func signal(for tab: BrowserTab) -> AttentionSignal? {
        let key = Self.key(tab)
        return signals.first { $0.key == key }
    }

    /// The app that raised a signal.
    func owner(of signal: AttentionSignal) -> Int32? { owners[signal.key] }

    func acknowledge(_ source: Source) {
        engine.clear(Self.key(source))
        if let pid = source.binding?.processID { engine.clear(Self.key(app: pid)) }
        publish()
    }

    func acknowledge(_ tab: BrowserTab) { engine.clear(Self.key(tab)); publish() }
    func acknowledge(key: String) { engine.clear(key); publish() }
    func dismiss(_ signal: AttentionSignal) { engine.dismiss(signal.key); publish() }
    func dismissAll() { engine.dismissAll(); publish() }
    func clearAll() {
        engine.clearAll()
        pictures = [:]
        sampled = [:]
        owners = [:]
        windowOrder = []
        watch += 1
        publish()
    }

    /// The screen is locked or capture has stopped: not even the tiny grey pictures stay.
    /// Alerts do, because the news is still news afterwards.
    func forgetPictures() {
        guard !pictures.isEmpty || sampling else { return }
        pictures = [:]
        sampled = [:]
        watch += 1
    }

    private func publish() {
        let next = engine.signals.enumerated()
            .sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
        guard signals != next else { return }
        signals = next
        changed(signals.count)
    }

    /// The app in front, unless that is Skybridge: while the grid is in front the person is
    /// looking at every preview, so nothing counts as "in front" and signals keep collecting.
    private var front: Int32? {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return pid == ProcessInfo.processInfo.processIdentifier ? nil : pid
    }

    /// One pass, about once a second while previews run.
    func scan(previews: [Source], map: MapModel, tabs: [BrowserTab], apps: [NSRunningApplication], now: Date = .now) {
        let front = front
        var keys = Set<String>()
        var fresh: [Sampling] = []

        // Only the front app's top window is being looked at. Its other windows are not.
        let previewed = Set(previews.compactMap { $0.binding?.windowID })
        let top = windowOrder.first { $0.pid == front && previewed.contains($0.id) }?.id
        for source in previews {
            guard let binding = source.binding else { continue }
            let key = Self.key(source)
            keys.insert(key)
            owners[key] = binding.processID
            let isFront = binding.processID == front && (top == nil || top == binding.windowID)
            if let title = source.windowTitle?.displayText(maxLength: 200) {
                engine.observe(title: title, key: key, app: source.appName, isFront: isFront)
            }
            if map.freshness(for: source, now: now).isPaused {
                engine.notWatching(key)
                pictures[key] = nil
            } else if let frame = map.thumbnail(for: source) {
                if sampled[key] == frame.capturedAt, pictures[key] != nil {
                    // The same frame as last time cannot have moved.
                    engine.observe(changed: false, key: key, app: source.appName, isFront: isFront, now: now)
                } else {
                    fresh.append(Sampling(key: key, app: source.appName, isFront: isFront,
                                          image: frame.image, capturedAt: frame.capturedAt))
                }
            }
        }
        // Two tabs can share a name. They share one key, so they are read as one.
        for (key, same) in Dictionary(grouping: tabs, by: Self.key) {
            keys.insert(key)
            owners[key] = same[0].processID
            engine.observe(count: same.map { AttentionEngine.count(in: $0.title) }.max() ?? 0,
                           key: key, app: same[0].appName,
                           isFront: same.contains { $0.isSelected && $0.processID == front })
        }
        for app in apps { keys.insert(Self.key(app: app.processIdentifier)) }
        engine.keep(only: keys)
        pictures = pictures.filter { keys.contains($0.key) }
        sampled = sampled.filter { keys.contains($0.key) }
        publish()
        sample(fresh, now: now)
        read(apps)
    }

    private struct Sampling: @unchecked Sendable {
        let key: String, app: String, isFront: Bool
        let image: CGImage
        let capturedAt: Date
    }

    /// Reducing a full-size frame takes a couple of milliseconds, and many windows can
    /// change in the same second. Only new frames are reduced, off the main thread, one
    /// batch at a time; a frame that misses a batch is picked up by the next scan.
    private func sample(_ fresh: [Sampling], now: Date) {
        guard !fresh.isEmpty, !sampling else { return }
        sampling = true
        let started = watch
        Task {
            let reduced = await Task.detached(priority: .utility) { fresh.map { Self.sample($0.image) } }.value
            sampling = false
            guard started == watch else { return }
            for (item, picture) in zip(fresh, reduced) {
                guard let picture else { continue }
                let moved = pictures[item.key].map { Self.differs($0, picture) } ?? false
                pictures[item.key] = picture
                sampled[item.key] = item.capturedAt
                engine.observe(changed: moved, key: item.key, app: item.app, isFront: item.isFront, now: now)
            }
            publish()
        }
    }

    /// Other apps can be slow to answer, so they are asked off the main thread, one
    /// reading at a time.
    private func read(_ apps: [NSRunningApplication]) {
        guard !reading else { return }
        reading = true
        let asked = apps.map {
            AttentionReader.App(pid: $0.processIdentifier, name: $0.localizedName ?? "App",
                                path: $0.bundleURL?.standardizedFileURL.path, bundleID: $0.bundleIdentifier)
        }
        let started = watch
        Task {
            let result = await reader.read(asked)
            reading = false
            guard started == watch else { return }
            apply(result, now: .now)
        }
    }

    private func apply(_ result: AttentionReader.Reading, now: Date) {
        let front = front
        windowOrder = result.windows
        if let badges = result.badges {
            for case let key? in badges.values.map(\.key) { owners[key] = Int32(key.dropFirst(4)) }
            engine.observe(badges: badges, running: result.running,
                           front: front.map { [Self.key(app: $0)] } ?? [], now: now)
        }
        for (key, pid) in result.promptOwners { owners[key] = pid }
        engine.observe(prompts: result.prompts, front: front.map { [Self.key(prompt: $0)] } ?? [])
        owners = owners.filter { entry in
            entry.key.hasPrefix("window:") || entry.key.hasPrefix("tab:") || engine.signals.contains { $0.key == entry.key }
        }
        publish()
    }

    // MARK: Readings

    /// A 16 × 16 grey thumbnail: enough to tell "still" from "changing", too coarse to
    /// read. It is compared with the next one and then dropped; nothing is stored.
    nonisolated static func sample(_ image: CGImage) -> [UInt8]? {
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
    nonisolated static func differs(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return true }
        var moved = 0
        for index in a.indices where abs(Int(a[index]) - Int(b[index])) > 10 { moved += 1 }
        return moved >= 3
    }
}
