import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeMap

@Suite struct SlotAllocatorTests {
    @Test func newItemsFillInReadingOrder() {
        let grid = SlotAllocator(columns: 2)
        let slots = grid.assign(current: [:], items: ["a", "b", "c"])
        #expect(slots == ["a": MapSlot(column: 0, row: 0), "b": MapSlot(column: 1, row: 0),
                          "c": MapSlot(column: 0, row: 1)])
    }

    @Test func gapsStayAndTheNextItemTakesTheFirstGap() {
        let grid = SlotAllocator(columns: 2)
        var slots = grid.assign(current: [:], items: ["a", "b", "c", "d"])
        slots = grid.assign(current: slots, items: ["a", "c", "d"])
        #expect(slots["c"] == MapSlot(column: 0, row: 1))
        #expect(slots["d"] == MapSlot(column: 1, row: 1))
        #expect(!slots.values.contains(MapSlot(column: 1, row: 0)))
        slots = grid.assign(current: slots, items: ["a", "c", "d", "e", "f"])
        #expect(slots["e"] == MapSlot(column: 1, row: 0))
        #expect(slots["f"] == MapSlot(column: 0, row: 2))
    }

    @Test func preferredSlotsAreHonouredOnlyWhenFreeAndValid() {
        let grid = SlotAllocator(columns: 2)
        let slots = grid.assign(
            current: ["a": MapSlot(column: 1, row: 1)], items: ["a", "b", "c", "d"],
            preferred: ["b": MapSlot(column: 1, row: 1), "c": MapSlot(column: 0, row: 3),
                        "d": MapSlot(column: 5, row: 0)])
        #expect(slots["a"] == MapSlot(column: 1, row: 1))
        #expect(slots["b"] == MapSlot(column: 0, row: 0))
        #expect(slots["c"] == MapSlot(column: 0, row: 3))
        #expect(slots["d"] == MapSlot(column: 1, row: 0))
    }

    @Test func damagedInputNeverSharesACell() {
        let grid = SlotAllocator(columns: 3)
        let same = MapSlot(column: 0, row: 0)
        let slots = grid.assign(
            current: ["a": same, "b": same, "c": MapSlot(column: 9, row: 0), "d": MapSlot(column: 0, row: -1)],
            items: ["a", "b", "c", "d"])
        #expect(slots["a"] == same)
        #expect(Set(slots.values).count == 4)
        #expect(slots.values.allSatisfy(grid.isValid))
    }

    /// Property: across random arrivals and departures, an item that stays never moves,
    /// no cell is shared, and a newcomer takes the first free cell.
    @Test(arguments: [1, 2, 3, 4, 7])
    func survivorsNeverMove(columns: Int) {
        let grid = SlotAllocator(columns: columns)
        for seed in 0..<40 {
            var generator = SeededGenerator(seed: UInt64(seed * 31 + columns))
            var items: [Int] = []
            var slots: [Int: MapSlot] = [:]
            var nextID = 0
            for _ in 0..<80 {
                let before = slots
                if !items.isEmpty, Int.random(in: 0..<3, using: &generator) == 0 {
                    let count = Int.random(in: 1...min(3, items.count), using: &generator)
                    for _ in 0..<count where !items.isEmpty {
                        items.remove(at: Int.random(in: 0..<items.count, using: &generator))
                    }
                }
                var added: [Int] = []
                for _ in 0..<Int.random(in: 0...3, using: &generator) {
                    items.append(nextID)
                    added.append(nextID)
                    nextID += 1
                }
                items.shuffle(using: &generator)
                slots = grid.assign(current: slots, items: items)

                #expect(Set(slots.keys) == Set(items))
                #expect(Set(slots.values).count == slots.count)
                #expect(slots.values.allSatisfy(grid.isValid))
                for (id, slot) in slots where before[id] != nil {
                    #expect(before[id] == slot, "item \(id) moved")
                }
                // Newcomers took the lowest free cells left by the survivors.
                let survivorCells = Set(slots.filter { before[$0.key] != nil }.values)
                var expected: [Int] = []
                var index = 0
                while expected.count < added.count {
                    if !survivorCells.contains(grid.slot(at: index)) { expected.append(index) }
                    index += 1
                }
                let got = added.compactMap { slots[$0] }.map(grid.index(of:)).sorted()
                #expect(got == expected)
            }
        }
    }
}

@MainActor @Suite struct MapLayoutTests {
    let engine = MapLayoutEngine()

    @Test func unassignedSourcesAndTasksGetStableCells() {
        let store = WorkspaceStore()
        let sources = (1...4).map { store.addSource(from: window(UInt32($0))) }
        var state = engine.update(MapLayoutState(), tasks: store.tasks, sources: store.sources)
        #expect(state.sourceSlots[.unassigned]?.count == 4)
        #expect(state.slot(of: sources[2].id, in: .unassigned) == MapSlot(column: 0, row: 2))

        let task = store.addTask(name: "Launch")
        store.assign(sources[1].id, to: task.id)
        state = engine.update(state, tasks: store.tasks, sources: store.sources)
        #expect(state.taskSlots[task.id] == MapSlot(column: 0, row: 0))
        #expect(state.slot(of: sources[1].id, in: .task(task.id)) == MapSlot(column: 0, row: 0))
        // The others did not move up to fill the gap in the index.
        #expect(state.slot(of: sources[1].id, in: .unassigned) == nil)
        #expect(state.slot(of: sources[2].id, in: .unassigned) == MapSlot(column: 0, row: 2))
        #expect(state.slot(of: sources[3].id, in: .unassigned) == MapSlot(column: 0, row: 3))
    }

    @Test func unconfirmedTasksHaveNoNeighbourhood() {
        let store = WorkspaceStore()
        let source = store.addSource(from: window(1))
        let task = store.addTask(name: "Maybe", confirmed: false)
        store.assign(source.id, to: task.id)
        var state = engine.update(MapLayoutState(), tasks: store.tasks, sources: store.sources)
        #expect(state.taskSlots.isEmpty)
        #expect(state.slot(of: source.id, in: .unassigned) != nil)
        store.confirmTask(task.id)
        state = engine.update(state, tasks: store.tasks, sources: store.sources)
        #expect(state.taskSlots[task.id] != nil)
        #expect(state.slot(of: source.id, in: .task(task.id)) != nil)
    }

    @Test func aSourceInTwoTasksHasATileInEach() {
        let store = WorkspaceStore()
        let shared = store.addSource(from: window(1))
        let a = store.addTask(name: "Alpha")
        let b = store.addTask(name: "Beta")
        store.assign(shared.id, to: a.id)
        store.assign(shared.id, to: b.id)
        let state = engine.update(MapLayoutState(), tasks: store.tasks, sources: store.sources)
        #expect(state.slot(of: shared.id, in: .task(a.id)) != nil)
        #expect(state.slot(of: shared.id, in: .task(b.id)) != nil)
        #expect(engine.home(of: shared.id, tasks: store.tasks) == .task(a.id))
    }

    /// Property: whatever tasks and sources come and go, a tile that stays in a
    /// neighbourhood keeps its cell, and a task that stays keeps its cell.
    @Test func nothingThatStaysEverMoves() {
        for seed in 0..<25 {
            var generator = SeededGenerator(seed: UInt64(seed))
            let store = WorkspaceStore()
            var state = MapLayoutState()
            var nextWindow: UInt32 = 1
            for _ in 0..<40 {
                switch Int.random(in: 0..<6, using: &generator) {
                case 0, 1:
                    store.addSource(from: window(nextWindow)); nextWindow += 1
                case 2:
                    if store.tasks.count < 6 { store.addTask(name: "T\(store.tasks.count)") }
                case 3:
                    if let s = store.sources.randomElement(using: &generator),
                       let t = store.tasks.randomElement(using: &generator) {
                        store.assign(s.id, to: t.id)
                    }
                case 4:
                    if let t = store.tasks.randomElement(using: &generator),
                       let s = t.sourceIDs.randomElement(using: &generator) {
                        store.unassign(s, from: t.id)
                    }
                default:
                    if Bool.random(using: &generator), let s = store.sources.randomElement(using: &generator) {
                        store.removeSource(s.id)
                    } else if store.tasks.count > 1, let t = store.tasks.randomElement(using: &generator) {
                        store.removeTask(t.id)
                    }
                }
                let next = engine.update(state, tasks: store.tasks, sources: store.sources)
                for (task, slot) in next.taskSlots where state.taskSlots[task] != nil {
                    #expect(state.taskSlots[task] == slot)
                }
                for (neighbourhood, slots) in next.sourceSlots {
                    #expect(Set(slots.values).count == slots.count)
                    for (source, slot) in slots {
                        if let earlier = state.sourceSlots[neighbourhood]?[source] {
                            #expect(earlier == slot)
                        }
                    }
                }
                state = next
            }
        }
    }

    @Test func positionsSurviveARelaunchThroughTheModel() {
        let first = Harness()
        first.model.applyDiscovered((1...5).map { window(UInt32($0), title: "W\($0)") })
        let task = first.model.createTask(named: "Launch")!
        first.model.setMembership(of: first.store.sources[3].id, in: task.id, isMember: true)
        first.model.removeSource(first.store.sources[1].id)
        let homeSlots = Dictionary(uniqueKeysWithValues: first.store.sources.map { ($0.id, $0.mapSlot) })
        #expect(homeSlots.values.allSatisfy { $0 != nil })
        // The removed tile left a gap at row 1 that is still a gap.
        #expect(!first.model.layout.sourceSlots[.unassigned]!.values.contains(MapSlot(column: 0, row: 1)))

        let second = Harness()
        second.store.restore(first.store.snapshot())
        second.model.relayout()
        for source in second.store.sources {
            let home = second.model.layoutEngine.home(of: source.id, tasks: second.store.tasks)
            #expect(second.model.layout.slot(of: source.id, in: home) == homeSlots[source.id]!)
        }
        #expect(second.model.layout.taskSlots[task.id] == first.model.layout.taskSlots[task.id])
    }
}
