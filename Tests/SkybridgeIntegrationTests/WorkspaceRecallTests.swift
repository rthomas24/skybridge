import Foundation
import SkybridgeCore
import Testing
@testable import Skybridge

@Suite @MainActor struct WorkflowTests {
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
        #expect(!library.save("   ", windows: chosen, in: store))
        #expect(library.save(" Morning ", windows: chosen, in: store))
        let entry = try #require(library.matching("morning"))
        #expect(library.resolve(entry, in: store).map(\.id) == chosen.map(\.id))
        #expect(store.sources.allSatisfy { $0.pixelConsent == .aliasOnly })
        #expect(library.action(for: entry, in: store) == "Replace")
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
        #expect(library.action(for: entry, in: store) == "Relink")
        #expect(WorkflowLibrary.label(windows[0], in: store) == "Window unavailable")
        #expect(!library.save("Morning", windows: chosen, in: store))
        let restarted = WorkflowLibrary(defaults: defaults)
        let unlinked = try #require(restarted.entries.first)
        #expect(unlinked.count == 2)
        #expect(restarted.action(for: unlinked, in: store) == "Relink")
        #expect(restarted.resolve(unlinked, in: store).isEmpty)
        #expect(restarted.save("Morning", windows: [windows[1]], in: store))
        #expect(restarted.entries.count == 1)
        #expect(restarted.entries.first?.id == entry.id)
        store.privacy.excludedBundleIDs.insert("example.private")
        #expect(restarted.resolve(restarted.entries[0], in: store).isEmpty)
        restarted.remove(entry.id)
        #expect(WorkflowLibrary(defaults: defaults).entries.isEmpty)
    }
}
