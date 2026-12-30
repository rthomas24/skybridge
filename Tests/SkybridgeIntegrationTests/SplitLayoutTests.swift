import CoreGraphics
import SkybridgeCore
import Testing
@testable import Skybridge

@Suite struct SplitLayoutTests {
    private let stage = CGRect(x: 264, y: 44, width: 1400, height: 900)
    private func window(_ id: UInt32) -> WindowBinding { WindowBinding(processID: 1, windowID: id) }
    private var points: [CGPoint] {
        stride(from: 0.03, to: 1, by: 0.047).flatMap { x in
            stride(from: 0.03, to: 1, by: 0.047).map { CGPoint(x: stage.minX + $0 * stage.width, y: stage.minY + x * stage.height) }
        }
    }

    /// The windows fill the stage exactly once.
    private func isWhole(_ layout: SplitLayout) -> Bool {
        layout.panes.reduce(0) { $0 + $1.cells.count } == 4
            && layout.panes.reduce(into: SplitLayout.Cells()) { $0.formUnion($1.cells) } == .all
            && layout.panes.allSatisfy { [.all, .left, .right, .top, .bottom].contains($0.cells) || $0.cells.count == 1 }
    }

    /// Every arrangement that drags and removals can reach. Which window is which makes no
    /// difference to the rules, so arrangements count as the same if only the numbers differ.
    @Test func everyArrangementFillsTheStage() {
        var seen = Set<[SplitLayout.Cells]>(), next = [SplitLayout(window(1))]
        while let layout = next.popLast() {
            guard seen.insert(layout.panes.map(\.cells)).inserted else { continue }
            #expect(isWhole(layout), "\(layout)")
            for id in 1...5 as ClosedRange<UInt32> {
                let without = layout.removing(window(id))
                if without.count > 0 { next.append(without) }
                for point in points {
                    guard let drop = layout.dropping(window(id), at: point, in: stage) else { continue }
                    #expect(drop.layout.contains(window(id)) && stage.contains(drop.region))
                    if !layout.contains(window(id)) {
                        #expect(drop.layout.count == min(4, layout.count + 1))
                        // It lands under the pointer, give or take the line between.
                        #expect(drop.region.insetBy(dx: -SplitLayout.gap, dy: -SplitLayout.gap).contains(point))
                    } else { #expect(drop.layout.count == layout.count) }
                    if !seen.contains(drop.layout.panes.map(\.cells)) { next.append(drop.layout) }
                }
            }
        }
        // One window, two halves either way, a half and two quarters on each side, and four.
        #expect(Set(seen.map(Set.init)).count == 8)
    }

    /// A window dragged by its title bar keeps its shape, everything stays filled, and holding
    /// it still never makes the others jump, also where a window needs more than half.
    @Test func draggingAWindowInsideTheSplitRearrangesTheOthers() {
        var layouts = [SplitLayout(window(1))], seen = Set<[SplitLayout.Cells]>()
        for id in 2...4 as ClosedRange<UInt32> {
            layouts += layouts.filter { $0.count == id - 1 }.flatMap { layout in points.compactMap { layout.dropping(window(id), at: $0, in: stage)?.layout } }
                .filter { seen.insert($0.panes.map(\.cells)).inserted }
        }
        #expect(Set(layouts.map(\.count)) == [1, 2, 3, 4])
        // Also past the stage, where a dragged window's centre can be.
        let centers = (0..<81).map { CGPoint(x: stage.minX + stage.width * (CGFloat($0 % 9) / 7 - 0.07), y: stage.minY + stage.height * (CGFloat($0 / 9) / 7 - 0.07)) }
        for layout in layouts {
            for own in layout.panes {
                #expect(Set(layout.arrangements(moving: own.window).map { $0.panes.first { $0.window == own.window }!.cells }).count
                        == [4: 1, 2: 2, 1: 4][own.cells.count])
                for wide in [nil, window(1), window(2)] {
                    let least = wide.map { [$0: CGSize(width: 900, height: 600)] } ?? [:]
                    let wrong = centers.filter { point in
                        let next = layout.moving(own.window, center: point, in: stage, least: least, present: layout)
                        return !isWhole(next) || Set(next.windows) != Set(layout.windows)
                            || next.panes.first { $0.window == own.window }?.cells.count != own.cells.count
                            || layout.moving(own.window, center: point, in: stage, least: least, present: next) != next
                    }
                    #expect(wrong.isEmpty, "\(layout)")
                }
            }
        }
    }

    @Test func theFirstDropFollowsTheNearestEdge() {
        let one = SplitLayout(window(1))
        func region(_ x: CGFloat, _ y: CGFloat) -> CGRect? {
            one.dropping(window(2), at: CGPoint(x: stage.minX + x * stage.width, y: stage.minY + y * stage.height), in: stage)?.region
        }
        #expect(region(0.1, 0.5)?.origin == stage.origin && region(0.1, 0.5)?.height == stage.height)
        #expect(region(0.9, 0.5)?.maxX == stage.maxX && region(0.9, 0.5)?.height == stage.height)
        #expect(region(0.5, 0.05)?.origin == stage.origin && region(0.5, 0.05)?.width == stage.width)
        #expect(region(0.5, 0.95)?.maxY == stage.maxY && region(0.5, 0.95)?.width == stage.width)
    }

    @Test func aFourthWindowIsAlwaysAddedNeverSwappedIn() {
        var layout = SplitLayout(window(1))
        layout = layout.dropping(window(2), at: CGPoint(x: stage.maxX - 5, y: stage.midY), in: stage)!.layout
        layout = layout.dropping(window(3), at: CGPoint(x: stage.maxX - 5, y: stage.maxY - 5), in: stage)!.layout
        for point in points {
            let drop = layout.dropping(window(4), at: point, in: stage)
            #expect(drop?.replaces == nil && drop?.layout.count == 4)
        }
    }

    @Test func theLineMovesOnlyAsFarAsNeeded() {
        let layout = SplitLayout(window(1)).dropping(window(2), at: CGPoint(x: stage.maxX - 5, y: stage.midY), in: stage)!.layout
        #expect(layout.frames(in: stage)[window(1)]?.width == 695)
        #expect(layout.frames(in: stage, least: [window(1): CGSize(width: 800, height: 0)])[window(1)]?.width == 800)
        let both = layout.frames(in: stage, least: [window(1): CGSize(width: 800, height: 0), window(2): CGSize(width: 800, height: 0)])
        #expect(both[window(1)]?.width == 695 && both[window(2)]?.width == 695)
    }

    // MARK: Moving the lines

    /// Two, three and four windows, each with every edge pulled every way.
    @Test func pullingAnEdgeMovesTheLineForEveryWindowBesideIt() {
        var layouts = [SplitLayout(window(1))], seen = Set<[SplitLayout.Cells]>()
        for id in 2...4 as ClosedRange<UInt32> {
            layouts += layouts.filter { $0.count == id - 1 }.flatMap { layout in points.compactMap { layout.dropping(window(id), at: $0, in: stage)?.layout } }
                .filter { seen.insert($0.panes.map(\.cells)).inserted }
        }
        for layout in layouts {
            let before = layout.frames(in: stage)
            for pane in layout.panes {
                let rest = before[pane.window]!
                for (dx, dy, dw, dh) in [(-150.0, 0.0, 150.0, 0.0), (0, 0, 150, 0), (0, -90, 0, 90), (0, 0, 0, 90), (120, 0, -120, 0), (0, 0, -120, -90), (0, 0, 150, 90), (0, 0, 5000, 5000), (0, 0, -5000, 0)] {
                    let pulled = CGRect(x: rest.minX + dx, y: rest.minY + dy, width: rest.width + dw, height: rest.height + dh)
                    let next = layout.stretching(pane.window, from: rest, to: pulled, in: stage)
                    let after = next.frames(in: stage)
                    // The same places, only other sizes, and still full with the same gap.
                    #expect(next.panes == layout.panes)
                    #expect(after.values.allSatisfy { stage.contains($0) && $0.width >= SplitLayout.smallest && $0.height >= SplitLayout.smallest })
                    for (a, cell) in after { for (b, other) in after where a != b {
                        #expect(!cell.insetBy(dx: 1 - SplitLayout.gap, dy: 1 - SplitLayout.gap).intersects(other))
                    } }
                    let mine = after[pane.window]!
                    // An inner edge goes where it was pulled. An outer edge stays at the stage.
                    if abs(dw) < 1000, abs(dh) < 1000 {
                        #expect(abs(mine.maxX - (rest.maxX == stage.maxX ? stage.maxX : pulled.maxX)) <= 1)
                        #expect(abs(mine.minX - (rest.minX == stage.minX ? stage.minX : pulled.minX)) <= 1)
                        #expect(abs(mine.maxY - (rest.maxY == stage.maxY ? stage.maxY : pulled.maxY)) <= 1)
                        #expect(abs(mine.minY - (rest.minY == stage.minY ? stage.minY : pulled.minY)) <= 1)
                    }
                    #expect(next.settled(in: stage, least: [:]).frames(in: stage) == after)
                }
            }
        }
    }

    @Test func theLineStaysForAWindowThatWillNotGetSmaller() {
        let two = SplitLayout(window(1)).dropping(window(2), at: CGPoint(x: stage.maxX - 5, y: stage.midY), in: stage)!.layout
        let rest = two.frames(in: stage)[window(2)]!
        let pulled = CGRect(x: rest.minX - 400, y: rest.minY, width: rest.width + 400, height: rest.height)
        let least = [window(1): CGSize(width: 500, height: 300)]
        let next = two.stretching(window(2), from: rest, to: pulled, in: stage, least: least)
        #expect(next.frames(in: stage, least: least)[window(1)]?.width == 500)
        #expect(next.settled(in: stage, least: least).frames(in: stage)[window(1)]?.width == 500)
    }

    @Test func aLineStaysWhileWindowsComeAndGoAndEndsWithTheSplit() {
        let two = SplitLayout(window(1)).dropping(window(2), at: CGPoint(x: stage.maxX - 5, y: stage.midY), in: stage)!.layout
        let rest = two.frames(in: stage)[window(1)]!
        let wide = two.stretching(window(1), from: rest, to: CGRect(x: rest.minX, y: rest.minY, width: rest.width + 200, height: rest.height), in: stage)
        let three = wide.dropping(window(3), at: CGPoint(x: stage.maxX - 5, y: stage.maxY - 5), in: stage)!
        #expect(three.layout.frames(in: stage)[window(1)]?.width == rest.width + 200)
        #expect(three.region == three.layout.frames(in: stage)[window(3)] && three.layout.down == 0.5)
        #expect(three.layout.removing(window(3)).across == wide.across)
        #expect(wide.removing(window(2)) == SplitLayout(window(1)))
        // Changing places leaves the line where it is.
        #expect(wide.arrangements(moving: window(1)).allSatisfy { $0.across == wide.across })
    }
}
