import AppKit
import SkybridgeCore
import SwiftUI

/// Live previews are on by default. This decides which windows join without a click.
/// Apps on the exclusion list (empty by default in the desktop) never join, a window the
/// person removed stays out, and an explicit
/// Stop capture holds until the person starts previews again.
struct AutoPreview: Equatable {
    static let limit = 12
    /// Set by Stop capture. Nothing starts by itself while this is true.
    var paused = false
    /// Windows the person removed from the grid in this session.
    var dismissed: Set<SourceID> = []

    /// The windows that should be previewed, at most `limit`. Windows that are already
    /// shown keep their place so a new window never pushes a visible one out.
    func wanted(in sources: [Source], privacy: PrivacyPolicy, processes: Set<Int32>) -> [Source] {
        guard !paused else { return [] }
        let eligible = sources.filter { source in
            guard let binding = source.binding else { return false }
            return source.availability == .available && processes.contains(binding.processID)
                && !privacy.isExcluded(source) && !dismissed.contains(source.id)
        }
        let shown = eligible.filter { $0.pixelConsent == .pixelsAllowed }
        let rest = eligible.filter { $0.pixelConsent != .pixelsAllowed }
        return Array((shown + rest).prefix(Self.limit))
    }

    /// The windows from `wanted` that still need consent to draw.
    func additions(in sources: [Source], privacy: PrivacyPolicy, processes: Set<Int32>) -> [Source] {
        wanted(in: sources, privacy: privacy, processes: processes)
            .filter { $0.pixelConsent != .pixelsAllowed }
    }

    /// How many eligible windows are left out by the limit.
    func overflow(in sources: [Source], privacy: PrivacyPolicy, processes: Set<Int32>) -> Int {
        var unlimited = self
        unlimited.paused = false
        let all = sources.filter { source in
            guard let binding = source.binding else { return false }
            return source.availability == .available && processes.contains(binding.processID)
                && !privacy.isExcluded(source) && !unlimited.dismissed.contains(source.id)
        }
        return max(0, all.count - Self.limit)
    }

    mutating func stop() { paused = true }
    mutating func start() { paused = false; dismissed = [] }
    mutating func dismiss(_ id: SourceID) { dismissed.insert(id) }
}

/// First-open screen. Live previews need Screen Recording, so say so before anything else.
@MainActor
struct WelcomeAccess: View {
    let skip: () -> Void
    let demo: () -> Void
    private let guide = DesktopAccessGuide.shared
    private let accent = Color(red: 0.58, green: 0.96, blue: 0.82)

    static let headline = "Turn on live previews"
    static let summary = "Skybridge shows every open window as a live picture the moment it opens. "
        + "macOS asks for your permission first."
    static let privacyNote = "Pictures stay on this Mac and are never saved. Every open window is shown, "
        + "including password managers and messages, so remove any you don't want on screen."

    var body: some View {
        let asked = guide.requested.contains(.screen)
        VStack(spacing: 18) {
            Image(systemName: "macwindow.on.rectangle").font(.system(size: 46)).foregroundStyle(accent)
            Text(Self.headline).font(.system(size: 34, weight: .semibold))
            Text(Self.summary).font(.title3).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 560)
            VStack(alignment: .leading, spacing: 14) {
                step(1, "Screen Recording", "Required", accent,
                     "Needed for the live pictures. It lets Skybridge see your whole screen, including covered windows.")
                Button {
                    if asked { guide.settings(.screen) } else { guide.allow(.screen) }
                } label: {
                    Text(asked ? "Open Screen Recording settings" : "Allow Screen Recording")
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(accent, in: Capsule())
                }
                if asked {
                    Text("Turn on Skybridge under Privacy & Security → Screen & System Audio Recording. "
                         + "If nothing changes here afterwards, reopen Skybridge.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Quit and reopen Skybridge") { Relaunch.now() }
                        .buttonStyle(.bordered)
                }
                Divider().opacity(0.3)
                step(2, "Accessibility", guide.access.accessibility ? "Allowed" : "Optional", .secondary,
                     "Lets Skybridge bring one particular window forward and arrange several side by side. You can add it later from Permissions.")
            }
            .padding(22).frame(maxWidth: 560)
            .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.14)))
            Label(Self.privacyNote, systemImage: "lock.shield").font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 560)
            HStack(spacing: 22) {
                Button("Continue without previews", action: skip)
                Button("Try the Kyoto demo", action: demo)
            }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { guide.refresh() }
    }

    private func step(_ number: Int, _ name: String, _ badge: String, _ tint: Color, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)").font(.headline).frame(width: 28, height: 28)
                .background(.white.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(name).font(.headline)
                    Text(badge).font(.caption.weight(.semibold)).foregroundStyle(tint)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.white.opacity(0.1), in: Capsule())
                }
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// macOS often applies a new Screen Recording grant only to a fresh process.
@MainActor
enum Relaunch {
    static func now() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { NSApp.terminate(nil); return }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
