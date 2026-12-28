import AppKit
import ApplicationServices
import SkybridgeCore
import SkybridgeMap

/// Tells a closed window from one that is only out of sight.
///
/// macOS keeps listing many windows for a while after they close, off screen, exactly like
/// minimized ones or those on another Space. A window counts as closed when it left the
/// screen without a change of Space and its own app no longer has it. Without
/// Accessibility nobody can ask the app, so the window stays until macOS drops it.
struct ClosedWindows {
    struct AppWindow: Equatable {
        var title: String?
        var frame: CGRect
    }

    private var onScreen: Set<UInt32> = []
    private var closed: Set<UInt32> = []

    /// The list without closed windows. `appWindows` gives the windows an app itself
    /// reports, or nil when it is hidden or cannot be asked.
    mutating func removeClosed(from list: [RawWindowInfo], spaceChanged: Bool,
                               appWindows: (Int32) -> [AppWindow]?) -> [RawWindowInfo] {
        let visible = list.filter(\.isOnScreen)
        let now = Set(visible.map(\.windowID))
        closed.formIntersection(list.map(\.windowID))
        closed.subtract(now)
        if !spaceChanged {
            for window in list where onScreen.contains(window.windowID) && !now.contains(window.windowID) {
                let siblings = visible.filter { $0.processID == window.processID && $0.layer == window.layer }
                // Another tab took this one's place: the window is still there.
                let tabbed = siblings.contains {
                    !onScreen.contains($0.windowID) && Self.matches($0.bounds, window.bounds)
                }
                guard !tabbed, var left = appWindows(window.processID) else { continue }
                for sibling in siblings {
                    if let known = left.firstIndex(where: { Self.matches($0.frame, sibling.bounds) }) {
                        left.remove(at: known)
                    }
                }
                let kept = left.contains {
                    Self.matches($0.frame, window.bounds) || ($0.title?.isEmpty == false && $0.title == window.title)
                }
                if !kept { closed.insert(window.windowID) }
            }
        }
        onScreen = now
        return list.filter { !closed.contains($0.windowID) }
    }

    private static func matches(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2
            && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }
}

/// The desktop's window list: what macOS reports, minus windows that have closed.
@MainActor
final class OpenWindowDiscovery: WindowDiscovering {
    private var closed = ClosedWindows()
    private var spaceChanged = false
    private var observer: NSObjectProtocol?

    init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.spaceChanged = true } }
    }

    func discoverWindows() async throws -> [DiscoveredWindow] {
        let filter = WindowFilter()
        let list = QuartzWindowListProvider().windowList().filter(filter.accepts)
        defer { spaceChanged = false }
        return filter.discoveredWindows(
            from: closed.removeClosed(from: list, spaceChanged: spaceChanged, appWindows: Self.windows))
    }

    /// Titles and frames only, and only for an app whose window just left the screen.
    private static func windows(of pid: Int32) -> [ClosedWindows.AppWindow]? {
        guard AXIsProcessTrusted(), let running = NSRunningApplication(processIdentifier: pid),
              !running.isHidden else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        func read(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        guard let windows = read(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        return windows.map { window in
            var origin = CGPoint.zero, size = CGSize.zero
            if let value = read(window, kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() {
                AXValueGetValue(value as! AXValue, .cgPoint, &origin)
            }
            if let value = read(window, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() {
                AXValueGetValue(value as! AXValue, .cgSize, &size)
            }
            return .init(title: read(window, kAXTitleAttribute) as? String, frame: CGRect(origin: origin, size: size))
        }
    }
}
