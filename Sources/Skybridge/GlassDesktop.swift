import AppKit
import SwiftUI

/// The desktop backdrops a person can switch between. Each is an opaque three-colour
/// gradient with a glow lower right and another upper left, so the real desktop never
/// shows through. Sunset, deep blue through purple to coral, is the default.
enum DesktopBackdrop: String, CaseIterable, Identifiable {
    case sunset, ocean, aurora, graphite

    static let storageKey = "Skybridge.backdrop"
    static let standard = DesktopBackdrop.sunset
    typealias RGB = (red: Double, green: Double, blue: Double)

    var id: String { rawValue }

    /// The button and highlight colour that suits this backdrop. All four are light
    /// enough to carry black text.
    var accentRGB: RGB {
        switch self {
        case .sunset: (1.00, 0.80, 0.52)
        case .ocean: (0.56, 0.84, 1.00)
        case .aurora: (0.58, 0.96, 0.82)
        case .graphite: (0.90, 0.92, 0.96)
        }
    }
    var accent: Color { Self.color(accentRGB) }
    /// The accent for the backdrop the person chose.
    static var currentAccent: Color { stored(UserDefaults.standard.string(forKey: storageKey)).accent }
    var name: String { rawValue.capitalized }

    static func stored(_ raw: String?) -> DesktopBackdrop {
        raw.flatMap(DesktopBackdrop.init(rawValue:)) ?? standard
    }

    var stops: [RGB] {
        switch self {
        case .sunset: [(0.07, 0.10, 0.28), (0.30, 0.16, 0.50), (0.95, 0.48, 0.36)]
        case .ocean: [(0.03, 0.08, 0.20), (0.06, 0.24, 0.46), (0.10, 0.56, 0.62)]
        case .aurora: [(0.04, 0.12, 0.16), (0.08, 0.36, 0.34), (0.42, 0.30, 0.66)]
        case .graphite: [(0.07, 0.08, 0.10), (0.16, 0.17, 0.21), (0.30, 0.32, 0.38)]
        }
    }

    /// Lower right, then upper left.
    var glows: [RGB] {
        switch self {
        case .sunset: [(1, 0.80, 0.45), (0.20, 0.75, 0.90)]
        case .ocean: [(0.35, 0.90, 0.85), (0.30, 0.40, 0.95)]
        case .aurora: [(0.75, 0.55, 1), (0.30, 0.95, 0.70)]
        case .graphite: [(0.60, 0.64, 0.72), (0.34, 0.38, 0.48)]
        }
    }

    var colors: [Color] { stops.map(Self.color) }
    static func color(_ value: RGB) -> Color { Color(red: value.red, green: value.green, blue: value.blue) }
    var gradient: LinearGradient {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct GlassDesktop: View {
    @Environment(\.accessibilityReduceTransparency) private var plain
    @AppStorage(DesktopBackdrop.storageKey) private var choice = DesktopBackdrop.standard.rawValue
    var body: some View {
        let backdrop = DesktopBackdrop.stored(choice)
        ZStack {
            backdrop.gradient
            if !plain {
                Circle().fill(DesktopBackdrop.color(backdrop.glows[0]).opacity(0.55)).frame(width: 700, height: 700)
                    .blur(radius: 120).offset(x: 420, y: 260)
                Circle().fill(DesktopBackdrop.color(backdrop.glows[1]).opacity(0.40)).frame(width: 600, height: 600)
                    .blur(radius: 140).offset(x: -480, y: -220)
            }
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

/// A small row of swatches. Used on the first-open screen and in the Desktop menu.
struct BackdropPicker: View {
    @AppStorage(DesktopBackdrop.storageKey) private var choice = DesktopBackdrop.standard.rawValue
    var body: some View {
        HStack(spacing: 10) {
            Text("Background").font(.callout).foregroundStyle(.secondary)
            ForEach(DesktopBackdrop.allCases) { backdrop in
                let selected = DesktopBackdrop.stored(choice) == backdrop
                Button { choice = backdrop.rawValue } label: {
                    Circle().fill(backdrop.gradient).frame(width: 26, height: 26)
                        .overlay(Circle().strokeBorder(.white.opacity(selected ? 1 : 0.3), lineWidth: selected ? 2.5 : 1))
                        .padding(3).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(backdrop.name)
                .accessibilityLabel(backdrop.name + " background")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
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
