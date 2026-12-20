import AppKit
import SwiftUI

private struct BehindDesktop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let glass = NSVisualEffectView()
        glass.blendingMode = .behindWindow
        glass.material = .sidebar
        glass.state = .active
        return glass
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct GlassDesktop: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var body: some View {
        ZStack {
            if opaque {
                Color(red: 0.09, green: 0.13, blue: 0.23)
            } else {
                BehindDesktop()
                Color(red: 0.035, green: 0.075, blue: 0.15).opacity(0.43)
                RadialGradient(colors: [.indigo.opacity(0.65), .blue.opacity(0.17), .clear],
                               center: .topTrailing, startRadius: 10, endRadius: 1100)
                RadialGradient(colors: [.cyan.opacity(0.42), .teal.opacity(0.15), .clear],
                               center: .bottomLeading, startRadius: 10, endRadius: 930)
                RadialGradient(colors: [.purple.opacity(0.28), .clear],
                               center: UnitPoint(x: 0.67, y: 1.13), startRadius: 0, endRadius: 700)
            }
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

enum PreviewSizing {
    /// WindowServer frames use points, while SCStream delivers pixels.
    static func fit(pixels: CGSize, native: CGSize?, available: CGSize, enlarge: Bool) -> CGSize {
        guard pixels.width > 0, pixels.height > 0, available.width > 0, available.height > 0 else { return .zero }
        let limit = enlarge ? available : (native ?? pixels)
        let scale = min(available.width / pixels.width, available.height / pixels.height,
                        limit.width / pixels.width, limit.height / pixels.height)
        return CGSize(width: pixels.width * scale, height: pixels.height * scale)
    }
}
