import Foundation
import SkybridgeCore
import Testing
@testable import Skybridge

@Suite @MainActor struct WorkflowTests {
    private func windows(_ count: Int, in store: WorkspaceStore) -> [Source] {
        (1...count).map { number in
            let source = store.addSource(from: DiscoveredWindow(
                binding: WindowBinding(processID: 29, windowID: UInt32(number), displayID: 1),
                appName: "Fixtures", bundleID: "example.fixtures"))
            store.updateSource(source.id) { $0.availability = .available }
            return store.source(source.id)!
        }
    }

    @Test func aWorkspaceSavedByAnEarlierBuildIsKeptAndCanBeFilledAgain() throws {
        let suite = "WorkflowTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        defaults.set(Data(#"[{"id":"\#(id.uuidString)","name":"QA fixtures","count":4}]"#.utf8),
                     forKey: "Skybridge.namedWorkspaces.v1")
        let store = WorkspaceStore()
        let open = windows(5, in: store)
        let library = WorkflowLibrary(defaults: defaults)
        let old = try #require(library.entries.first)
        #expect(old.id == id && old.count == 4 && library.resolve(old, in: store).isEmpty)
        #expect(WorkspaceBar.detail(old, toOpen: 0) == "choose windows")
        let filled = try #require(library.save(old.name, windows: Array(open.prefix(3)), in: store, replacing: old))
        #expect(filled.id == id && filled.count == 3)
        #expect(library.resolve(filled, in: store).map(\.id) == open.prefix(3).map(\.id))
        #expect(WorkflowLibrary(defaults: defaults).entries.map(\.count) == [3])
    }

    @Test func aWorkspaceCanBeRenamedButNotOntoAnother() throws {
        let suite = "WorkflowTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore()
        let open = windows(3, in: store)
        let library = WorkflowLibrary(defaults: defaults)
        #expect(library.suggestedName == "Workspace 1")
        let first = try #require(library.save(library.suggestedName, windows: [open[0]], in: store))
        #expect(library.suggestedName == "Workspace 2")
        _ = try #require(library.save("Budget", windows: [open[1]], in: store))
        #expect(library.save("budget", windows: [open[0]], in: store, replacing: first) == nil)
        let renamed = try #require(library.save("Trip", windows: open, in: store, replacing: first))
        #expect(renamed.id == first.id)
        #expect(library.entries.map(\.name) == ["Budget", "Trip"])
        library.remove(first.id)
        #expect(library.save("Trip", windows: open, in: store, replacing: renamed) == nil)
    }

    @Test func aWorkspaceKeepsWindowsThatMovedOrWereMinimizedButNotClosedOnes() throws {
        let suite = "WorkflowTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore()
        let open = windows(3, in: store)
        let library = WorkflowLibrary(defaults: defaults)
        let entry = try #require(library.save("Trip", windows: open, in: store))
        store.updateSource(open[0].id) { $0.binding?.displayID = 2 }
        store.updateSource(open[1].id) { $0.availability = .paused }
        #expect(library.resolve(entry, in: store).count == 3)
        store.updateSource(open[2].id) { $0.availability = .disconnected; $0.binding = nil }
        #expect(library.resolve(entry, in: store).map(\.id) == open.prefix(2).map(\.id))
        // No number beside the name. The hover text says that one is missing.
        #expect(WorkspaceBar.detail(entry, toOpen: 0) == nil)
        #expect(WorkspaceBar.showing(entry, open: 2) == "Show the windows of \(entry.name). 2 of 3 are open.")
        #expect(WorkspaceBar.showing(entry, open: 3) == "Show the windows of \(entry.name)")
        // The editor lists the minimized window too, or saving would drop it unseen.
        let listed = WorkspaceEditor.candidates(processes: [29], chosen: library.resolve(entry, in: store), in: store)
        #expect(Set(listed.map(\.id)) == Set(open.prefix(2).map(\.id)))
    }

    @Test func exactRecallRequiresRelinkAfterChangeOrRestart() throws {
        let suite = "WorkflowTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = WorkflowLibrary(defaults: defaults)
        let store = WorkspaceStore()
        let windows = (1...3).map { id -> Source in
            let source = store.addSource(from: DiscoveredWindow(
                binding: WindowBinding(processID: 9, windowID: UInt32(id)),
                appName: "Private app", bundleID: "example.private", title: UntrustedText("Private title")))
            store.updateSource(source.id) { $0.availability = .available }
            return source
        }
        let chosen = [windows[2], windows[0]]
        #expect(library.save("   ", windows: chosen, in: store) == nil)
        #expect(library.save(" Morning ", windows: chosen, in: store) != nil)
        let entry = try #require(library.matching("morning"))
        #expect(library.resolve(entry, in: store).map(\.id) == chosen.map(\.id))
        #expect(store.sources.allSatisfy { $0.pixelConsent == .aliasOnly })
        #expect(library.save("morning", windows: [windows[1]], in: store) == nil)
        #expect(WorkflowLibrary.label(chosen[0], in: store) == "Private app · Window 3")
        store.privacy.showsWindowTitles = true
        store.updateSource(chosen[0].id) { $0.windowTitle = UntrustedText("Internal") }
        #expect(WorkflowLibrary.label(chosen[0], in: store).contains("Internal"))
        #expect(!WorkflowLibrary.label(chosen[1], in: store).contains("Internal"))
        store.sourcesHidden = true
        #expect(!WorkflowLibrary.label(chosen[0], in: store).contains("Internal"))
        store.sourcesHidden = false
        store.privacy.showsWindowTitles = false
        store.setPixelConsent(.pixelsAllowed, for: chosen[0].id)
        #expect(WorkflowLibrary.label(chosen[0], in: store).contains("Internal"))
        store.setPixelConsent(.aliasOnly, for: chosen[0].id)
        #expect(!WorkflowLibrary.label(chosen[0], in: store).contains("Internal"))
        let data = try JSONEncoder().encode(entry)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("example.private") && !text.contains("title") && !text.contains("Internal"))
        store.updateSource(windows[0].id) { $0.binding?.processID = 100 }
        #expect(library.resolve(entry, in: store).count == 1)
        #expect(library.save("Morning", windows: chosen, in: store, replacing: entry) == nil)
        #expect(WorkflowLibrary.label(windows[0], in: store) == "Window unavailable")
        #expect(library.save("Morning", windows: chosen, in: store) == nil)
        let restarted = WorkflowLibrary(defaults: defaults)
        let unlinked = try #require(restarted.entries.first)
        #expect(unlinked.count == 2)
        // One of its two windows is still the same one, so only that one is shown.
        #expect(restarted.resolve(unlinked, in: store).map(\.id) == [windows[2].id])
        #expect(restarted.save("Morning", windows: [windows[1]], in: store, replacing: unlinked) != nil)
        #expect(restarted.entries.count == 1)
        #expect(restarted.entries.first?.id == entry.id)
        store.privacy.excludedBundleIDs.insert("example.private")
        #expect(restarted.resolve(restarted.entries[0], in: store).isEmpty)
        restarted.remove(entry.id)
        #expect(WorkflowLibrary(defaults: defaults).entries.isEmpty)
    }

    private func add(_ app: String, process: Int32, window: UInt32, to store: WorkspaceStore) -> Source {
        let source = store.addSource(from: DiscoveredWindow(
            binding: WindowBinding(processID: process, windowID: window), appName: app, bundleID: "example.\(app)"))
        store.updateSource(source.id) { $0.availability = .available }
        return store.source(source.id)!
    }

    @Test func aWorkspaceFindsItsWindowsAndAppsAfterARestart() throws {
        let suite = "WorkflowTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let before = WorkspaceStore()
        let chosen = [add("Notes", process: 5, window: 50, to: before), add("Web", process: 6, window: 60, to: before),
                      add("Web", process: 6, window: 61, to: before)]
        #expect(WorkflowLibrary(defaults: defaults).save("Trip", windows: chosen, in: before) != nil)

        // Skybridge restarts. Web kept running, Notes was closed.
        let library = WorkflowLibrary(defaults: defaults)
        let entry = try #require(library.entries.first)
        let after = WorkspaceStore()
        let other = add("Web", process: 6, window: 62, to: after)
        let second = add("Web", process: 6, window: 61, to: after)
        let first = add("Web", process: 6, window: 60, to: after)
        #expect(library.resolve(entry, in: after).map(\.id) == [first.id, second.id])
        #expect(library.appsToOpen(entry, in: after).map(\.name) == ["Notes"])
        #expect(WorkspaceBar.detail(entry, toOpen: 1) == "opens 1 app")

        // Notes comes back as a new process with two windows. Both belong, in Notes's place.
        let notes = [add("Notes", process: 9, window: 90, to: after), add("Notes", process: 9, window: 91, to: after)]
        #expect(library.resolve(entry, in: after).map(\.id) == notes.map(\.id) + [first.id, second.id])
        #expect(library.appsToOpen(entry, in: after).isEmpty)

        // One of two closed: the window that was never part of it does not take its place.
        after.updateSource(first.id) { $0.binding = nil; $0.availability = .disconnected }
        #expect(!library.resolve(entry, in: after).contains { $0.id == other.id })
        // With only a window out of sight the app is asked to show one.
        after.updateSource(second.id) { $0.availability = .paused }
        #expect(library.appsToOpen(entry, in: after).map(\.name) == ["Web"])
        #expect(library.resolve(entry, in: after).contains { $0.id == second.id })

        // The same numbers under another app, as after a Mac restart, are not a match.
        let reused = WorkspaceStore()
        _ = add("Other", process: 5, window: 50, to: reused)
        #expect(library.resolve(entry, in: reused).isEmpty)
        #expect(library.appsToOpen(entry, in: reused).map(\.name) == ["Notes", "Web"])
    }

    @Test func reopeningWaitsForWindowsAndSaysWhatDidNotComeBack() throws {
        #expect(!Reopening.isDone(elapsed: 5, quiet: 1, waiting: 0, withoutWindow: 0))
        #expect(Reopening.isDone(elapsed: 5, quiet: 3, waiting: 0, withoutWindow: 0))
        #expect(!Reopening.isDone(elapsed: 30, quiet: 30, waiting: 1, withoutWindow: 1))
        #expect(Reopening.isDone(elapsed: 9, quiet: 9, waiting: 1, withoutWindow: 0))
        #expect(Reopening.isDone(elapsed: 45, quiet: 45, waiting: 1, withoutWindow: 1))
        let notes = WorkflowLibrary.App(bundleID: "a", name: "Notes"), web = WorkflowLibrary.App(bundleID: "b", name: "Web")
        var entry = WorkflowLibrary.Entry(id: UUID(), name: "Trip", count: 3)
        entry.windows = [.init(app: notes, process: 1, window: 1), .init(app: web, process: 2, window: 2),
                         .init(app: web, process: 2, window: 3)]
        #expect(Reopening.report(entry, failed: [], open: ["a": 1, "b": 2]) == nil)
        #expect(Reopening.report(entry, failed: ["a"], open: ["b": 1])
            == "Couldn’t open Notes. Web has 1 of its 2 windows open.")
        #expect(Reopening.report(entry, failed: [], open: ["b": 2]) == "Notes opened without a window.")
    }
}
