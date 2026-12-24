import AppKit
import ApplicationServices
import SwiftUI

/// Independent checks. A successful picker selection says nothing about broad
/// access, and a successful preflight cannot guarantee a particular app cooperates.
struct DesktopAccess: Equatable {
    var screenRecording = false
    var accessibility = false

    static func check(
        screen: () -> Bool = CGPreflightScreenCaptureAccess,
        control: () -> Bool = AXIsProcessTrusted
    ) -> Self {
        Self(screenRecording: screen(), accessibility: control())
    }

    enum Scope: String, CaseIterable {
        case screen = "Screen Recording"
        case control = "Accessibility"

        var settingsName: String {
            self == .screen ? "Screen & System Audio Recording" : rawValue
        }

        var settingsURL: URL {
            let anchor = self == .screen ? "Privacy_ScreenCapture" : "Privacy_Accessibility"
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
        }

        var purpose: String {
            switch self {
            case .screen:
                "Preview multiple windows at once. This gives Skybridge access to your whole screen, including covered windows."
            case .control:
                "Let Skybridge bring a window forward or move and resize several windows together."
            }
        }
    }

    func allows(_ scope: Scope) -> Bool {
        scope == .screen ? screenRecording : accessibility
    }

    func status(_ scope: Scope) -> String {
        allows(scope) ? "Allowed" : "Access needed"
    }
}

/// Keep request history across popover dismissals. macOS can dismiss the
/// popover when a system prompt or System Settings comes to the front.
@MainActor @Observable
final class DesktopAccessGuide {
    typealias Scope = DesktopAccess.Scope
    static let shared = DesktopAccessGuide(
        check: { DesktopAccess.check() },
        request: { scope in
            switch scope {
            case .screen:
                _ = CGRequestScreenCaptureAccess()
            case .control:
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            }
        },
        open: { NSWorkspace.shared.open($0) }
    )

    private let check: () -> DesktopAccess
    private let request: (Scope) -> Void
    private let open: (URL) -> Bool
    private(set) var access = DesktopAccess()
    private(set) var requested: Set<Scope> = []
    private(set) var manualRoute: Scope?

    init(check: @escaping () -> DesktopAccess, request: @escaping (Scope) -> Void,
         open: @escaping (URL) -> Bool) {
        self.check = check
        self.request = request
        self.open = open
    }

    var ready: Bool { access.screenRecording && access.accessibility }

    func refresh() {
        let current = check()
        if current != access { access = current }
        if let scope = manualRoute, current.allows(scope) { manualRoute = nil }
    }

    /// Only an explicit click may prompt. The AX prompt completes asynchronously,
    /// so trust comes exclusively from a new preflight, never the request result.
    func allow(_ scope: Scope) {
        refresh()
        guard !access.allows(scope), requested.insert(scope).inserted else { return }
        request(scope)
        refresh()
    }

    func settings(_ scope: Scope) {
        manualRoute = open(scope.settingsURL) ? nil : scope
    }
}

@MainActor
struct DesktopPermissions: View {
    @Environment(\.dismiss) private var dismiss
    private let guide = DesktopAccessGuide.shared
    private let scopes: [DesktopAccess.Scope]

    init(preferred: DesktopAccess.Scope = .screen) {
        scopes = [preferred, preferred == .screen ? .control : .screen]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(guide.ready ? "Skybridge is ready" : "Set up Skybridge",
                      systemImage: guide.ready ? "checkmark.seal.fill" : "hand.raised.fill")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.bordered)
            }
            if guide.ready {
                Text("Screen Recording and Accessibility are allowed. You can preview and arrange windows.")
            } else {
                Text("Choose the access you need. For one window, use Add a window without granting broad access.")
                    .foregroundStyle(.secondary)
                ForEach(scopes, id: \.self) { scope in
                    permission(scope)
                }
                if scopes.contains(where: { guide.requested.contains($0) && !guide.access.allows($0) }) {
                    Text("Turn on Skybridge in Privacy & Security. If the status stays the same, quit and reopen Skybridge.")
                        .foregroundStyle(.secondary)
                }
                Button { guide.refresh() } label: {
                    Label("Recheck access", systemImage: "arrow.clockwise")
                }.buttonStyle(.link)
            }
        }
        .font(.body)
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 405)
        .onAppear { guide.refresh() }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guide.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guide.refresh()
        }
    }

    private func permission(_ scope: DesktopAccess.Scope) -> some View {
        let allowed = guide.access.allows(scope)
        let attempted = guide.requested.contains(scope)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(scope.rawValue, systemImage: scope == .screen ? "macwindow.on.rectangle" : "accessibility")
                    .font(.headline)
                Spacer()
                Label(guide.access.status(scope), systemImage: allowed ? "checkmark.circle.fill" : "lock.circle")
                    .foregroundStyle(allowed ? DesktopBackdrop.currentAccent : Color.orange)
            }
            if !allowed {
                Text(scope.purpose)
                Button {
                    if attempted { guide.settings(scope) } else { guide.allow(scope) }
                } label: {
                    Text(attempted ? "Open \(scope.rawValue) settings" : "Request \(scope.rawValue)")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .modifier(GuideActionStyle())
                if guide.manualRoute == scope {
                    Text("In System Settings, open Privacy & Security → \(scope.settingsName).")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(13)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct GuideActionStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}
