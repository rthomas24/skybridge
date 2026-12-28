import Foundation

/// One row of a tab list. The number stays with the tab while it is open, which its place
/// in the browser does not: browsers list their front window first.
struct TabRow: Identifiable, Equatable {
    let id: Int
    let tab: BrowserTab
}

/// Keeps the tab list in the order the person dragged it into, while tabs open, close, load
/// new pages and change windows. Only Skybridge's own list: the browser is not touched.
/// Until the first drag the list is as the browser reports it. Kept in memory only, with a
/// number computed from each title instead of the title.
struct TabOrder {
    private struct Slot {
        let key: Int
        var processID: Int32
        var window: Int
        var index: Int
        var title: Int
        /// False while its whole window is out of the list, for example minimized.
        var present = true
    }
    private struct Place: Hashable {
        let processID: Int32
        let window: Int
    }

    /// How many tabs of windows out of sight are remembered.
    static let memory = 200
    private var slots: [Slot] = []
    private var nextKey = 0
    private(set) var isManual = false

    /// The person's new order for the rows on show.
    mutating func arrange(_ keys: [Int]) {
        let known = Dictionary(uniqueKeysWithValues: slots.map { ($0.key, $0) })
        slots = Reorder.refill(slots.map(\.key), with: keys.filter { known[$0] != nil }).compactMap { known[$0] }
        isManual = true
    }

    /// Takes a new reading of the tabs and returns them in the order to show.
    mutating func follow(_ tabs: [BrowserTab]) -> [TabRow] {
        let titles = tabs.map(\.title.hashValue)
        let windows = pair(tabs, titles)
        var free = Set(slots.indices)
        var found: [Int: Int] = [:]
        func take(_ tab: Int, _ slot: Int?) {
            guard let slot else { return }
            found[tab] = slot
            free.remove(slot)
        }
        func isIn(_ slot: Int, _ window: Place?) -> Bool {
            slots[slot].present && Place(processID: slots[slot].processID, window: slots[slot].window) == window
        }
        func old(_ tab: Int) -> Place? { windows[Place(processID: tabs[tab].processID, window: tabs[tab].window)] }

        // The same title in the same place of the same window, then elsewhere in that window,
        // then in another window of the browser, or in one that was out of sight.
        for tab in tabs.indices {
            guard let window = old(tab) else { continue }
            take(tab, free.first { isIn($0, window) && slots[$0].index == tabs[tab].index && slots[$0].title == titles[tab] })
        }
        for tab in tabs.indices where found[tab] == nil {
            guard let window = old(tab) else { continue }
            take(tab, free.sorted().first { isIn($0, window) && slots[$0].title == titles[tab] })
        }
        for tab in tabs.indices where found[tab] == nil {
            take(tab, free.sorted().first { slots[$0].processID == tabs[tab].processID && slots[$0].title == titles[tab] })
        }
        // As many tabs left as places left in a window: they loaded other pages.
        for (now, then) in windows {
            let left = tabs.indices.filter {
                found[$0] == nil && Place(processID: tabs[$0].processID, window: tabs[$0].window) == now
            }
            let places = free.filter { isIn($0, then) }.sorted { slots[$0].index < slots[$1].index }
            if left.count == places.count { zip(left, places).forEach { take($0, $1) } }
        }

        // A tab gone from a window that is still there was closed. A window gone as a whole
        // may be minimized, so its tabs keep their places for when it is back.
        let closed = Set(free.filter { slot in !isManual || windows.values.contains { isIn(slot, $0) } })
        for slot in free { slots[slot].present = false }
        var keys = [Int]()
        for tab in tabs.indices {
            let key: Int
            if let slot = found[tab] { key = slots[slot].key } else { key = nextKey; nextKey += 1 }
            keys.append(key)
        }
        let updated = Dictionary(uniqueKeysWithValues: tabs.indices.map { tab in
            (keys[tab], Slot(key: keys[tab], processID: tabs[tab].processID, window: tabs[tab].window,
                             index: tabs[tab].index, title: titles[tab]))
        })
        var next = slots.indices.filter { !closed.contains($0) }.map { updated[slots[$0].key] ?? slots[$0] }
        // A new tab goes after the tab before it in its window. A new window goes last.
        for tab in tabs.indices where found[tab] == nil {
            guard let slot = updated[keys[tab]] else { continue }
            let before = tab > 0 && tabs[tab - 1].processID == tabs[tab].processID && tabs[tab - 1].window == tabs[tab].window
                ? next.firstIndex { $0.key == keys[tab - 1] } : nil
            next.insert(slot, at: before.map { $0 + 1 } ?? next.count)
        }
        if !isManual { next = keys.compactMap { updated[$0] } }
        var extra = next.filter { !$0.present }.count - Self.memory
        next.removeAll { slot in
            guard extra > 0, !slot.present else { return false }
            extra -= 1
            return true
        }
        slots = next
        let rows = Dictionary(uniqueKeysWithValues: tabs.indices.map { (keys[$0], tabs[$0]) })
        return slots.compactMap { slot in rows[slot.key].map { TabRow(id: slot.key, tab: $0) } }
    }

    /// Which window of the last reading each window is now: the one it shares most titles
    /// with. Windows that share none are the same only if the browser has as many as before.
    private func pair(_ tabs: [BrowserTab], _ titles: [Int]) -> [Place: Place] {
        var now: [Place: [Int]] = [:], then: [Place: [Int]] = [:]
        for tab in tabs.indices { now[Place(processID: tabs[tab].processID, window: tabs[tab].window), default: []].append(titles[tab]) }
        for slot in slots where slot.present {
            then[Place(processID: slot.processID, window: slot.window), default: []].append(slot.title)
        }
        func shared(_ a: [Int], _ b: [Int]) -> Int {
            var rest = b
            return a.reduce(0) { count, title in
                guard let at = rest.firstIndex(of: title) else { return count }
                rest.remove(at: at)
                return count + 1
            }
        }
        var options: [(now: Place, then: Place, shared: Int)] = []
        for (new, a) in now {
            for (old, b) in then where old.processID == new.processID {
                let count = shared(a, b)
                if count > 0 { options.append((new, old, count)) }
            }
        }
        options.sort {
            ($1.shared, $0.now == $0.then ? 0 : 1, $0.now.window, $0.then.window)
                < ($0.shared, $1.now == $1.then ? 0 : 1, $1.now.window, $1.then.window)
        }
        var result: [Place: Place] = [:]
        var used = Set<Place>()
        for option in options where result[option.now] == nil && !used.contains(option.then) {
            result[option.now] = option.then
            used.insert(option.then)
        }
        for place in now.keys where result[place] == nil && then[place] != nil && !used.contains(place) {
            let count = { (windows: Dictionary<Place, [Int]>.Keys) in windows.filter { $0.processID == place.processID }.count }
            if count(now.keys) == count(then.keys) { result[place] = place; used.insert(place) }
        }
        return result
    }
}
