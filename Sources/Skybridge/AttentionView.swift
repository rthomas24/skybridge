import AppKit
import SwiftUI

/// One look for everything that wants the person: hot pink into violet. No backdrop accent
/// comes near it, and white text on either end passes 4.5:1. A guess wears a quieter version.
/// Movement happens once, on arrival, so an alert that waits costs nothing to draw.
enum AttentionStyle {
    static let pinkRGB: DesktopBackdrop.RGB = (0.86, 0.09, 0.44)
    static let violetRGB: DesktopBackdrop.RGB = (0.45, 0.24, 0.93)
    static let pink = DesktopBackdrop.color(pinkRGB)
    static let gradient = LinearGradient(colors: [pink, DesktopBackdrop.color(violetRGB)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)

    /// The same colours, brighter, for outlines. These carry no text and sit on dark purple.
    static let edge = LinearGradient(colors: [Color(red: 1, green: 0.30, blue: 0.62), Color(red: 0.74, green: 0.50, blue: 1)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)

    static func symbol(_ signal: AttentionSignal) -> String {
        switch signal.reason {
        case .prompt: "hand.raised.fill"
        case .badge, .count: "bell.fill"
        case .settled: "sparkles"
        }
    }
    static func tag(_ signal: AttentionSignal) -> String {
        switch signal.reason {
        case .prompt: "Needs your answer"
        case .badge, .count: signal.detail
        case .settled: "May be done"
        }
    }
}

/// The outline around a window, a Stack cell or a tab.
struct AttentionRing: View {
    let signal: AttentionSignal
    let cornerRadius: CGFloat
    var lineWidth: CGFloat = 3
    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .strokeBorder(AttentionStyle.edge, lineWidth: signal.isGuess ? lineWidth * 0.6 : lineWidth)
            .opacity(signal.isGuess ? 0.75 : 1)
            .allowsHitTesting(false)
    }
}

/// The label in a window's title row.
struct AttentionTag: View {
    let signal: AttentionSignal
    var body: some View {
        Label(AttentionStyle.tag(signal), systemImage: AttentionStyle.symbol(signal))
            .font(.caption.weight(.bold)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background { AttentionFill(signal: signal, shape: Capsule()) }
            .fixedSize()
    }
}

/// The round mark on a small Stack cell and on an app icon.
struct AttentionDot: View {
    let signal: AttentionSignal
    var size: CGFloat = 20
    var body: some View {
        Image(systemName: AttentionStyle.symbol(signal))
            .font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(AttentionStyle.gradient, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
    }
}

private struct AttentionFill<S: InsettableShape>: View {
    let signal: AttentionSignal
    let shape: S
    var body: some View {
        if signal.isGuess {
            shape.fill(.black.opacity(0.45)).overlay(shape.strokeBorder(AttentionStyle.edge, lineWidth: 1.5))
        } else {
            shape.fill(AttentionStyle.gradient)
        }
    }
}

/// One pop-up card per signal, above the windows. A click opens what raised it; the cross
/// waves it away.
struct AttentionBar: View {
    let open: (AttentionSignal) -> Void
    private let model = Attention.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !model.signals.isEmpty {
            AttentionCards(signals: model.signals, icon: icon, open: open,
                           dismiss: { model.dismiss($0) }, dismissAll: { model.dismissAll() })
                .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.42), value: model.signals)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.8, anchor: .top).combined(with: .opacity))
        }
    }

    private func icon(_ signal: AttentionSignal) -> NSImage? {
        guard !signal.key.hasPrefix("system:") else { return nil }
        return model.owner(of: signal).flatMap { NSRunningApplication(processIdentifier: $0)?.icon }
    }
}

struct AttentionCards: View {
    let signals: [AttentionSignal]
    let icon: (AttentionSignal) -> NSImage?
    let open: (AttentionSignal) -> Void
    let dismiss: (AttentionSignal) -> Void
    let dismissAll: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Centred while the cards fit, and scrolling once they do not.
        ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal, showsIndicators: false) { row }
        }
        .frame(height: 64)
    }

    private var row: some View {
        HStack(spacing: 12) {
            ForEach(signals) { signal in
                AttentionCard(signal: signal, icon: icon(signal), open: { open(signal) }, dismiss: { dismiss(signal) })
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.5).combined(with: .opacity).combined(with: .offset(y: -18)))
            }
            if signals.count > 1 {
                Button("Clear all", action: dismissAll)
                    .buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 12).frame(height: 30).background(.black.opacity(0.28), in: Capsule())
            }
        }
        .padding(.horizontal, 14)
    }
}

private struct AttentionCard: View {
    let signal: AttentionSignal
    let icon: NSImage?
    let open: () -> Void
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var waves = 0

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 11) {
                    picture
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: signal.appName).font(.system(size: 14, weight: .bold, design: .rounded))
                        Text(verbatim: signal.detail).font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.92))
                    }.lineLimit(1)
                }
                .padding(.leading, 9).padding(.trailing, 6).frame(height: 52).contentShape(Rectangle())
            }
            .help(signal.isGuess ? "A guess: this window was busy and has gone still." : "Open it")
            .accessibilityLabel("Needs attention: " + signal.text + (signal.isGuess ? " (a guess)" : ""))
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(hovering ? 1 : 0.7))
                    .frame(width: 24, height: 24).background(.white.opacity(hovering ? 0.22 : 0.1), in: Circle())
                    .contentShape(Circle())
            }
            .help("Dismiss").accessibilityLabel("Dismiss " + signal.appName)
            .padding(.trailing, 12)
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .background { AttentionFill(signal: signal, shape: RoundedRectangle(cornerRadius: 20)) }
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(signal.isGuess ? 0 : 0.28)))
        .shadow(color: AttentionStyle.pink.opacity(signal.isGuess ? 0 : 0.5), radius: hovering ? 14 : 9, y: 3)
        .scaleEffect(hovering && !reduceMotion ? 1.04 : 1)
        .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.4), value: hovering)
        .onHover { hovering = $0 }
        .fixedSize()
        .onAppear { if !reduceMotion { waves += 1 } }
        .onChange(of: signal) { if !reduceMotion { waves += 1 } }
    }

    private var picture: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable().interpolation(.high) }
            else {
                Image(systemName: signal.key.hasPrefix("system:") ? "lock.shield.fill" : "macwindow")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 9))
            }
        }
        .frame(width: 36, height: 36)
        .overlay(alignment: .bottomTrailing) { AttentionDot(signal: signal, size: 18).offset(x: 5, y: 4) }
        // A short wave hello, then still.
        .keyframeAnimator(initialValue: 0.0, trigger: waves) { view, angle in
            view.rotationEffect(.degrees(angle), anchor: .bottom)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(0, duration: 0.15)
                CubicKeyframe(-14, duration: 0.10)
                CubicKeyframe(12, duration: 0.12)
                CubicKeyframe(-8, duration: 0.12)
                CubicKeyframe(5, duration: 0.12)
                CubicKeyframe(0, duration: 0.14)
            }
        }
    }
}
