import AppKit
import SkybridgeCore
import SkybridgeMap
import SwiftUI
import Testing
@testable import Skybridge

/// Synthetic images only. No desktop capture, Accessibility reads or system picker.
struct PreviewDiscovery: WindowDiscovering {
    let windows: [DiscoveredWindow]
    func discoverWindows() async throws -> [DiscoveredWindow] { windows }
}

/// A window list that can change.
final class ChangingDiscovery: WindowDiscovering, @unchecked Sendable {
    var windows: [DiscoveredWindow] = []
    func discoverWindows() async throws -> [DiscoveredWindow] { windows }
}

@MainActor final class PreviewBackend: CaptureBackend {
    var windows = ["Travel notes", "Ridership", "Calendar"].enumerated().map { i, name in
        DiscoveredWindow(binding: WindowBinding(processID: 9_000_000 + Int32(i), windowID: UInt32(i + 1)),
                         appName: name, bundleID: "test.preview.\(i)", isOnScreen: true)
    }
    var picked = Set<UInt32>()
    var streams = Set<SourceID>()
    func preflightAuthorization() -> CaptureAuthorization { .notDetermined }
    func requestBroadAccess() async -> CaptureAuthorization { Issue.record("Unexpected broad request"); return .denied }
    func presentPicker(excludedBundleIDs: [String]) async throws -> DiscoveredWindow? {
        guard let next = windows.first(where: { !picked.contains($0.binding.windowID) }) else { return nil }
        picked.insert(next.binding.windowID)
        return next
    }
    func cancelPicker() {}
    func hasPickedContent(windowID: UInt32) -> Bool { picked.contains(windowID) }
    func forgetPickedContent(windowID: UInt32) { picked.remove(windowID) }
    func startStream(for target: CaptureTarget, mode: CaptureMode, settings: ThumbnailSettings,
                     onEvent: @escaping @MainActor (CaptureEvent) -> Void) async throws {
        #expect(mode == .curated)
        let image = try await captureStill(of: target, mode: mode, maxPixelSize: settings.maxPixelSize)
        streams.insert(target.sourceID)
        onEvent(.frame(image, capturedAt: Date()))
    }
    func stopStream(sourceID: SourceID) { streams.remove(sourceID) }
    func stopAll() { streams.removeAll(); picked.removeAll() }
    func captureStill(of target: CaptureTarget, mode: CaptureMode, maxPixelSize: CGSize) async throws -> CGImage {
        let renderer = ImageRenderer(content: SampleWindow(id: target.binding.windowID))
        renderer.scale = 2
        return try #require(renderer.cgImage)
    }
}

private struct SampleWindow: View {
    let id: UInt32
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                ForEach([Color.red, .yellow, .green], id: \.self) { color in Circle().fill(color).frame(width: 12) }
                Spacer()
                Text("SAMPLE  /  PORTLAND").font(.system(size: 13, weight: .bold, design: .monospaced))
            }.frame(height: 18)
            switch (id - 1) % 3 + 1 {
            case 1:
                Text("By the river").font(.system(size: 39, weight: .bold, design: .serif)).padding(.vertical, 20)
                ForEach(["Lunch at the market", "Waterfront bike ride", "Sunset at the bridge"], id: \.self) { item in
                    Divider()
                    Label(item, systemImage: item.hasPrefix("Lunch") ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21, weight: .medium))
                }
            case 2:
                Text("Weekly bike trips").font(.system(size: 23, weight: .semibold))
                Text("12,490").font(.system(size: 54, weight: .bold, design: .rounded))
                HStack(alignment: .bottom, spacing: 14) {
                    ForEach(Array([60, 92, 72, 106, 90, 132, 158].enumerated()), id: \.offset) { i, height in
                        VStack {
                            RoundedRectangle(cornerRadius: 7).fill(Color.mint.opacity(i == 6 ? 1 : 0.6))
                                .frame(height: CGFloat(height))
                            Text(["M","T","W","T","F","S","S"][i]).bold()
                        }
                    }
                }
            default:
                Text("Saturday, June 12").font(.system(size: 32, weight: .bold))
                ForEach(Array(["Market Square", "Bike rental", "Bridge lookout"].enumerated()), id: \.offset) { i, name in
                    HStack {
                        Text(["12:30","15:00","19:30"][i]).monospacedDigit()
                        Capsule().fill(Color.indigo).frame(width: 5)
                        Text(name).bold()
                        Spacer()
                    }.font(.system(size: 20)).padding(14).frame(height: 70)
                        .background(.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(32).frame(width: 490, height: 416, alignment: .topLeading)
        .foregroundStyle((id - 1) % 3 == 1 ? Color.white : Color.black)
        .background((id - 1) % 3 == 0 ? Color(red: 1, green: 0.94, blue: 0.78) :
                    (id - 1) % 3 == 1 ? Color(red: 0.02, green: 0.22, blue: 0.24) :
                              Color(red: 0.92, green: 0.92, blue: 1))
    }
}

@Suite @MainActor struct PreviewRenderTests {
    /// Set SKYBRIDGE_QA_OUTPUT to an absolute PNG filename to export the real desktop view.
    @Test func threePrivatePicksRemainVisible() async throws {
        _ = NSApplication.shared
        let store = WorkspaceStore()
        let backend = PreviewBackend()
        let model = MapFeature.install(into: store, backend: backend, discovery: PreviewDiscovery(windows: backend.windows))
        defer { store.stopCaptureAndPurge() }
        await model.refresh()
        for _ in backend.windows { await model.pickWindow() }
        for _ in 0..<100 where model.frames.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(backend.streams.count == 3)
        #expect(store.sources.count == 3)
        try #require(store.sources.allSatisfy { model.thumbnail(for: $0) != nil })
        guard let output = ProcessInfo.processInfo.environment["SKYBRIDGE_QA_OUTPUT"], !output.isEmpty else { return }
        let size = CGSize(width: 1680, height: 720)
        let host = NSHostingView(rootView: RootView(store: store).frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        // Probe the three sample backgrounds. This catches empty black tiles even if
        // the frame cache and the capture controller both report success.
        for (i, rgb) in [[1.0, 0.94, 0.78], [0.02, 0.22, 0.24], [0.92, 0.92, 1.0]].enumerated() {
            let x = Int((Double(i) + 0.13) * Double(image.pixelsWide) / 3)
            let y = image.pixelsHigh / 2
            let found = stride(from: y - 80, through: y + 80, by: 4).contains { row in
                guard let c = image.colorAt(x: x, y: row)?.usingColorSpace(.sRGB) else { return false }
                return zip([c.redComponent, c.greenComponent, c.blueComponent], rgb).allSatisfy {
                    abs(Double($0.0) - $0.1) < 0.055
                }
            }
            #expect(found, "Missing sample in preview \(i + 1)")
        }
        let png = try #require(image.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: output), options: .atomic)
    }

    /// Set SKYBRIDGE_QA_CARDS to a folder to export the grid with few and with many windows.
    @Test func onlyAPictureThatStoppedGetsAMark() async throws {
        _ = NSApplication.shared
        for count in [4, 14] {
            let store = WorkspaceStore()
            let backend = PreviewBackend()
            let names = ["Travel notes", "Ridership", "Calendar"]
            backend.windows = (0..<count).map { (i: Int) -> DiscoveredWindow in
                let binding = WindowBinding(processID: Int32(9_100_000 + i), windowID: UInt32(i + 1))
                return DiscoveredWindow(binding: binding, appName: names[i % 3], bundleID: "test.card.\(i)", isOnScreen: true)
            }
            let discovery = ChangingDiscovery()
            discovery.windows = backend.windows
            let model = MapFeature.install(into: store, backend: backend, discovery: discovery)
            defer { store.stopCaptureAndPurge() }
            await model.refresh()
            for window in backend.windows {
                backend.picked.insert(window.binding.windowID)
                if let source = store.sources.first(where: { $0.binding?.windowID == window.binding.windowID }) {
                    store.setPixelConsent(.pixelsAllowed, for: source.id)
                }
            }
            model.storeChanged()
            for _ in 0..<200 where model.frames.count < count { try await Task.sleep(for: .milliseconds(10)) }
            try #require(model.frames.count == count)
            // The second one is minimized, and another window hides the third.
            var windows = backend.windows
            windows[1].isMinimized = true
            windows[1].isOnScreen = false
            windows[2].isCovered = true
            // The grid reads the list again as it opens.
            discovery.windows = windows
            await model.refresh()
            func mark(_ index: Int, after seconds: TimeInterval = 0) -> String? {
                store.sources.first { $0.binding == windows[index].binding }
                    .flatMap { PausedMark.reason(for: $0, map: model, now: Date().addingTimeInterval(seconds)) }
            }
            #expect(mark(0) == nil && mark(2) == nil && mark(3) == nil)
            #expect(mark(1)?.hasPrefix("Paused · minimised · picture") == true)
            // A stream that has gone quiet.
            #expect(mark(0, after: 60)?.contains("paused · picture") == true)
            guard let folder = ProcessInfo.processInfo.environment["SKYBRIDGE_QA_CARDS"], !folder.isEmpty else { continue }
            let session = DesktopSession.shared
            try write(RootView(store: store), CGSize(width: 1920, height: 1080), to: folder + "/grid-\(count).png")
            session.expanded = store.sources[0].id.description
            try write(RootView(store: store), CGSize(width: 1920, height: 1080), to: folder + "/large-\(count).png")
            session.expanded = nil
        }
    }

    /// Set SKYBRIDGE_QA_WORKSPACES to a folder to export the header and the editor.
    @Test func theHeaderAndTheWorkspaceEditorDraw() async throws {
        _ = NSApplication.shared
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources")
        SkybridgeLogo.bundle = try #require(Bundle(url: resources))
        #expect(SkybridgeLogo.bundle.image(forResource: SkybridgeLogo.resource) != nil)
        guard let folder = ProcessInfo.processInfo.environment["SKYBRIDGE_QA_WORKSPACES"], !folder.isEmpty else { return }
        let store = WorkspaceStore()
        let backend = PreviewBackend()
        let model = MapFeature.install(into: store, backend: backend, discovery: PreviewDiscovery(windows: backend.windows))
        defer { store.stopCaptureAndPurge() }
        await model.refresh()
        for _ in backend.windows { await model.pickWindow() }
        for _ in 0..<100 where model.frames.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        let suite = "WorkspaceRender.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = WorkflowLibrary(defaults: defaults)
        let trip = try #require(library.save("Portland trip", windows: Array(store.sources.prefix(2)), in: store))
        _ = library.save("Planning", windows: store.sources, in: store)

        func bar(_ width: CGFloat) -> some View {
            HStack(spacing: 10) {
                SkybridgeLogo(size: 36)
                Text("Skybridge").font(.system(size: 19, weight: .semibold)).fixedSize()
                WorkspaceBar(store: store, library: library, active: trip.id, showsAll: false,
                             accent: DesktopBackdrop.sunset.accent, create: {}, open: { _ in }, edit: { _ in },
                             remove: { _ in }, showAll: {}).padding(.leading, 10).layoutPriority(1)
                Spacer()
                Text("Permissions").fixedSize()
            }
            .padding(20).frame(width: width, height: 90).buttonStyle(.plain).foregroundStyle(.white)
            .background(DesktopBackdrop.sunset.gradient).preferredColorScheme(.dark)
        }
        try write(bar(1300), CGSize(width: 1300, height: 90), to: folder + "/bar-wide.png")
        try write(bar(640), CGSize(width: 640, height: 90), to: folder + "/bar-narrow.png")
        // The sample windows belong to no running app, so hand all of them over as chosen.
        for (name, entry) in [("create", nil), ("edit", trip)] as [(String, WorkflowLibrary.Entry?)] {
            let editor = WorkspaceEditor(store: store, map: model, apps: [], library: library,
                                         edit: WorkspaceEdit(entry: entry, chosen: store.sources), saved: { _ in })
            try write(editor.background(Color(white: 0.13)), CGSize(width: 880, height: 620), to: folder + "/\(name).png")
        }
    }

    /// Set SKYBRIDGE_QA_SETTINGS to a folder to export the settings and the grid in each color scheme.
    @Test func everyColorSchemeDraws() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SKYBRIDGE_QA_SETTINGS"], !folder.isEmpty else { return }
        _ = NSApplication.shared
        let store = WorkspaceStore()
        let backend = PreviewBackend()
        let model = MapFeature.install(into: store, backend: backend, discovery: PreviewDiscovery(windows: backend.windows))
        let before = BackdropChoice.shared.current
        defer { store.stopCaptureAndPurge(); BackdropChoice.shared.current = before }
        await model.refresh()
        for _ in backend.windows { await model.pickWindow() }
        for _ in 0..<100 where model.frames.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        for backdrop in DesktopBackdrop.allCases {
            BackdropChoice.shared.current = backdrop
            try write(SettingsPanel().background(Color(white: 0.13)), CGSize(width: 380, height: 660),
                      to: folder + "/settings-\(backdrop.rawValue).png")
            try write(RootView(store: store), CGSize(width: 1440, height: 800), to: folder + "/grid-\(backdrop.rawValue).png")
        }
    }

    private func write(_ view: some View, _ size: CGSize, to path: String) throws {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        try #require(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
