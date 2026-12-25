import AppKit
import SkybridgeCore
import SwiftUI

/// Live previews are on by default. This decides which windows join without a click.
/// Apps on the exclusion list (empty by default in the desktop) never join, a window the
/// person removed stays out, and an explicit
/// Stop capture holds until the person starts previews again.
struct AutoPreview: Equatable {
    /// Set by Stop capture. Nothing starts by itself while this is true.
    var paused = false
    /// Windows the person removed from the grid in this session.
    var dismissed: Set<SourceID> = []

    /// Every window that should be previewed. There is no cap: "everything" means every
    /// window of a running app that is on this desktop.
    func wanted(in sources: [Source], privacy: PrivacyPolicy, processes: Set<Int32>) -> [Source] {
        guard !paused else { return [] }
        return sources.filter { source in
            guard let binding = source.binding else { return false }
            return source.availability == .available && processes.contains(binding.processID)
                && !privacy.isExcluded(source) && !dismissed.contains(source.id)
        }
    }

    /// The windows from `wanted` that still need consent to draw.
    func additions(in sources: [Source], privacy: PrivacyPolicy, processes: Set<Int32>) -> [Source] {
        wanted(in: sources, privacy: privacy, processes: processes)
            .filter { $0.pixelConsent != .pixelsAllowed }
    }

    mutating func stop() { paused = true }
    mutating func start() { paused = false; dismissed = [] }
    mutating func dismiss(_ id: SourceID) { dismissed.insert(id) }
}

/// Plain-language text for the first-open screen. Every line describes what the code
/// does today; change the code and this text together. Keep it short: the README's
/// "Permissions and privacy" section holds the detail.
enum PermissionCopy {
    struct Topic: Equatable {
        let name: String
        let badge: String
        let purpose: String
    }

    static let headline = "Turn on live previews"
    static let summary = "Skybridge shows all your open windows as live pictures. macOS needs your OK first."

    static let screen = Topic(
        name: "Screen Recording", badge: "Needed",
        purpose: "Lets Skybridge see your windows so it can show them live.")
    static let control = Topic(
        name: "Accessibility", badge: "Optional, recommended",
        purpose: "Lets Skybridge bring the exact window or browser tab you pick to the front and arrange windows.")

    static let privacy = "Everything stays on this Mac. No pictures are saved, and nothing is sent anywhere."

    static let more = [
        "Previews are live pictures only. No recording, no sound, nothing saved.",
        "They are cleared when you stop, lock your Mac or quit.",
        "Every window is shown, including passwords or messages that are on screen.",
        "Skybridge never types or clicks for you.",
        "It can flag a window that may need you, from badges, counts and activity.",
        "Screen sharing, and assistants like Skydive, can see the previews too.",
        "Only your settings and workspace names are saved, on this Mac.",
        "You can turn either permission off in System Settings.",
    ]
    static let detailsLabel = "Full details on GitHub"
    static let detailsURL = URL(string: "https://github.com/rthomas24/skybridge#permissions-and-privacy")!
}

/// First-open screen. One line per permission, one privacy line, more only on request.
@MainActor
struct WelcomeAccess: View {
    let skip: () -> Void
    let demo: () -> Void
    private let guide = DesktopAccessGuide.shared
    @AppStorage(DesktopBackdrop.storageKey) private var backdropChoice = DesktopBackdrop.standard.rawValue
    private var accent: Color { DesktopBackdrop.stored(backdropChoice).accent }
    @State private var showsMore = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text(PermissionCopy.headline).font(.system(size: 36, weight: .semibold))
                Text(PermissionCopy.summary).font(.title3).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 12) {
                    row(PermissionCopy.screen, .screen, icon: "macwindow.on.rectangle", primary: true)
                    row(PermissionCopy.control, .control, icon: "rectangle.3.group", primary: false)
                }
                Label(PermissionCopy.privacy, systemImage: "lock.fill").font(.body.weight(.medium))
                BackdropPicker()
                if showsMore {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(PermissionCopy.more, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 9) {
                                Circle().fill(accent).frame(width: 5, height: 5).offset(y: -2)
                                Text(line)
                            }
                        }
                        Link(destination: PermissionCopy.detailsURL) {
                            Label(PermissionCopy.detailsLabel, systemImage: "arrow.up.right")
                                .font(.body.weight(.semibold)).foregroundStyle(accent)
                        }.padding(.top, 4)
                    }
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
                }
                HStack(spacing: 24) {
                    Button(showsMore ? "Less information" : "More information") { showsMore.toggle() }
                    Button("Continue without previews", action: skip)
                    Button("Try the Kyoto demo", action: demo)
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        }
        .defaultScrollAnchor(.center)
        .onAppear { guide.refresh() }
    }

    private func row(_ topic: PermissionCopy.Topic, _ scope: DesktopAccess.Scope, icon: String,
                     primary: Bool) -> some View {
        let allowed = guide.access.allows(scope)
        let asked = guide.requested.contains(scope)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).foregroundStyle(accent).frame(width: 34)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(topic.name).font(.headline)
                        Text(topic.badge).font(.caption.weight(.semibold))
                            .foregroundStyle(primary ? accent : .white.opacity(0.8))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.white.opacity(0.1), in: Capsule())
                    }
                    Text(topic.purpose).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if allowed {
                    Label("Allowed", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(accent)
                } else {
                    Button {
                        if asked { guide.settings(scope) } else { guide.allow(scope) }
                    } label: {
                        Text(asked ? "Open Settings" : "Allow")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(primary ? .black : .white)
                            .padding(.horizontal, 22).padding(.vertical, 10)
                            .background(primary ? AnyShapeStyle(accent) : AnyShapeStyle(.white.opacity(0.16)), in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(primary ? 0 : 0.3)))
                    }
                    .accessibilityLabel((asked ? "Open settings for " : "Allow ") + topic.name)
                }
            }
            if asked && !allowed {
                HStack(spacing: 12) {
                    Text("Switch Skybridge on in System Settings" + (scope == .screen ? ", then reopen it." : ".")
                         + " Already on? Remove it with − and add it again.")
                        .font(.callout).foregroundStyle(.secondary)
                    if scope == .screen {
                        Button("Quit and reopen") { Relaunch.now() }.buttonStyle(.bordered)
                    }
                }.padding(.leading, 48)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
    }

    private struct Panel: ViewModifier {
        func body(content: Content) -> some View {
            content.background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.14)))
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
