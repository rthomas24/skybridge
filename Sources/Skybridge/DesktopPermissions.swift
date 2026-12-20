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
                "Preview a group of windows at once. This gives Skybridge broad screen access, including covered windows."
            case .control:
                "Raise a specific window or move and resize a group. Some apps restrict which windows can be controlled."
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

/// Hosted by the native popover, which supplies the system material and shadow.
struct DesktopPermissions: View {
    @Environment(\.dismiss) private var dismiss
    @State private var access = DesktopAccess()
    @State private var manualRoute: DesktopAccess.Scope?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Skybridge access", systemImage: "hand.raised")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            VStack(alignment: .leading, spacing: 5) {
                Label("Share one window", systemImage: "macwindow.badge.plus")
                    .font(.headline)
                Text("Use Add a window to choose what to share in the macOS picker. No broad permission is required.")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            ForEach(DesktopAccess.Scope.allCases, id: \.self) { scope in
                permission(scope)
                Divider()
            }
            Text("After changing access, recheck here. If macOS asks you to quit and reopen Skybridge, do that before trying again.")
                .foregroundStyle(.secondary)
            Button {
                recheck()
            } label: {
                Label("Recheck access", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .font(.body)
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 405)
        .onAppear(perform: recheck)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            recheck()
        }
    }

    private func permission(_ scope: DesktopAccess.Scope) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(scope.rawValue).font(.headline)
                Spacer()
                Label(access.status(scope), systemImage: access.allows(scope)
                    ? "checkmark.circle.fill" : "lock.circle")
                    .foregroundStyle(access.allows(scope) ? Color.mint : Color.orange)
            }
            Text(scope.purpose)
            Button {
                manualRoute = NSWorkspace.shared.open(scope.settingsURL) ? nil : scope
            } label: {
                Label("Open \(scope.rawValue) settings", systemImage: "arrow.up.forward.square")
            }
            .buttonStyle(.link)
            if manualRoute == scope {
                Text("Open System Settings → Privacy & Security → \(scope.settingsName) and look for Skybridge.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func recheck() {
        access = DesktopAccess.check()
    }
}
