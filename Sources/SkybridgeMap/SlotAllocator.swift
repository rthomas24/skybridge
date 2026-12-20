import Foundation
import SkybridgeCore

/// Gives each item a fixed cell in a grid of a set width and never moves it afterwards.
///
/// Guarantees, covered by tests:
/// - An item that already has a slot keeps exactly that slot, whatever else comes or goes.
/// - When an item leaves, its cell is left empty: nothing slides over to fill it.
/// - A new item takes the first empty cell in reading order (left to right, top to
///   bottom), or the next cell after the last one when there are no gaps.
/// - No two items share a cell.
/// - The same input always gives the same output.
public struct SlotAllocator: Hashable, Sendable {
    public let columns: Int

    public init(columns: Int) {
        self.columns = max(1, columns)
    }

    public func isValid(_ slot: MapSlot) -> Bool {
        slot.row >= 0 && slot.column >= 0 && slot.column < columns
    }

    /// Reading-order position of a slot.
    public func index(of slot: MapSlot) -> Int {
        slot.row * columns + slot.column
    }

    public func slot(at index: Int) -> MapSlot {
        MapSlot(column: index % columns, row: index / columns)
    }

    public func firstFree(occupied: Set<MapSlot>) -> MapSlot {
        var index = 0
        while occupied.contains(slot(at: index)) { index += 1 }
        return slot(at: index)
    }

    /// - Parameters:
    ///   - current: Slots already held. Entries for items no longer in `items` are dropped,
    ///     which frees their cells.
    ///   - items: Every item that should have a slot now, in a stable order. The order only
    ///     matters for items that are new.
    ///   - preferred: Where a new item would like to go, such as a slot saved in an earlier
    ///     session. Used only if that cell is valid and empty.
    public func assign<ID: Hashable>(
        current: [ID: MapSlot], items: [ID], preferred: [ID: MapSlot] = [:]
    ) -> [ID: MapSlot] {
        var result: [ID: MapSlot] = [:]
        var occupied = Set<MapSlot>()
        var pending: [ID] = []
        var seen = Set<ID>()

        for id in items where seen.insert(id).inserted {
            if let slot = current[id], isValid(slot), occupied.insert(slot).inserted {
                result[id] = slot
            } else {
                pending.append(id)
            }
        }
        for id in pending {
            let slot: MapSlot
            if let wanted = preferred[id], isValid(wanted), !occupied.contains(wanted) {
                slot = wanted
            } else {
                slot = firstFree(occupied: occupied)
            }
            occupied.insert(slot)
            result[id] = slot
        }
        return result
    }

    /// Number of rows needed to show every slot in use.
    public func rowCount(for slots: some Sequence<MapSlot>) -> Int {
        (slots.map(\.row).max() ?? -1) + 1
    }
}

/// A group of tiles on the Map: one per confirmed task, plus the index of windows that
/// belong to no task.
public enum NeighbourhoodID: Hashable, Sendable {
    case task(TaskID)
    case unassigned
}

/// Where everything is on the Map. Held in memory for the session and mirrored into the
/// `mapSlot` fields of tasks and sources so it survives a relaunch.
public struct MapLayoutState: Equatable, Sendable {
    /// False until the first layout pass, which is the only pass that reads saved slots.
    public var isRestored = false
    public var taskSlots: [TaskID: MapSlot] = [:]
    public var sourceSlots: [NeighbourhoodID: [SourceID: MapSlot]] = [:]

    public init() {}

    public func slot(of sourceID: SourceID, in neighbourhood: NeighbourhoodID) -> MapSlot? {
        sourceSlots[neighbourhood]?[sourceID]
    }

    public func sourceID(at slot: MapSlot, in neighbourhood: NeighbourhoodID) -> SourceID? {
        sourceSlots[neighbourhood]?.first { $0.value == slot }?.key
    }

    public func taskID(at slot: MapSlot) -> TaskID? {
        taskSlots.first { $0.value == slot }?.key
    }
}

/// Lays out task neighbourhoods and the tiles inside them. Pure.
///
/// A source can belong to several tasks and has a tile in each. Its saved `mapSlot` is its
/// cell in its home neighbourhood: the first confirmed task that lists it, or the
/// unassigned index. Cells in its other neighbourhoods are kept for the session and are
/// rebuilt in task order after a relaunch.
public struct MapLayoutEngine: Hashable, Sendable {
    public var taskGrid: SlotAllocator
    public var tileGrid: SlotAllocator
    public var unassignedGrid: SlotAllocator

    public init(taskColumns: Int = 2, tileColumns: Int = 2, unassignedColumns: Int = 1) {
        taskGrid = SlotAllocator(columns: taskColumns)
        tileGrid = SlotAllocator(columns: tileColumns)
        unassignedGrid = SlotAllocator(columns: unassignedColumns)
    }

    public func grid(for neighbourhood: NeighbourhoodID) -> SlotAllocator {
        neighbourhood == .unassigned ? unassignedGrid : tileGrid
    }

    /// The first confirmed task that lists the source, or the unassigned index.
    public func home(of sourceID: SourceID, tasks: [WorkTask]) -> NeighbourhoodID {
        tasks.first { $0.isConfirmed && $0.sourceIDs.contains(sourceID) }
            .map { .task($0.id) } ?? .unassigned
    }

    public func update(
        _ state: MapLayoutState, tasks: [WorkTask], sources: [Source]
    ) -> MapLayoutState {
        var next = MapLayoutState()
        next.isRestored = true
        let restoring = !state.isRestored
        let confirmed = tasks.filter(\.isConfirmed)
        let known = Set(sources.map(\.id))

        var savedTaskSlots: [TaskID: MapSlot] = [:]
        if restoring {
            for task in confirmed { savedTaskSlots[task.id] = task.mapSlot }
        }
        next.taskSlots = taskGrid.assign(
            current: state.taskSlots, items: confirmed.map(\.id), preferred: savedTaskSlots)

        var savedSourceSlots: [SourceID: MapSlot] = [:]
        if restoring {
            for source in sources { savedSourceSlots[source.id] = source.mapSlot }
        }

        func place(_ members: [SourceID], in neighbourhood: NeighbourhoodID) {
            let preferred = savedSourceSlots.filter { home(of: $0.key, tasks: tasks) == neighbourhood }
            next.sourceSlots[neighbourhood] = grid(for: neighbourhood).assign(
                current: state.sourceSlots[neighbourhood] ?? [:], items: members,
                preferred: preferred)
        }

        var assigned = Set<SourceID>()
        for task in confirmed {
            let members = task.sourceIDs.filter(known.contains)
            assigned.formUnion(members)
            place(members, in: .task(task.id))
        }
        place(sources.map(\.id).filter { !assigned.contains($0) }, in: .unassigned)
        return next
    }
}
