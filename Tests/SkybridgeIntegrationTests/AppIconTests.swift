import AppKit
import SkybridgeCore
import SkybridgeMap
import SwiftUI
import Testing
@testable import Skybridge

@MainActor @Suite struct AppIconTests {
    private func source(_ pid: Int32, _ name: String, bundle: String = "test.app", window: UInt32 = 1) -> Source {
        Source(callsign: Callsign("SF")!, alias: "", appName: name, bundleID: bundle, binding: WindowBinding(processID: pid, windowID: window))
    }

    @Test func eachAppIsLookedUpOnce() {
        var asked: [Int32] = []
        let icons = AppIcons { asked.append($0); return NSImage(size: NSSize(width: 512, height: 512)) }
        let first = icons.icon(for: source(5, "Notes"), policy: PrivacyPolicy())
        let second = icons.icon(for: source(5, "Notes", window: 2), policy: PrivacyPolicy())
        #expect(first != nil && first === second && asked == [5])
        #expect(first?.representations.first?.pixelsWide == 64)
        // The number was handed to another app.
        #expect(icons.icon(processID: 5, name: "Mail") !== first)
        #expect(asked == [5, 5])
    }

    @Test func aPrivateOrClosedWindowHasNoIcon() {
        var asked = 0
        let icons = AppIcons { _ in asked += 1; return NSImage(size: NSSize(width: 32, height: 32)) }
        var policy = PrivacyPolicy()
        policy.excludedBundleIDs.insert("test.secret")
        #expect(icons.icon(for: source(6, "Secret", bundle: "test.secret"), policy: policy) == nil)
        var closed = source(7, "Gone")
        closed.binding = nil
        #expect(icons.icon(for: closed, policy: policy) == nil)
        #expect(asked == 0)
    }

    @Test func anAppThatIsNotThereYetIsAskedAgain() {
        var ready = false
        let icons = AppIcons { _ in ready ? NSImage(size: NSSize(width: 32, height: 32)) : nil }
        #expect(icons.icon(processID: 8, name: "Slow") == nil)
        ready = true
        #expect(icons.icon(processID: 8, name: "Slow") != nil)
    }

    /// Set SKYBRIDGE_RENDER to a folder to see the grid and the Stack with real icons of
    /// running apps. The pictures in the cards are samples.
    @Test func namesAreDrawnWithIcons() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SKYBRIDGE_RENDER"] else { return }
        _ = NSApplication.shared
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.prefix(3)
        let store = WorkspaceStore(), backend = PreviewBackend()
        backend.windows = apps.enumerated().map { i, app in
            DiscoveredWindow(binding: WindowBinding(processID: app.processIdentifier, windowID: UInt32(i + 1)),
                             appName: app.localizedName ?? "", bundleID: "test.preview.\(i)", isOnScreen: true)
        }
        let model = MapFeature.install(into: store, backend: backend, discovery: PreviewDiscovery(windows: backend.windows))
        defer { store.stopCaptureAndPurge() }
        await model.refresh()
        for _ in backend.windows { await model.pickWindow() }
        for _ in 0..<100 where model.frames.count < apps.count { try await Task.sleep(for: .milliseconds(10)) }
        let first = try #require(apps.first)
        let strip = BrowserTabStrip(compact: true, open: { _ in }, allowAccess: {})
        let stack = VStack(spacing: 8) {
            SourceStack(store: store, map: model, sources: store.sources, current: store.sources.first?.id,
                        open: { _ in }, back: {}).frame(width: 300, height: 480)
            ForEach([true, false], id: \.self) { on in
                strip.chip(BrowserTab(processID: first.processIdentifier, appName: first.localizedName ?? "", window: 0,
                                      index: on ? 0 : 1, title: "A page with a long title in a tab", isSelected: on)) {}
            }
        }.frame(width: 300, height: 560).background(.black)
            .foregroundStyle(.white).environment(\.colorScheme, .dark)
        for (name, view, size) in [("grid", AnyView(RootView(store: store)), CGSize(width: 1500, height: 640)),
                                   ("stack", AnyView(stack), CGSize(width: 300, height: 560))] {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            try #require(image.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("icons-\(name).png"))
        }
    }
}
