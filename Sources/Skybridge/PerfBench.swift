import AppKit
import SkybridgeCore
import SkybridgeMap

/// Switches for measuring and debugging, read from the environment. Only a build made with
/// `SKYBRIDGE_DEVELOPER=1 scripts/make-app.sh` has them. In every other build, the download
/// included, they do nothing, so no other app can use them to steer Skybridge.
enum Developer {
    static func setting(_ name: StaticString) -> String? {
        #if SKYBRIDGE_DEVELOPER
        return ProcessInfo.processInfo.environment["\(name)"].flatMap { $0.isEmpty ? nil : $0 }
        #else
        return nil
        #endif
    }
}

/// Timing harness for `scripts/bench.sh`. Does nothing unless `SKYBRIDGE_BENCH` names a
/// file to write. It measures what a person waits for: previews appearing, a chosen
/// window coming to the front, coming back to the grid, and how busy the app is while it
/// sits idle. Only timings are written: no titles, no pictures. It opens windows of the
/// fixture apps only, through the same code path as a click, and generates no input.
@MainActor
final class PerfBench {
    static let shared: PerfBench? = Developer.setting("SKYBRIDGE_BENCH").map { PerfBench(output: $0) }

    enum Request { case open(SourceID, stack: Bool), back, enlarge(SourceID?), shelf(Bool), work([SourceID]?) }
    static let request = Notification.Name("Skybridge.bench.request")
    nonisolated static let fixtureBundle = "dev.skybridge.BenchFixtures"
    nonisolated static let lateBundle = "dev.skybridge.BenchFixturesLate"

    private let output: String
    private let launched = ProcessInfo.processInfo.systemUptime
    private var samples: [String: [Double]] = [:]
    private var counts: [String: Int] = [:]
    private var lastDrawn: [SourceID: Date] = [:]
    private var drawnFrames: [SourceID: Int] = [:]
    private var feedback = 0
    private var lastTick = ProcessInfo.processInfo.systemUptime
    private var watchStalls = false
    private var timer: Timer?
    private var started = false
    /// Where the list last drawn, the grid or the Stack, has its cards in the window.
    var list: (frame: CGRect, cards: [CGRect]) = (.zero, [])
    /// Fixture windows whose picture never stops changing, for the age of what is shown.
    private var watchedAges: [(name: String, shownAt: () -> Date?)] = []
    private var gapName: String?
    private var spans: [String: [Double]] = [:]

    private init(output: String) { self.output = output }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }
    private func record(_ name: String, _ seconds: Double) { samples[name, default: []].append(seconds * 1000) }
    private func count(_ name: String) { counts[name, default: 0] += 1 }

    // MARK: Hooks called by the app

    /// Times a piece of periodic work on the main thread.
    static func time<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        guard let shared else { return try work() }
        let start = now
        defer { shared.record("work." + name, now - start) }
        return try work()
    }

    static func time<T>(_ name: String, _ work: () async throws -> T) async rethrows -> T {
        guard let shared else { return try await work() }
        let start = now
        defer { shared.record("work." + name, now - start) }
        return try await work()
    }

    /// A preview is being drawn with this frame. A frame counts once, the first time.
    func drew(_ frame: ThumbnailFrame) {
        guard lastDrawn[frame.sourceID] != frame.capturedAt else { return }
        lastDrawn[frame.sourceID] = frame.capturedAt
        drawnFrames[frame.sourceID, default: 0] += 1
        record("draw.latency", Date().timeIntervalSince(frame.capturedAt))
    }

    /// An open request finished and the app decided what came of it.
    func opened(_ result: OpenResult) {
        feedback += 1
        count("open.result.\(result)")
    }

    // MARK: Script

    func run(store: WorkspaceStore, map: MapModel) async {
        guard !started else { return }
        started = true
        timer = Timer(timeInterval: 0.008, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer!, forMode: .common)

        func fixtures(_ bundle: String = PerfBench.fixtureBundle) -> [Source] {
            store.sources.filter { $0.bundleID == bundle && $0.binding != nil && $0.availability == .available }
        }
        func drawn(_ sources: [Source]) -> Bool {
            !sources.isEmpty && sources.allSatisfy { lastDrawn[$0.id] != nil }
        }

        // Startup: from launch until every fixture window shows a picture.
        if await wait(20, { fixtures().count >= 2 && drawn(fixtures()) }) {
            record("startup.fixturesDrawn", Self.now - launched)
        } else {
            // A window whose picture never changes can wait a long time for its first frame.
            count("startup.fixturesDrawn.timeout20s")
            samples["startup.fixturesStillBlankAfter20s"] = [Double(fixtures().filter { lastDrawn[$0.id] == nil }.count)]
            guard fixtures().count >= 2 else {
                return finish(error: "The fixture windows never showed a preview: \(fixtures().count) found, "
                + "\(fixtures().filter { lastDrawn[$0.id] != nil }.count) drawn, "
                + "\(store.sources.filter { $0.bundleID == PerfBench.fixtureBundle }.count) known. "
                + "sources \(store.sources.count), allowed \(store.sources.filter { $0.pixelConsent == .pixelsAllowed }.count), "
                + "signals \(store.sources.filter { map.capture.lastSignal(for: $0.id) != nil }.count), "
                + "suspended \(store.sources.filter { map.capture.isSuspended($0.id) }.count), "
                + "pictures \(map.frames.count), fixture pictures \(fixtures().filter { map.frames.frame(for: $0.id) != nil }.count), "
                + "drawn \(lastDrawn.count), mode \(map.capture.mode), stopped \(map.capture.isStopped), "
                + "auth \(map.capture.authorization), streams \(map.capture.activeStreamCount), "
                + "states \(Dictionary(grouping: map.capture.streamStates.values, by: { "\($0)" }).mapValues(\.count)), "
                + "presenting \(DesktopSession.shared.presenting), active \(NSApp.isActive), hidden \(NSApp.isHidden), "
                + "away \(DesktopSession.shared.screenAway), notice \(map.notice ?? "-"), issue \(DesktopSession.shared.issue ?? "-")")
            }
        }
        let targets = fixtures()
        try? await Task.sleep(for: .seconds(2))
        let quick = Developer.setting("SKYBRIDGE_BENCH_QUICK") == "1"

        // For a profiler: the same few things over and over.
        if let loop = Developer.setting("SKYBRIDGE_BENCH_LOOP"), let first = targets.first, let binding = first.binding {
            for _ in 0..<12 {
                if loop == "changes" {
                    await change("enlarge", .enlarge(first.id))
                    await change("showAll", .enlarge(nil))
                    await change("allWindows", .shelf(true))
                    await change("allWindowsBack", .shelf(false))
                } else {
                    await settle()
                    await open(first.id, binding: binding, stack: false, name: "open.grid")
                    try? await Task.sleep(for: .milliseconds(200))
                    post(.back)
                }
            }
            return finish(error: nil)
        }

        // Idle: the grid just sits there showing live previews.
        if !quick {
        samples["draw.latency"] = []
        let before = drawnFrames, cpu = Self.cpuSeconds(), idleStart = Self.now
        lastTick = Self.now
        watchStalls = true
        try? await Task.sleep(for: .seconds(3))
        watchStalls = false
        let idle = Self.now - idleStart
        record("idle.cpuPercent", (Self.cpuSeconds() - cpu) / idle / 1000 * 100)
        let fastest = targets.map { (drawnFrames[$0.id] ?? 0) - (before[$0.id] ?? 0) }.max() ?? 0
        record("idle.drawnFramesPerSecond", Double(fastest) / idle / 1000)
        samples["idle.previews"] = [Double(lastDrawn.count)]
        }

        await extras(store: store, map: map, targets: targets, quick: quick)
        write(phase: "idle")
        // Grid: click a preview, wait for the real window, come back.
        for _ in 0..<3 {
            for target in targets {
                guard let binding = store.source(target.id)?.binding else { continue }
                await settle()
                await open(target.id, binding: binding, stack: false, name: "open.grid")
                try? await Task.sleep(for: .milliseconds(350))
                let start = Self.now
                post(.back)
                let own = ProcessInfo.processInfo.processIdentifier
                if let done = await Self.front(timeout: 3, { $0.pid == own }) { record("back.visible", done - start) }
                else {
                    count("back.timeout")
                    let front = Self.frontWindow()
                    count("back.timeout.front." + (front?.pid == binding.processID
                        ? (front?.id == binding.windowID ? "sameWindow" : "sameApp") : "otherApp")
                        + (NSApp.isActive ? ".active" : ".inactive"))
                }
            }
        }

        write(phase: "grid")
        if quick { return finish(error: nil) }
        // Inside Skybridge: hop between windows from the switcher, without going back.
        await settle()
        if DesktopSession.shared.silo.isTrusted, let first = targets.first, let binding = store.source(first.id)?.binding {
            await open(first.id, binding: binding, stack: false, name: "open.gridEnter")
            try? await Task.sleep(for: .milliseconds(400))
            for _ in 0..<3 {
                for target in targets.dropFirst() + [first] {
                    guard let binding = store.source(target.id)?.binding else { continue }
                    await open(target.id, binding: binding, stack: false, name: "open.switch")
                    try? await Task.sleep(for: .milliseconds(350))
                }
            }
            post(.back)
        }

        write(phase: "switch")
        // Stack: hop between windows without going back to the grid.
        await settle()
        if let first = targets.first, let binding = store.source(first.id)?.binding {
            await open(first.id, binding: binding, stack: true, name: "open.stackEnter")
            try? await Task.sleep(for: .milliseconds(400))
            for _ in 0..<3 {
                for target in targets.dropFirst() + [first] {
                    guard let binding = store.source(target.id)?.binding else { continue }
                    // A click on the Stack makes Skybridge the active app first.
                    Foreground.bringSkybridge()
                    _ = await wait(0.5) { NSApp.isActive }
                    await open(target.id, binding: binding, stack: true, name: "open.stack")
                    try? await Task.sleep(for: .milliseconds(350))
                }
            }
            await load("stack") { try? await Task.sleep(for: .seconds(4)) }
            #if SKYBRIDGE_DEVELOPER
            await drag("stackDrag")
            #endif
        }
        post(.back)
        await settle()

        write(phase: "stack")
        // A window that opens while the grid is showing.
        if let path = Developer.setting("SKYBRIDGE_BENCH_LAUNCH") {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.addsToRecentItems = false
            let start = Self.now
            let app = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config)
            // The grid may have no room to draw one more tile, so look for its picture.
            if await wait(20, { fixtures(PerfBench.lateBundle).contains { map.thumbnail(for: $0) != nil } }) {
                record("newWindow.previewReady", Self.now - start)
            } else { count("newWindow.timeout") }
            Foreground.bringSkybridge()
            try? await Task.sleep(for: .seconds(1))
            let quit = Self.now
            app?.terminate()
            if await wait(20, { store.sources.allSatisfy { $0.bundleID != PerfBench.lateBundle || $0.binding == nil } }) {
                record("closedApp.removed", Self.now - quit)
            } else { count("closedApp.timeout") }
        }
        finish(error: nil)
    }

    // MARK: Dragging, enlarging, pictures and load

    /// CPU and memory while `work` runs. The script adds WindowServer from the times noted.
    private func load(_ name: String, _ work: () async -> Void) async {
        let start = Self.now, cpu = Self.cpuSeconds()
        await work()
        let took = Self.now - start
        record(name + ".cpuPercent", (Self.cpuSeconds() - cpu) / took / 1000 * 100)
        spans[name] = [Date().timeIntervalSince1970 - took, Date().timeIntervalSince1970]
        samples[name + ".memoryMB"] = [Self.footprint()]
    }

    /// From a change until the main thread has handed the next picture to macOS, and then
    /// the longest waits between turns while it animates.
    private func change(_ name: String, _ request: Request) async {
        let start = Self.now
        post(request)
        await Self.frame()
        record(name + ".firstFrame", Self.now - start)
        lastTick = Self.now
        gapName = name + ".gap"
        try? await Task.sleep(for: .milliseconds(600))
        gapName = nil
    }

    private func extras(store: WorkspaceStore, map: MapModel, targets: [Source], quick: Bool) async {
        await settle()
        // How old the picture on a card is, looked at 125 times a second.
        let earlier = drawnFrames
        try? await Task.sleep(for: .seconds(2))
        let moving = targets.filter { source in (drawnFrames[source.id] ?? 0) - (earlier[source.id] ?? 0) >= 5 }
        watchedAges = moving.map { source in ("card.pictureAge", { self.lastDrawn[source.id] }) }
        samples["idle.movingWindows"] = [Double(moving.count)]
        await load("grid") { try? await Task.sleep(for: .seconds(6)) }
        watchedAges = []

        // One watched part of a window that keeps changing.
        if let source = moving.first {
            let tiles = WatchTiles.shared
            if await tiles.choose(on: source) == nil, let draft = tiles.draft {
                draft.region = UnitRect(x: 0.02, y: 0.3, width: 0.6, height: 0.3)
                tiles.commit()
                try? await Task.sleep(for: .seconds(2))
                if let tile = tiles.tiles.first, let picture = tiles.picture(of: tile) {
                    var last: Date?, shown: CGImage?
                    watchedAges = [("tile.pictureAge", {
                        if picture.image !== shown { shown = picture.image; last = self.lastDrawn[source.id]; self.count("tile.pictures") }
                        return last
                    })]
                    await load("watching") { try? await Task.sleep(for: .seconds(5)) }
                    watchedAges = []
                    tiles.remove(tile.id)
                }
            } else { count("tile.failed") }
            try? await Task.sleep(for: .seconds(1))
        }

        await settle()
        #if SKYBRIDGE_DEVELOPER
        await load("gridDrag") { for _ in 0..<3 { await drag("gridDrag") } }
        #endif
        for target in targets.prefix(3) {
            await change("enlarge", .enlarge(target.id))
            await change("showAll", .enlarge(nil))
        }
        for _ in 0..<2 {
            await change("allWindows", .shelf(true))
            await change("allWindowsBack", .shelf(false))
            await change("workspace", .work(targets.prefix(3).map(\.id)))
            await change("workspaceBack", .work(nil))
        }
        samples["startup.memoryMB"] = [Self.footprint()]
    }

    #if SKYBRIDGE_DEVELOPER
    /// Carries the first card over the others and back by handing mouse events to Skybridge's
    /// own window. Nothing reaches any other app, and the real pointer does not move.
    private func drag(_ name: String) async {
        guard let window = DesktopSession.shared.window, let height = window.contentView?.bounds.height,
              let first = list.cards.first, let last = list.cards.last, list.cards.count > 1 else { return count(name + ".noCards") }
        let origin = list.frame.origin, grip = CGPoint(x: first.minX + min(90, first.width / 3), y: first.minY + 18)
        func send(_ type: NSEvent.EventType, _ at: CGPoint, _ number: Int) {
            guard let event = NSEvent.mouseEvent(
                with: type, location: CGPoint(x: origin.x + at.x, y: height - origin.y - at.y), modifierFlags: [],
                timestamp: Self.now, windowNumber: window.windowNumber, context: nil, eventNumber: number,
                clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
            window.sendEvent(event)
        }
        send(.leftMouseDown, grip, 1)
        await Self.frame()
        lastTick = Self.now
        gapName = name + ".gap"
        for step in 1...120 {
            let part = CGFloat(step <= 60 ? step : 120 - step) / 60
            let at = CGPoint(x: grip.x + (last.minX - first.minX) * part, y: grip.y + (last.minY - first.minY) * part)
            let start = Self.now
            send(.leftMouseDragged, at, step + 1)
            await Self.frame()
            record(name + ".moveToFrame", Self.now - start)
            let left = 1.0 / 60 - (Self.now - start)
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
        }
        gapName = nil
        send(.leftMouseUp, grip, 130)
        try? await Task.sleep(for: .milliseconds(700))
    }
    #endif

    /// Returns when the main thread is about to rest: what changed has been drawn and sent.
    private static func frame() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
                done.resume()
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }
    }

    private static func footprint() -> Double {
        var info = task_vm_info_data_t()
        var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private func open(_ id: SourceID, binding: WindowBinding, stack: Bool, name: String) async {
        let seen = feedback, start = Self.now
        post(.open(id, stack: stack))
        if let done = await Self.front(timeout: 3, { $0.id == binding.windowID }) { record(name + ".visible", done - start) }
        else { count(name + ".timeout") }
        if await wait(3, { self.feedback > seen }) { record(name + ".settled", Self.now - start) }
    }

    /// The grid is in front and Skybridge is the active app, as it is before a real click.
    private func settle() async {
        let own = ProcessInfo.processInfo.processIdentifier
        _ = await Self.front(timeout: 3) { $0.pid == own }
        _ = await wait(1) { NSApp.isActive }
        try? await Task.sleep(for: .milliseconds(450))
    }

    private var posted = 0.0
    /// How long a request waited for the main thread before the app began acting on it.
    func received() { record("dispatch", Self.now - posted) }

    private func post(_ request: Request) {
        posted = Self.now
        NotificationCenter.default.post(name: Self.request, object: request)
    }

    private func wait(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = Self.now + seconds
        while !done() {
            guard Self.now < end else { return false }
            try? await Task.sleep(for: .milliseconds(4))
        }
        return true
    }

    private func tick() {
        let now = Self.now, gap = now - lastTick
        lastTick = now
        if let gapName { record(gapName, gap) }
        for age in watchedAges { if let at = age.shownAt() { record(age.name, Date().timeIntervalSince(at)) } }
        guard watchStalls else { return }
        record("idle.mainThreadGap", gap)
        if gap > 0.034 { count("idle.mainThreadStallsOver34ms") }
    }

    private func finish(error: String?) {
        timer?.invalidate()
        write(phase: "done", error: error)
        NSApp.terminate(nil)
    }

    /// Written after every phase, so a run that stops early still says how far it got.
    private func write(phase: String, error: String? = nil) {
        var report: [String: Any] = ["counts": counts, "phase": phase, "spans": spans]
        if let error { report["error"] = error }
        var metrics: [String: Any] = [:]
        for (name, values) in samples where !values.isEmpty {
            let sorted = values.sorted()
            func at(_ q: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))] }
            metrics[name] = ["n": sorted.count, "min": sorted[0], "median": at(0.5), "p90": at(0.9), "p95": at(0.95),
                             "max": sorted[sorted.count - 1], "total": sorted.reduce(0, +)]
        }
        report["metricsMs"] = metrics
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: output))
        }
    }

    // MARK: Readings taken off the main thread

    /// The front ordinary window, as the window server orders them.
    private nonisolated static func frontWindow() -> (id: UInt32, pid: Int32)? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for row in list where (row[kCGWindowLayer as String] as? Int) == 0
            && ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0 {
            // Title bar helpers and other slivers are not what a person sees as the window.
            guard let bounds = (row[kCGWindowBounds as String] as? NSDictionary)
                    .flatMap({ CGRect(dictionaryRepresentation: $0 as CFDictionary) }),
                  bounds.width >= 100, bounds.height >= 60 else { continue }
            guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { continue }
            return (id, pid)
        }
        return nil
    }

    /// When the front window first satisfies `check`, or nil after `timeout` seconds.
    private nonisolated static func front(
        timeout: Double, _ check: @escaping @Sendable ((id: UInt32, pid: Int32)) -> Bool
    ) async -> Double? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInteractive).async {
                let end = ProcessInfo.processInfo.systemUptime + timeout
                while ProcessInfo.processInfo.systemUptime < end {
                    if let front = frontWindow(), check(front) {
                        continuation.resume(returning: ProcessInfo.processInfo.systemUptime)
                        return
                    }
                    usleep(2000)
                }
                continuation.resume(returning: nil)
            }
        }
    }

    private nonisolated static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}
