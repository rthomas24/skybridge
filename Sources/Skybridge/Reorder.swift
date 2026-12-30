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

    /// The place at this point, or the nearest one. A small move back over the edge of the
    /// `current` place does not leave it, so cards do not flicker between two places.
    static func place(at point: CGPoint, in frames: [CGRect], current: Int? = nil) -> Int? {
        if let current, frames.indices.contains(current) {
            let frame = frames[current]
            let slack = min(12, frame.width / 6, frame.height / 6)
            if frame.insetBy(dx: -slack, dy: -slack).contains(point) { return current }
        }
        func distance(_ frame: CGRect) -> CGFloat {
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            return dx * dx + dy * dy
        }
        return frames.indices.min { distance(frames[$0]) < distance(frames[$1]) }
    }

    /// The point of a dragged card that decides its place: its middle, so it does not matter
    /// where it was taken hold of. A card larger than the smallest place counts as if it had
    /// that size around the pointer. Otherwise a wide card could not reach every place.
    static func middle(of box: CGRect, takenAt start: CGPoint, pointer: CGPoint, in frames: [CGRect]) -> CGPoint {
        guard box.width > 0, box.height > 0 else { return pointer }
        let width = min(box.width, frames.map(\.width).min() ?? box.width)
        let height = min(box.height, frames.map(\.height).min() ?? box.height)
        return CGPoint(x: pointer.x + (0.5 - (start.x - box.minX) / box.width) * width,
                       y: pointer.y + (0.5 - (start.y - box.minY) / box.height) * height)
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

private struct ReorderHeldKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True inside a card while the person drags it.
    var reorderHeld: Bool {
        get { self[ReorderHeldKey.self] }
        set { self[ReorderHeldKey.self] = newValue }
    }
}

/// For a list whose items can also be dragged out of it, to somewhere else.
@MainActor
struct ReorderExit<ID> {
    /// Called for every move. True while the pointer is out there, and then the list keeps
    /// its order and only the receiver shows the item moving.
    let carry: (ID) -> Bool
    let drop: (ID) -> Void
    /// After every drag, also one that was called off or ended in the list.
    let ended: () -> Void
}

/// Items in fixed places, in one column or in rows, that the person can hold and drag into
/// another order. The others move out of the way during the drag. When the item is let go
/// it settles into the place left for it, and `moved` gets the new order.
/// A plain click still goes to the item, through `ReorderClicks`.
struct ReorderList<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    /// One place for each item, in order.
    let frames: [CGRect]
    let size: CGSize
    let scrolls: Bool
    let indicators: Bool
    /// What VoiceOver calls a move by one place, back and forward.
    let stepNames: (back: String, forward: String)
    let moved: ([Item.ID]) -> Void
    /// After every drag, also one that changed nothing.
    let ended: @MainActor () -> Void
    let exit: ReorderExit<Item.ID>?
    let cell: (Item, ReorderClicks) -> Cell

    private struct Step: Equatable {
        let id: Item.ID
        let place: Int
    }

    /// Its own type, because a tab's number would be taken for a place.
    private struct Anchor: Hashable { let place: Int }

    /// The item being dragged and the place it would get. This changes only when it reaches
    /// another place. The pointer itself is followed in `ReorderCell`, so that the other
    /// cards are not drawn again for every move of the mouse.
    @State private var held: Step?
    /// The item dragged last stays above the others while it settles.
    @State private var top: Item.ID?
    /// The item that is out of the list for now.
    @State private var away: Item.ID?
    @State private var clicks = ReorderClicks()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(items: [Item], frames: [CGRect], size: CGSize, scrolls: Bool, indicators: Bool = true,
         stepNames: (back: String, forward: String) = ("Move up", "Move down"),
         moved: @escaping ([Item.ID]) -> Void,
         ended: @escaping @MainActor () -> Void = { DesktopSession.shared.returnFocus() },
         exit: ReorderExit<Item.ID>? = nil, @ViewBuilder cell: @escaping (Item, ReorderClicks) -> Cell) {
        self.items = items
        self.frames = frames
        self.size = size
        self.scrolls = scrolls
        self.indicators = indicators
        self.stepNames = stepNames
        self.moved = moved
        self.ended = ended
        self.exit = exit
        self.cell = cell
    }

    private var ids: [Item.ID] { items.map(\.id) }

    var body: some View {
        ScrollViewReader { scroll in
            Group {
                if scrolls { ScrollView(showsIndicators: indicators) { grid } } else { grid }
            }
            .onChange(of: held?.place) { old, new in
                // Show the next place in the direction of travel, so a long list can be crossed.
                guard scrolls, let old, let new, old != new else { return }
                let next = min(max(0, new + (new > old ? 1 : -1)), frames.count - 1)
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { scroll.scrollTo(Anchor(place: next)) }
            }
            .onChange(of: ids) {
                // An item that closed during its drag cannot end the drag itself.
                if let held, !ids.contains(held.id) { finish(held.id) }
            }
        }
    }

    private var grid: some View {
        let ids = self.ids
        let line = held.map { Reorder.move(ids, $0.id, to: $0.place) } ?? ids
        let places = Dictionary(line.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return ZStack(alignment: .topLeading) {
            if scrolls { anchors }
            ForEach(Array(items.prefix(frames.count).enumerated()), id: \.element.id) { index, item in
                ReorderCell(content: cell(item, clicks), box: frames[min(places[item.id] ?? index, frames.count - 1)],
                            step: held, isAway: away == item.id, space: Self.space,
                            follow: { follow(item.id, $0, $1, $2) }, drop: { drop(item.id) }, finish: { finish(item.id) })
                    .accessibilityAction(named: Text(stepNames.back)) { step(item.id, by: -1) }
                    .accessibilityAction(named: Text(stepNames.forward)) { step(item.id, by: 1) }
                    .zIndex(top == item.id ? 1 : 0)
            }
        }
        .frame(width: size.width, height: scrolls ? (frames.last?.maxY ?? 0) : size.height, alignment: .topLeading)
        .background { if let bench = PerfBench.shared { GeometryReader { geo in
            let _ = bench.list = (geo.frame(in: .global), frames)
            Color.clear
        } } }
        .coordinateSpace(name: Self.space)
    }
    private static var space: String { "reorder" }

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

    private func follow(_ id: Item.ID, _ box: CGRect, _ start: CGPoint, _ pointer: CGPoint) {
        clicks.began()
        if let exit, let home = ids.firstIndex(of: id) {
            let out = exit.carry(id)
            if (away == id) != out { away = out ? id : nil }
            if out {
                let next = Step(id: id, place: home)
                if held != next { held = next }
                return
            }
        }
        let middle = Reorder.middle(of: box, takenAt: start, pointer: pointer, in: frames)
        let current = held?.id == id ? held?.place : ids.firstIndex(of: id)
        guard let place = Reorder.place(at: middle, in: frames, current: current) else { return }
        if top != id { top = id }
        let next = Step(id: id, place: place)
        if held != next { held = next }
    }

    /// The item goes where the others have made room for it.
    private func drop(_ id: Item.ID) {
        if away == id { exit?.drop(id) }
        else if let held, held.id == id { put(id, at: held.place) }
        finish(id)
    }

    /// Also after a drag that macOS called off, which leaves everything as it was.
    private func finish(_ id: Item.ID) {
        guard held?.id == id else { return }
        held = nil
        away = nil
        exit?.ended()
        clicks.finished()
        ended()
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

/// One item of a `ReorderList`, at its place or, during its drag, under the pointer.
private struct ReorderCell<Content: View, Step: Equatable>: View {
    let content: Content
    /// Its place. During its own drag this is the place it would get.
    let box: CGRect
    let step: Step?
    /// Out of the list: it waits faintly at its place.
    let isAway: Bool
    let space: String
    let follow: (CGRect, CGPoint, CGPoint) -> Void
    let drop: () -> Void
    let finish: () -> Void

    private struct Hold: Equatable {
        /// Where the item was when the drag began.
        let box: CGRect
        var offset: CGSize
    }
    private struct Phase: Equatable {
        let step: Step?
        let held: Bool
    }
    private final class Grab { var box: CGRect? }

    /// Resets by itself, also when macOS calls the drag off.
    @GestureState private var hold: Hold?
    @State private var grab = Grab()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(content: Content, box: CGRect, step: Step?, isAway: Bool, space: String, follow: @escaping (CGRect, CGPoint, CGPoint) -> Void,
         drop: @escaping () -> Void, finish: @escaping () -> Void) {
        self.content = content
        self.box = box
        self.step = step
        self.isAway = isAway
        self.space = space
        self.follow = follow
        self.drop = drop
        self.finish = finish
    }

    private static var settle: Animation { .spring(duration: 0.3, bounce: 0.12) }

    var body: some View {
        let held = hold != nil && !isAway
        let frame = (isAway ? nil : hold).map { $0.box.offsetBy(dx: $0.offset.width, dy: $0.offset.height) } ?? box
        content
            .environment(\.reorderHeld, held)
            .frame(width: max(1, frame.width), height: max(1, frame.height))
            .scaleEffect(held && !reduceMotion ? 1.03 : 1)
            .shadow(color: .black.opacity(held ? 0.5 : 0), radius: held ? 18 : 0, y: held ? 10 : 0)
            .opacity(isAway ? 0.35 : 1)
            .animation(reduceMotion ? nil : Self.settle, value: held)
            .highPriorityGesture(drag)
            .offset(x: frame.minX, y: frame.minY)
            // The held item follows the pointer directly. The others glide, and so does the
            // held one once it is let go.
            .animation(held || reduceMotion ? nil : Self.settle, value: Phase(step: step, held: held))
            .onChange(of: hold != nil) { _, held in if !held { grab.box = nil; finish() } }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(space))
            .updating($hold) { value, hold, _ in
                let from = grab.box ?? box
                grab.box = from
                hold = Hold(box: from, offset: value.translation)
            }
            .onChanged { value in
                let from = grab.box ?? box
                grab.box = from
                follow(from, value.startLocation, value.location)
            }
            .onEnded { _ in drop() }
    }
}
