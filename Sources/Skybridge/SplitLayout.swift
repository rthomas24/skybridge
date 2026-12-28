import CoreGraphics
import SkybridgeCore

/// Up to four windows side by side on the stage. The stage is two by two, and every window
/// has all of it, one half or one quarter, so the windows always fill it without a gap.
/// Pure, so every arrangement can be tested.
struct SplitLayout: Equatable {
    static let most = 4
    static let gap: CGFloat = 10

    /// Quarters of the stage.
    struct Cells: OptionSet, Hashable {
        let rawValue: UInt8
        static let topLeft = Cells(rawValue: 1), topRight = Cells(rawValue: 2)
        static let bottomLeft = Cells(rawValue: 4), bottomRight = Cells(rawValue: 8)
        static let left: Cells = [.topLeft, .bottomLeft], right: Cells = [.topRight, .bottomRight]
        static let top: Cells = [.topLeft, .topRight], bottom: Cells = [.bottomLeft, .bottomRight]
        static let all: Cells = [.left, .right]

        var count: Int { rawValue.nonzeroBitCount }
        /// The same quarters mirrored to the other side, or to the other row.
        var across: Cells { Cells(rawValue: (rawValue & 5) << 1 | (rawValue & 10) >> 1) }
        var over: Cells { Cells(rawValue: (rawValue & 3) << 2 | (rawValue & 12) >> 2) }
    }

    struct Pane: Equatable {
        var window: WindowBinding
        var cells: Cells
    }

    private(set) var panes: [Pane] = []

    init() {}
    init(_ window: WindowBinding) { panes = [Pane(window: window, cells: .all)] }

    /// In reading order.
    var windows: [WindowBinding] { panes.sorted { $0.cells.first < $1.cells.first }.map(\.window) }
    var count: Int { panes.count }
    func contains(_ window: WindowBinding?) -> Bool { panes.contains { $0.window == window } }

    /// Takes a window out. Its neighbors grow into the space.
    func removing(_ window: WindowBinding) -> SplitLayout {
        guard let gone = panes.first(where: { $0.window == window })?.cells else { return self }
        var next = self
        next.panes.removeAll { $0.window == window }
        if next.panes.count == 1 {
            next.panes[0].cells = .all
        } else if gone.count == 1 {
            // The window above or below, or else the one beside it.
            if let index = next.panes.firstIndex(where: { $0.cells == gone.over })
                ?? next.panes.firstIndex(where: { $0.cells == gone.across }) {
                next.panes[index].cells.formUnion(gone)
            }
        } else {
            let sideways = gone == .left || gone == .right
            for index in next.panes.indices {
                next.panes[index].cells.formUnion(sideways ? next.panes[index].cells.across : next.panes[index].cells.over)
            }
        }
        return next
    }

    /// What letting go of `window` at `point` would give. Nil if it would do nothing.
    func dropping(_ window: WindowBinding, at point: CGPoint, in stage: CGRect,
                  least: [WindowBinding: CGSize] = [:]) -> SplitDrop? {
        func done(_ layout: SplitLayout, replaces: WindowBinding? = nil) -> SplitDrop? {
            layout.frames(in: stage, least: least)[window].map { SplitDrop(layout: layout, region: $0, replaces: replaces) }
        }
        if panes.isEmpty { return done(SplitLayout(window)) }
        if count == Self.most {
            guard let under = index(at: point, in: stage, least: least), panes[under].window != window else { return nil }
            var next = self
            let other = panes[under].window
            if let own = panes.firstIndex(where: { $0.window == window }) { next.panes[own].window = other }
            next.panes[under].window = window
            return done(next, replaces: contains(window) ? nil : other)
        }
        // A window that is in the split already moves: it leaves its place first.
        let base = removing(window)
        guard let under = base.index(at: point, in: stage, least: least) else { return nil }
        var next = base
        let cells = base.panes[under].cells
        let place: Cells
        switch cells.count {
        case 4: place = Self.half(at: point, in: stage)
        case 2:
            let box = base.frames(in: stage, least: least)[base.panes[under].window] ?? stage
            let tall = cells == .left || cells == .right
            place = cells.intersection(tall ? (point.y < box.midY ? .top : .bottom) : (point.x < box.midX ? .left : .right))
        default:
            // Two quarters and a half: the window here moves over into the half.
            guard let half = base.panes.firstIndex(where: { $0.cells.count == 2 }) else { return nil }
            let tall = base.panes[half].cells == .left || base.panes[half].cells == .right
            let moved = tall ? cells.across : cells.over
            next.panes[under].cells = moved
            next.panes[half].cells.subtract(moved)
            next.panes.append(Pane(window: window, cells: cells))
            return done(next)
        }
        next.panes[under].cells.subtract(place)
        next.panes.append(Pane(window: window, cells: place))
        return done(next)
    }

    /// The arrangement for a window of the split that is dragged by its own title bar: the
    /// place nearest to where its centre is now. It keeps its shape and the others move
    /// aside. Always worked out from the arrangement at the start of the drag, so going back
    /// brings that back. `present` wins a close call, so nothing jumps back and forth.
    func moving(_ window: WindowBinding, center: CGPoint, in stage: CGRect,
                least: [WindowBinding: CGSize] = [:], present: SplitLayout) -> SplitLayout {
        let hold: CGFloat = 40
        func distance(_ layout: SplitLayout) -> CGFloat {
            guard let cell = layout.frames(in: stage, least: least)[window] else { return .infinity }
            return hypot(cell.midX - center.x, cell.midY - center.y) - (layout == present ? hold : 0)
        }
        return arrangements(moving: window).min { distance($0) < distance($1) } ?? self
    }

    /// This arrangement, and each one that has `window` in another place of the same shape.
    func arrangements(moving window: WindowBinding) -> [SplitLayout] {
        guard let own = panes.firstIndex(where: { $0.window == window }) else { return [self] }
        let cells = panes[own].cells
        switch cells.count {
        case 2:
            // A half goes to the other side, and what is there comes over.
            let sideways = cells == .left || cells == .right
            var next = self
            for index in panes.indices {
                next.panes[index].cells = sideways ? panes[index].cells.across : panes[index].cells.over
            }
            return [self, next]
        case 1:
            return [self] + [Cells.topLeft, .topRight, .bottomLeft, .bottomRight].filter { $0 != cells }.compactMap { place in
                guard let there = panes.firstIndex(where: { $0.cells.isSuperset(of: place) }) else { return nil }
                var next = self
                next.panes[own].cells = place
                if panes[there].cells == place {
                    next.panes[there].cells = cells
                } else {
                    // Into a half: the window there keeps the rest of it, and the one that
                    // shared a half with the dragged window gets that alone.
                    next.panes[there].cells.subtract(place)
                    for index in panes.indices where index != own && index != there { next.panes[index].cells.formUnion(cells) }
                }
                return next
            }
        default: return [self]
        }
    }

    /// The next free place, for adding a window without a drag. Nil when all four are taken.
    func adding(_ window: WindowBinding, in stage: CGRect, least: [WindowBinding: CGSize] = [:]) -> SplitDrop? {
        guard !contains(window), count < Self.most else { return nil }
        guard let roomy = panes.last(where: { $0.cells.count > 1 }),
              let box = frames(in: stage, least: least)[roomy.window] else {
            return dropping(window, at: CGPoint(x: stage.midX, y: stage.midY), in: stage, least: least)
        }
        // Its right half, or the lower one of a tall window.
        let tall = roomy.cells == .left || roomy.cells == .right
        return dropping(window, at: CGPoint(x: tall ? box.midX : box.maxX - 1, y: tall ? box.maxY - 1 : box.midY),
                        in: stage, least: least)
    }

    /// Where each window goes. `least` is the smallest size each is known to accept: the
    /// line between the windows moves over for it as long as the others have the room.
    func frames(in stage: CGRect, least: [WindowBinding: CGSize] = [:]) -> [WindowBinding: CGRect] {
        func need(_ side: Cells, _ size: KeyPath<CGSize, CGFloat>) -> CGFloat {
            panes.filter { $0.cells.isSubset(of: side) }.compactMap { least[$0.window]?[keyPath: size] }.max() ?? 0
        }
        func divide(_ total: CGFloat, _ first: CGFloat, _ second: CGFloat) -> CGFloat {
            guard first + second <= total else { return (total / 2).rounded(.down) }
            return min(max(total / 2, first), total - second).rounded(.down)
        }
        let left = divide(stage.width - Self.gap, need(.left, \.width), need(.right, \.width))
        let top = divide(stage.height - Self.gap, need(.top, \.height), need(.bottom, \.height))
        return Dictionary(panes.map { pane in
            let x = pane.cells.isDisjoint(with: .left) ? stage.minX + left + Self.gap : stage.minX
            let y = pane.cells.isDisjoint(with: .top) ? stage.minY + top + Self.gap : stage.minY
            let right = pane.cells.isDisjoint(with: .right) ? stage.minX + left : stage.maxX
            let bottom = pane.cells.isDisjoint(with: .bottom) ? stage.minY + top : stage.maxY
            return (pane.window, CGRect(x: x, y: y, width: right - x, height: bottom - y))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Where a window of this size sits in its place. A smaller one is centred. A larger one
    /// runs over its neighbor rather than off the stage, and never loses its title bar.
    static func origin(_ size: CGSize, in cell: CGRect, stage: CGRect) -> CGPoint {
        func line(_ size: CGFloat, _ low: CGFloat, _ high: CGFloat, _ first: CGFloat, _ last: CGFloat) -> CGFloat {
            size <= high - low ? ((low + high - size) / 2).rounded() : max(first, min(low, last - size)).rounded()
        }
        return CGPoint(x: line(size.width, cell.minX, cell.maxX, stage.minX, stage.maxX),
                       y: line(size.height, cell.minY, cell.maxY, stage.minY, stage.maxY))
    }

    private func index(at point: CGPoint, in stage: CGRect, least: [WindowBinding: CGSize]) -> Int? {
        let frames = frames(in: stage, least: least)
        return Reorder.place(at: point, in: panes.map { frames[$0.window] ?? .null })
    }

    /// The nearest edge, with side by side preferred: windows are more often tall than wide.
    private static func half(at point: CGPoint, in stage: CGRect) -> Cells {
        let x = (point.x - stage.minX) / max(1, stage.width), y = (point.y - stage.minY) / max(1, stage.height)
        if min(y, 1 - y) * 1.8 < min(x, 1 - x) { return y < 0.5 ? .top : .bottom }
        return x < 0.5 ? .left : .right
    }
}

private extension SplitLayout.Cells {
    /// Its first quarter in reading order.
    var first: Int { rawValue.trailingZeroBitCount }
}

/// What a drag onto the stage would do if it ended now.
struct SplitDrop: Equatable {
    let layout: SplitLayout
    /// Where the dragged window lands.
    let region: CGRect
    /// The window that makes way, once all four places are taken.
    let replaces: WindowBinding?
}
