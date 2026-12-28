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
        #expect(WorkspaceBar.detail(count: old.count, open: 0) == "choose windows")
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
        #expect(WorkspaceBar.detail(count: 3, open: 2) == "2 of 3")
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
        #expect(!text.contains("Private") && !text.contains("windowID") && !text.contains("handles"))
        store.updateSource(windows[0].id) { $0.binding?.processID = 100 }
        #expect(library.resolve(entry, in: store).count == 1)
        #expect(library.save("Morning", windows: chosen, in: store, replacing: entry) == nil)
        #expect(WorkflowLibrary.label(windows[0], in: store) == "Window unavailable")
        #expect(library.save("Morning", windows: chosen, in: store) == nil)
        let restarted = WorkflowLibrary(defaults: defaults)
        let unlinked = try #require(restarted.entries.first)
        #expect(unlinked.count == 2)
        #expect(restarted.resolve(unlinked, in: store).isEmpty)
        #expect(restarted.save("Morning", windows: [windows[1]], in: store, replacing: unlinked) != nil)
        #expect(restarted.entries.count == 1)
        #expect(restarted.entries.first?.id == entry.id)
        store.privacy.excludedBundleIDs.insert("example.private")
        #expect(restarted.resolve(restarted.entries[0], in: store).isEmpty)
        restarted.remove(entry.id)
        #expect(WorkflowLibrary(defaults: defaults).entries.isEmpty)
    }
}
