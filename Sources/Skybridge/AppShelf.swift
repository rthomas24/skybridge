import AppKit
import SkybridgeCore
import SkybridgeMap
import SwiftUI

/// Freeze window identities at selection time. A new window in the same app never joins.
struct WindowGroupSelection {
    private var entries: [(SourceID, WindowBinding)] = []
    var bindings: [WindowBinding] { entries.map { $0.1 } }

    func contains(_ source: Source) -> Bool {
        entries.contains { $0.0 == source.id && $0.1 == source.binding }
    }

    mutating func toggle(_ windows: [Source]) {
        if windows.allSatisfy(contains) {
            entries.removeAll { entry in windows.contains { $0.id == entry.0 } }
        } else {
            for window in windows {
                guard !contains(window), let binding = window.binding else { continue }
                entries.removeAll { $0.0 == window.id }
                entries.append((window.id, binding))
            }
        }
    }

    func resolve(in sources: [Source], privacy: PrivacyPolicy) -> [Source] {
        entries.compactMap { id, handle in
            sources.first {
                $0.id == id && $0.binding == handle && $0.availability == .available && !privacy.isExcluded($0)
            }
        }
    }
}

/// The Quartz window list provides bounds without needing access to screen pixels.
struct OutlineMap: Equatable {
    var desktop: CGRect
    var frames: [WindowBinding: CGRect] = [:]

    var frontWindows: Set<WindowBinding> = []

    @MainActor static func read(_ sources: [Source]) -> Self {
        guard let main = NSScreen.screens.first else { return Self(desktop: .zero) }
        let screen = NSScreen.screens.reduce(CGRect.null) { union, display in
            let frame = display.frame
            return union.union(CGRect(x: frame.minX, y: main.frame.height - frame.maxY,
                                      width: frame.width, height: frame.height))
        }
        var result = Self(desktop: screen)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                               kCGNullWindowID) as? [[String: Any]] ?? []
        var seen = Set<Int32>()
        for row in list {
            guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let binding = sources.first(where: {
                      $0.binding?.windowID == id && $0.binding?.processID == pid
                  })?.binding,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: raw as CFDictionary)
            else { continue }
            result.frames[binding] = rect
            if seen.insert(pid).inserted { result.frontWindows.insert(binding) }
        }
        return result
    }

    func project(_ frame: CGRect, into size: CGSize) -> CGRect {
        guard !desktop.isEmpty else { return .zero }
        let scale = min(size.width / desktop.width, size.height / desktop.height)
        return CGRect(x: (frame.minX - desktop.minX) * scale + (size.width - desktop.width * scale) / 2,
                      y: (frame.minY - desktop.minY) * scale + (size.height - desktop.height * scale) / 2,
                      width: frame.width * scale, height: frame.height * scale)
    }
}

enum WindowLabel {
    static func name(for source: Source, among sources: [Source], policy: PrivacyPolicy, hidden: Bool) -> String {
        guard !policy.isExcluded(source) else { return "Private window" }
        let base = policy.displayName(for: source)
        let siblings = sources.filter {
            $0.binding != nil && $0.availability == .available &&
            $0.appName == source.appName && !policy.isExcluded($0)
        }
        let number = siblings.firstIndex { $0.id == source.id }
        let suffix = siblings.count > 1 ? number.map { " · Window \($0 + 1)" } ?? "" : ""
        if !hidden, (policy.mayShowPixels(of: source) || policy.mayShowWindowTitle(of: source)),
           let title = source.windowTitle?.displayText(maxLength: 64), !title.isEmpty {
            return "\(base)  ·  “\(title)”"
        }
        return base + suffix
    }
}

extension WorkspaceStore {
    var desktopTitlesVisible: Bool {
        get { privacy.showsWindowTitles && !sourcesHidden }
        set {
            if newValue && sourcesHidden {
                guard !sources.contains(where: { $0.pixelConsent == .pixelsAllowed }) else { return }
                sourcesHidden = false
            }
            privacy.showsWindowTitles = newValue
        }
    }

    // An explicit Stop ends sharing. Preserve an already-visible title choice.
    // Lock, sleep and Hide keep using the unconditional concealment path.
    func stopDesktopPreviews() {
        let restoreTitles = desktopTitlesVisible
        stopCaptureAndPurge()
        if restoreTitles { desktopTitlesVisible = true }
    }
}

struct AppShelf: View {
    let apps: [NSRunningApplication]
    let sources: [Source]
    @Binding var selection: WindowGroupSelection
    let store: WorkspaceStore
    let map: MapModel
    let open: (Source) -> Void
    @State private var search = ""
    @State private var outlines = OutlineMap(desktop: .zero)

    private var windows: [Source] {
        Self.windows(processes: apps.map(\.processIdentifier), in: sources, privacy: store.privacy)
    }

    static func windows(processes: [Int32], in sources: [Source], privacy: PrivacyPolicy) -> [Source] {
        processes.flatMap { process in
            sources.filter {
                $0.binding?.processID == process && $0.availability == .available && !privacy.isExcluded($0)
            }
        }
    }

    var body: some View {
        @Bindable var store = store
        let items = windows.filter { window in
            search.isEmpty || WindowLabel.name(for: window, among: sources, policy: store.privacy,
                                               hidden: store.sourcesHidden).localizedCaseInsensitiveContains(search)
        }
        VStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Choose windows").font(.system(size: 28, weight: .semibold))
                Button(selection.bindings.isEmpty ? "Select all" : "Clear selection") {
                    if selection.bindings.isEmpty { selection.toggle(items) } else { selection = WindowGroupSelection() }
                }.buttonStyle(.bordered).disabled(items.isEmpty)
                Spacer()
                Toggle("Show titles", isOn: $store.desktopTitlesVisible)
                    .toggleStyle(.switch).controlSize(.small)
                    .help("Show available document names, including unshared windows. Visible to anyone watching.")
                TextField("Find a window", text: $search)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 230)
            }
            if items.isEmpty {
                ContentUnavailableView("No available windows", systemImage: "macwindow",
                    description: Text(search.isEmpty ? "Bring a window to this desktop or choose one with the system picker." : "Try another search or clear the filter."))
            } else {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    let maxColumns = max(1, Int(width / 270))
                    let ideal = Int(ceil(sqrt(Double(items.count) * Double(width / max(geometry.size.height, 1)) / 1.65)))
                    let columns = min(items.count, maxColumns, max(1, ideal))
                    let rows = (items.count + columns - 1) / columns
                    let height = min(380, max(178, (geometry.size.height - 18) / CGFloat(rows) - 16))
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: columns),
                                  spacing: 16) {
                            ForEach(items) { source in
                                let app = apps.first { $0.processIdentifier == source.binding?.processID }
                                WindowCard(source: source, icon: app?.icon,
                                    badge: AppIcons.shared.icon(for: source, policy: store.privacy),
                                    name: WindowLabel.name(for: source, among: sources,
                                                           policy: store.privacy, hidden: store.sourcesHidden),
                                    detail: location(source), map: map,
                                    isSelected: selection.contains(source),
                                    select: { selection.toggle([source]) }, open: { open(source) })
                                    .frame(height: height)
                            }
                        }.padding(.horizontal, 10).padding(.vertical, 12)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .task(id: items.map(\.binding)) {
            while !Task.isCancelled {
                outlines = OutlineMap.read(items)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func location(_ source: Source) -> String {
        guard let binding = source.binding, let frame = outlines.frames[binding] else {
            return "Preview off"
        }
        let scaled = outlines.project(frame, into: outlines.desktop.size)
        let position = scaled.midX / max(1, outlines.desktop.width)
        let area = position < 0.36 ? "Left" : position > 0.64 ? "Right" : "Center"
        let front = outlines.frontWindows.contains(binding) ? "Front of app" : area
        return "\(front)  ·  \(Int(frame.width)) × \(Int(frame.height))"
    }
}

private struct WindowCard: View {
    let source: Source
    let icon: NSImage?
    /// The small icon beside the name.
    let badge: NSImage?
    let name: String
    let detail: String
    let map: MapModel
    let isSelected: Bool
    let select: () -> Void
    let open: () -> Void
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let edge = RoundedRectangle(cornerRadius: 21, style: .continuous)
        VStack(spacing: 0) {
            Button(action: open) {
                ZStack {
                    Color.white.opacity(0.035)
                    if let frame = map.thumbnail(for: source) {
                        TimelineView(.periodic(from: .now, by: 1)) { tick in
                            let state = map.stateLine(for: source, now: tick.date)
                            Image(decorative: frame.image, scale: 1).resizable().scaledToFit()
                                .opacity(map.freshness(for: source, now: tick.date).isPaused ? 0.45 : 1)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .overlay(alignment: .bottomLeading) {
                                    Text(state.text).font(.callout).padding(6)
                                        .background(.black.opacity(0.84), in: Capsule()).padding(7)
                                }
                        }
                    } else {
                        iconView
                    }
                }.contentShape(Rectangle())
            }
            .accessibilityLabel("Open \(name) in \(source.appName)")
            .help("Open \(name) in its app")
            HStack(spacing: 10) {
                AppIcon(image: badge, size: 24)
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(map.thumbnail(for: source) != nil ? "Open in \(source.appName) ↗" : detail)
                            .lineLimit(1).font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                Button(action: select) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(isSelected ? DesktopBackdrop.currentAccent : .white.opacity(0.8))
                        .frame(width: 42, height: 46).contentShape(Rectangle())
                }
                .accessibilityLabel((isSelected ? "Deselect " : "Select ") + name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(isSelected ? "Remove this window from the group" : "Select only this window")
            }.padding(.leading, 16).padding(.trailing, 5).frame(height: 60)
        }
        .buttonStyle(.plain)
        .clipShape(edge)
        .background {
            if #available(macOS 26.0, *) {
                edge.fill(.black.opacity(0.10)).glassEffect(.clear, in: edge)
            } else {
                edge.fill(.ultraThinMaterial)
            }
        }
        .overlay(edge.strokeBorder(isSelected ? DesktopBackdrop.currentAccent : .white.opacity(hover ? 0.46 : 0.13), lineWidth: isSelected ? 2 : 1))
        .shadow(color: .black.opacity(hover ? 0.28 : 0.13), radius: hover ? 12 : 5, y: hover ? 7 : 3)
        .scaleEffect(hover && !reduced ? 1.018 : 1)
        .onHover { hover = $0 }
        .animation(reduced ? nil : .snappy(duration: 0.22), value: hover)
    }

    private var iconView: some View {
        GeometryReader { geo in
            let size = min(115, geo.size.height * 0.63)
            VStack(spacing: 4) {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                        .frame(width: size, height: size)
                        .shadow(color: .black.opacity(0.34), radius: 8, y: 5)
                        .rotation3DEffect(.degrees(hover && !reduced ? -12 : 0), axis: (x: 0, y: 1, z: 0))
                } else {
                    Image(systemName: "macwindow").font(.title)
                }
                Label(hover ? "Open app" : "Preview off", systemImage: hover ? "arrow.up.right" : "eye.slash")
                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
