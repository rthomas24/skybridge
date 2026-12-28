import SwiftUI

/// The rules for putting a list in the person's own order.
enum Reorder {
    /// `list` with `item` moved to `place`.
    static func move<T: Equatable>(_ list: [T], _ item: T, to place: Int) -> [T] {
        guard let from = list.firstIndex(of: item) else { return list }
        var next = list
        next.remove(at: from)
        next.insert(item, at: min(max(0, place), next.count))
        return next
    }

    /// `all` with the items of `part` in `part`'s order. Items that are not on show, such as
    /// windows outside the current workspace, keep their places.
    static func refill<T: Hashable>(_ all: [T], with part: [T]) -> [T] {
        let moved = Set(part)
        var next = part.makeIterator()
        var result = all.compactMap { moved.contains($0) ? next.next() : $0 }
        while let item = next.next() { result.append(item) }
        return result
    }

    /// `list` in the order of `order`. Anything `order` does not name follows, as it was.
    static func sort<T, Key: Hashable>(_ list: [T], by order: [Key], key: (T) -> Key) -> [T] {
        guard !order.isEmpty else { return list }
        let ranks = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return list.enumerated().sorted {
            (ranks[key($0.element)] ?? .max, $0.offset) < (ranks[key($1.element)] ?? .max, $1.offset)
        }.map(\.element)
    }

    /// The place under the pointer, or the nearest one.
    static func place(at point: CGPoint, in frames: [CGRect]) -> Int? {
        func distance(_ frame: CGRect) -> CGFloat {
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            return dx * dx + dy * dy
        }
        return frames.indices.min { distance(frames[$0]) < distance(frames[$1]) }
    }
}

/// Keeps the click that ends a drag from also opening what was dragged.
@MainActor final class ReorderClicks {
    static let rest: TimeInterval = 0.2
    private var dragging = false
    private var ended: TimeInterval = -.infinity
    private let now: () -> TimeInterval

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) { self.now = now }

    func began() { dragging = true }
    func finished() {
        guard dragging else { return }
        dragging = false
        ended = now()
    }
    func click(_ action: () -> Void) {
        guard !dragging, now() - ended >= Self.rest else { return }
        action()
    }
}

/// Items in fixed places that the person can hold and drag into another order. The others
/// make room during the drag, and `moved` gets the new order when the item is let go.
/// A plain click still goes to the item, through `ReorderClicks`.
struct ReorderList<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    /// One place for each item, in order.
    let frames: [CGRect]
    let size: CGSize
    let scrolls: Bool
    let indicators: Bool
    let moved: ([Item.ID]) -> Void
    /// After every drag, also one that changed nothing.
    let ended: @MainActor () -> Void
    let cell: (Item, ReorderClicks) -> Cell

    private struct Hold: Equatable {
        let id: Item.ID
        var place: Int
        var offset: CGSize
    }
    private struct Step: Equatable {
        let id: Item.ID
        let place: Int
    }

    /// Its own type, because a tab's number would be taken for a place.
    private struct Anchor: Hashable { let place: Int }

    /// Resets by itself, also when macOS calls the drag off.
    @GestureState private var hold: Hold?
    @State private var clicks = ReorderClicks()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static var space: String { "reorder" }

    init(items: [Item], frames: [CGRect], size: CGSize, scrolls: Bool, indicators: Bool = true,
         moved: @escaping ([Item.ID]) -> Void,
         ended: @escaping @MainActor () -> Void = { DesktopSession.shared.returnFocus() }, @ViewBuilder cell: @escaping (Item, ReorderClicks) -> Cell) {
        self.items = items
        self.frames = frames
        self.size = size
        self.scrolls = scrolls
        self.indicators = indicators
        self.moved = moved
        self.ended = ended
        self.cell = cell
    }

    private var ids: [Item.ID] { items.map(\.id) }

    var body: some View {
        // An item that closed during the drag ends it.
        let held = hold.flatMap { hold in items.contains { $0.id == hold.id } ? hold : nil }
        ScrollViewReader { scroll in
            Group {
                if scrolls { ScrollView(showsIndicators: indicators) { grid(held) } } else { grid(held) }
            }
            .onChange(of: held?.place) { old, new in
                // Show the next place in the direction of travel, so a long list can be crossed.
                guard scrolls, let old, let new, old != new else { return }
                let next = min(max(0, new + (new > old ? 1 : -1)), frames.count - 1)
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { scroll.scrollTo(Anchor(place: next)) }
            }
            .onChange(of: hold == nil) { _, free in if free { clicks.finished(); ended() } }
        }
    }

    private func grid(_ held: Hold?) -> some View {
        let ids = self.ids
        let line = held.map { Reorder.move(ids, $0.id, to: $0.place) } ?? ids
        let places = Dictionary(line.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let glide = held.map { Step(id: $0.id, place: $0.place) }
        return ZStack(alignment: .topLeading) {
            if scrolls { anchors }
            ForEach(Array(items.prefix(frames.count).enumerated()), id: \.element.id) { index, item in
                let moving = held?.id == item.id
                let box = frames[moving ? index : min(places[item.id] ?? index, frames.count - 1)]
                let shift = moving ? held?.offset ?? .zero : .zero
                cell(item, clicks)
                    .frame(width: max(1, box.width), height: max(1, box.height))
                    .scaleEffect(moving && !reduceMotion ? 1.03 : 1)
                    .shadow(color: .black.opacity(moving ? 0.5 : 0), radius: moving ? 14 : 0, y: moving ? 8 : 0)
                    .highPriorityGesture(drag(item.id))
                    .accessibilityAction(named: "Move up") { step(item.id, by: -1) }
                    .accessibilityAction(named: "Move down") { step(item.id, by: 1) }
                    .offset(x: box.minX + shift.width, y: box.minY + shift.height)
                    .zIndex(moving ? 1 : 0)
                    // The held item follows the pointer directly. Only the others glide.
                    .animation(moving || reduceMotion ? nil : .spring(duration: 0.25), value: glide)
            }
        }
        .frame(width: size.width, height: scrolls ? (frames.last?.maxY ?? 0) : size.height, alignment: .topLeading)
        .coordinateSpace(name: Self.space)
    }

    /// Marks each place for scrolling. The items are drawn with an offset, which scrolling
    /// does not see. Lists that scroll have one column.
    private var anchors: some View {
        ZStack(alignment: .top) {
            ForEach(Array(frames.enumerated()), id: \.offset) { index, frame in
                VStack(spacing: 0) {
                    Color.clear.frame(height: frame.minY)
                    Color.clear.frame(height: frame.height).id(Anchor(place: index))
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func drag(_ id: Item.ID) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.space))
            .updating($hold) { value, hold, _ in
                guard let place = Reorder.place(at: value.location, in: frames) else { return }
                hold = Hold(id: id, place: place, offset: value.translation)
            }
            .onChanged { _ in clicks.began() }
            .onEnded { value in
                clicks.finished()
                if let place = Reorder.place(at: value.location, in: frames) { put(id, at: place) }
            }
    }

    /// The same move without a pointer, for VoiceOver.
    private func step(_ id: Item.ID, by distance: Int) {
        if let from = ids.firstIndex(of: id) { put(id, at: from + distance) }
    }

    private func put(_ id: Item.ID, at place: Int) {
        let next = Reorder.move(ids, id, to: place)
        if next != ids { moved(next) }
    }
}
