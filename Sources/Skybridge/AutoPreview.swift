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

/// Plain-language facts for the first-open screen. Every line describes what the code
/// does today; change the code and this text together.
enum PermissionCopy {
    struct Topic: Equatable {
        let name: String
        let badge: String
        let plain: String
        let allows: [String]
        let usedFor: [String]
        let never: [String]
        let without: String
    }

    static let headline = "Turn on live previews"
    static let summary = "Skybridge puts every open window on one screen as a live picture, so you can see "
        + "and switch between them at a glance. macOS protects your screen and your other apps, so it asks "
        + "you before Skybridge can do that. Here is what each permission means."

    static let screen = Topic(
        name: "Screen Recording", badge: "Needed for previews",
        plain: "This lets Skybridge see what is on your screen. Without it there is nothing to preview.",
        allows: [
            "See every open window on this Mac, including windows hidden behind others.",
            "See whatever is inside them: documents, messages, passwords that are showing.",
        ],
        usedFor: [
            "Drawing the live pictures in the grid and in Stack, about four times a second.",
            "Nothing else. Despite the name, Skybridge does not record video or sound.",
        ],
        never: [
            "No picture is ever saved to disk. Pictures exist only in memory while they are on screen.",
            "Pictures are thrown away when you press Stop capture or Return to Mac, when the Mac locks or sleeps, and when you quit.",
        ],
        without: "You can still add windows one at a time with the macOS window picker.")

    static let control = Topic(
        name: "Accessibility", badge: "Optional, recommended",
        plain: "This lets Skybridge work with the windows of your other apps. macOS uses one broad "
            + "permission for this, the same one window managers ask for.",
        allows: [
            "Find out where each app's windows are, how big they are and what they are called.",
            "Ask a window to come to the front, and move or resize it.",
        ],
        usedFor: [
            "Open: bring forward the exact window you clicked, not just its app. This matters when an app has several windows.",
            "Arrange windows: place two to six real windows side by side, and Restore windows to put them back.",
        ],
        never: [
            "Skybridge never types, clicks or presses keys for you, and it does not watch what you type.",
            "It never reads the contents of password fields.",
        ],
        without: "Previews, the grid, Stack and saved workspaces all still work. Open switches to the app "
            + "but cannot choose which of its windows comes forward, and Arrange windows is unavailable.")

    static let dataTitle = "Where your information goes"
    static let data = [
        "It stays on this Mac. Skybridge has no account, no analytics and makes no network connections, so nothing it sees is sent anywhere.",
        "The only thing it saves is a small settings file on this Mac with app names, the names of your workspaces and the layout. It holds no pictures and no window titles.",
        "Previews show every window, including password managers and messages. Remove a preview with its ✕, or press Stop capture to clear them all.",
        "Skybridge cannot control what else is looking at your screen. A video call that shares your screen, a screen recorder or an assistant that watches your screen, such as Skydive, will see the previews too and handles them by its own rules.",
        "You stay in charge. Both permissions can be turned off at any time in System Settings → Privacy & Security.",
    ]
}

/// First-open screen. Written for someone who has never granted either permission.
@MainActor
struct WelcomeAccess: View {
    let skip: () -> Void
    let demo: () -> Void
    private let guide = DesktopAccessGuide.shared
    private let accent = Color(red: 0.58, green: 0.96, blue: 0.82)

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(PermissionCopy.headline).font(.system(size: 32, weight: .semibold))
                Text(PermissionCopy.summary).font(.title3).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 760)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 16) {
                    card(1, PermissionCopy.screen, .screen, primary: true)
                    card(2, PermissionCopy.control, .control, primary: false)
                }
                VStack(alignment: .leading, spacing: 9) {
                    Label(PermissionCopy.dataTitle, systemImage: "lock.shield").font(.headline)
                    ForEach(PermissionCopy.data, id: \.self) { line in bullet(line) }
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
                HStack(spacing: 22) {
                    Button("Continue without previews", action: skip)
                    Button("Try the Kyoto demo", action: demo)
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.bottom, 6)
            }
            .frame(maxWidth: 1040).frame(maxWidth: .infinity).padding(.vertical, 8)
        }
        .onAppear { guide.refresh() }
    }

    private func card(_ number: Int, _ topic: PermissionCopy.Topic, _ scope: DesktopAccess.Scope,
                      primary: Bool) -> some View {
        let allowed = guide.access.allows(scope)
        let asked = guide.requested.contains(scope)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("\(number)").font(.headline).frame(width: 28, height: 28)
                    .background(.white.opacity(0.14), in: Circle())
                Text(topic.name).font(.title3.weight(.semibold))
                Text(allowed ? "Allowed" : topic.badge).font(.caption.weight(.semibold))
                    .foregroundStyle(allowed || primary ? accent : .white.opacity(0.8))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.white.opacity(0.1), in: Capsule())
            }
            Text(topic.plain).fixedSize(horizontal: false, vertical: true)
            section("What you are allowing", topic.allows)
            section("What Skybridge uses it for", topic.usedFor)
            section("What it never does", topic.never)
            Text("If you skip it: " + topic.without).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if allowed {
                Label("\(topic.name) is allowed", systemImage: "checkmark.circle.fill").foregroundStyle(accent)
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 11)
            } else {
                Button {
                    if asked { guide.settings(scope) } else { guide.allow(scope) }
                } label: {
                    Text(asked ? "Open \(topic.name) settings" : "Allow \(topic.name)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(primary ? .black : .white)
                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                        .background(primary ? AnyShapeStyle(accent) : AnyShapeStyle(.white.opacity(0.16)), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(primary ? 0 : 0.3)))
                }
                if asked {
                    Text("In System Settings, switch Skybridge on under Privacy & Security → \(scope.settingsName)."
                         + (scope == .screen ? " If nothing changes here afterwards, reopen Skybridge." : ""))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if scope == .screen {
                        Button("Quit and reopen Skybridge") { Relaunch.now() }.buttonStyle(.bordered)
                    }
                }
            }
        }
        .font(.callout)
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).modifier(Panel())
    }

    private func section(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
            ForEach(lines, id: \.self) { line in bullet(line) }
        }
    }

    private func bullet(_ line: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(.white.opacity(0.5)).frame(width: 4, height: 4).offset(y: -3)
            Text(line).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private struct Panel: ViewModifier {
        func body(content: Content) -> some View {
            content.background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.14)))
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
