import AppKit
import SkybridgeCore
import SwiftUI

/// Freeze window identities at selection time. A new window in the same app never joins.
struct WindowGroupSelection {
    private var entries: [(SourceID, WindowBinding)] = []
    var bindings: [WindowBinding] { entries.map { $0.1 } }

    mutating func toggle(_ windows: [Source]) {
        if windows.contains(where: { window in entries.contains { $0.0 == window.id } }) {
            entries.removeAll { entry in windows.contains { $0.id == entry.0 } }
        } else {
            for window in windows {
                if let binding = window.binding { entries.append((window.id, binding)) }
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
struct OutlineMap {
    var desktop: CGRect
    var frames: [WindowBinding: CGRect] = [:]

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
        for row in list {
            guard let id = row[kCGWindowNumber as String] as? UInt32,
                  let pid = row[kCGWindowOwnerPID as String] as? Int32,
                  let binding = sources.first(where: {
                      $0.binding?.windowID == id && $0.binding?.processID == pid
                  })?.binding,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: raw as CFDictionary)
            else { continue }
            result.frames[binding] = rect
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

struct AppShelf: View {
    let apps: [NSRunningApplication]
    let sources: [Source]
    @Binding var selection: WindowGroupSelection
    @State private var outlines = OutlineMap(desktop: .zero)

    var body: some View {
        VStack(spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Your desktop").font(.system(size: 29, weight: .semibold))
                Spacer()
                Text("Select circles to preview or arrange windows together")
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let width = geo.size.width
                let columns = min(max(1, Int(width / 260)), max(2, Int(ceil(sqrt(Double(apps.count))))))
                let rows = max(1, (apps.count + columns - 1) / columns)
                let height = min(330, max(155, (geo.size.height + 14) / CGFloat(rows) - 14))
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns),
                              spacing: 14) {
                        ForEach(Array(apps.enumerated()), id: \.element.processIdentifier) { i, app in
                            let windows = sources.filter {
                                $0.binding?.processID == app.processIdentifier && $0.availability == .available
                            }
                            tile(app, windows: windows, index: i).frame(height: height)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .task {
            while !Task.isCancelled {
                outlines = OutlineMap.read(sources)
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onChange(of: sources) { outlines = OutlineMap.read(sources) }
    }

    private func tile(_ app: NSRunningApplication, windows: [Source], index: Int) -> some View {
        let selected = windows.compactMap(\.binding).filter(selection.bindings.contains).count
        let tint = [Color.mint, .orange, .cyan, .indigo, .pink, .yellow, .purple, .teal, .blue][index % 9]
        return VStack(spacing: 0) {
            HStack(spacing: 9) {
                if let icon = app.icon {
                    Image(nsImage: icon).resizable().interpolation(.high).frame(width: 32, height: 32)
                }
                Text(app.localizedName ?? "App").font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Spacer()
                Text(selected > 0 ? "\(selected) selected" :
                    (windows.count == 1 ? "1 window" : "\(windows.count) windows"))
                    .foregroundStyle(.secondary)
                if !windows.isEmpty {
                    Button { selection.toggle(windows) } label: {
                        Image(systemName: selected > 0 ? "checkmark.circle.fill" : "circle")
                            .font(.title2).foregroundStyle(selected > 0 ? Color.mint : .secondary)
                            .frame(width: 32, height: 36)
                    }.accessibilityLabel("Select windows of " + (app.localizedName ?? "app"))
                }
            }.padding(.horizontal, 14).frame(height: 50)
            Button {
                if app.isHidden { app.unhide() }
                app.activate(options: [])
            } label: {
                ZStack {
                    LinearGradient(colors: [tint.opacity(0.12), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
                    if windows.isEmpty {
                        Text("Open app").font(.title3).foregroundStyle(.secondary)
                    } else {
                        Canvas { context, size in
                            let desktop = outlines.project(outlines.desktop, into: size)
                            guard !desktop.isEmpty else { return }
                            context.stroke(Path(roundedRect: desktop, cornerRadius: 6),
                                           with: .color(.white.opacity(0.32)), style: StrokeStyle(dash: [4,4]))
                            for window in windows {
                                guard let handle = window.binding, let frame = outlines.frames[handle] else { continue }
                                let box = outlines.project(frame, into: size).intersection(desktop)
                                guard !box.isEmpty else { continue }
                                let path = Path(roundedRect: box, cornerRadius: 5)
                                context.fill(path, with: .linearGradient(Gradient(colors: [tint.opacity(0.5), tint.opacity(0.12)]),
                                                                         startPoint: box.origin, endPoint: CGPoint(x: box.maxX, y: box.maxY)))
                                context.stroke(path, with: .color(tint), lineWidth: 1.5)
                                if box.width > 44 && box.height > 25 {
                                    context.draw(Text(window.callsign.rawValue).font(.system(size: 13, weight: .bold, design: .monospaced)),
                                                 at: CGPoint(x: box.minX + 8, y: box.minY + 6), anchor: .topLeading)
                                }
                            }
                        }.padding(14)
                    }
                }.contentShape(Rectangle())
            }
            .help("Open " + (app.localizedName ?? "app"))
            .accessibilityLabel("Open " + (app.localizedName ?? "app"))
        }
        .background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 17))
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(selected > 0 ? Color.mint : .white.opacity(0.13),
                                                                 lineWidth: selected > 0 ? 2 : 1))
    }
}
