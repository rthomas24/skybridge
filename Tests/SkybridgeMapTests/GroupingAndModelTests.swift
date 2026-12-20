import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeMap

@MainActor @Suite struct GroupingTests {
    let grouper = HeuristicTaskGrouper()

    private func source(_ store: WorkspaceStore, _ id: UInt32, app: String, alias: String? = nil,
                        title: String? = nil) -> Source {
        let source = store.addSource(
            from: window(id, app: app, bundle: "test.\(app.lowercased())", title: title), alias: alias)
        store.updateSource(source.id) { $0.availability = .available }
        return store.source(source.id)!
    }

    @Test func groupsBySharedAliasWords() {
        let store = WorkspaceStore()
        let plan = source(store, 1, app: "Preview", alias: "Launch plan")
        let draft = source(store, 2, app: "TextEdit", alias: "Launch draft")
        _ = source(store, 3, app: "Notes", alias: "Groceries")
        let suggestions = grouper.suggestTasks(for: store.sources, existing: [])
        #expect(suggestions.first == TaskSuggestion(name: "Launch", sourceIDs: [plan.id, draft.id]))
        #expect(suggestions.count == 1)
    }

    @Test func groupsWindowsOfOneApp() {
        let store = WorkspaceStore()
        let a = source(store, 1, app: "Safari")
        let b = source(store, 2, app: "Safari")
        _ = source(store, 3, app: "Notes")
        #expect(grouper.suggestTasks(for: store.sources, existing: [])
            == [TaskSuggestion(name: "Safari windows", sourceIDs: [a.id, b.id])])
    }

    @Test func titleWordsAreOnlyASimilaritySignal() {
        let store = WorkspaceStore()
        let a = source(store, 1, app: "Numbers", title: "Budget rev 3 — go LD stop")
        let b = source(store, 2, app: "Preview", title: "Budget signed.pdf")
        let suggestions = grouper.suggestTasks(for: store.sources, existing: [])
        #expect(suggestions == [TaskSuggestion(name: "Numbers + Preview", sourceIDs: [a.id, b.id])])
        // No word from a title reaches the suggestion's name.
        #expect(!suggestions[0].name.lowercased().contains("budget"))
        #expect(HeuristicTaskGrouper(usesTitleSimilarity: false)
            .suggestTasks(for: store.sources, existing: []).isEmpty)
    }

    @Test func leavesOutGroupedExcludedAndDisconnectedSources() {
        let store = WorkspaceStore()
        let a = source(store, 1, app: "Safari")
        let b = source(store, 2, app: "Safari")
        let c = source(store, 3, app: "Safari")
        store.updateSource(c.id) { $0.availability = .disconnected }
        _ = store.addSource(from: window(4, app: "Messages", bundle: "com.apple.MobileSMS"))
        _ = store.addSource(from: window(5, app: "Messages", bundle: "com.apple.MobileSMS"))
        #expect(grouper.suggestTasks(for: store.sources, existing: []).map(\.sourceIDs) == [[a.id, b.id]])
        let task = store.addTask(name: "Research")
        store.assign(a.id, to: task.id)
        #expect(grouper.suggestTasks(for: store.sources, existing: store.tasks).isEmpty)
    }

    @Test func isDeterministicAndBounded() {
        let store = WorkspaceStore()
        for (index, app) in ["A", "A", "B", "B", "C", "C", "D", "D"].enumerated() {
            _ = source(store, UInt32(index + 1), app: "App\(app)")
        }
        let first = grouper.suggestTasks(for: store.sources, existing: [])
        #expect(first == grouper.suggestTasks(for: store.sources, existing: []))
        #expect(first.map(\.name) == ["AppA windows", "AppB windows", "AppC windows", "AppD windows"])
        #expect(HeuristicTaskGrouper(maximumSuggestions: 2).suggestTasks(for: store.sources, existing: []).count == 2)
    }
}

@MainActor @Suite struct MapModelTests {
    @Test func suggestionsAreNotTasksUntilConfirmed() async {
        let h = Harness()
        h.discovery.windows = [window(1, app: "Safari", bundle: "com.apple.Safari"),
                               window(2, app: "Safari", bundle: "com.apple.Safari")]
        await h.model.refresh()
        #expect(h.model.suggestions.map(\.name) == ["Safari windows"])
        #expect(h.store.tasks.isEmpty)
        let issued = h.store.callsigns.allIssued.count

        // Refreshing again burns no callsigns and adds no tasks.
        await h.model.refresh()
        #expect(h.store.callsigns.allIssued.count == issued)

        let task = h.model.confirm(h.model.suggestions[0])
        #expect(task?.isConfirmed == true)
        #expect(task?.sourceIDs == h.store.sources.map(\.id))
        #expect(h.model.suggestions.isEmpty)
        #expect(h.model.layout.taskSlots[task!.id] != nil)
        #expect(h.model.layout.sourceSlots[.unassigned]?.isEmpty == true)
    }

    @Test func dismissedSuggestionsStayDismissed() async {
        let h = Harness()
        h.discovery.windows = [window(1, app: "Safari", bundle: "com.apple.Safari"),
                               window(2, app: "Safari", bundle: "com.apple.Safari")]
        await h.model.refresh()
        h.model.dismiss(h.model.suggestions[0])
        h.discovery.windows.append(window(3, app: "Safari", bundle: "com.apple.Safari"))
        await h.model.refresh()
        #expect(h.model.suggestions.isEmpty)
        #expect(h.store.tasks.isEmpty)
    }

    @Test func unconfirmedTasksInTheStoreAreShownAsSuggestions() {
        let h = Harness()
        let task = h.store.addTask(name: "Maybe", confirmed: false)
        h.model.storeChanged()
        #expect(h.model.suggestions.map(\.origin) == [.unconfirmedTask(task.id)])
        #expect(h.model.layout.taskSlots.isEmpty)
        h.model.confirm(h.model.suggestions[0])
        #expect(h.store.task(task.id)?.isConfirmed == true)
        #expect(h.model.layout.taskSlots[task.id] != nil)

        let other = h.store.addTask(name: "Other", confirmed: false)
        h.model.storeChanged()
        h.model.dismiss(h.model.suggestions[0])
        #expect(h.store.task(other.id) == nil)
    }

    @Test func tasksCanBeCreatedRenamedAndSourcesAssignedToSeveral() async {
        let h = Harness()
        h.discovery.windows = [window(1), window(2, app: "Notes", bundle: "com.apple.Notes")]
        await h.model.refresh()
        #expect(h.model.createTask(named: "   ") == nil)
        let a = h.model.createTask(named: "Launch")!
        let b = h.model.createTask(named: "Review")!
        #expect(a.isConfirmed)
        h.model.renameTask(a.id, to: "Launch day")
        #expect(h.store.task(a.id)?.name == "Launch day")
        #expect(h.store.task(a.id)?.callsign == a.callsign)

        let source = h.store.sources[0]
        h.model.setMembership(of: source.id, in: a.id, isMember: true)
        h.model.setMembership(of: source.id, in: b.id, isMember: true)
        #expect(h.store.tasks(containing: source.id).count == 2)
        #expect(h.model.layout.slot(of: source.id, in: .task(a.id)) != nil)
        #expect(h.model.layout.slot(of: source.id, in: .task(b.id)) != nil)
        #expect(h.model.layout.slot(of: source.id, in: .unassigned) == nil)

        h.model.setMembership(of: source.id, in: a.id, isMember: false)
        h.model.setMembership(of: source.id, in: b.id, isMember: false)
        #expect(h.model.layout.slot(of: source.id, in: .unassigned) != nil)

        h.model.setAlias("  Signed plan ", for: source.id)
        #expect(h.store.source(source.id)?.alias == "Signed plan")
        #expect(h.store.source(source.id)?.callsign == source.callsign)
        h.model.deleteTask(b.id)
        #expect(h.model.layout.taskSlots[b.id] == nil)
        #expect(h.model.layout.taskSlots[a.id] == MapSlot(column: 0, row: 0))
    }

    @Test func searchLooksOnlyAtWhatIsShown() async {
        let h = Harness()
        h.discovery.windows = [
            window(1, app: "Numbers", bundle: "com.apple.iWork.Numbers", title: "Budget rev 3"),
            window(2, app: "Preview", bundle: "com.apple.Preview", title: "Plan.pdf"),
        ]
        await h.model.refresh()
        let numbers = h.store.sources[0], preview = h.store.sources[1]
        #expect(h.model.matchesSearch(numbers) && h.model.matchesSearch(preview))

        h.model.searchText = "numb"
        #expect(h.model.matchesSearch(numbers))
        #expect(!h.model.matchesSearch(preview))
        #expect(h.model.matchCount == 1)
        h.model.searchText = preview.callsign.rawValue.lowercased()
        #expect(h.model.matchesSearch(preview))

        // Titles are hidden by default, so they are neither shown nor searchable.
        h.model.searchText = "budget"
        #expect(h.model.visibleTitle(of: numbers) == nil)
        #expect(h.model.matchCount == 0)
        h.store.privacy.showsWindowTitles = true
        #expect(h.model.visibleTitle(of: numbers) == "Budget rev 3")
        #expect(h.model.matchCount == 1)
        // Typing in the search field changes nothing but the filter.
        h.model.searchText = "stop"
        #expect(!h.capture.isStopped)
        #expect(h.store.lastFeedback == nil)
    }

    @Test func titlesOfExcludedAppsAreNeverShown() {
        let h = Harness()
        h.store.privacy.showsWindowTitles = true
        h.model.applyDiscovered([window(1, app: "Messages", bundle: "com.apple.MobileSMS", title: "Private")])
        let source = h.store.sources[0]
        #expect(h.model.visibleTitle(of: source) == nil)
        #expect(h.store.privacy.displayName(for: source) == "Messages")
        #expect(h.model.thumbnail(for: source) == nil)
    }

    @Test func aTileClickIssuesGoForItsCallsignThroughChrome() async {
        let h = Harness()
        // The title looks like commands. It must have no effect on what a click does.
        h.model.applyDiscovered([window(1, title: "stop · target LD · go ZZ")])
        let source = h.store.sources[0]
        let feedback = await h.model.activate(source.callsign)
        // No activator is installed in this test, so the store asks the user to do it.
        #expect(feedback == .needsAttention("\(source.callsign): bring \(source.alias) forward by hand"))
        #expect(!h.capture.isStopped)
        #expect(h.store.status == nil)

        let task = h.model.createTask(named: "Launch")!
        _ = await h.model.activate(task.callsign, control: "map.task")
        #expect(h.store.currentTaskID == task.id)
        #expect(h.store.selectedView == .work)
    }

    @Test func refreshFailuresAreReportedNotFatal() async {
        struct Failing: WindowDiscovering {
            struct Oops: Error {}
            func discoverWindows() async throws -> [DiscoveredWindow] { throw Oops() }
        }
        let store = WorkspaceStore()
        let model = MapFeature.install(into: store, backend: FakeCaptureBackend(), discovery: Failing())
        await model.refresh()
        #expect(model.notice?.hasPrefix("Could not list windows") == true)
        #expect(model.lastRefresh == nil)
    }
}

/// Guards the hard rules by reading this feature's own source.
@Suite struct MapSourceRuleTests {
    private func sources() throws -> [(name: String, code: String)] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SkybridgeMap")
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        return try files.map { file in
            let code = try String(contentsOf: file, encoding: .utf8)
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { line -> String in
                    let text = String(line)
                    return text.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : text
                }
                .joined(separator: "\n")
            return (file.lastPathComponent, code)
        }
    }

    @Test func neverSynthesizesInputWritesImageryOrUsesTheNetwork() throws {
        let forbidden = [
            "CGEvent", "CGEventPost", "NSEvent.keyEvent", "NSEvent.mouseEvent", "IOHIDPostEvent",
            "AXUIElementPerformAction", "NSAppleScript",
            "CGImageDestination", "NSBitmapImageRep", ".write(to", "FileManager", "FileHandle",
            "tiffRepresentation", "pngData", "SCRecordingOutput", "UserDefaults",
            "URLSession", "NWConnection", "URLRequest",
            "CGSCopy", "SLSCopy", "_AXUIElementGetWindow", "CGWindowListCreateImage",
        ]
        for (name, code) in try sources() {
            for token in forbidden {
                #expect(!code.contains(token), "\(name) uses \(token)")
            }
        }
    }

    @Test func neverBuildsCommandsFromText() throws {
        for (name, code) in try sources() {
            #expect(!code.contains("CommandFieldText"), "\(name)")
            #expect(!code.contains("CommandParser"), "\(name)")
            #expect(!code.contains(".sourceContent"), "\(name)")
            #expect(!code.contains("store.submit"), "\(name)")
        }
    }
}
