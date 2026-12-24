import AppKit
import SwiftUI

/// The desktop backdrop: deep blue through purple to coral, with a warm glow lower
/// right and a cool one upper left. Opaque, so the real desktop never shows through.
enum DesktopBackdrop {
    static let stops: [(red: Double, green: Double, blue: Double)] = [
        (0.07, 0.10, 0.28), (0.30, 0.16, 0.50), (0.95, 0.48, 0.36),
    ]
    static var colors: [Color] { stops.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } }
    static let warmGlow = Color(red: 1, green: 0.80, blue: 0.45)
    static let coolGlow = Color(red: 0.20, green: 0.75, blue: 0.90)
}

struct GlassDesktop: View {
    @Environment(\.accessibilityReduceTransparency) private var plain
    var body: some View {
        ZStack {
            LinearGradient(colors: DesktopBackdrop.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            if !plain {
                Circle().fill(DesktopBackdrop.warmGlow.opacity(0.55)).frame(width: 700, height: 700)
                    .blur(radius: 120).offset(x: 420, y: 260)
                Circle().fill(DesktopBackdrop.coolGlow.opacity(0.40)).frame(width: 600, height: 600)
                    .blur(radius: 140).offset(x: -480, y: -220)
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
