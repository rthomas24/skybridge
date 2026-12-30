import CoreGraphics
import Foundation
import Observation
import SkybridgeCore

/// A task suggestion as the Map shows it: either a proposal from the grouper, which is not
/// in the store at all yet, or a task in the store that has not been confirmed.
public struct PendingSuggestion: Identifiable, Hashable, Sendable {
    public enum Origin: Hashable, Sendable {
        case proposed
        case unconfirmedTask(TaskID)
    }

    public var origin: Origin
    public var name: String
    public var sourceIDs: [SourceID]

    public var id: String {
        switch origin {
        case .proposed: return "proposed:" + name.lowercased()
        case .unconfirmedTask(let id): return "task:" + id.description
        }
    }
}

/// Everything the Map view does, without any drawing. The view calls these methods and
/// reads this state; tests drive it with fakes.
@MainActor
@Observable
public final class MapModel {
    @ObservationIgnored public private(set) weak var store: WorkspaceStore?
    @ObservationIgnored public let discovery: any WindowDiscovering
    @ObservationIgnored public let grouper: any TaskGroupSuggesting
    public let capture: MapCaptureController
    public let frames: ThumbnailFrameCache
    @ObservationIgnored public let layoutEngine: MapLayoutEngine
    @ObservationIgnored public var freshnessRule = FreshnessRule()

    public private(set) var layout = MapLayoutState()
    public private(set) var suggestions: [PendingSuggestion] = []
    public private(set) var isRefreshing = false
    public private(set) var lastRefresh: Date?
    /// A plain message for the user: a failed refresh, a refused pick, a denied grant.
    public var notice: String?
    public var searchText = ""

    /// Removed by the user this session, so a refresh does not bring them straight back.
    public private(set) var ignoredWindowIDs: Set<UInt32> = []
    public private(set) var ignoredExcludedApps: Set<String> = []
    private var dismissedSuggestionNames: Set<String> = []
    /// Called with every frame that was let into the cache.
    @ObservationIgnored public var accepted: (ThumbnailFrame) -> Void = { _ in }
    @ObservationIgnored private var consumers: [SourceID: Task<Void, Never>] = [:]

    public init(
        store: WorkspaceStore, discovery: any WindowDiscovering,
        capture: MapCaptureController, frames: ThumbnailFrameCache,
        grouper: any TaskGroupSuggesting = HeuristicTaskGrouper(),
        layoutEngine: MapLayoutEngine = MapLayoutEngine()
    ) {
        self.store = store
        self.discovery = discovery
        self.capture = capture
        self.frames = frames
        self.grouper = grouper
        self.layoutEngine = layoutEngine
    }

    // MARK: Discovery

    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let windows = try await discovery.discoverWindows()
            applyDiscovered(windows)
            lastRefresh = Date()
        } catch {
            notice = "Could not list windows: \(error.localizedDescription)"
        }
    }

    /// Reconciles a window list with the store, then updates layout, suggestions and
    /// capture. Safe to call as often as needed: a second call with the same list
    /// changes nothing.
    public func applyDiscovered(_ windows: [DiscoveredWindow]) {
        guard let store else { return }
        let reconciler = WindowReconciler(
            policy: store.privacy, ignoredWindowIDs: ignoredWindowIDs,
            ignoredExcludedApps: ignoredExcludedApps)
        let plan = reconciler.plan(sources: store.sources, discovered: windows)
        for update in plan.updates where update.endsCapture {
            if let binding = store.source(update.sourceID)?.binding {
                capture.forgetPick(windowID: binding.windowID)
            }
        }
        WindowReconciler.apply(plan, to: store)
        let behind = Set(windows.filter(\.isCovered).map(\.binding.windowID))
        if covered != behind { covered = behind }
        storeChanged()
    }

    /// Call after anything changes tasks, sources, consent or policy.
    public func storeChanged() {
        relayout()
        refreshSuggestions()
        syncCapture()
    }

    /// Windows that another window hides completely, as of the last refresh.
    private var covered: Set<UInt32> = []

    /// Many apps stop drawing while another window hides theirs, so a picture that
    /// keeps arriving can still be an old one.
    public func isCovered(_ source: Source) -> Bool {
        source.binding.map { covered.contains($0.windowID) } ?? false
    }

    // MARK: Layout

    public func relayout() {
        guard let store else { return }
        layout = layoutEngine.update(layout, tasks: store.tasks, sources: store.sources)
        // Mirror positions into the model so they survive a relaunch.
        for task in store.tasks {
            guard let slot = layout.taskSlots[task.id], task.mapSlot != slot else { continue }
            store.updateTask(task.id) { $0.mapSlot = slot }
        }
        for source in store.sources {
            let home = layoutEngine.home(of: source.id, tasks: store.tasks)
            guard let slot = layout.slot(of: source.id, in: home), source.mapSlot != slot else {
                continue
            }
            store.updateSource(source.id) { $0.mapSlot = slot }
        }
    }

    /// Something a view can watch to know the layout needs another pass, for changes made
    /// outside the Map (a command, another feature).
    public var layoutFingerprint: [String] {
        guard let store else { return [] }
        return store.tasks.map { "\($0.id)|\($0.isConfirmed)|\($0.sourceIDs.map(\.description).joined(separator: ","))" }
            + store.sources.map {
                "\($0.id)|\($0.pixelConsent.rawValue)|\($0.availability)|\($0.binding?.windowID ?? 0)"
            }
            + ["\(store.privacy.excludedBundleIDs.sorted())"]
    }

    // MARK: Tasks and suggestions

    private func refreshSuggestions() {
        guard let store else { return }
        let sourceIDs = Set(store.sources.map(\.id))
        var pending = store.tasks.filter { !$0.isConfirmed }.map {
            PendingSuggestion(origin: .unconfirmedTask($0.id), name: $0.name, sourceIDs: $0.sourceIDs)
        }
        pending += grouper.suggestTasks(for: store.sources, existing: store.tasks)
            .filter { !dismissedSuggestionNames.contains($0.name.lowercased()) }
            .map {
                PendingSuggestion(
                    origin: .proposed, name: $0.name,
                    sourceIDs: $0.sourceIDs.filter(sourceIDs.contains))
            }
        suggestions = pending
    }

    /// The user confirmed a suggestion: only now does it become a task.
    @discardableResult
    public func confirm(_ suggestion: PendingSuggestion) -> WorkTask? {
        guard let store else { return nil }
        let taskID: TaskID
        switch suggestion.origin {
        case .unconfirmedTask(let id):
            store.confirmTask(id)
            taskID = id
        case .proposed:
            let task = store.addTask(name: suggestion.name, confirmed: true)
            suggestion.sourceIDs.forEach { store.assign($0, to: task.id) }
            taskID = task.id
        }
        storeChanged()
        return store.task(taskID)
    }

    public func dismiss(_ suggestion: PendingSuggestion) {
        switch suggestion.origin {
        case .unconfirmedTask(let id): store?.removeTask(id)
        case .proposed: dismissedSuggestionNames.insert(suggestion.name.lowercased())
        }
        storeChanged()
    }

    @discardableResult
    public func createTask(named name: String) -> WorkTask? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let store, !trimmed.isEmpty else { return nil }
        let task = store.addTask(name: String(trimmed.prefix(60)), confirmed: true)
        storeChanged()
        return store.task(task.id)
    }

    public func renameTask(_ id: TaskID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store?.updateTask(id) { $0.name = String(trimmed.prefix(60)) }
    }

    public func deleteTask(_ id: TaskID) {
        store?.removeTask(id)
        storeChanged()
    }

    public func setMembership(of sourceID: SourceID, in taskID: TaskID, isMember: Bool) {
        guard let store else { return }
        if isMember { store.assign(sourceID, to: taskID) } else { store.unassign(sourceID, from: taskID) }
        storeChanged()
    }

    // MARK: Sources

    public func setAlias(_ alias: String, for sourceID: SourceID) {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store?.updateSource(sourceID) { $0.alias = String(trimmed.prefix(60)) }
        refreshSuggestions()
    }

    /// Takes a source off the Map. Its window is not offered again this session unless the
    /// user restores removed windows.
    public func removeSource(_ sourceID: SourceID) {
        guard let store, let source = store.source(sourceID) else { return }
        if let binding = source.binding { ignoredWindowIDs.insert(binding.windowID) }
        if store.privacy.isExcluded(source) {
            ignoredExcludedApps.insert(
                WindowReconciler.appKey(bundleID: source.bundleID, appName: source.appName))
        }
        consumers.removeValue(forKey: sourceID)?.cancel()
        store.removeSource(sourceID)
        frames.purge(sourceID: sourceID)
        storeChanged()
    }

    public var removedCount: Int { ignoredWindowIDs.count + ignoredExcludedApps.count }

    public func restoreRemoved() {
        ignoredWindowIDs.removeAll()
        ignoredExcludedApps.removeAll()
    }

    /// Per-source consent to draw pixels. In Curated mode the window must also be picked.
    public func allowPixels(for sourceID: SourceID) {
        store?.setPixelConsent(.pixelsAllowed, for: sourceID)
        storeChanged()
    }

    public func revokePixels(for sourceID: SourceID) {
        guard let store else { return }
        // The store stops the stream and purges every image holder for this source.
        store.setPixelConsent(.aliasOnly, for: sourceID)
        if let binding = store.source(sourceID)?.binding {
            capture.forgetPick(windowID: binding.windowID)
        }
        consumers.removeValue(forKey: sourceID)?.cancel()
        frames.purge(sourceID: sourceID)
        storeChanged()
    }

    // MARK: Capture

    /// Curated mode: the system picker. Choosing a window there is the user's consent to
    /// show that window, so its source is marked as pixels allowed.
    @discardableResult
    public func pickWindow() async -> SourceID? {
        guard !isPicking else { return nil }
        notice = nil
        guard let store else { return nil }
        do {
            guard let window = try await capture.pickWindow() else { return nil }
            ignoredWindowIDs.remove(window.binding.windowID)
            let existing = store.sources.first {
                $0.binding?.windowID == window.binding.windowID
                    && $0.binding?.processID == window.binding.processID
            }
            let sourceID: SourceID
            if let existing {
                sourceID = existing.id
            } else {
                let plan = ReconciliationPlan(newWindows: [window])
                guard let created = WindowReconciler.apply(plan, to: store).first else { return nil }
                sourceID = created.id
            }
            if capture.streamStates[sourceID] != nil {
                capture.stopCapture(of: sourceID)
                consumers.removeValue(forKey: sourceID)?.cancel()
            }
            if let title = window.title {
                store.updateSource(sourceID) { $0.windowTitle = title }
            }
            store.setPixelConsent(.pixelsAllowed, for: sourceID)
            notice = nil
            storeChanged()
            return sourceID
        } catch {
            notice = MapCaptureController.describe(error)
            return nil
        }
    }

    public var isPicking: Bool { capture.isPicking }

    public func cancelPicking() { capture.cancelPicking() }

    /// Full Map. Call only from the explicit, explained control.
    public func enableFullMap() async {
        let result = await capture.requestFullMapAccess()
        guard result != .notDetermined else { return }
        if result == .authorized {
            store?.privacy.captureMode = .fullMap
            notice = nil
        } else {
            store?.privacy.captureMode = .curated
            for source in store?.sources ?? [] where source.pixelConsent == .pixelsAllowed && !capture.hasPicked(source) {
                revokePixels(for: source.id)
            }
            notice = "Screen Recording was not granted. Use Add a window for private sharing. "
                + "You can grant it in System Settings › Privacy & Security › "
                + "Screen & System Audio Recording."
        }
        storeChanged()
    }

    public func useCuratedMode() {
        capture.useCuratedMode()
        store?.privacy.captureMode = .curated
        storeChanged()
    }

    public func resumeCapture() {
        capture.resumeCapture()
        storeChanged()
    }

    public func showSources() {
        store?.sourcesHidden = false
    }

    /// Starts a stream for each source that may be captured and has none, and ends the
    /// stream and drops the picture of each source that may not.
    public func syncCapture() {
        guard let store else { return }
        // The saved policy never switches Full Map on by itself.
        if store.privacy.captureMode != capture.mode { store.privacy.captureMode = capture.mode }

        var wanted = Set<SourceID>()
        for source in store.sources where capture.refusal(for: source) == nil {
            wanted.insert(source.id)
        }
        for (sourceID, task) in consumers where !wanted.contains(sourceID) {
            task.cancel()
            consumers.removeValue(forKey: sourceID)
            capture.stopCapture(of: sourceID)
        }
        for sourceID in frames.sourceIDs where !mayHoldPicture(of: sourceID) {
            frames.purge(sourceID: sourceID)
        }
        for source in store.sources where wanted.contains(source.id) && consumers[source.id] == nil {
            if case .failed = capture.streamStates[source.id] { continue }
            let sourceID = source.id
            let stream = capture.thumbnails(for: source)
            consumers[sourceID] = Task { [weak self] in
                for await frame in stream {
                    guard !Task.isCancelled else { return }
                    self?.accept(frame)
                }
                guard !Task.isCancelled else { return }
                self?.consumers.removeValue(forKey: sourceID)
                if case .failed = self?.capture.streamStates[sourceID] {
                    self?.frames.purge(sourceID: sourceID)
                }
            }
        }
    }

    /// Forgets earlier stream failures so the next sync tries them again.
    public func retryFailedStreams(only requested: SourceID? = nil) {
        for (sourceID, state) in capture.streamStates {
            if let requested, requested != sourceID { continue }
            if case .failed = state { capture.stopCapture(of: sourceID) }
        }
        syncCapture()
    }

    /// Starts a running stream again, for new settings or a window with a new shape. The
    /// picture on show stays until the next one arrives.
    public func restartStream(of sourceID: SourceID) {
        guard let consumer = consumers.removeValue(forKey: sourceID) else { return }
        consumer.cancel()
        capture.stopCapture(of: sourceID)
        syncCapture()
    }

    private func mayHoldPicture(of sourceID: SourceID) -> Bool {
        guard let store, let source = store.source(sourceID) else { return false }
        return capture.refusal(for: source) == nil
    }

    /// The only way a frame gets into the cache. Checked again here because a frame can
    /// already be in flight when consent is withdrawn or capture is stopped.
    func accept(_ frame: ThumbnailFrame) {
        guard !capture.isStopped, mayHoldPicture(of: frame.sourceID) else { return }
        if frames.store(frame) { accepted(frame) }
    }

    // MARK: What a tile may draw

    /// The picture to draw for a source, or nil. Nil whenever sources are hidden, the app
    /// is excluded or the user has not allowed this source's pixels.
    public func thumbnail(for source: Source) -> ThumbnailFrame? {
        mayDraw(source) ? frames.frame(for: source.id) : nil
    }

    /// The size of the picture `thumbnail(for:)` gives, or nil when it gives none. A view that
    /// needs only this is not drawn again for every new picture.
    public func pictureSize(for source: Source) -> CGSize? {
        mayDraw(source) ? frames.size(for: source.id) : nil
    }

    private func mayDraw(_ source: Source) -> Bool {
        guard let store else { return false }
        return !store.sourcesHidden && store.privacy.mayShowPixels(of: source)
    }

    public func freshness(for source: Source, now: Date) -> FrameFreshness {
        // Asked again as time passes. Not told about every new picture.
        guard mayDraw(source), let frame = frames.latest(for: source.id) else { return .noPicture }
        return freshnessRule.evaluate(
            frameAt: frame.capturedAt, lastSignalAt: capture.lastSignal(for: source.id),
            streamSuspended: capture.isSuspended(source.id) || !capture.isStreaming(source.id),
            availability: source.availability, now: now)
    }

    public func stateLine(for source: Source, now: Date) -> SourceStateLine {
        guard let store else { return SourceStateLine(text: "Unavailable", symbolName: "questionmark") }
        var failure: String?
        if case .failed(let reason) = capture.streamStates[source.id] { failure = reason }
        return SourceStateLine.make(
            for: source, policy: store.privacy, refusal: capture.refusal(for: source),
            freshness: freshness(for: source, now: now), sourcesHidden: store.sourcesHidden,
            covered: isCovered(source), failure: failure)
    }

    /// The window's own title, only when the policy allows it. Untrusted: display only.
    public func visibleTitle(of source: Source) -> String? {
        guard let store, store.privacy.mayShowWindowTitle(of: source),
              let title = source.windowTitle, !title.isEmpty else { return nil }
        return title.displayText(maxLength: 80)
    }

    // MARK: Search

    /// Search looks only at what the tile shows: callsign, alias, app name, and the title
    /// when titles are shown. The text typed here filters the Map and does nothing else.
    public func matchesSearch(_ source: Source) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty, let store else { return true }
        var haystack = [
            source.callsign.rawValue, store.privacy.displayName(for: source), source.appName,
        ]
        if let title = visibleTitle(of: source) { haystack.append(title) }
        return haystack.contains { $0.lowercased().contains(query) }
    }

    public var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var matchCount: Int {
        store?.sources.filter(matchesSearch).count ?? 0
    }

    // MARK: Commands

    /// A click on a tile or a task header. The command is built from the callsign that
    /// Skybridge issued and from nothing else.
    @discardableResult
    public func activate(_ callsign: Callsign, control: String = "map.tile") async -> CommandFeedback? {
        await store?.perform(.go(callsign), origin: .chrome(control: control))
    }
}
