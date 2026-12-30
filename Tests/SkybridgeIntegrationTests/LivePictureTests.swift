import AppKit
import SkybridgeCore
@testable import SkybridgeMap
import SwiftUI
import Testing
@testable import Skybridge

/// Pictures go to their layer without SwiftUI. That must not outlast the right to show them.
@Suite @MainActor struct LivePictureTests {
    private func setUp() async throws -> (WorkspaceStore, MapModel, Source, LivePictureView, CALayer) {
        _ = NSApplication.shared
        let store = WorkspaceStore(), backend = PreviewBackend()
        let model = MapFeature.install(into: store, backend: backend, discovery: PreviewDiscovery(windows: backend.windows))
        await model.refresh()
        for _ in backend.windows { await model.pickWindow() }
        for _ in 0..<100 where model.frames.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        let source = try #require(store.sources.first), view = LivePictureView()
        view.follow(source, model)
        return (store, model, source, view, try #require(view.layer?.sublayers?.first))
    }

    private func next(_ model: MapModel, _ source: Source, _ seconds: TimeInterval, width: Int = 40) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        let image = try #require(context.makeImage())
        model.accept(ThumbnailFrame(sourceID: source.id, image: image, capturedAt: Date().addingTimeInterval(seconds)))
        return image
    }

    private func turn() async throws { try await Task.sleep(for: .milliseconds(20)) }

    @Test func eachNewPictureIsShownAndNoCardIsDrawnAgain() async throws {
        let (store, model, source, view, layer) = try await setUp()
        defer { store.stopCaptureAndPurge() }
        #expect(layer.contents != nil)
        var arrivals = 0
        nonisolated(unsafe) var redraws = 0
        view.arrived = { arrivals += 1 }
        _ = try next(model, source, 1)
        try await turn()
        // What a card reads: a new picture of the same shape must not tell it anything.
        withObservationTracking {
            _ = model.pictureSize(for: source)
            _ = model.freshness(for: source, now: Date())
            _ = model.stateLine(for: source, now: Date())
        } onChange: { redraws += 1 }
        for step in 2...4 {
            let image = try next(model, source, Double(step))
            try await turn()
            #expect(layer.contents as! CGImage === image)
        }
        #expect(arrivals == 4 && redraws == 0)
        // Another shape is news to it.
        _ = try next(model, source, 5, width: 60)
        #expect(redraws == 1)
    }

    @Test func hidingExcludingStoppingAndLeavingEmptyIt() async throws {
        do {
            let (store, _, _, view, layer) = try await setUp()
            store.sourcesHidden = true
            try await turn()
            #expect(layer.contents == nil && view.layer != nil)
            store.stopCaptureAndPurge()
        }
        do {
            let (store, model, source, view, layer) = try await setUp()
            model.revokePixels(for: source.id)
            view.follow(store.source(source.id) ?? source, model)
            try await turn()
            #expect(layer.contents == nil)
            store.stopCaptureAndPurge()
        }
        do {
            let (store, _, _, view, layer) = try await setUp()
            store.stopCaptureAndPurge()
            try await turn()
            #expect(layer.contents == nil && view.layer != nil)
        }
        do {
            let (store, model, source, view, layer) = try await setUp()
            view.stop()
            _ = try next(model, source, 1)
            try await turn()
            #expect(layer.contents == nil)
            store.stopCaptureAndPurge()
        }
    }
}
