import AppKit
import ApplicationServices
import SkybridgeCore
import SwiftUI

/// Working inside Skybridge: the real window of the chosen app, alone on a Skybridge
/// backdrop, with the other windows one click away in a switcher beside it.
///
/// The window is never drawn or driven by Skybridge. It is the app's own window, so
/// typing, clicking and menus go straight to the app. Skybridge only moves it onto the
/// stage, raises it, and keeps an opaque backdrop directly beneath it so nothing else on
/// that display shows. Every window goes back to its old place when the person returns.

/// One ordinary window on screen, front to back.
struct SiloRow: Equatable {
    let binding: WindowBinding
    var id: UInt32 { binding.windowID }
}

extension WindowBinding {
    /// The window alone. The display is left out because the stage can change it.
    var window: WindowBinding { WindowBinding(processID: processID, windowID: windowID) }
}

/// The app's own window, held by reference so a second window of the same size and place
/// can never be mistaken for it later.
@MainActor
protocol SiloHandle: AnyObject {
    /// Nil once the window has closed or its app does not answer.
    var frame: CGRect? { get }
    var isGone: Bool { get }
    /// Moves, and resizes if the window allows it. The app may settle on another size.
    func place(_ frame: CGRect)
    /// Makes this the app's front window and the app the front app.
    func raise()
}

@MainActor
protocol SiloSystem: AnyObject {
    var isTrusted: Bool { get }
    var frontPID: Int32? { get }
    func rows() -> [SiloRow]
    func resolve(_ source: Source, avoiding: [any SiloHandle]) throws -> any SiloHandle
}

/// The backdrop and the switcher beside it.
@MainActor
protocol SiloSurface: AnyObject {
    var backdropID: UInt32 { get }
    /// False while the person is on another Space, where the silo leaves things alone.
    var isOnActiveSpace: Bool { get }
    /// Shows the backdrop over everything, and the switcher.
    func open(on screen: NSScreen, visible: CGRect)
    func cover(below window: UInt32)
    func coverEverything()
    func close()
}

enum SiloLayout {
    static let railWidth: CGFloat = 236
    static let margin: CGFloat = 14

    /// The switcher, in AppKit coordinates.
    static func rail(in visible: CGRect) -> CGRect {
        CGRect(x: visible.minX + margin, y: visible.minY + margin,
               width: railWidth, height: visible.height - margin * 2)
    }

    /// Where the window goes, in Accessibility coordinates (upper left of the main display).
    static func stage(in visible: CGRect, primaryHeight: CGFloat) -> CGRect {
        let left = railWidth + margin * 2
        return CGRect(x: visible.minX + left, y: primaryHeight - visible.maxY + margin,
                      width: visible.width - left - margin, height: visible.height - margin * 2)
    }

    /// Centred at its own size, made smaller only when it does not fit. A window that
    /// cannot get small enough keeps its title bar and left edge on the stage.
    static func place(_ size: CGSize, on stage: CGRect) -> CGRect {
        let fitted = CGSize(width: min(size.width, stage.width), height: min(size.height, stage.height))
        return CGRect(x: (stage.midX - fitted.width / 2).rounded(), y: (stage.midY - fitted.height / 2).rounded(),
                      width: fitted.width.rounded(.down), height: fitted.height.rounded(.down))
    }

    static func origin(_ size: CGSize, on stage: CGRect) -> CGPoint {
        CGPoint(x: max(stage.minX, (stage.midX - size.width / 2).rounded()),
                y: max(stage.minY, (stage.midY - size.height / 2).rounded()))
    }
}

/// What to do about the current window order. Pure, so every case can be tested.
enum SiloStep: Equatable {
    case nothing
    /// Something that was there before shows between the window and the backdrop.
    case cover
    /// The person brought another window of the group forward themselves, for example
    /// with Command-Tab, a link or the app's Window menu.
    case follow(WindowBinding)
    /// The window closed, was minimized or went to another Space.
    case empty

    /// - Parameters:
    ///   - known: windows that were on screen when the current one was shown. Anything the
    ///     app opens afterwards, such as a dialog or a palette, belongs on the stage.
    ///   - previousTop: the front app's front window at the last look. Following only a
    ///     change means a new window is not moved while someone is typing in it.
    static func next(rows: [SiloRow], current: WindowBinding?, backdrop: UInt32,
                     top: WindowBinding?, previousTop: WindowBinding?,
                     members: Set<WindowBinding>, known: Set<UInt32>) -> SiloStep {
        if let top, top != current, top != previousTop, members.contains(top) { return .follow(top) }
        guard let current else { return .nothing }
        guard let window = rows.firstIndex(where: { $0.binding == current }) else { return .empty }
        guard let sheet = rows.firstIndex(where: { $0.id == backdrop }), sheet > window else { return .cover }
        return rows[(window + 1)..<sheet].contains { known.contains($0.id) } ? .cover : .nothing
    }

    /// The front window of the front app.
    static func top(_ rows: [SiloRow], frontPID: Int32?) -> WindowBinding? {
        rows.first { $0.binding.processID == frontPID }?.binding
    }
}

@MainActor @Observable
final class Silo {
    private struct Staged {
        let handle: any SiloHandle
        let original: CGRect
    }

    private(set) var active = false
    /// The window on the stage. Nil while the stage is empty.
    private(set) var current: WindowBinding?
    /// Looks left to wait for the chosen window to come to the front. The window list trails
    /// a switch by a moment, and that must not read as the person going back.
    private var arriving = 0
    static let patience = 14
    /// False from a click until its window is in front. An activation of Skybridge after
    /// that is the person coming back.
    var settled: Bool { active && arriving == 0 }
    private(set) var message: String?

    @ObservationIgnored private let system: any SiloSystem
    @ObservationIgnored var surface: (any SiloSurface)?
    @ObservationIgnored private var staged: [WindowBinding: Staged] = [:]
    @ObservationIgnored private var members: () -> [Source] = { [] }
    @ObservationIgnored private var stage = CGRect.zero
    @ObservationIgnored private var known: Set<UInt32> = []
    @ObservationIgnored private var previousTop: WindowBinding?
    /// The windows on screen at the last look, and how many more looks to spend on putting the
    /// current window back on the stage. A dialog can hold its window still, and when one
    /// closes macOS can return the window to where it was before, a moment later.
    @ObservationIgnored private var seen: Set<UInt32> = []
    @ObservationIgnored private var placing = 0
    private static let placingLooks = 10
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(system: (any SiloSystem)? = nil) { self.system = system ?? LiveSiloSystem() }

    var isTrusted: Bool { system.isTrusted }

    /// Shows `source` on the stage. Throws, with nothing moved, if its window cannot be
    /// matched with certainty.
    func enter(_ source: Source, on screen: NSScreen, visible: CGRect, surface: any SiloSurface,
               members: @escaping () -> [Source]) throws {
        let handle = try PerfBench.time("silo.resolve") { try self.handle(for: source) }
        let primary = NSScreen.screens.first?.frame.height ?? screen.frame.height
        begin(stage: SiloLayout.stage(in: visible, primaryHeight: primary),
              surface: surface, members: members)
        PerfBench.time("silo.surface") { surface.open(on: screen, visible: visible) }
        present(source, handle)
        watch()
    }

    /// Everything but the display and the timer, so tests can drive it by hand.
    func begin(stage: CGRect, surface: any SiloSurface, members: @escaping () -> [Source]) {
        self.surface?.close()
        self.stage = stage
        self.surface = surface
        self.members = members
        active = true
        arriving = 0
        current = nil
        previousTop = nil
        placing = 0
        message = nil
    }

    /// Switches to another window without leaving.
    func select(_ source: Source) {
        guard active else { return }
        do {
            present(source, try PerfBench.time("silo.resolve") { try self.handle(for: source) })
            // Start looking again now rather than at the end of a slow pause.
            if watcher != nil { watch() }
        } catch {
            message = error.localizedDescription
            current = nil
            arriving = 0
            surface?.coverEverything()
            // Whatever is in front now stays covered until the person picks something else.
            previousTop = SiloStep.top(system.rows(), frontPID: system.frontPID)
        }
    }

    private func handle(for source: Source) throws -> any SiloHandle {
        guard let binding = source.binding?.window else { throw TileFailure("That window is no longer available.") }
        if let known = staged[binding] {
            if !known.handle.isGone { return known.handle }
            staged[binding] = nil
        }
        return try system.resolve(source, avoiding: staged.values.map(\.handle))
    }

    private func present(_ source: Source, _ handle: any SiloHandle) {
        guard let binding = source.binding?.window else { return }
        message = nil
        if staged[binding] == nil, let original = handle.frame {
            staged[binding] = Staged(handle: handle, original: original)
            PerfBench.time("silo.place") { putOnStage(handle, original) }
        }
        // One read of the window order serves both.
        let rows = PerfBench.time("silo.rows") { Set(system.rows().map(\.id)) }
        seen = rows
        placing = 0
        known = rows.subtracting([binding.windowID])
        current = binding
        previousTop = binding
        arriving = Self.patience
        PerfBench.time("silo.raise") { handle.raise() }
        PerfBench.time("silo.cover") { surface?.cover(below: binding.windowID) }
    }

    private func putOnStage(_ handle: any SiloHandle, _ original: CGRect) {
        let target = SiloLayout.place(original.size, on: stage)
        handle.place(target)
        // An app may keep a larger size or snap to its own steps. Centre what it chose.
        if let actual = handle.frame, actual.size != target.size {
            handle.place(CGRect(origin: SiloLayout.origin(actual.size, on: stage), size: actual.size))
        }
    }

    /// True if the window is still exactly where it was, and that is not on the stage.
    private func isBackInPlace(_ binding: WindowBinding) -> Bool {
        guard let item = staged[binding], let frame = item.handle.frame else { return false }
        return TileGrid.matches(frame, item.original) && !stage.contains(frame)
    }

    /// One look at the window order. Runs a few times a second and on every app switch.
    func check() {
        guard active, let surface, surface.isOnActiveSpace else { return }
        let rows = system.rows()
        let ids = Set(rows.map(\.id))
        if ids != seen {
            seen = ids
            placing = Self.placingLooks
        }
        if placing > 0, let current {
            placing -= 1
            if isBackInPlace(current), let item = staged[current] { putOnStage(item.handle, item.original) }
        }
        let top = SiloStep.top(rows, frontPID: system.frontPID)
        if arriving > 0, let current, rows.contains(where: { $0.binding == current }) {
            if top == current {
                arriving = 0
            } else {
                arriving -= 1
                // An app coming forward can put its previous window back on top. Ask once more.
                if arriving == Self.patience / 2 { staged[current]?.handle.raise() }
                surface.cover(below: current.windowID)
                previousTop = top
                return
            }
        }
        let group = members()
        let step = SiloStep.next(rows: rows, current: current, backdrop: surface.backdropID, top: top,
                                 previousTop: previousTop, members: Set(group.compactMap(\.binding?.window)), known: known)
        previousTop = top ?? previousTop
        switch step {
        case .nothing: break
        case .cover: if let current { surface.cover(below: current.windowID) }
        case .follow(let binding):
            guard let source = group.first(where: { $0.binding?.window == binding }) else { return }
            select(source)
        case .empty:
            current = nil
            arriving = 0
            message = "That window was closed or minimized. Choose another one, or go back to the grid."
            surface.coverEverything()
        }
    }

    private func watch() {
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                // Look quickly while an app is still coming forward.
                try? await Task.sleep(for: .milliseconds(self?.settled == false ? 40 : 200))
                guard !Task.isCancelled, let self else { return }
                self.check()
            }
        }
        if observer == nil {
            observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        }
    }

    /// Puts every window back where it was. Returns a message if one could not be moved;
    /// that window is remembered and tried again next time.
    @discardableResult func end() -> String? {
        guard active || !staged.isEmpty else { return nil }
        active = false
        watcher?.cancel()
        watcher = nil
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        for (binding, item) in staged {
            if item.handle.isGone { staged[binding] = nil; continue }
            if item.handle.frame.map({ TileGrid.matches($0, item.original) }) != true {
                item.handle.place(item.original)
            }
            if item.handle.frame.map({ TileGrid.matches($0, item.original) }) == true { staged[binding] = nil }
        }
        surface?.close()
        surface = nil
        current = nil
        message = nil
        members = { [] }
        guard !staged.isEmpty else { return nil }
        return staged.count == 1 ? "One window could not be put back in its old place."
            : "\(staged.count) windows could not be put back in their old places."
    }
}

// MARK: macOS

@MainActor
final class LiveSiloSystem: SiloSystem {
    var isTrusted: Bool { AXIsProcessTrusted() }
    var frontPID: Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    func rows() -> [SiloRow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { item in
            guard item[kCGWindowLayer as String] as? Int == 0,
                  let rect = Self.bounds(item), rect.width >= 100, rect.height >= 60,
                  let binding = Self.binding(item) else { return nil }
            return SiloRow(binding: binding)
        }
    }

    func resolve(_ source: Source, avoiding: [any SiloHandle]) throws -> any SiloHandle {
        try resolve(source, avoiding: avoiding, attempts: 4)
    }

    /// Accessibility can add the app's name to a title that the window list gives without it,
    /// as Chrome does: "News - Google Chrome".
    nonisolated static func same(_ accessible: String?, _ listed: String) -> Bool {
        guard let accessible else { return false }
        return accessible == listed || (!listed.isEmpty && accessible.hasPrefix(listed + " - "))
    }

    /// `attempts` above one waits for a window list that trails a window that just moved.
    func resolve(_ source: Source, avoiding: [any SiloHandle], attempts: Int) throws -> any SiloHandle {
        guard let binding = source.binding?.window, let app = NSRunningApplication(processIdentifier: binding.processID),
              app.bundleIdentifier == source.bundleID
        else { throw TileFailure("That window is no longer available.") }
        return try resolve(binding, app: app, name: source.appName, avoiding: avoiding, attempts: attempts)
    }

    private func resolve(_ binding: WindowBinding, app: NSRunningApplication, name: String,
                         avoiding: [any SiloHandle], attempts: Int = 4) throws -> any SiloHandle {
        guard let info = Self.info(binding) else { throw TileFailure("That window is no longer available.") }
        guard info[kCGWindowIsOnscreen as String] as? Bool == true else {
            throw TileFailure("\(name)’s window is minimized, hidden or on another Space.")
        }
        let application = AXUIElementCreateApplication(binding.processID)
        AXUIElementSetMessagingTimeout(application, 0.5)
        let taken = avoiding.compactMap { ($0 as? LiveSiloHandle)?.element }
        var matches: [AXUIElement] = []
        // The window list can trail a window that has just moved. Look again before giving up.
        for attempt in 0..<attempts where matches.isEmpty {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.05) }
            guard let info = Self.info(binding), let rect = Self.bounds(info) else { break }
            matches = (AX.copy(application, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter { element in
                guard let frame = AX.frame(element), TileGrid.matches(frame, rect) else { return false }
                return !taken.contains { CFEqual($0, element) }
            }
            if matches.count > 1, let title = info[kCGWindowName as String] as? String {
                matches = matches.filter { Self.same(AX.copy($0, kAXTitleAttribute) as? String, title) }
            }
        }
        guard matches.count == 1, let element = matches.first else {
            throw TileFailure(matches.isEmpty
                ? "\(name) did not let Skybridge reach that window."
                : "\(name) has windows that Skybridge can’t tell apart. Move one of them and try again.")
        }
        if AX.copy(element, "AXFullScreen") as? Bool == true {
            throw TileFailure("\(name) is in full screen. Leave full screen to work on it here.")
        }
        AXUIElementSetMessagingTimeout(element, 0.5)
        return LiveSiloHandle(app: app, element: element)
    }

    /// Raises one window where it is, without staging it. False when Accessibility is off
    /// or the window cannot be matched with certainty; the caller then asks macOS instead.
    static func bringForward(_ source: Source) -> Bool {
        let system = LiveSiloSystem()
        // The window has not been moved, so one look is enough: a click never waits here.
        guard system.isTrusted, let handle = try? system.resolve(source, avoiding: [], attempts: 1) else { return false }
        handle.raise()
        return true
    }

    private static func info(_ binding: WindowBinding) -> [String: Any]? {
        (CGWindowListCopyWindowInfo([.optionIncludingWindow], binding.windowID) as? [[String: Any]])?
            .first { Self.binding($0) == binding }
    }

    private static func binding(_ item: [String: Any]) -> WindowBinding? {
        guard let id = (item[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
              let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { return nil }
        return WindowBinding(processID: pid, windowID: id)
    }

    private static func bounds(_ item: [String: Any]) -> CGRect? {
        (item[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
    }
}

private enum AX {
    static func copy(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let position = copy(element, kAXPositionAttribute), let extent = copy(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeBitCast(extent, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    static func settable(_ element: AXUIElement, _ key: String) -> Bool {
        var value: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, key as CFString, &value) == .success && value.boolValue
    }
}

@MainActor
final class LiveSiloHandle: SiloHandle {
    let element: AXUIElement
    private let app: NSRunningApplication

    init(app: NSRunningApplication, element: AXUIElement) {
        self.app = app
        self.element = element
    }

    var frame: CGRect? { AX.frame(element) }

    var isGone: Bool {
        if app.isTerminated { return true }
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }

    func place(_ target: CGRect) {
        var size = target.size
        var point = target.origin
        guard let extent = AXValueCreate(.cgSize, &size), let origin = AXValueCreate(.cgPoint, &point) else { return }
        // Position again after the size: a resize can first clamp to the old display's edge.
        if frame?.size != target.size, AX.settable(element, kAXSizeAttribute) {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, origin)
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, extent)
        }
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, origin)
        // Setters can return before the app commits the frame. Wait briefly, reads only.
        try? TileGrid.verify(target, label: "") { AX.frame(element) }
    }

    func raise() {
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        Foreground.bring(app)
    }
}

/// Makes another app, or Skybridge itself, the front app.
@MainActor
enum Foreground {
    /// Seen live on macOS 26.5: without a Dock icon, plain `NSApp.activate()` is declined at
    /// launch, after a click on the menu bar icon, and when Skydive opens Skybridge. Then the
    /// grid shows with the Dock over it and no keyboard. This older request is granted.
    static func bringSkybridge() { NSApp.activate(ignoringOtherApps: true) }

    /// The Stack and the switcher never make Skybridge the active app, and macOS declines a
    /// cooperative request from an app that is not. So the app itself is asked first.
    static func bring(_ app: NSRunningApplication) {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5)
        if AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue) != .success {
            NSApp?.yieldActivation(to: app)
            app.activate()
        }
    }

    /// Waits for an app to be in front, and asks once more half way. False if it never is,
    /// or if `wanted` says that the person has moved on.
    static func arrives(looks: Int = 40, wanted: () -> Bool, isFront: () -> Bool, again: () -> Void,
                        pause: () async -> Void = { try? await Task.sleep(for: .milliseconds(25)) }) async -> Bool {
        for look in 0..<looks {
            guard wanted() else { return false }
            if isFront() { return true }
            if look == looks / 2 { again() }
            await pause()
        }
        return wanted() && isFront()
    }
}

// MARK: Beside the Stack

extension LiveSiloSystem: StackSpaceSystem {
    var pointerIsDown: Bool { NSEvent.pressedMouseButtons != 0 }

    func neighbors() -> [StackNeighbor] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        let own = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { item in
            guard item[kCGWindowLayer as String] as? Int == 0,
                  (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
                  let rect = Self.bounds(item), rect.width >= 100, rect.height >= 60,
                  let binding = Self.binding(item), binding.processID != own else { return nil }
            return StackNeighbor(binding: binding, frame: rect)
        }
    }

    func handle(for binding: WindowBinding, avoiding: [any SiloHandle]) -> (any SiloHandle)? {
        guard let app = NSRunningApplication(processIdentifier: binding.processID),
              app.activationPolicy == .regular else { return nil }
        return try? resolve(binding, app: app, name: app.localizedName ?? "", avoiding: avoiding)
    }
}

// MARK: Backdrop and switcher

/// A panel that never takes keyboard focus and never rises over the app when clicked.
private final class SiloPanel: NSPanel {
    var clicked: () -> Void = {}
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(_ frame: CGRect, level: NSWindow.Level) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = level != .normal
        self.level = level
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isRestorable = false
        animationBehavior = .none
        backgroundColor = .clear
        isOpaque = false
        collectionBehavior = [.fullScreenNone, .ignoresCycle]
    }

    override func sendEvent(_ event: NSEvent) {
        super.sendEvent(event)
        if event.type == .leftMouseDown || event.type == .rightMouseDown { clicked() }
    }
}

private final class SiloHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        NSApp.preventWindowOrdering()
        super.mouseDown(with: event)
    }
}

@MainActor
final class SiloPanels: SiloSurface {
    private let backdrop = SiloPanel(.zero, level: .normal)
    private let rail = SiloPanel(.zero, level: .floating)
    private var curtain: DockCurtain?
    var backdropID: UInt32 { UInt32(max(0, backdrop.windowNumber)) }
    var isOnActiveSpace: Bool { backdrop.isOnActiveSpace }

    init<Rail: View>(silo: Silo, @ViewBuilder rail content: @escaping () -> Rail) {
        backdrop.backgroundColor = .black
        backdrop.isOpaque = true
        backdrop.contentView = SiloHostingView(rootView: SiloStage(silo: silo))
        backdrop.clicked = { [weak silo] in silo?.check() }
        rail.contentView = SiloHostingView(rootView: SiloRail(content: content))
    }

    func open(on screen: NSScreen, visible: CGRect) {
        backdrop.setFrame(screen.frame, display: true)
        rail.setFrame(SiloLayout.rail(in: visible), display: true)
        backdrop.orderFrontRegardless()
        rail.orderFrontRegardless()
        curtain?.close()
        curtain = DockChoice.shared.alwaysShows ? nil : DockCurtain(display: screen.frame, visible: visible)
    }

    func cover(below window: UInt32) { backdrop.order(.below, relativeTo: Int(window)) }
    func coverEverything() { backdrop.orderFrontRegardless() }
    func close() { curtain?.close(); curtain = nil; rail.close(); backdrop.close() }
}

/// Rebuilds the switcher whenever what it reads changes, such as the current window.
private struct SiloRail<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

private struct SiloStage: View {
    let silo: Silo
    var body: some View {
        ZStack {
            GlassDesktop()
            if let message = silo.message {
                Label(message, systemImage: "macwindow")
                    .font(.title3).foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(20).desktopGlass(RoundedRectangle(cornerRadius: 18))
                    .frame(maxWidth: 520).padding(.leading, SiloLayout.railWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
    }
}
