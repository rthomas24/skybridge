import Foundation
import SkybridgeCore
import Testing
@testable import Skybridge

@Suite struct DesktopTests {
    @Test func projectionKeepsLeftDisplayAndLetterboxesTheDesktop() {
        let map = OutlineMap(desktop: CGRect(x: -1000, y: -100, width: 2000, height: 1000))
        let left = CGRect(x: -1000, y: -100, width: 1000, height: 1000)
        #expect(map.project(left, into: CGSize(width: 300, height: 200)) ==
                CGRect(x: 0, y: 25, width: 150, height: 150))
    }

    @Test func layoutsFitWithoutOverlap() {
        for size in [CGSize(width: 1440, height: 760), CGSize(width: 800, height: 1080)] {
            for count in 1...12 {
                for focus in [true, false] {
                    let frames = DesktopLayout.frames(count: count, in: size, focus: focus)
                    #expect(frames.count == count)
                    for (i, frame) in frames.enumerated() {
                        #expect(!frame.isEmpty)
                        #expect(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(frame))
                        #expect(!frames.prefix(i).contains(where: frame.intersects))
                    }
                }
            }
        }
    }

    @Test @MainActor func groupDoesNotCollectNewWindowsOrReplacements() {
        let store = WorkspaceStore()
        func add(_ number: UInt32) -> Source {
            let source = store.addSource(from: DiscoveredWindow(
                binding: WindowBinding(processID: 20, windowID: number),
                appName: "Fixture", bundleID: "example.fixture"))
            store.updateSource(source.id) { $0.availability = .available }
            return source
        }
        let a = add(1), b = add(2)
        var group = WindowGroupSelection()
        group.toggle([a, b])
        _ = add(3)
        #expect(group.resolve(in: store.sources, privacy: store.privacy).map(\.id) == [a.id, b.id])
        store.updateSource(a.id) { $0.binding?.processID = 30 }
        #expect(group.resolve(in: store.sources, privacy: store.privacy).map(\.id) == [b.id])
        store.privacy.excludedBundleIDs.insert("example.fixture")
        #expect(group.resolve(in: store.sources, privacy: store.privacy).isEmpty)
    }
}

@Suite struct PreviewSizingTests {
    @Test func smallWindowsRemainNativeUntilEnlarged() {
        let size = CGSize(width: 540, height: 452)
        let pane = CGSize(width: 925, height: 820)
        for scale in [1.0, 2.0] {
            let pixels = CGSize(width: 540 * scale, height: 452 * scale)
            #expect(PreviewSizing.fit(pixels: pixels, native: size, available: pane, enlarge: false) == size)
            #expect(PreviewSizing.fit(pixels: pixels, native: size, available: pane, enlarge: true).width == 925)
        }
    }
    @Test func largeWindowsFitWithoutCropping() {
        let size = PreviewSizing.fit(pixels: CGSize(width: 1920, height: 1080), native: nil,
                                     available: CGSize(width: 800, height: 300), enlarge: false)
        #expect(size.height == 300 && size.width < 800)
    }
}

@Suite struct CompactLayoutTests {
    @Test func smallWindowsStayAtOriginalScaleWithinTheirOwnCells() throws {
        let original = CGRect(x: 700, y: 400, width: 540, height: 452)
        for n in [2,4] {
            let cells = try TileGrid.frames(count: n, visible: CGRect(x: 0, y: 0, width: 1920, height: 979), primaryHeight: 1080)
            for cell in cells {
                let target = TileGrid.placement(original, in: cell)
                #expect(target.size == original.size)
                #expect(abs(target.midX - cell.midX) <= 0.5)
            }
        }
    }
}
