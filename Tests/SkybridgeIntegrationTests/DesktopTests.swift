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
