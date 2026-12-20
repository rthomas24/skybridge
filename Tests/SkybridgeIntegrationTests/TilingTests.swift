import Foundation
import Testing
@testable import Skybridge

@Suite struct TilingTests {
    @Test(arguments: 2...6) func layoutsRespectOtherDisplaysAndControls(count: Int) throws {
        for display in [CGRect(x: -1440, y: 34, width: 1440, height: 840),
                        CGRect(x: 200, y: 920, width: 900, height: 1440)] {
            let frames = try TileGrid.frames(count: count, visible: display, primaryHeight: 900)
            #expect(frames.count == count)
            for (index, frame) in frames.enumerated() {
                #expect(frame.minX >= display.minX && frame.maxX <= display.maxX)
                #expect(frame.minY >= 900 - display.maxY + 72)
                #expect(frame.maxY <= 900 - display.minY)
                #expect(!frames.prefix(index).contains { frame.intersects($0) })
            }
        }
    }

    @Test func ambiguousOrMissingWindowsFailClosed() {
        let a = CGRect(x: 14, y: 35, width: 500, height: 300)
        #expect(TileGrid.uniqueIndex(a, in: [nil, a]) == 1)
        #expect(TileGrid.uniqueIndex(a, in: [a, a.offsetBy(dx: 1, dy: 1)]) == nil)
        #expect(TileGrid.uniqueIndex(a, in: [a.offsetBy(dx: 10, dy: 0)]) == nil)
        #expect(throws: TileFailure.self) {
            try TileGrid.frames(count: 7, visible: a, primaryHeight: 900)
        }
    }

    @MainActor @Test func partialMoveRollsBackInReverseAndFailedUndoCanRetry() {
        let batch = TileTransaction()
        var events: [Int] = []
        var blocked = true
        let moves = [
            TileTransaction.Move(apply: { events.append(1) }, undo: { events.append(-1) }),
            TileTransaction.Move(apply: {
                events.append(2)
                throw TileFailure("resize failed")
            }, undo: {
                events.append(-2)
                if blocked { throw TileFailure("unresponsive") }
            })
        ]
        #expect(throws: TileFailure.self) { try batch.run(moves) }
        #expect(events == [1, 2, -2, -1])
        #expect(batch.hasLayout)
        blocked = false
        #expect(throws: Never.self) { try batch.restore() }
        #expect(events == [1, 2, -2, -1, -2])
        #expect(!batch.hasLayout)
    }

    @MainActor @Test func undoCannotBeOverwritten() throws {
        let batch = TileTransaction()
        var changed = false
        let move = TileTransaction.Move(apply: { changed = true }, undo: { changed = false })
        try batch.run([move])
        #expect(changed && batch.hasLayout)
        #expect(throws: TileFailure.self) { try batch.run([move]) }
        try batch.restore()
        #expect(!changed && !batch.hasLayout)
    }
}
