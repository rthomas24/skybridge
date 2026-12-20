import Foundation

/// Layout in screen points. The first item owns the large pane in focus mode.
enum DesktopLayout {
    static func frames(count: Int, in size: CGSize, focus: Bool) -> [CGRect] {
        guard count > 0, size.width > 0, size.height > 0 else { return [] }
        if focus && count > 1 {
            let w = floor(size.width * (count > 4 ? 0.51 : 0.62))
            return [CGRect(x: 0, y: 0, width: w - 7, height: size.height)] +
                frames(count: count - 1, in: CGSize(width: size.width - w - 7, height: size.height),
                       focus: false).map { $0.offsetBy(dx: w + 7, dy: 0) }
        }
        // Prefer cells near the aspect ratio of a laptop display, penalizing empty slots.
        func cost(_ cols: Int) -> CGFloat {
            let rows = (count + cols - 1) / cols
            let ratio = size.width * CGFloat(rows) / (size.height * CGFloat(cols))
            return abs(log(ratio / 1.65)) + CGFloat(rows * cols - count) / CGFloat(count)
        }
        let columns = (1...count).min { cost($0) < cost($1) } ?? 1
        let rows = (count + columns - 1) / columns
        let gap = CGFloat(14)
        let h = (size.height + gap) / CGFloat(rows)
        return (0..<count).map { index in
            let row = index / columns
            let rowCount = min(columns, count - row * columns)
            let w = (size.width + gap) / CGFloat(rowCount)
            return CGRect(x: CGFloat(index % columns) * w, y: CGFloat(row) * h,
                          width: w - gap, height: h - gap)
        }
    }
}
