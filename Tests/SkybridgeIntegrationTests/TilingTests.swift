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

extension TilingTests {
    @Test func previewAndRealWindowOrderAgree() throws {
        let screen = CGRect(x: -1600, y: 0, width: 1600, height: 992)
        for focus in [true, false] {
            for count in 2...6 {
                let preview = DesktopLayout.frames(count: count, in: CGSize(width: 1600, height: 920), focus: focus)
                let actual = try TileGrid.frames(count: count, visible: screen, primaryHeight: 1000, focus: focus)
                for (slot, applied) in zip(preview, actual) {
                    #expect(TileGrid.matches(slot.offsetBy(dx: -1600, dy: 80), applied))
                }
            }
        }
    }

    @Test func boundedReadbackOnlyWaitsForDelayedFrames() throws {
        let target = CGRect(x: 10, y: 20, width: 640, height: 480)
        var pauses: [TimeInterval] = []
        try TileGrid.verify(target, label: "A", pause: { pauses.append($0) }) { target }
        #expect(pauses.isEmpty)
        var samples: [CGRect?] = [nil, .zero, target]
        try TileGrid.verify(target, label: "A", pause: { pauses.append($0) }) { samples.removeFirst() }
        #expect(pauses.count == 2)
        pauses = []
        do {
            try TileGrid.verify(target, label: "A", pause: { pauses.append($0) }) { .zero }
            Issue.record("A persistent mismatch must fail")
        } catch {
            #expect(error.localizedDescription.contains(TileGrid.describe(target)))
            #expect(error.localizedDescription.contains(TileGrid.describe(.zero)))
        }
        #expect(pauses.count <= 6 && pauses.reduce(0, +) < 0.23)
    }

    @MainActor @Test func failedPreflightDoesNotOverwriteAChangedWindow() {
        let transaction = TileTransaction()
        var touched = false
        let move = TileTransaction.Move(preflight: { throw TileFailure("changed") },
                                        apply: { touched = true }, undo: { touched = true })
        #expect(throws: TileFailure.self) { try transaction.run([move]) }
        #expect(!touched && !transaction.hasLayout)
    }

    @MainActor @Test func failedRollbackRetainsOriginalDiagnostic() {
        let transaction = TileTransaction()
        do {
            try transaction.run([.init(apply: { throw TileFailure("primary") },
                                       undo: { throw TileFailure("secondary") })])
            Issue.record("Rollback should fail")
        } catch {
            #expect(error.localizedDescription.contains("primary"))
            #expect(error.localizedDescription.contains("secondary"))
        }
    }
}
