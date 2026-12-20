import Foundation
import SkybridgeCore
import Testing
@testable import Skybridge

@MainActor @Suite struct WindowSelectionTests {
    private func fixtures() -> [Source] {
        let store = WorkspaceStore()
        return (1...4).map { index in
            var source = store.addSource(from: DiscoveredWindow(
                binding: WindowBinding(processID: 10, windowID: UInt32(index)),
                appName: "Editor", bundleID: "example.editor", title: UntrustedText("Draft \(index)")))
            source.availability = .available
            return source
        }
    }

    @Test func fourSiblingWindowsAreIndependentAndOrdered() {
        let windows = fixtures()
        var selection = WindowGroupSelection()
        selection.toggle([windows[2]])
        #expect(selection.resolve(in: windows, privacy: .default) == [windows[2]])
        selection.toggle([windows[0]])
        #expect(selection.resolve(in: windows, privacy: .default) == [windows[2], windows[0]])
        selection.toggle([windows[2]])
        #expect(selection.resolve(in: windows, privacy: .default) == [windows[0]])
        selection.toggle(windows)
        #expect(selection.resolve(in: windows, privacy: .default) == windows)
        selection.toggle(windows)
        #expect(selection.bindings.isEmpty)
    }

    @Test func selectingReboundSourceRequiresExplicitNewClick() {
        var windows = fixtures()
        var selection = WindowGroupSelection()
        selection.toggle([windows[0]])
        windows[0].binding?.windowID = 50
        #expect(!selection.contains(windows[0]))
        #expect(selection.resolve(in: windows, privacy: .default).isEmpty)
        selection.toggle([windows[0]])
        #expect(selection.resolve(in: windows, privacy: .default) == [windows[0]])
    }

    @Test func labelsRequireConsentAndNeverExposeOpaqueIDs() {
        var windows = fixtures()
        var policy = PrivacyPolicy.default
        func label(_ hidden: Bool = false) -> String {
            WindowLabel.name(for: windows[1], among: windows, policy: policy, hidden: hidden)
        }
        #expect(label() == "Editor · Window 2")
        policy.showsWindowTitles = true
        #expect(label().contains("Draft 2"))
        policy.showsWindowTitles = false
        windows[1].pixelConsent = .pixelsAllowed
        #expect(label().contains("Draft 2"))
        #expect(!label(true).contains("Draft"))
        policy.excludedBundleIDs.insert("example.editor")
        #expect(label() == "Private window")
    }
}
