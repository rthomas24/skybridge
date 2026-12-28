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
    /// The accent for the backdrop the person chose. Views that read it follow a change.
    @MainActor static var currentAccent: Color { BackdropChoice.shared.current.accent }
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

/// The chosen color scheme: the backdrop and the accent that goes with it. Everything on
/// screen reads it here, so a change shows everywhere at once and is kept for next time.
@MainActor @Observable
final class BackdropChoice {
    static let shared = BackdropChoice()
    @ObservationIgnored private let defaults: UserDefaults
    var current: DesktopBackdrop {
        didSet { defaults.set(current.rawValue, forKey: DesktopBackdrop.storageKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        current = DesktopBackdrop.stored(defaults.string(forKey: DesktopBackdrop.storageKey))
    }
}

struct GlassDesktop: View {
    @Environment(\.accessibilityReduceTransparency) private var plain
    var body: some View {
        let backdrop = BackdropChoice.shared.current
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

/// A small row of swatches, for the first-open screen.
struct BackdropPicker: View {
    private let choice = BackdropChoice.shared
    var body: some View {
        HStack(spacing: 10) {
            Text("Color scheme").font(.callout).foregroundStyle(.secondary)
            ForEach(DesktopBackdrop.allCases) { backdrop in
                let selected = choice.current == backdrop
                Button { choice.current = backdrop } label: {
                    Circle().fill(backdrop.gradient).frame(width: 26, height: 26)
                        .overlay(Circle().strokeBorder(.white.opacity(selected ? 1 : 0.3), lineWidth: selected ? 2.5 : 1))
                        .padding(3).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(backdrop.name)
                .accessibilityLabel(backdrop.name + " color scheme")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// Opened from the button in the header, with ⌘, and from the menu bar icon.
struct SettingsPanel: View {
    private let choice = BackdropChoice.shared
    @Bindable private var dock = DockChoice.shared
    @Bindable private var skydive = SkydiveChoice.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings").font(.title2.bold())
            VStack(alignment: .leading, spacing: 4) {
                Text("Color scheme").font(.headline)
                Text("Sets the background and the highlight color.").font(.callout).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                ForEach(DesktopBackdrop.allCases) { card($0) }
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Dock").font(.headline)
                Text(dockNote).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker("Dock", selection: $dock.alwaysShows) {
                Text("Hide automatically").tag(false)
                Text("Always show").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.large)
            .onChange(of: dock.alwaysShows) { DesktopSession.shared.fitDock() }
            Divider()
            Toggle(isOn: $skydive.opens) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Open with Skydive").font(.headline)
                    Text("Opens Skybridge when you start talking to Skydive, with its microphone button or its shortcut. Skybridge has to be running in the menu bar.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .onChange(of: skydive.opens) { SkydiveWatch.shared.set(skydive.opens) }
            if Updates.shared.isConfigured {
                Divider()
                Toggle(isOn: Bindable(Updates.shared).checksAutomatically) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Updates").font(.headline)
                        Text("Checks for a new version by itself and marks the menu bar icon when there is one.")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
            }
        }
        .foregroundStyle(.white)
        .padding(20).frame(width: 380)
        .preferredColorScheme(.dark)
    }

    private var dockNote: String {
        if !dock.alwaysShows { return "Stays out of the way while Skybridge is open. Move the pointer to the edge to see it." }
        return DockChoice.isHiddenByTheMac
            ? "Your Mac is set to hide the Dock in every app. Turn that off in System Settings to keep it in view here."
            : "Stays in view while Skybridge is open, and so does the menu bar."
    }

    private func card(_ backdrop: DesktopBackdrop) -> some View {
        let selected = choice.current == backdrop
        let edge = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button { choice.current = backdrop } label: {
            VStack(spacing: 0) {
                backdrop.gradient.frame(height: 72)
                    .overlay(alignment: .bottomTrailing) {
                        Capsule().fill(backdrop.accent).frame(width: 34, height: 12).padding(10)
                    }
                HStack {
                    Text(backdrop.name).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(selected ? backdrop.accent : .white.opacity(0.6))
                }.padding(.horizontal, 12).frame(height: 36).background(.white.opacity(0.08))
            }
            .clipShape(edge)
            .overlay(edge.strokeBorder(selected ? backdrop.accent : .white.opacity(0.16), lineWidth: selected ? 2.5 : 1))
            .contentShape(edge)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(backdrop.name + " color scheme")
        .accessibilityAddTraits(selected ? .isSelected : [])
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
