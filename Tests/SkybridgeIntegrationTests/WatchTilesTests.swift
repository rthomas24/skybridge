import AppKit
import SkybridgeCore
import SkybridgeMap
import SwiftUI
import Testing
@testable import Skybridge

/// Windows made of flat rectangles. No desktop capture, Accessibility reads or system picker.
@MainActor private final class WatchBackend: CaptureBackend {
    var windows = (1...2).map { id in
        DiscoveredWindow(binding: WindowBinding(processID: 9_000_100 + Int32(id), windowID: UInt32(id)),
                         appName: "App \(id)", bundleID: "test.watch.\(id)", isOnScreen: true)
    }
    var sizes: [UInt32: CGSize] = [1: CGSize(width: 400, height: 300), 2: CGSize(width: 400, height: 300)]
    /// What each window shows: white, with these black rectangles, in points.
    var marks: [UInt32: [CGRect]] = [:]
    var picked = Set<UInt32>()
    var started: [(id: SourceID, settings: ThumbnailSettings)] = []
    var streams: [SourceID: (window: UInt32, shape: CGSize, send: @MainActor (CaptureEvent) -> Void)] = [:]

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
    func windowSize(of windowID: UInt32) -> CGSize? { sizes[windowID] }
    func startStream(for target: CaptureTarget, mode: CaptureMode, settings: ThumbnailSettings,
                     onEvent: @escaping @MainActor (CaptureEvent) -> Void) async throws {
        let window = target.binding.windowID
        started.append((target.sourceID, settings))
        streams[target.sourceID] = (window, sizes[window] ?? .zero, onEvent)
        send(target.sourceID)
    }
    func stopStream(sourceID: SourceID) { streams[sourceID] = nil }
    func stopAll() { streams = [:]; picked = [] }
    func captureStill(of target: CaptureTarget, mode: CaptureMode, maxPixelSize: CGSize) async throws -> CGImage {
        draw(target.binding.windowID, sizes[target.binding.windowID] ?? .zero)
    }

    /// The stream reports a new picture, in the shape it was started with.
    func send(_ id: SourceID) {
        guard let stream = streams[id] else { return }
        stream.send(.frame(draw(stream.window, stream.shape), capturedAt: Date()))
    }

    private func draw(_ window: UInt32, _ size: CGSize) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        for mark in marks[window] ?? [] {
            context.fill(CGRect(x: mark.minX, y: size.height - mark.maxY, width: mark.width, height: mark.height))
        }
        return context.makeImage()!
    }
}

@MainActor private struct Bench {
    let store = WorkspaceStore()
    let backend = WatchBackend()
    let map: MapModel
    let tiles = WatchTiles()

    init() async {
        map = MapFeature.install(into: store, backend: backend, discovery: PreviewDiscovery(windows: backend.windows))
        tiles.attach(to: store, map: map)
        await map.refresh()
        for _ in backend.windows { await map.pickWindow() }
        await until { map.frames.count == 2 }
    }

    func source(_ window: UInt32) -> Source { store.sources.first { $0.binding?.windowID == window }! }

    func until(_ done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Draws a box and waits for the tile to be live.
    @discardableResult
    func watch(_ window: UInt32, _ region: UnitRect, name: String = "") async throws -> WatchTile {
        #expect(await tiles.choose(on: source(window)) == nil)
        let draft = try #require(tiles.draft)
        draft.region = region
        draft.name = name
        tiles.commit()
        let tile = try #require(tiles.tiles.last)
        await until { isLive(tile) }
        #expect(isLive(tile))
        return tile
    }

    func show(_ marks: [CGRect], in window: UInt32) async {
        backend.marks[window] = marks
        backend.send(source(window).id)
        // Long enough for a crop to be made, also when nothing is expected to come of it.
        try? await Task.sleep(for: .milliseconds(80))
    }

    func isLive(_ tile: WatchTile) -> Bool { if case .live = tiles.state(of: tile) { true } else { false } }
    func changedAt(_ tile: WatchTile) -> Date? { tiles.picture(of: tile)?.changedAt }
    func message(_ tile: WatchTile) -> String? { tiles.state(of: tile).message }
}

@Suite @MainActor struct WatchTilesTests {
    /// 100 to 200 points across and 90 to 150 down, in a window of 400 by 300.
    private let box = UnitRect(x: 0.25, y: 0.3, width: 0.25, height: 0.2)

    @Test func aTileShowsExactlyTheBox() async throws {
        let bench = await Bench()
        bench.backend.marks[1] = [CGRect(x: 100, y: 90, width: 10, height: 10)]
        let tile = try await bench.watch(1, box)
        #expect(tile.name == "App 1")
        let image = try #require(bench.tiles.picture(of: tile)?.image)
        #expect(image.width == 100 && image.height == 60)
        let bitmap = NSBitmapImageRep(cgImage: image)
        #expect(try #require(bitmap.colorAt(x: 2, y: 2)).brightnessComponent < 0.1)
        #expect(try #require(bitmap.colorAt(x: 20, y: 20)).brightnessComponent > 0.9)
    }

    @Test func onlyAChangeInsideTheBoxCounts() async throws {
        let bench = await Bench()
        let tile = try await bench.watch(1, box)
        #expect(bench.changedAt(tile) == nil)
        // Just outside, and far away.
        await bench.show([CGRect(x: 80, y: 90, width: 20, height: 60), CGRect(x: 300, y: 10, width: 80, height: 80)], in: 1)
        #expect(bench.changedAt(tile) == nil)
        // The same picture again.
        await bench.show(bench.backend.marks[1]!, in: 1)
        #expect(bench.changedAt(tile) == nil)
        await bench.show([CGRect(x: 140, y: 110, width: 6, height: 9)], in: 1)
        let first = try #require(bench.changedAt(tile))
        await bench.show([CGRect(x: 140, y: 110, width: 6, height: 9), CGRect(x: 0, y: 0, width: 50, height: 50)], in: 1)
        #expect(bench.changedAt(tile) == first)
    }

    @Test func changesTooSmallToCountAddUp() async throws {
        let bench = await Bench()
        let tile = try await bench.watch(1, box)
        await bench.show([CGRect(x: 140, y: 110, width: 4, height: 1)], in: 1)
        #expect(bench.changedAt(tile) == nil)
        await bench.show([CGRect(x: 140, y: 110, width: 8, height: 1)], in: 1)
        #expect(bench.changedAt(tile) != nil)
    }

    @Test func aResizedWindowIsSaidSoAndComesBackAtItsOldSize() async throws {
        let bench = await Bench()
        let tile = try await bench.watch(1, box)
        bench.backend.sizes[1] = CGSize(width: 520, height: 300)
        await bench.show([], in: 1)
        #expect(bench.message(tile) == "Window changed size, choose the area again")
        #expect(bench.tiles.picture(of: tile)?.image == nil)
        // Opening a window inside Skybridge resizes it for a while.
        bench.backend.sizes[1] = CGSize(width: 400, height: 300)
        await bench.show([], in: 1)
        #expect(bench.isLive(tile))
    }

    @Test func choosingAgainAfterAResizeKeepsTheTile() async throws {
        let bench = await Bench()
        let tile = try await bench.watch(1, box, name: "Total")
        bench.backend.sizes[1] = CGSize(width: 600, height: 300)
        await bench.show([], in: 1)
        #expect(await bench.tiles.choose(on: bench.source(1), replacing: tile.id) == nil)
        #expect(bench.tiles.draft?.name == "Total")
        bench.tiles.draft?.region = .full
        bench.tiles.commit()
        let next = try #require(bench.tiles.tiles.first)
        #expect(bench.tiles.tiles.count == 1 && next.id == tile.id && next.name == "Total")
        await bench.until { bench.isLive(next) }
        #expect(bench.tiles.picture(of: next)?.image?.width == 600)
    }

    @Test func aStreamWithTheOldShapeIsStartedAgainAndNeverCropped() async throws {
        let bench = await Bench()
        let tile = try await bench.watch(1, box)
        let id = bench.source(1).id
        // The stream was started while the window had another shape.
        bench.backend.streams[id]?.shape = CGSize(width: 400, height: 200)
        let starts = bench.backend.started.count
        bench.backend.send(id)
        #expect(bench.backend.started.count == starts)
        await bench.until { bench.backend.started.count > starts && bench.isLive(tile) }
        #expect(bench.backend.started.count == starts + 1)
        #expect(bench.tiles.picture(of: tile)?.image?.height == 60)
    }

    @Test func aClosedWindowIsSaidSoAndANewWindowDoesNotTakeItsPlace() async throws {
        let bench = await Bench()
        let tile = try await bench.watch(1, box)
        bench.map.applyDiscovered([bench.backend.windows[1]])
        #expect(bench.message(tile) == "Window closed")
        #expect(bench.tiles.picture(of: tile)?.image == nil)
        var other = bench.backend.windows[0]
        other.binding.windowID = 77
        bench.map.applyDiscovered([other, bench.backend.windows[1]])
        #expect(bench.store.source(tile.sourceID)?.binding?.windowID == 77)
        #expect(bench.message(tile) == "Window closed")
    }

    @Test func stoppingTakesEveryPictureAway() async throws {
        let bench = await Bench()
        let tile = try await bench.watch(1, box)
        await bench.show([CGRect(x: 140, y: 110, width: 20, height: 20)], in: 1)
        #expect(bench.changedAt(tile) != nil)
        #expect(await bench.tiles.choose(on: bench.source(2)) == nil)
        #expect(bench.tiles.draft != nil)
        // A crop is under way when it stops. The screen lock and Return to Mac call this too.
        bench.backend.marks[1] = []
        bench.backend.send(bench.source(1).id)
        bench.store.stopCaptureAndPurge()
        try await Task.sleep(for: .milliseconds(80))
        #expect(bench.tiles.draft == nil)
        #expect(bench.tiles.picture(of: tile)?.image == nil)
        #expect(bench.changedAt(tile) == nil)
        #expect(bench.message(tile) == "Preview is off")
        #expect(bench.tiles.tiles == [tile])
        #expect(await bench.tiles.choose(on: tile.sourceID == bench.store.sources[0].id ? bench.store.sources[0] : bench.store.sources[1]) != nil)
    }

    @Test func removingThePreviewTakesThePictureOfThatWindowOnly() async throws {
        let bench = await Bench()
        let one = try await bench.watch(1, box), two = try await bench.watch(2, box)
        bench.map.revokePixels(for: one.sourceID)
        #expect(bench.message(one) == "Preview is off")
        #expect(bench.tiles.picture(of: one)?.image == nil)
        #expect(bench.isLive(two))
    }

    @Test func severalTilesShareOneSharpStream() async throws {
        let bench = await Bench()
        let id = bench.source(1).id
        #expect(bench.backend.started.allSatisfy { $0.settings == bench.map.capture.settings })
        let left = try await bench.watch(1, box)
        let right = try await bench.watch(1, UnitRect(x: 0.7, y: 0.3, width: 0.2, height: 0.2))
        #expect(bench.map.capture.activeStreamCount == 2 && bench.backend.streams.count == 2)
        #expect(bench.backend.started.last?.settings == .watched)
        await bench.show([CGRect(x: 300, y: 100, width: 20, height: 20)], in: 1)
        #expect(bench.changedAt(left) == nil && bench.changedAt(right) != nil)
        // The other window keeps its ordinary preview.
        #expect(bench.backend.started.filter { $0.id != id }.count == 1)

        bench.tiles.remove(left.id)
        #expect(bench.tiles.tiles == [right])
        bench.tiles.remove(right.id)
        let starts = bench.backend.started.count
        await bench.until { bench.backend.started.count > starts }
        #expect(bench.backend.started.last?.settings == bench.map.capture.settings)
        #expect(bench.map.capture.activeStreamCount == 2)
    }

    @Test func cancellingLeavesNoTileAndNoPicture() async throws {
        let bench = await Bench()
        #expect(await bench.tiles.choose(on: bench.source(1)) == nil)
        bench.tiles.draft?.region = box
        bench.tiles.cancel()
        #expect(bench.tiles.draft == nil && bench.tiles.tiles.isEmpty)
        bench.tiles.commit()
        #expect(bench.tiles.tiles.isEmpty)
    }

    @Test func theGlowIsBriefAndStillWithoutMotion() {
        let now = Date()
        #expect(WatchStyle.strength(nil, now: now, still: false) == 0)
        #expect(WatchStyle.strength(now, now: now, still: false) == 1)
        #expect(WatchStyle.strength(now - 1, now: now, still: true) == 1)
        #expect(WatchStyle.strength(now - 2, now: now, still: false) == 0)
        #expect(WatchStyle.strength(now - 2, now: now, still: true) == 0)
        #expect(WatchStyle.age(nil, now: now) == "No change yet")
        #expect(WatchStyle.age(now - 12, now: now) == "Changed 12 s ago")
    }

    @Test func aCoveredWindowIsNotSaidToBeUnchanged() {
        let now = Date()
        #expect(WatchStyle.age(nil, now: now) == "No change yet")
        #expect(WatchStyle.age(nil, now: now, covered: true) == "Covered, may be paused")
        #expect(WatchStyle.age(now.addingTimeInterval(-30), now: now, covered: true) == "Covered, may be paused")
        // It changed a moment ago, so its app is still drawing.
        #expect(WatchStyle.age(now.addingTimeInterval(-3), now: now, covered: true) == "Changed 3 s ago")
    }

    /// macOS treats a window as covering those below it unless it is a little see-through.
    @Test func theGridIsJustShortOfSolid() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless,
                              backing: .buffered, defer: true)
        window.alphaValue = DesktopSession.gridAlpha
        #expect(window.alphaValue < 1)
        // Less than one step of an 8-bit colour, so nothing below can be seen.
        #expect((1 - DesktopSession.gridAlpha) * 255 < 0.5)
    }
}
