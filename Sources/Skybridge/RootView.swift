import AppKit
import SkybridgeCore
import SkybridgeMap
import SwiftUI

struct RootView: View {
    let store: WorkspaceStore
    var tiles = WatchTiles.shared
    @State private var session = DesktopSession.shared
    /// Shared with the Stack, where the person can drag windows into another order.
    private var order: [String] {
        get { session.order }
        nonmutating set { session.order = newValue }
    }
    @State private var focus = false
    @State private var showPermissions = false
    @State private var access = DesktopAccess.check()
    @State private var picking = false
    @State private var busy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var preferredScope = DesktopAccess.Scope.screen
    @State private var outlines = OutlineMap(desktop: .zero)
    @State private var stacked = false
    @State private var opening: UUID?
    @State private var selection = WindowGroupSelection()
    @State private var shelf = false
    @State private var auto = AutoPreview()
    @State private var skippedSetup = false
    /// True for the first moments after launch, before the window list has been read.
    @State private var starting = true
    @State private var watch = WindowWatch()
    private var needsSetup: Bool {
        !access.screenRecording && !skippedSetup && shared.isEmpty
    }
    private var processes: Set<Int32> { Set(apps.map(\.processIdentifier)) }
    private var browsing: Bool { live.isEmpty || shelf }
    private var selected: [Source] { selection.resolve(in: store.sources, privacy: store.privacy) }
    @State private var apps: [NSRunningApplication] = []

    private var map: MapModel { MapFeature.model(for: store)! }
    @State private var group: [SourceID]?
    /// The saved workspace `group` came from.
    @State private var workspace: UUID?
    /// A workspace waiting for the person to start its previews.
    @State private var recalling: UUID?
    @State private var editor: WorkspaceEdit?
    @State private var reopening: Reopening?
    /// A browser is moving a tab in or out of the split.
    @State private var movingTab = false
    private var live: [Source] {
        guard let group else { return shared }
        return shared.filter { group.contains($0.id) }
    }
    private var ordered: [Source] {
        ids.compactMap { id in live.first { $0.id.description == id } }
    }
    private var shared: [Source] {
        guard !map.capture.isStopped else { return [] }
        return store.sources.filter { $0.binding != nil && $0.pixelConsent == .pixelsAllowed &&
            !store.privacy.isExcluded($0) && (map.capture.mode == .fullMap || map.capture.hasPicked($0)) }
    }
    private var ids: [String] {
        let current = live.map { $0.id.description }
        return order.filter(current.contains) + current.filter { !order.contains($0) }
    }
    private var visible: [String] {
        if let item = session.expanded, ids.contains(item) { return [item] }
        return ids
    }
    private var accent: Color { DesktopBackdrop.currentAccent }

    var body: some View {
        ZStack {
            if let stack = session.stackView {
                stack.ignoresSafeArea()
            } else {
            GlassDesktop()
            VStack(spacing: 12) {
                topBar
                if session.awaitingPickerFocus {
                    // Keep the controls next to the header, clear of the Dock,
                    // even if the system leaves another app active.
                    tools.layoutPriority(1)
                }
                AttentionBar(open: openSignal)
                if let message = session.issue ?? map.notice ?? store.persistenceWarning {
                    HStack {
                        Text(message)
                        Button("Dismiss") { session.issue = nil; map.notice = nil }
                    }.padding(8).background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                }
                if !needsSetup, !store.sourcesHidden, !map.capture.isStopped {
                    WatchRow(tiles: tiles, store: store, open: openWindow) { watchPart($0, replacing: $1) }
                }
                if needsSetup {
                    WelcomeAccess(skip: { skippedSetup = true })
                } else if let reopening, live.isEmpty, !shelf {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text(reopening.text).font(.title3).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if browsing && starting && access.screenRecording && !shelf {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text("Starting live previews…").font(.title3).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if browsing {
                    AppShelf(apps: apps, sources: store.sources, selection: $selection,
                             store: store, map: map, open: openWindow).disabled(busy)
                } else {
                    Text(reopening?.text ?? "Read-only previews  ·  Click a window to work in it here, or arrange the real windows to work side by side.")
                        .font(.callout).foregroundStyle(.secondary)
                    canvas
                }
                if !needsSetup {
                    BrowserTabStrip(compact: false, open: openTab) { preferredScope = .control; showPermissions = true }
                }
                if !session.awaitingPickerFocus { tools.layoutPriority(1) }
            }
            .padding(.horizontal, 26).padding(.bottom, 40).padding(.top, 26)
            .padding(session.awaitingPickerFocus ? EdgeInsets() : session.dockInsets)
            if let draft = tiles.draft {
                WatchAreaPicker(draft: draft, window: label(draft.source), cancel: tiles.cancel, watch: tiles.commit)
            }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .background(DesktopWindow())
        .buttonStyle(.plain)
        .onEscapeKey { escape() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            access = DesktopAccess.check()
            session.finishPickerActivation()
            // Coming back to Skybridge itself, for example by opening the app again, shows the grid.
            if session.silo.active && session.silo.settled { leaveStage() }
            if session.presenting { stacked = false }
            Task { await autoPreview() }
        }
        .task { await PerfBench.shared?.run(store: store, map: map) }
        .onReceive(NotificationCenter.default.publisher(for: PerfBench.request)) { note in
            PerfBench.shared?.received()
            switch note.object as? PerfBench.Request {
            case .open(let id, let stack)?:
                stacked = stack
                if let source = store.source(id) { openWindow(source) }
            case .back?:
                opening = nil
                stacked = false
                session.show()
            case .enlarge(let id)?: session.expanded = id?.description
            case .shelf(let on)?: shelf = on
            case .work(let ids)?:
                // The same as opening a workspace whose windows are all previewed already.
                group = ids
                order = (ids ?? []).map(\.description)
            case nil: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            returnToStack()
        }
        .onChange(of: store.sourcesHidden) {
            if store.sourcesHidden { session.expanded = nil }
        }
        .onChange(of: showPermissions) { access = DesktopAccess.check() }
        .task(id: live.map(\.binding)) {
            while !Task.isCancelled {
                if !live.isEmpty {
                    let next = PerfBench.time("outlines") { OutlineMap.read(live) }
                    if next != outlines { outlines = next }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .task {
            // Attention signals: look once a second unless capture is stopped or the person is
            // away. What was raised before a break is still there after it.
            var cleared = false
            while !Task.isCancelled {
                if !session.screenAway, !map.capture.isStopped {
                    cleared = false
                    PerfBench.time("attention") {
                        Attention.shared.scan(previews: shared, map: map, tabs: BrowserTabs.shared.tabs, apps: apps)
                    }
                } else {
                    Attention.shared.forgetPictures()
                    // Once is enough: nothing is gathered until capture starts again.
                    if map.capture.isStopped, !cleared { Attention.shared.clearAll(); cleared = true }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task {
            map.capture.settings = ThumbnailSettings(maxPixelSize: CGSize(width: 1280, height: 800), framesPerSecond: 10)
            var tick = 0
            var windowsChanged = false
            while !Task.isCancelled {
                // Notice a new grant quickly; list windows at the slower rate.
                DesktopAccessGuide.shared.refresh()
                let current = DesktopAccess.check()
                if current != access {
                    // A message asking for access is out of date once access arrives.
                    if (current.accessibility && !access.accessibility) || (current.screenRecording && !access.screenRecording) {
                        session.issue = nil
                        map.notice = nil
                    }
                    access = current
                }
                defer { tick += 1 }
                guard tick % 2 == 0 || windowsChanged || session.stackView != nil || session.silo.active || (current.screenRecording && shared.isEmpty && !auto.paused) else {
                    windowsChanged = await idle()
                    continue
                }
                apps = NSWorkspace.shared.runningApplications.filter {
                    $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
                        !store.privacy.isExcluded(bundleID: $0.bundleIdentifier)
                }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
                if !picking { await PerfBench.time("refresh") { await map.refresh() } }
                // Tab titles are read only while Skybridge is in use, never while away.
                if session.screenAway || NSApp.isHidden { BrowserTabs.shared.clear() }
                else { BrowserTabs.shared.afterReading = readTabIcons; PerfBench.time("tabs") { BrowserTabs.shared.refresh(apps: apps) } }
                await autoPreview()
                if tick >= 2 || !live.isEmpty { starting = false }
                windowsChanged = await idle()
            }
        }
    }

    /// The wait between passes: two seconds, cut short the moment a window opens, closes or
    /// leaves the screen, so the grid follows the desktop without a visible delay.
    private func idle() async -> Bool {
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return false }
            guard session.presenting || session.stackView != nil || session.silo.active,
                  !NSApp.isHidden, !session.screenAway, !picking else { continue }
            if await watch.changed() { return true }
        }
        return false
    }

    /// Previews are on by default: every eligible window joins without a click once
    /// Screen Recording is allowed. Never runs while hidden, stopped or mid-pick.
    private func autoPreview() async {
        guard !busy, !picking, !session.arranged, recalling == nil,
              session.presenting || session.silo.active, session.stackView == nil, !NSApp.isHidden, !session.screenAway,
              DesktopAccess.check().screenRecording else { return }
        let additions = auto.additions(in: store.sources, privacy: store.privacy, processes: processes)
        guard !additions.isEmpty else { return }
        busy = true
        defer { busy = false }
        await map.enableFullMap()
        guard map.capture.mode == .fullMap, !map.capture.isStopped, map.notice == nil,
              session.presenting || session.silo.active, !auto.paused, !session.screenAway else { return }
        // A window that changed while access was checked simply waits for the next pass.
        let windows = additions.compactMap { then in
            store.source(then.id).flatMap { now in
                now.binding == then.binding && !store.privacy.isExcluded(now) ? now : nil
            }
        }
        guard !windows.isEmpty else { return }
        for window in windows { store.setPixelConsent(.pixelsAllowed, for: window.id) }
        map.showSources()
        map.storeChanged()
    }

    private func previewSelected() {
        guard !busy, !picking else { return }
        access = DesktopAccess.check()
        guard access.screenRecording else {
            preferredScope = .screen
            showPermissions = true
            return
        }
        startPreviews(selected, workspace: recalling)
    }

    /// Previews these windows. With a workspace they become the group on show.
    private func startPreviews(_ requested: [Source], workspace opened: UUID?) {
        busy = true
        session.issue = nil
        Task {
            defer { busy = false }
            await map.enableFullMap()
            guard map.capture.mode == .fullMap, !map.capture.isStopped, map.notice == nil,
                  let windows = validatedRequest(requested) else { return }
            for window in windows { store.setPixelConsent(.pixelsAllowed, for: window.id) }
            map.showSources()
            map.storeChanged()
            if let opened {
                group = windows.map(\.id)
                workspace = opened
            }
            else if group != nil { group = (live + windows).map(\.id) }
            recalling = nil
            let first = windows.map { $0.id.description }
            order = first + ids.filter { !first.contains($0) }
            selection = WindowGroupSelection()
            session.expanded = nil
            shelf = false
        }
    }

    private func label(_ source: Source) -> String {
        WindowLabel.name(for: source, among: store.sources, policy: store.privacy, hidden: store.sourcesHidden)
    }

    private func openWindow(_ source: Source) {
        guard let binding = source.binding, let current = store.source(source.id),
              current.binding == binding, !store.privacy.isExcluded(current) else {
            session.issue = "That window is no longer available."
            return
        }
        session.issue = nil
        Attention.shared.acknowledge(source)
        if session.silo.active {
            opening = nil
            session.silo.select(current)
            PerfBench.shared?.opened(session.silo.current == binding.window ? .inFront : .unconfirmed)
            return
        }
        var refusal: String?
        if !stacked, session.silo.isTrusted {
            do {
                try work(on: current)
                PerfBench.shared?.opened(.inFront)
                return
            } catch {
                // Open it on the desktop as before, and say why.
                refusal = error.localizedDescription
            }
        }
        let request = UUID()
        opening = request
        let screen = session.window?.screen
        session.leave()
        // With Accessibility, ask the app itself to put this window in front. macOS acts
        // on that several times faster than on a request to switch apps. The request
        // below still goes out, and confirms the result either way.
        let direct = LiveSiloSystem.bringForward(current)
        if !direct, !NSApp.isActive { Foreground.bringSkybridge() }
        Task {
            // Only a request to switch apps needs Skybridge to be the active app first.
            // With Accessibility the window is brought forward directly.
            if !direct {
                for _ in 0..<24 where !NSApp.isActive {
                    try? await Task.sleep(for: .milliseconds(10))
                }
            }
            guard opening == request else { return }
            let feedback = await map.activate(source.callsign, control: "desktop.open")
            guard opening == request, !NSApp.isHidden else { return }
            opening = nil
            // Look again before calling it unconfirmed: the window may have closed. Then it
            // leaves the grid and the Stack now, not at the next pass.
            if !feedback.isConfirmed { await map.refresh() }
            let result = OpenResult(confirmed: feedback.isConfirmed,
                                    stillOpen: store.source(source.id)?.binding == binding)
            PerfBench.shared?.opened(result)
            guard opening == nil, !NSApp.isHidden else { return }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == binding.processID
            if front || stacked {
                if session.stackOn { stacked = true }
                let panel = stacked ? stackPanel(current: result == .inFront ? source.id : nil,
                                                 unconfirmed: result == .unconfirmed) : nil
                session.offerReturn(on: screen, stack: panel)
            }
            switch result {
            case .inFront: if let refusal { session.issue = refusal }
            case .closed:
                if !front && !stacked {
                    session.show()
                    session.issue = "That window has been closed."
                }
            case .unconfirmed:
                if DesktopAccess.check().accessibility {
                    session.issue = "Couldn’t verify the front window. Check the window title in " + source.appName + "."
                } else {
                    session.issue = "To open a particular window in " + source.appName + ", allow Accessibility in Permissions."
                }
            }
        }
    }

    private func stackPanel(current: SourceID?, unconfirmed: Bool = false) -> SourceStack {
        SourceStack(store: store, map: map, sources: ordered, current: current,
                    unconfirmed: unconfirmed, includesNewWindows: group == nil,
                    order: { session.order }, reorder: reorder,
                    open: openWindow, openTab: openTab, back: {
                        opening = nil
                        stacked = false
                        session.show()
                    })
    }

    /// The person dragged a window to another place in the grid or the Stack.
    private func reorder(_ windows: [String]) {
        session.order = Reorder.refill(session.order, with: windows)
    }

    /// Leaves the grid for another app: the Stack if it is on, otherwise the button back.
    private func stepBack(on screen: NSScreen?) {
        guard session.stackOn, !live.isEmpty else { session.offerReturn(on: screen); return }
        stacked = true
        session.offerReturn(on: screen, stack: stackPanel(current: frontSource()))
    }

    /// Going to another app from the grid brings back a Stack that was on. System prompts
    /// also take focus for a moment, so look again before deciding.
    private func returnToStack() {
        guard session.stackOn else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            let front = NSWorkspace.shared.frontmostApplication
            guard StackReturn.applies(
                on: session.stackOn, onGrid: session.presenting && session.stackView == nil && !session.silo.active,
                busy: picking || editor != nil || reopening != nil || opening != nil || session.arranged || session.awaitingPickerFocus
                    || session.screenAway || NSApp.isHidden || map.capture.isStopped,
                skybridgeInFront: NSApp.isActive,
                ordinaryAppInFront: front?.activationPolicy == .regular
                    && front?.processIdentifier != ProcessInfo.processInfo.processIdentifier) else { return }
            let screen = session.window?.screen
            session.leave()
            stepBack(on: screen)
        }
    }

    /// The grid's way of opening a window: the real one, alone inside Skybridge.
    private func work(on source: Source) throws {
        let silo = session.silo
        let sources = ordered.contains { $0.id == source.id } ? ordered : ordered + [source]
        let everything = group == nil
        try session.work(on: source, members: {
            (sources + guests(besides: sources)).compactMap { store.source($0.id) }.filter { $0.binding != nil && !store.privacy.isExcluded($0) }
                + (everything ? shared.filter { new in !sources.contains { $0.id == new.id } } : [])
        }) {
            // Read afresh: moving a window to this display changes its binding.
            SourceStack(store: store, map: map, sources: (sources + guests(besides: sources)).compactMap { store.source($0.id) },
                        current: sourceOnStage(silo.current), includesNewWindows: everything,
                        order: { session.order }, reorder: reorder, split: splitControls,
                        open: openWindow, openTab: openTab, back: leaveStage)
        }
    }

    /// A tab that was dragged into the split has a new window, which a saved group lacks.
    private func guests(besides sources: [Source]) -> [Source] {
        session.silo.split.windows.compactMap { sourceOnStage($0) }.compactMap { store.source($0) }
            .filter { guest in !sources.contains { $0.id == guest.id } }
    }

    /// Back to the grid, once the tabs in the split are back in their windows.
    private func leaveStage() {
        let loans = TabLoans.shared.windows
        guard session.silo.active, !loans.isEmpty else { session.show(); return }
        guard !movingTab else { return }
        movingTab = true
        session.silo.pause()
        Task {
            for window in loans { await TabLoans.shared.giveBack(window) }
            movingTab = false
            session.show()
            BrowserTabs.shared.refresh(apps: apps)
        }
    }

    /// Tabs whose windows have left the split go back to where they were.
    private func returnTabs() {
        let silo = session.silo
        let left = TabLoans.shared.windows.filter { !silo.split.contains($0) }
        guard !left.isEmpty, !movingTab else { return }
        movingTab = true
        silo.pause()
        Task {
            var stayed = false
            for window in left where !(await TabLoans.shared.giveBack(window)) { stayed = true }
            movingTab = false
            silo.resume()
            if stayed { silo.say(Self.tabStays) }
            BrowserTabs.shared.refresh(apps: apps)
        }
    }

    /// The tab goes back first, so that focus moves only once.
    private func takeOutTab(_ window: WindowBinding) {
        let silo = session.silo
        movingTab = true
        silo.pause()
        Task {
            let returned = await TabLoans.shared.giveBack(window)
            movingTab = false
            if silo.showsSplit {
                silo.unpause()
                silo.takeOut(window)
            } else {
                // It was waiting behind a window opened alone, which gets the focus back.
                silo.takeOut(window)
                silo.resume()
            }
            if !returned { silo.say(Self.tabStays) }
            BrowserTabs.shared.refresh(apps: apps)
        }
    }
    private static let tabStays = "That tab could not go back to its old window, so it keeps its own."

    /// Gives a tab its own window and lets go of that at `point` on the stage.
    private func split(with tab: BrowserTab, at point: CGPoint) {
        guard !movingTab else { return }
        movingTab = true
        opening = nil
        Attention.shared.acknowledge(tab)
        let silo = session.silo
        silo.pause()
        Task {
            var problem: String?
            do {
                let window = try await TabLoans.shared.lend(tab)
                var source: Source?
                for _ in 0..<20 where source == nil {
                    await map.refresh()
                    source = sourceOnStage(window).flatMap { store.source($0) }
                    if source == nil { try? await Task.sleep(for: .milliseconds(50)) }
                }
                silo.unpause()
                if silo.active, let source, let drop = silo.drop(of: window, at: point) { silo.split(with: source, drop) }
                else if source == nil { problem = "\(tab.appName) moved the tab, but its window could not be found." }
            } catch { problem = error.localizedDescription }
            movingTab = false
            BrowserTabs.shared.refresh(apps: apps)
            guard silo.active else { return }
            silo.resume()
            if let problem { silo.say(problem) }
            // Also a window that this one replaced, or this one if it was left out.
            returnTabs()
        }
    }

    /// Dragging a card from the switcher onto the window beside it, and keeping the result.
    private var splitControls: SplitControls {
        let silo = session.silo
        let library = WorkflowLibrary.shared
        let windows = silo.split.windows
        return SplitControls(
            members: Set(windows.compactMap { sourceOnStage($0) }), showing: silo.showsSplit,
            saved: library.holding(windows)?.name, notice: silo.notice, canAdd: silo.canAdd,
            carry: { source in
                guard let window = source.binding?.window else { return false }
                let hidden = store.sourcesHidden || map.capture.isStopped || !store.privacy.mayShowPixels(of: source)
                return silo.carry(window, title: label(source), icon: AppIcons.shared.icon(for: source, policy: store.privacy),
                                  picture: hidden ? nil : map.thumbnail(for: source)?.image, pointer: NSEvent.mouseLocation,
                                  name: { sourceOnStage($0).flatMap { store.source($0) }?.appName ?? "a window" })
            },
            drop: { source in
                guard let drop = silo.drag?.drop else { return }
                Attention.shared.acknowledge(source)
                opening = nil
                // After the drag has been cleared away: moving windows can take a moment.
                Task { silo.split(with: source, drop); returnTabs() }
            },
            cancel: silo.cancelDrag,
            carryTab: { tab in
                // Its window is not known before it has one.
                silo.carry(WindowBinding(processID: tab.processID, windowID: 0), title: String(tab.title.prefix(80)),
                           icon: TabIcons.shared.icon(for: tab) ?? AppIcons.shared.icon(processID: tab.processID, name: tab.appName),
                           picture: nil, pointer: NSEvent.mouseLocation,
                           name: { sourceOnStage($0).flatMap { store.source($0) }?.appName ?? "a window" })
            },
            dropTab: { tab in
                guard let drag = silo.drag, drag.drop != nil else { return }
                split(with: tab, at: drag.pointer)
            },
            addTab: { tab in
                guard let point = silo.nextPlace(for: WindowBinding(processID: tab.processID, windowID: 0)) else { return }
                split(with: tab, at: point)
            },
            add: { source in Attention.shared.acknowledge(source); opening = nil; silo.add(source) },
            takeOut: { source in
                guard let window = source.binding?.window, !movingTab else { return }
                if TabLoans.shared.holds(window) { takeOutTab(window) } else { silo.takeOut(window) }
            },
            save: {
                let sources = silo.split.windows.compactMap { sourceOnStage($0) }.compactMap { store.source($0) }
                guard sources.count == silo.split.count,
                      library.save(library.suggestedName, windows: sources, in: store) != nil else {
                    silo.say("The workspace was not saved because a window changed. Try again.")
                    return
                }
                // A saved tab keeps its window, or the workspace could not find it again.
                silo.split.windows.forEach(TabLoans.shared.keep)
            })
    }

    /// The switcher marks this window. With an empty stage it marks nothing.
    private func sourceOnStage(_ binding: WindowBinding?) -> SourceID? {
        binding.flatMap { binding in store.sources.first { $0.binding?.window == binding }?.id }
    }

    /// One click selects the tab and brings its window forward. From the grid Skybridge
    /// steps back and leaves its return control; in Stack the switcher stays where it is.
    /// One click on a signal opens what raised it: the window, the tab, or the app's
    /// first previewed window for a Dock badge.
    private func openSignal(_ signal: AttentionSignal) {
        if let source = shared.first(where: { Attention.key($0) == signal.key })
            ?? shared.first(where: { signal.window != nil && $0.binding?.windowID == signal.window })
            ?? shared.first(where: { $0.binding.map { Attention.key(app: $0.processID) } == signal.key }) {
            openWindow(source)
        } else if let tab = BrowserTabs.shared.tabs.first(where: { Attention.key($0) == signal.key }) {
            openTab(tab)
        } else if let pid = Attention.shared.owner(of: signal),
                  let app = NSRunningApplication(processIdentifier: pid) {
            // No previewed window to raise, or a question that is a window of its own: bring
            // the app forward and step back.
            let screen = session.window?.screen
            Attention.shared.acknowledge(key: signal.key)
            session.leave()
            NSApp.yieldActivation(to: app)
            app.activate()
            stepBack(on: screen)
        } else {
            Attention.shared.acknowledge(key: signal.key)
        }
    }

    private func openTab(_ tab: BrowserTab) {
        Attention.shared.acknowledge(tab)
        session.issue = nil
        let screen = session.window?.screen
        let inside = session.silo.active
        let inStack = session.stackView != nil
        guard BrowserTabs.shared.activate(tab) else {
            session.issue = "Couldn’t switch to that tab. It may have closed or moved."
            BrowserTabs.shared.refresh(apps: apps)
            return
        }
        // This also calls off a window that is still on its way to the front.
        let request = UUID()
        opening = request
        if !inside && !inStack { session.leave() }
        Task {
            let arrived = await Foreground.arrives(
                wanted: { opening == request && !NSApp.isHidden && (!inside || session.silo.active) },
                isFront: { NSWorkspace.shared.frontmostApplication?.processIdentifier == tab.processID },
                again: { NSRunningApplication(processIdentifier: tab.processID).map(Foreground.bring) })
            BrowserTabs.shared.refresh(apps: apps)
            // The window list trails the switch by a moment, and the Stack is marked from it.
            if arrived, !inside { try? await Task.sleep(for: .milliseconds(150)) }
            guard opening == request else { return }
            opening = nil
            guard !NSApp.isHidden else { return }
            // The switcher follows the front window by itself. The Stack is marked afresh.
            if inside {
                guard session.silo.active else { return }
            } else if inStack, stacked, session.stackView != nil {
                session.offerReturn(on: screen, stack: stackPanel(current: frontSource()))
            } else if !inStack {
                stepBack(on: screen)
            }
            if !arrived { session.issue = "The tab is selected, but " + tab.appName + " did not come to the front." }
        }
    }

    /// Websites' icons for the tab lists, cut from pictures of the browser windows shown here.
    private func readTabIcons() {
        guard !store.sourcesHidden, !map.capture.isStopped, !session.screenAway else { TabIcons.shared.clear(); return }
        let browsers = BrowserTabs.shared.strips
        // Only Chrome's own layout is known.
        let chrome = Set(apps.filter { $0.bundleIdentifier?.hasPrefix("com.google.Chrome") == true }.map(\.processIdentifier))
        let strips = browsers.filter { chrome.contains($0.processID) }
        guard !strips.isEmpty else { return }
        let tabs = BrowserTabs.shared.tabs
        let sources = store.sources.filter { $0.binding != nil && store.privacy.mayShowPixels(of: $0) }
        let capture = map.capture
        Task {
            await TabIcons.shared.look(
                tabs: tabs, strips: strips, sources: sources, windows: LiveSiloSystem().neighbors(),
                picture: { try? await capture.captureStill(of: $0).image },
                reread: {
                    var all: [BrowserTab] = []
                    for pid in Set(strips.map(\.processID)) {
                        all += await BrowserTabs.readAgain((pid, tabs.first { $0.processID == pid }?.appName ?? ""))
                    }
                    return all
                })
        }
    }

    private func frontSource() -> SourceID? {
        let system = LiveSiloSystem()
        return sourceOnStage(SiloStep.top(system.rows(), frontPID: system.frontPID))
    }

    private func validatedRequest(_ requested: [Source]) -> [Source]? {
        let current = requested.compactMap { store.source($0.id) }
        guard current.count == requested.count, zip(current, requested).allSatisfy({ now, then in
            now.binding != nil && now.binding == then.binding && !store.privacy.isExcluded(now)
        }) else {
            session.issue = "The window group changed. Select it again."
            return nil
        }
        return current
    }

    private func escape() {
        if session.stackView != nil { stacked = false; session.show() }
        else if tiles.draft != nil { tiles.cancel() }
        else if showPermissions || session.showsSettings { showPermissions = false; session.showsSettings = false }
        else if picking { map.cancelPicking() }
        else if session.expanded != nil { session.expanded = nil }
        else if session.arranged { session.restore() }
        else { session.exit() }
    }

    /// Opens the picture of a window on which the person draws a box around a part of it.
    private func watchPart(_ source: Source, replacing tile: UUID? = nil) {
        session.issue = nil
        Task { if let problem = await tiles.choose(on: source, replacing: tile) { session.issue = problem } }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            SkybridgeLogo(size: 36)
            Text("Skybridge").font(.system(size: 19, weight: .semibold)).fixedSize()
            if !needsSetup {
                WorkspaceBar(store: store, active: group == nil ? nil : workspace, showsAll: group == nil,
                             accent: accent,
                             create: { editor = WorkspaceEdit(chosen: browsing ? selected : []) },
                             open: openWorkspace, edit: editWorkspace,
                             remove: { entry in
                                 WorkflowLibrary.shared.remove(entry.id)
                                 if [workspace, recalling, reopening?.workspace].contains(entry.id) { showAll() }
                             }, showAll: showAll)
                    .padding(.leading, 10).layoutPriority(1).disabled(busy || picking)
            }
            Spacer()
            Button { preferredScope = .screen; showPermissions.toggle() } label: {
                Label(access.screenRecording && access.accessibility ? "Permissions" : "Set up",
                      systemImage: access.screenRecording && access.accessibility ? "checkmark.shield" : "hand.raised")
                    .padding(.horizontal, 13).padding(.vertical, 9).desktopGlass(Capsule())
            }
            .fixedSize()
            .popover(isPresented: $showPermissions) {
                DesktopPermissions(preferred: preferredScope).buttonStyle(.automatic)
            }
            Button { session.showsSettings.toggle() } label: {
                Label("Settings", systemImage: "gearshape")
                    .padding(.horizontal, 13).padding(.vertical, 9).desktopGlass(Capsule())
            }
            .fixedSize().help("Change the color scheme (⌘,)")
            .popover(isPresented: $session.showsSettings) { SettingsPanel() }
            Divider().frame(height: 18).padding(.horizontal, 6)
            Button { session.exit() } label: {
                Label("Return to Mac", systemImage: "arrow.uturn.backward").padding(.vertical, 9)
            }.fixedSize().help("Stop capture and leave Skybridge (Esc)")
        }
        .frame(height: 48)
        .sheet(item: $editor) { edit in
            WorkspaceEditor(store: store, map: map, apps: apps, library: .shared, edit: edit, saved: openWorkspace)
        }
    }

    /// Back to every preview, whatever group was on show.
    private func showAll() {
        group = nil
        workspace = nil
        recalling = nil
        reopening = nil
        shelf = false
        session.expanded = nil
    }

    private func editWorkspace(_ entry: WorkflowLibrary.Entry) {
        editor = WorkspaceEdit(entry: entry, chosen: WorkflowLibrary.shared.resolve(entry, in: store))
    }

    /// One click shows the windows of a workspace, and only those, and opens its apps that
    /// have none. A workspace from an earlier build knows no apps, so it asks instead.
    private func openWorkspace(_ entry: WorkflowLibrary.Entry) {
        guard !entry.windows.isEmpty else { return editWorkspace(entry) }
        reopening = nil
        let missing = WorkflowLibrary.shared.appsToOpen(entry, in: store)
        if missing.isEmpty { showWorkspace(entry) } else { reopen(entry, missing) }
    }

    /// Shows what is open already, then each window as it arrives.
    private func reopen(_ entry: WorkflowLibrary.Entry, _ apps: [WorkflowLibrary.App]) {
        let library = WorkflowLibrary.shared
        let work = Reopening(workspace: entry.id, apps: apps)
        let previews = access.screenRecording && !auto.paused
        session.expanded = nil
        session.issue = nil
        focus = false
        selection = WindowGroupSelection()
        recalling = nil
        if previews {
            group = []
            order = []
            workspace = entry.id
            shelf = false
        }
        reopening = work
        let requests = apps.map { app in (app.bundleID, Task { await AppOpener.open(app.bundleID) }) }
        Task {
            var failed = Set<String>()
            Task {
                for (id, request) in requests where !(await request.value) { failed.insert(id) }
            }
            if previews { await map.enableFullMap() }
            let start = Date()
            var changed = start
            var seen = Set<SourceID>()
            var raised = Set<String>()
            while true {
                guard reopening?.id == work.id, !NSApp.isHidden, !session.screenAway,
                      !previews || !map.capture.isStopped else {
                    if reopening?.id == work.id { reopening = nil }
                    return
                }
                let windows = library.resolve(entry, in: store)
                let new = windows.filter { seen.insert($0.id).inserted }
                if !new.isEmpty {
                    changed = Date()
                    if previews {
                        // Choosing the workspace is the person's yes to showing its windows.
                        for window in new { store.setPixelConsent(.pixelsAllowed, for: window.id) }
                        map.showSources()
                        map.storeChanged()
                    }
                }
                if previews {
                    group = windows.map(\.id)
                    order += new.map { $0.id.description }.filter { !order.contains($0) }
                }
                keepGrid(over: apps, raised: &raised, new: !new.isEmpty)
                let waiting = library.appsToOpen(entry, in: store).filter { !failed.contains($0.bundleID) }
                let present = Set(windows.compactMap(\.bundleID))
                if Reopening.isDone(elapsed: Date().timeIntervalSince(start), quiet: Date().timeIntervalSince(changed),
                                    waiting: waiting.count,
                                    withoutWindow: waiting.filter { !present.contains($0.bundleID) }.count) { break }
                try? await Task.sleep(for: .milliseconds(400))
                await map.refresh()
            }
            reopening = nil
            let windows = library.resolve(entry, in: store)
            if windows.isEmpty { showAll() } else if !previews { showWorkspace(entry) }
            let open = Dictionary(grouping: windows.compactMap(\.bundleID), by: { $0 }).mapValues(\.count)
            session.issue = Reopening.report(entry, failed: failed, open: open)
        }
    }

    /// An app that starts can put itself in front even when asked not to. Bring the grid
    /// back once for each app, and never away from an app the person went to themselves.
    private func keepGrid(over apps: [WorkflowLibrary.App], raised: inout Set<String>, new: Bool) {
        guard session.presenting, session.stackView == nil, !session.silo.active, opening == nil, !picking else { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let front, apps.contains(where: { $0.bundleID == front }) {
            if raised.insert(front).inserted { session.show() }
        } else if new, NSApp.isActive, editor == nil {
            session.window?.orderFrontRegardless()
        }
    }

    private func showWorkspace(_ entry: WorkflowLibrary.Entry) {
        let windows = WorkflowLibrary.shared.resolve(entry, in: store)
        session.expanded = nil
        focus = false
        selection = WindowGroupSelection()
        recalling = nil
        let closed = entry.count - windows.count
        session.issue = closed <= 0 ? nil
            : "\(closed) of the \(entry.count) windows in \(entry.name) closed. Edit the workspace to change its windows."
        if windows.allSatisfy({ window in shared.contains { $0.id == window.id } }) {
            group = windows.map(\.id)
            workspace = entry.id
            order = windows.map { $0.id.description }
            shelf = false
        } else if access.screenRecording, !auto.paused {
            startPreviews(windows, workspace: entry.id)
        } else {
            // Previews are off, and opening a workspace does not turn them on by itself.
            selection.toggle(windows)
            recalling = entry.id
            shelf = true
        }
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let items = visible
            let boxes = DesktopLayout.frames(count: items.count, in: proxy.size, focus: focus)
            ReorderList(items: items.map(GridCard.init), frames: boxes, size: proxy.size, scrolls: false,
                        stepNames: ("Move back", "Move forward"), moved: reorder) { card, clicks in
                let id = card.id
                VStack(spacing: 0) {
                    chrome(id, clicks)
                    content(id, clicks).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .desktopGlass(RoundedRectangle(cornerRadius: 21))
                .clipShape(RoundedRectangle(cornerRadius: 21))
                .overlay(GridCardEdge())
                .overlay {
                    if let source = live.first(where: { $0.id.description == id }), let signal = Attention.shared.signal(for: source) {
                        AttentionRing(signal: signal, cornerRadius: 21)
                    }
                }
                .shadow(color: .black.opacity(0.25), radius: 13, y: 6)
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.36, bounce: 0.08), value: visible)
        .animation(reduceMotion ? nil : .spring(duration: 0.36, bounce: 0.08), value: focus)
    }

    private func chrome(_ id: String, _ clicks: ReorderClicks) -> some View {
        let source = live.first { $0.id.description == id }
        let name = source.map(label) ?? ""
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
            AppIcon(image: source.flatMap { AppIcons.shared.icon(for: $0, policy: store.privacy) }, size: 20)
            Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Spacer()
            if let source, let signal = Attention.shared.signal(for: source) {
                // The words give way first when a tile is narrow; the buttons never do.
                ViewThatFits(in: .horizontal) {
                    AttentionTag(signal: signal)
                    AttentionDot(signal: signal)
                }.accessibilityElement(children: .ignore).accessibilityLabel("Needs attention: " + signal.detail)
            }
            if let source {
                Button { clicks.click { openWindow(source) } } label: {
                    Label("Open", systemImage: "arrow.up.forward.app").fixedSize()
                }.help("Work in the real window, inside Skybridge")
                Button { clicks.click { watchPart(source) } } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("Watch part", systemImage: "viewfinder").fixedSize()
                        Image(systemName: "viewfinder")
                    }
                }.help("Watch part of this window")
                .accessibilityLabel("Watch part of this window: " + source.appName)
                Button {
                    clicks.click { auto.dismiss(source.id); map.revokePixels(for: source.id); session.expanded = nil }
                } label: {
                    Image(systemName: "xmark.circle")
                }.help("Remove and stop capturing this window")
                .accessibilityLabel("Remove preview of " + source.appName)
            }
            Button { clicks.click { toggle(id) } } label: {
                Image(systemName: session.expanded == id ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .frame(width: 28, height: 30)
            }.help(session.expanded == id ? "Show all windows" : "Enlarge window")
            .accessibilityLabel(session.expanded == id ? "Show all previews" : "Enlarge this preview")
        }
        .padding(.horizontal, 14).frame(height: 38)
        .background(.white.opacity(0.07))
        .contentShape(Rectangle()).onTapGesture(count: 2) { toggle(id) }
    }

    private func toggle(_ id: String) {
        session.expanded = session.expanded == id ? nil : id
    }

    @ViewBuilder private func content(_ id: String, _ clicks: ReorderClicks) -> some View {
        if let source = live.first(where: { $0.id.description == id }) {
            DesktopPreview(source: source, map: map,
                native: source.binding.flatMap { outlines.frames[$0]?.size },
                enlarge: session.expanded == id || (focus && ids.first == id)) { clicks.click { openWindow(source) } }
        }
    }

    private func pick() {
        guard !picking && !busy else { return }
        picking = true
        session.issue = nil
        Task {
            let bar = PickerBar(map: map, screen: session.window?.screen)
            session.leave()
            session.window?.orderBack(nil)
            let added = await map.pickWindow()
            bar.close()
            picking = false
            guard !NSApp.isHidden && !Task.isCancelled else { return }
            if let added, !map.capture.isStopped {
                map.showSources()
                shelf = false
                session.expanded = nil
                if group != nil { group?.append(added) }
                if !order.contains(added.description) {
                    order = ids.filter { $0 != added.description } + [added.description]
                }
            }
            session.returnFromPicker(added.flatMap { store.source($0)?.binding })
        }
    }

    private var pickButton: some View {
        Button {
            if picking { map.cancelPicking() } else { pick() }
        } label: {
            Label(picking ? "Cancel picker" : "Add a window", systemImage: picking ? "xmark" : "plus")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                .padding(.horizontal, 18).padding(.vertical, 12).background(accent, in: Capsule())
        }.disabled(busy || (!picking && map.capture.mode != .fullMap && shared.count >= 12))
        .help("Choose one window privately with the macOS picker")
    }

    private var tools: some View {
        HStack(spacing: 18) {
            if browsing {
                if !live.isEmpty { Button("Back to previews") { shelf = false; recalling = nil } }
                if selected.isEmpty && !needsSetup {
                    Text("Check windows to preview or arrange them").foregroundStyle(.secondary)
                }
                if !selected.isEmpty {
                    Button(busy ? "Starting…" : "Preview selected (\(selected.count))") {
                        previewSelected()
                    }.disabled(busy || picking)
                    Button("Clear") { selection = WindowGroupSelection(); recalling = nil }
                }
            } else if session.expanded != nil {
                Button { session.expanded = nil } label: { Label("Show all", systemImage: "square.grid.2x2") }
            } else if !ids.isEmpty {
                if !session.arranged {
                    Button {
                        if let first = ordered.first {
                            stacked = true
                            session.stackOn = true
                            openWindow(first)
                        }
                    } label: { Label("Stack", systemImage: "square.stack.3d.up") }
                    .help("Open the first real window and keep this group in a floating stack")
                    if session.stackOn {
                        Button("Turn off Stack") { session.stackOn = false }
                            .help("Stack is on: it comes back when you go to another app")
                    }
                }
                Button { focus.toggle() } label: {
                    Label(focus ? "Equal grid" : "Focus left", systemImage: focus ? "square.grid.2x2" : "rectangle.split.2x1")
                }
                Button {
                    let next = Array(ids.dropFirst()) + ids.prefix(1)
                    order = Array(next)
                } label: { Label("Rotate", systemImage: "arrow.triangle.2.circlepath") }.disabled(ids.count < 2)
            }
            if !shared.isEmpty {
                if shared.count > live.count {
                    Button("All previews (\(shared.count))") { showAll() }
                }
                if !browsing { Button("All windows") { shelf = true } }
                Button("Stop capture") { session.stackOn = false; auto.stop(); store.stopDesktopPreviews(); group = nil; reopening = nil; session.expanded = nil }
            } else if auto.paused && access.screenRecording {
                Button("Start live previews") {
                    auto.start()
                    recalling = nil
                    Task { await autoPreview() }
                }.disabled(busy || picking)
            }
            if session.arranged {
                Button("Restore windows") { session.restore() }
            } else if (2...6).contains(browsing ? selected.count : live.count) {
                Button("Arrange windows") {
                    access = DesktopAccess.check()
                    guard access.accessibility else { preferredScope = .control; showPermissions = true; return }
                    let requested = browsing ? selected : ordered
                    if let windows = validatedRequest(requested) { session.arrange(windows.map { source in
                        var item = source
                        item.alias = label(source)
                        return item
                    }, focus: !browsing && focus) }
                }.disabled(busy || picking)
            }
            pickButton
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.leading, 20).padding(.trailing, 6).padding(.vertical, 6)
        .desktopGlass(Capsule())
    }
}


/// A window's card in the grid, by source.
private struct GridCard: Identifiable { let id: String }

/// Bright while the card is dragged.
private struct GridCardEdge: View {
    @Environment(\.reorderHeld) private var held
    var body: some View { RoundedRectangle(cornerRadius: 21).strokeBorder(.white.opacity(held ? 0.9 : 0.16)) }
}

/// When a Stack that was on comes back: once the person has gone from the grid to another
/// ordinary app. Inside Skybridge, grid or window, it stays away.
enum StackReturn {
    static func applies(on: Bool, onGrid: Bool, busy: Bool, skybridgeInFront: Bool, ordinaryAppInFront: Bool) -> Bool {
        on && onGrid && !busy && !skybridgeInFront && ordinaryAppInFront
    }
}

/// What came of asking for one window. A window that closed is not a failed check: there
/// is nothing left to verify, so it must not be reported as one.
enum OpenResult: Equatable {
    case inFront, unconfirmed, closed

    init(confirmed: Bool, stillOpen: Bool) {
        self = !stillOpen ? .closed : confirmed ? .inFront : .unconfirmed
    }
}

private extension Optional where Wrapped == CommandFeedback {
    var isConfirmed: Bool {
        if case .done = self { return true }
        return false
    }
}
