import AppKit
import SkybridgeCore
import SkybridgeMap
import SwiftUI

extension View {
    @ViewBuilder func desktopGlass<S: Shape>(_ shape: S) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

/// ScreenCaptureKit owns the selection overlay. Keep our cancellation control
/// separate so that the user can still reach it when no overlay appears.
@MainActor
final class PickerBar {
    private let panel: NSPanel

    init(map: MapModel, screen: NSScreen?) {
        let frame = screen?.visibleFrame ?? .zero
        panel = NSPanel(contentRect: CGRect(x: frame.midX - 290, y: frame.maxY - 96,
                                            width: 580, height: 76),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.contentView = NSHostingView(rootView: PickerControls(map: map))
        panel.orderFrontRegardless()
    }

    func close() { panel.close() }
}

private struct PickerControls: View {
    let map: MapModel
    @State private var started = Date()

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "macwindow.badge.plus").font(.title)
            VStack(alignment: .leading, spacing: 5) {
                Text("Choose a window in the macOS picker").font(.headline)
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    let seconds = max(0, 30 - Int(tick.date.timeIntervalSince(started)))
                    Text("No picker? Cancel and try again. Wait ends in \(seconds)s.")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Cancel") { map.cancelPicking() }.controlSize(.large)
        }
        .padding(.horizontal, 20).frame(width: 580, height: 76)
        .desktopGlass(RoundedRectangle(cornerRadius: 22))
        .preferredColorScheme(.dark)
    }
}

struct DesktopPreview: View {
    let source: Source
    let map: MapModel
    let native: CGSize?
    let enlarge: Bool
    let open: () -> Void
    @State private var hovered = false
    @Environment(\.reorderHeld) private var held

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            let state = map.stateLine(for: source, now: tick.date)
            let frame = map.thumbnail(for: source)
            ZStack {
                Color.black.opacity(0.08)
                if let frame {
                    let _ = PerfBench.shared?.drew(frame)
                    Button(action: open) {
                        GeometryReader { geo in
                            let size = PreviewSizing.fit(
                                pixels: CGSize(width: frame.image.width, height: frame.image.height),
                                native: native, available: geo.size, enlarge: enlarge)
                            Image(decorative: frame.image, scale: 1).resizable().interpolation(.high)
                                .frame(width: size.width, height: size.height)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .shadow(color: .black.opacity(0.38), radius: 14, y: 8)
                                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                        }
                            .padding(.horizontal, 12).padding(.bottom, 42).padding(.top, 10)
                            .opacity(map.freshness(for: source, now: tick.date).isPaused ? 0.4 : 1)
                            .overlay {
                                if hovered && !held {
                                    Label("Open in " + source.appName, systemImage: "arrow.up.forward.app")
                                        .font(.headline).padding(14).desktopGlass(Capsule())
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open real window in " + source.appName)
                    .help("Switch to the app. The click is not sent into the preview.")
                    .onHover { hovered = $0 }
                } else if case .failed = map.capture.streamStates[source.id] {
                    Button("Retry preview") { map.retryFailedStreams(only: source.id) }.buttonStyle(.bordered)
                } else {
                    ProgressView()
                }
            }
            .overlay(alignment: .bottomLeading) {
                Label((enlarge ? "Fit pane  ·  " : "Fit up to 100%  ·  ") + state.text, systemImage: state.symbolName)
                    .font(.callout).padding(8).background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
                    .padding(10).allowsHitTesting(false)
            }
        }
    }
}
