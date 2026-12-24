import Foundation
import Observation

/// What the features plug in. Every slot is optional so the shell runs, with honest
/// "not available" states, before a feature is installed.
@MainActor
public final class WorkspaceServices {
    public var discovery: (any WindowDiscovering)?
    public var capture: (any CaptureControlling)?
    public var grouping: (any TaskGroupSuggesting)?
    public var excerpts: (any ExcerptCapturing)?
    public var activator: (any WindowActivating)?
    public var focusEvidence: (any FocusEvidenceProviding)?
    public var status: (any StatusControlling)?
    public var imageHolders: [any EphemeralImageHolding] = []
    public var persistence: (any WorkspacePersisting)?
    public init() {}
}

public enum CommandFeedback: Hashable, Sendable {
    case done(String)
    case needsAttention(String)
    case refused(String)

    public var text: String {
        switch self {
        case .done(let text), .needsAttention(let text), .refused(let text): return text
        }
    }
}

/// The shared workspace state that all three views read and the one place commands land.
@MainActor
@Observable
public final class WorkspaceStore {
    public private(set) var tasks: [WorkTask] = []
    public private(set) var sources: [Source] = []
    public private(set) var excerpts: [Excerpt] = []
    public private(set) var callsigns = CallsignAllocator()
    public var privacy: PrivacyPolicy = .default
    public var selectedView: WorkspaceView = .map
    public var currentTaskID: TaskID? {
        didSet {
            guard oldValue != currentTaskID else { return }
            // A comparison from the previous task must never follow us into Work.
            comparedSourceIDs = []
            enlargedSourceID = nil
            if status != nil {
                status = nil
                services.status?.setIntendedTarget(nil)
            }
        }
    }
    /// Sources placed side by side in Compare, in order.
    public var comparedSourceIDs: [SourceID] = []
    public var enlargedSourceID: SourceID?
    /// True after "hide sources": lenses and thumbnails are not drawn until shown again.
    public var sourcesHidden = false
    /// The status strip. Nil means no target has been chosen. Written by the Navigation
    /// feature's status controller; everything else only reads it.
    public var status: StatusState?
    public private(set) var persistenceWarning: String?
    @ObservationIgnored private var protectsUnreadableFile = false
    public private(set) var lastFeedback: CommandFeedback?

    @ObservationIgnored public let services: WorkspaceServices
    @ObservationIgnored private var viewHistory: [WorkspaceView] = []

    public init(services: WorkspaceServices? = nil) {
        self.services = services ?? WorkspaceServices()
    }

    // MARK: Lookup

    public var currentTask: WorkTask? {
        tasks.first { $0.id == currentTaskID }
    }

    public func source(_ id: SourceID) -> Source? { sources.first { $0.id == id } }
    public func task(_ id: TaskID) -> WorkTask? { tasks.first { $0.id == id } }
    public func source(for callsign: Callsign) -> Source? {
        sources.first { $0.callsign == callsign }
    }
    public func task(for callsign: Callsign) -> WorkTask? {
        tasks.first { $0.callsign == callsign }
    }
    public func sources(in task: WorkTask) -> [Source] {
        task.sourceIDs.compactMap(source)
    }
    public func tasks(containing sourceID: SourceID) -> [WorkTask] {
        tasks.filter { $0.sourceIDs.contains(sourceID) }
    }
    public func excerpts(for sourceID: SourceID) -> [Excerpt] {
        excerpts.filter { $0.sourceID == sourceID }
    }

    // MARK: Tasks and sources

    @discardableResult
    public func addTask(name: String, confirmed: Bool = true) -> WorkTask {
        let task = WorkTask(
            callsign: callsigns.allocate(.task, hint: name), name: name, isConfirmed: confirmed)
        tasks.append(task)
        if currentTaskID == nil { currentTaskID = task.id }
        return task
    }

    /// Adds a source for a discovered window. The alias defaults to the app name, never
    /// the window title, and excluded apps come in as `.excluded` with no title kept.
    @discardableResult
    public func addSource(
        from window: DiscoveredWindow, alias: String? = nil, in taskID: TaskID? = nil
    ) -> Source {
        let excluded = privacy.isExcluded(bundleID: window.bundleID)
        let label = alias ?? window.appName
        let availability: SourceAvailability
        if excluded {
            availability = .excluded
        } else if window.isMinimized == true {
            availability = .paused
        } else if window.isOnScreen == false {
            availability = .notOnScreen
        } else {
            availability = .nameOnly
        }
        let source = Source(
            callsign: callsigns.allocate(
                .source, hint: label, prefix: taskID.flatMap(task)?.callsign),
            alias: label, appName: window.appName, bundleID: window.bundleID,
            windowTitle: excluded ? nil : window.title, availability: availability,
            binding: excluded ? nil : window.binding)
        sources.append(source)
        if let taskID { assign(source.id, to: taskID) }
        return source
    }

    @discardableResult
    public func addLinkSource(alias: String, appName: String, in taskID: TaskID? = nil) -> Source {
        let source = Source(
            callsign: callsigns.allocate(
                .source, hint: alias, prefix: taskID.flatMap(task)?.callsign),
            alias: alias, kind: .link, appName: appName, availability: .nameOnly)
        sources.append(source)
        if let taskID { assign(source.id, to: taskID) }
        return source
    }

    public func assign(_ sourceID: SourceID, to taskID: TaskID) {
        updateTask(taskID) { task in
            if !task.sourceIDs.contains(sourceID) { task.sourceIDs.append(sourceID) }
        }
    }

    public func unassign(_ sourceID: SourceID, from taskID: TaskID) {
        updateTask(taskID) { task in
            task.sourceIDs.removeAll { $0 == sourceID }
            if task.targetSourceID == sourceID { task.targetSourceID = nil }
        }
    }

    public func updateTask(_ id: TaskID, _ change: (inout WorkTask) -> Void) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        change(&tasks[index])
    }

    public func updateSource(_ id: SourceID, _ change: (inout Source) -> Void) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        change(&sources[index])
    }

    public func confirmTask(_ id: TaskID) {
        updateTask(id) { $0.isConfirmed = true }
    }

    /// Removes a source. Its callsign is retired, not freed, and its imagery is purged.
    public func removeSource(_ id: SourceID) {
        guard let source = source(id) else { return }
        callsigns.retire(source.callsign)
        services.capture?.stopCapture(of: id)
        services.imageHolders.forEach { $0.purge(sourceID: id) }
        sources.removeAll { $0.id == id }
        excerpts.removeAll { $0.sourceID == id }
        comparedSourceIDs.removeAll { $0 == id }
        if enlargedSourceID == id { enlargedSourceID = nil }
        for index in tasks.indices {
            tasks[index].sourceIDs.removeAll { $0 == id }
            if tasks[index].targetSourceID == id { tasks[index].targetSourceID = nil }
        }
        if status?.target.sourceID == id {
            status = nil
            services.status?.setIntendedTarget(nil)
        }
    }

    public func removeTask(_ id: TaskID) {
        guard let task = task(id) else { return }
        callsigns.retire(task.callsign)
        tasks.removeAll { $0.id == id }
        if currentTaskID == id { currentTaskID = tasks.first?.id }
    }

    public func addExcerpt(_ excerpt: Excerpt) {
        excerpts.append(excerpt)
    }

    public func updateExcerpt(_ id: ExcerptID, _ change: (inout Excerpt) -> Void) {
        guard let index = excerpts.firstIndex(where: { $0.id == id }) else { return }
        change(&excerpts[index])
    }

    public func removeExcerpt(_ id: ExcerptID) {
        excerpts.removeAll { $0.id == id }
    }

    /// Sets the pixel consent for a source. Excluded sources can never be opted in.
    public func setPixelConsent(_ consent: PixelConsent, for id: SourceID) {
        guard let source = source(id) else { return }
        if consent == .pixelsAllowed, privacy.isExcluded(source) { return }
        updateSource(id) { $0.pixelConsent = consent }
        if consent == .aliasOnly {
            services.capture?.stopCapture(of: id)
            services.imageHolders.forEach { $0.purge(sourceID: id) }
        }
    }

    // MARK: Commands

    /// Typed text from Skybridge's own command field.
    @discardableResult
    public func submit(_ input: CommandFieldText) async -> CommandFeedback {
        switch CommandParser.parse(input) {
        case .success(let command):
            return await perform(command, origin: .commandField)
        case .failure(let error):
            return record(.refused(error.displayText))
        }
    }

    /// The single entry point for every command. Refuses anything that originates from
    /// content displayed inside a source.
    @discardableResult
    public func perform(_ command: Command, origin: CommandOrigin) async -> CommandFeedback {
        switch CommandGate.authorize(command, origin: origin) {
        case .failure:
            return record(.refused("Source content cannot issue commands"))
        case .success(let authorized):
            return record(await execute(authorized))
        }
    }

    private func record(_ feedback: CommandFeedback) -> CommandFeedback {
        lastFeedback = feedback
        return feedback
    }

    private func show(_ view: WorkspaceView) {
        guard view != selectedView else { return }
        viewHistory.append(selectedView)
        if viewHistory.count > 32 { viewHistory.removeFirst() }
        selectedView = view
    }

    private func execute(_ authorized: AuthorizedCommand) async -> CommandFeedback {
        switch authorized.command {
        case .show(let view):
            show(view)
            return .done(view.title)

        case .back:
            guard let previous = viewHistory.popLast() else { return .done(selectedView.title) }
            selectedView = previous
            return .done(previous.title)

        case .go(let callsign):
            if let task = task(for: callsign) {
                currentTaskID = task.id
                show(.work)
                return .done("\(callsign) · \(task.name)")
            }
            guard let source = source(for: callsign) else {
                return .refused("No task or source has callsign \(callsign)")
            }
            guard let activator = services.activator else {
                return .needsAttention("\(callsign): bring \(source.alias) forward by hand")
            }
            switch await activator.activate(source, authorizedBy: authorized) {
            case .activated:
                return .done("\(callsign) · \(source.alias) is in front")
            case .requestedUnconfirmed:
                return .needsAttention("\(callsign) requested; not confirmed in front")
            case .manualRevealNeeded(let reason):
                return .needsAttention("\(callsign): reveal by hand. \(reason)")
            case .sourceUnavailable:
                return .needsAttention("\(callsign) is not available")
            }

        case .compare(let requested):
            var found: [SourceID] = []
            var missing: [Callsign] = []
            for callsign in requested {
                if let source = source(for: callsign) {
                    if !found.contains(source.id) { found.append(source.id) }
                } else {
                    missing.append(callsign)
                }
            }
            guard !found.isEmpty else {
                return .refused("No source has callsign "
                    + missing.map(\.rawValue).joined(separator: ", "))
            }
            comparedSourceIDs = found
            enlargedSourceID = nil
            show(.compare)
            if missing.isEmpty { return .done("Comparing \(found.count)") }
            return .needsAttention("Comparing \(found.count); not found: "
                + missing.map(\.rawValue).joined(separator: ", "))

        case .enlarge(let callsign):
            guard let source = source(for: callsign) else {
                return .refused("No source has callsign \(callsign)")
            }
            if !comparedSourceIDs.contains(source.id) { comparedSourceIDs.append(source.id) }
            enlargedSourceID = source.id
            show(.compare)
            return .done("Enlarged \(callsign)")

        case .setTarget(let callsign):
            guard let source = source(for: callsign) else {
                return .refused("No source has callsign \(callsign)")
            }
            guard !privacy.isExcluded(source) else {
                return .refused("\(callsign) is excluded")
            }
            if let taskID = currentTaskID {
                updateTask(taskID) { $0.targetSourceID = source.id }
            }
            let target = TargetDescriptor(
                sourceID: source.id, appName: source.appName, alias: source.alias)
            // Choosing a target never implies focus. The Navigation feature may upgrade
            // this after a real check.
            status = .intendedTargetFocusUnknown(target: target, note: nil)
            services.status?.setIntendedTarget(target)
            return .done("Intended target: \(callsign) · focus unknown")

        case .recheckTarget:
            guard status != nil else { return .refused("No target to recheck") }
            guard let controller = services.status else {
                return .needsAttention("Focus cannot be checked; look before acting")
            }
            await controller.recheck()
            return .done(status?.heading ?? "Rechecked")

        case .hideSources:
            sourcesHidden = true
            enlargedSourceID = nil
            return .done("Sources hidden; capture still running")

        case .stopCapture:
            stopCaptureAndPurge()
            return .done("Skybridge capture stopped; imagery cleared")
        }
    }

    /// Ends every stream and clears every cached frame. Also called on lock and revocation.
    public func stopCaptureAndPurge() {
        services.capture?.stopAllCapture()
        // A later group preview must never revive a previously stopped group.
        for i in sources.indices where sources[i].pixelConsent == .pixelsAllowed {
            sources[i].pixelConsent = .aliasOnly
        }
        services.imageHolders.forEach { $0.purgeAll() }
        sourcesHidden = true
        enlargedSourceID = nil
    }

    // MARK: Snapshot

    /// False where windows are found again on every launch, as in the desktop. The list of
    /// discovered windows is then neither written to disk nor read back, so the saved file
    /// holds no record of which apps and windows were open.
    public var persistsSources = true

    public func snapshot() -> WorkspaceSnapshot {
        WorkspaceSnapshot(
            tasks: tasks, sources: !persistsSources ? [] : sources.map { source in
                var saved = source
                saved.savedTitleKey = privacy.isExcluded(source) ? nil : source.titleKey
                saved.windowTitle = nil
                saved.binding = nil
                saved.pixelConsent = .aliasOnly
                return saved
            }, excerpts: excerpts.map { excerpt in
                var saved = excerpt
                saved.text = nil
                return saved
            }, callsigns: persistsSources ? callsigns : CallsignAllocator(reserving: tasks.map(\.callsign)),
            privacy: privacy, currentTaskID: currentTaskID)
    }

    /// Restores saved state. Sources come back unbound, so anything that had a live window
    /// is marked disconnected until it is reconnected, and the status strip starts empty.
    public func restore(_ snapshot: WorkspaceSnapshot) {
        tasks = snapshot.tasks
        sources = (persistsSources ? snapshot.sources : []).map { saved in
            var source = saved
            // Older files included raw titles and previous session consent.
            source.savedTitleKey = snapshot.privacy.isExcluded(saved) ? nil : saved.titleKey
            source.windowTitle = nil
            source.pixelConsent = .aliasOnly
            source.binding = nil
            switch source.availability {
            case .available, .notOnScreen, .paused:
                source.availability = .disconnected
            case .nameOnly where source.kind == .window:
                source.availability = .disconnected
            default:
                break
            }
            return source
        }
        excerpts = snapshot.excerpts.map { var item = $0; item.text = nil; return item }
        // Keep every callsign ever issued, and make sure the ones in use are reserved
        // even if the saved allocator was damaged.
        var allocator = persistsSources ? snapshot.callsigns : CallsignAllocator()
        for callsign in snapshot.tasks.map(\.callsign) + sources.map(\.callsign) {
            allocator.retire(callsign)
        }
        callsigns = allocator
        privacy = snapshot.privacy
        currentTaskID = snapshot.currentTaskID ?? snapshot.tasks.first?.id
        comparedSourceIDs = []
        enlargedSourceID = nil
        status = nil
    }

    public func save() throws {
        guard !protectsUnreadableFile else { throw WorkspaceFileError.protectedOriginal }
        do {
            try services.persistence?.save(snapshot())
            persistenceWarning = nil
        } catch {
            persistenceWarning = "Workspace changes could not be saved. Check disk space and file access."
            throw error
        }
    }

    public func loadSaved() throws {
        do {
            if let snapshot = try services.persistence?.load() {
                guard snapshot.version == WorkspaceSnapshot.currentVersion else {
                    throw WorkspaceFileError.unsupportedVersion
                }
                restore(snapshot)
            }
            protectsUnreadableFile = false
            persistenceWarning = nil
        } catch {
            protectsUnreadableFile = true
            persistenceWarning = "Saved workspace unreadable. This session is temporary. The original file is protected."
            throw error
        }
    }
}
