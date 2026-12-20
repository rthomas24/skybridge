import AppKit
import SkybridgeCore
import SkybridgeMap
import SwiftUI

struct RootView: View {
    let store: WorkspaceStore
    @State private var session = DesktopSession.shared
    @State private var trip = TripModel()
    @State private var demoOrder = ["0","1","2","3"]
    @State private var order: [String] = []
    @State private var focus = false
    @State private var picking = false
    @State private var confirmMove = false
    @State private var confirmPreview = false
    @State private var selection = WindowGroupSelection()
    @State private var shelf = false
    @State private var requested: [Source] = []
    private var browsing: Bool { !session.demo && (live.isEmpty || shelf) }
    private var selected: [Source] { selection.resolve(in: store.sources, privacy: store.privacy) }
    @State private var dragging: String?
    @State private var offset = CGSize.zero
    @State private var apps: [NSRunningApplication] = []

    private var map: MapModel { MapFeature.model(for: store)! }
    private var live: [Source] {
        guard !map.capture.isStopped else { return [] }
        return store.sources.filter { $0.binding != nil && $0.pixelConsent == .pixelsAllowed &&
            !store.privacy.isExcluded($0) && (map.capture.mode == .fullMap || map.capture.hasPicked($0)) }
    }
    private var ids: [String] {
        if session.demo { return demoOrder }
        let current = live.map { $0.id.description }
        return order.filter(current.contains) + current.filter { !order.contains($0) }
    }
    private var visible: [String] {
        if let item = session.expanded, ids.contains(item) { return [item] }
        return ids
    }
    private let accent = Color(red: 0.58, green: 0.96, blue: 0.82)

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.09, blue: 0.16),
                                    Color(red: 0.11, green: 0.20, blue: 0.29),
                                    Color(red: 0.04, green: 0.07, blue: 0.13)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            RadialGradient(colors: [.teal.opacity(0.32), .clear], center: .bottomLeading,
                           startRadius: 0, endRadius: 860).ignoresSafeArea()
            VStack(spacing: 12) {
                topBar
                if let message = session.issue ?? map.notice ?? store.persistenceWarning {
                    HStack {
                        Text(message)
                        Button("Dismiss") { session.issue = nil; map.notice = nil }
                    }.padding(8).background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                }
                if browsing {
                    AppShelf(apps: apps, sources: store.sources, selection: $selection)
                } else { canvas }
                tools
            }
            .padding(.horizontal, 26).padding(.bottom, 14).padding(.top, 8)
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .background(DesktopWindow())
        .buttonStyle(.plain)
        .onExitCommand { escape() }
        .onChange(of: store.sourcesHidden) {
            if store.sourcesHidden { session.expanded = nil }
        }
        .confirmationDialog("Resize and move these \(requested.count) windows on this display?",
                            isPresented: $confirmMove) {
            Button("Arrange real windows") {
                if let windows = validatedRequest() { session.arrange(windows) }
            }
        } message: {
            Text(requested.map { $0.alias + " (" + $0.callsign.rawValue + ")" }.joined(separator: ", ") + "\n\nRequires Accessibility. Restore windows returns them to their previous sizes and positions.")
        }
        .confirmationDialog("Preview all \(requested.count) selected windows?", isPresented: $confirmPreview) {
            Button("Request Screen Recording and start previews") {
                Task {
                    await map.enableFullMap()
                    guard map.capture.mode == .fullMap, let windows = validatedRequest() else { return }
                    for window in windows { store.setPixelConsent(.pixelsAllowed, for: window.id) }
                    map.showSources()
                    map.storeChanged()
                    selection = WindowGroupSelection()
                    session.expanded = nil
                    shelf = false
                }
            }
        } message: {
            Text(requested.map { $0.alias + " (" + $0.callsign.rawValue + ")" }.joined(separator: ", ") + "\n\nScreen Recording gives broad access. Skybridge will show the selected windows, including covered content, to anyone watching your screen. Use Add a window for the private system picker.")
        }
        .task {
            map.capture.settings = ThumbnailSettings(maxPixelSize: CGSize(width: 1280, height: 800), framesPerSecond: 4)
            while !Task.isCancelled {
                apps = NSWorkspace.shared.runningApplications.filter {
                    $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
                        !store.privacy.isExcluded(bundleID: $0.bundleIdentifier)
                }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
                if (!session.demo || !live.isEmpty) && !picking { await map.refresh() }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    private func validatedRequest() -> [Source]? {
        let current = requested.compactMap { store.source($0.id) }
        guard current.count == requested.count, zip(current, requested).allSatisfy({ now, then in
            now.binding != nil && now.binding == then.binding && !store.privacy.isExcluded(now)
        }) else {
            session.issue = "The window group changed. Select it again."
            return nil
        }
        return current
    }

    private func escape() {
        if session.expanded != nil { session.expanded = nil }
        else if session.arranged { session.restore() }
        else { session.exit() }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.grid.2x2.fill").font(.title2).foregroundStyle(accent)
            Text("Skybridge").font(.system(size: 19, weight: .semibold))
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                Text(tick.date, format: .dateTime.weekday().month().day().hour().minute())
                    .font(.body.weight(.medium)).monospacedDigit()
            }
            Divider().frame(height: 18).padding(.horizontal, 6)
            Button { session.exit() } label: {
                Label("Return to Mac", systemImage: "arrow.uturn.backward").padding(.vertical, 9)
            }.help("Stop capture and leave Skybridge (Esc)")
        }
        .overlay {
            HStack(spacing: 4) {
                space("Kyoto demo", true)
                space("My Mac", false)
            }.padding(4).background(.black.opacity(0.3), in: Capsule())
        }
        .frame(height: 48)
    }

    private func space(_ name: String, _ demo: Bool) -> some View {
        let active = demo == session.demo
        return Button {
            withAnimation(.easeInOut(duration: 0.22)) {
                session.demo = demo
                if !demo { Task { await map.refresh() } }
                session.expanded = nil
                focus = false
                session.issue = nil
            }
        } label: {
            HStack(spacing: 6) {
                if !demo && !live.isEmpty { Circle().fill(accent).frame(width: 7, height: 7) }
                Text(name).font(.system(size: 14, weight: .semibold))
            }.padding(.horizontal, 17).padding(.vertical, 8)
                .background(.white.opacity(active ? 0.19 : 0), in: Capsule())
        }
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let items = visible
            let boxes = DesktopLayout.frames(count: items.count, in: proxy.size, focus: focus)
            ForEach(Array(items.enumerated()), id: \.element) { i, id in
                let box = boxes[i]
                let moving = dragging == id
                VStack(spacing: 0) {
                    chrome(id).gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("desk"))
                        .onChanged { value in
                            dragging = id
                            offset = value.translation
                        }
                        .onEnded { value in
                            dragging = nil
                            offset = .zero
                            if let hit = boxes.firstIndex(where: { $0.contains(value.location) }) {
                                var next = items
                                next.swapAt(i, hit)
                                if session.demo { demoOrder = next } else { order = next }
                            }
                        })
                    content(id).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: max(1, box.width), height: max(1, box.height))
                .background(Color(red: 0.085, green: 0.12, blue: 0.16))
                .clipShape(RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(moving ? 0.9 : 0.16)))
                .shadow(color: .black.opacity(0.24), radius: 12, y: 5)
                .position(x: box.midX, y: box.midY)
                .offset(moving ? offset : .zero).zIndex(moving ? 2 : 0)
            }
        }.coordinateSpace(name: "desk")
        .animation(.spring(duration: 0.36, bounce: 0.08), value: visible)
        .animation(.spring(duration: 0.36, bounce: 0.08), value: focus)
    }

    private func chrome(_ id: String) -> some View {
        let index = Int(id) ?? 0
        let source = live.first { $0.id.description == id }
        let name = source.map { $0.callsign.rawValue + "   " + $0.alias }
            ?? ["Travel print", "Itinerary", "Kyoto station", "Shared expenses"][index]
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
            Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Spacer()
            if let source {
                Button("Open app") {
                    Task {
                        let result = await map.activate(source.callsign)
                        if case .needsAttention(let text) = result { session.issue = text }
                    }
                }
                Button { map.revokePixels(for: source.id); session.expanded = nil } label: {
                    Image(systemName: "xmark.circle")
                }.help("Remove and stop capturing this window")
            }
            Button { toggle(id) } label: {
                Image(systemName: session.expanded == id ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .frame(width: 28, height: 30)
            }.help(session.expanded == id ? "Show all windows" : "Enlarge window")
        }
        .padding(.horizontal, 14).frame(height: 38)
        .contentShape(Rectangle()).onTapGesture(count: 2) { toggle(id) }
    }

    private func toggle(_ id: String) {
        session.expanded = session.expanded == id ? nil : id
    }

    @ViewBuilder private func content(_ id: String) -> some View {
        if let n = Int(id) {
            if n == 0 { KyotoPoster().onTapGesture { toggle(id) } }
            else { TripWindow(index: n, model: trip) }
        } else if let source = live.first(where: { $0.id.description == id }) {
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                let state = map.stateLine(for: source, now: tick.date)
                ZStack(alignment: .bottomLeading) {
                    Color.black.opacity(0.5)
                    if let frame = map.thumbnail(for: source) {
                        Image(decorative: frame.image, scale: 1).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(map.freshness(for: source, now: tick.date).isPaused ? 0.4 : 1)
                    }
                    Label(state.text, systemImage: state.symbolName).padding(7)
                        .background(.black.opacity(0.88), in: Capsule()).padding(8)
                }.onTapGesture { toggle(id) }
            }
        }
    }

    private var pickButton: some View {
        Button {
            picking = true
            Task {
                session.window?.orderBack(nil)
                await map.pickWindow()
                if !NSApp.isHidden && !Task.isCancelled { session.show() }
                if !live.isEmpty && !map.capture.isStopped {
                    map.showSources()
                    shelf = false
                    session.demo = false
                    session.expanded = nil
                }
                picking = false
            }
        } label: {
            Label(picking ? "Choosing…" : "Add a window", systemImage: "plus")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                .padding(.horizontal, 18).padding(.vertical, 12).background(accent, in: Capsule())
        }.disabled(picking)
    }

    private var tools: some View {
        HStack(spacing: 18) {
            if browsing {
                if !live.isEmpty { Button("Back to previews") { shelf = false } }
                if !selected.isEmpty {
                    Button("Preview \(selected.count) windows…") {
                        requested = selected
                        confirmPreview = true
                    }.disabled(selected.count > 12)
                    if selected.count > 12 { Text("Select up to 12").foregroundStyle(.secondary) }
                    Button("Clear") { selection = WindowGroupSelection() }
                }
            } else if session.expanded != nil {
                Button { session.expanded = nil } label: { Label("Show all", systemImage: "square.grid.2x2") }
            } else if !ids.isEmpty {
                Button { focus.toggle() } label: {
                    Label(focus ? "Equal grid" : "Focus left", systemImage: focus ? "square.grid.2x2" : "rectangle.split.2x1")
                }
                Button {
                    let next = Array(ids.dropFirst()) + ids.prefix(1)
                    if session.demo { demoOrder = Array(next) } else { order = Array(next) }
                } label: { Label("Rotate", systemImage: "arrow.triangle.2.circlepath") }.disabled(ids.count < 2)
            }
            if session.demo && live.isEmpty {
                Text("Drag a title bar to swap windows").foregroundStyle(.secondary)
            }
            if !live.isEmpty {
                if !session.demo && !browsing { Button("Apps") { shelf = true } }
                Button("Stop capture") { store.stopCaptureAndPurge(); session.expanded = nil }
            }
            if session.arranged {
                Button("Restore windows") { session.restore() }
            } else if !session.demo && (2...6).contains(browsing ? selected.count : live.count) {
                Button("Arrange real windows…") {
                    requested = browsing ? selected : ids.compactMap { id in live.first { $0.id.description == id } }
                    confirmMove = true
                }
            }
            pickButton
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.leading, 20).padding(.trailing, 6).padding(.vertical, 6)
        .background(.black.opacity(0.42), in: Capsule())
    }
}
