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

    static func matches(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2
            && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }
}

/// Leaves out dialogs that belong to a window, such as Page Setup. macOS lists each one as
/// a window without a title, but it is part of the window it is attached to, whose preview
/// already shows it. Only an app's own answer counts: an untitled window is not enough.
struct AttachedDialogs {
    /// An app can take a moment to report a new dialog, so ask about a window this often.
    static let tries = 3
    private var dialogs: Set<UInt32> = []
    private var asked: [UInt32: Int] = [:]

    /// `sheets` gives the places of the dialogs an app reports, or nil if it did not answer.
    mutating func remove(from list: [RawWindowInfo], sheets: (Int32) -> [CGRect]?) -> [RawWindowInfo] {
        let ids = Set(list.map(\.windowID))
        dialogs.formIntersection(ids)
        asked = asked.filter { ids.contains($0.key) }
        for window in list where Self.mayBeDialog(window, in: list) && !dialogs.contains(window.windowID)
            && asked[window.windowID, default: 0] < Self.tries {
            asked[window.windowID, default: 0] += 1
            if sheets(window.processID)?.contains(where: { ClosedWindows.matches($0, window.bounds) }) == true {
                dialogs.insert(window.windowID)
            }
        }
        return list.filter { !dialogs.contains($0.windowID) }
    }

    private static func mayBeDialog(_ window: RawWindowInfo, in list: [RawWindowInfo]) -> Bool {
        window.isOnScreen && window.title?.isEmpty != false && list.contains {
            $0.processID == window.processID && $0.windowID != window.windowID && $0.isOnScreen
                && $0.title?.isEmpty == false && $0.bounds.intersects(window.bounds)
        }
    }
}

/// The desktop's window list: what macOS reports, minus windows that have closed.
@MainActor
final class OpenWindowDiscovery: WindowDiscovering {
    private var closed = ClosedWindows()
    private var dialogs = AttachedDialogs()
    private var spaceChanged = false
    private var observer: NSObjectProtocol?

    init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.spaceChanged = true } }
    }

    func discoverWindows() async throws -> [DiscoveredWindow] {
        let filter = WindowFilter()
        // Reading the list takes several milliseconds with many windows open. Do it off
        // the main thread so the grid never hitches for it.
        let list = await Task.detached(priority: .userInitiated) {
            QuartzWindowListProvider().windowList().filter(filter.accepts)
        }.value
        let moved = spaceChanged
        spaceChanged = false
        let open = closed.removeClosed(from: list, spaceChanged: moved, appWindows: Self.windows)
        return filter.discoveredWindows(from: dialogs.remove(from: open, sheets: AttentionReader.sheets))
    }

    /// Titles and frames only, and only for an app whose window just left the screen.
    private static func windows(of pid: Int32) -> [ClosedWindows.AppWindow]? {
        guard AXIsProcessTrusted(), let running = NSRunningApplication(processIdentifier: pid),
              !running.isHidden else { return nil }
        let app = AXUIElementCreateApplication(pid)
        func read(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            // The limit belongs to one element, not to the app it came from.
            AXUIElementSetMessagingTimeout(element, 0.3)
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        guard let windows = axElements(read(app, kAXWindowsAttribute)) else { return nil }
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

/// Which windows exist and which are on screen, as two sets of window numbers. Reading it
/// is cheap, so it can be looked at several times a second to notice a window opening,
/// closing or leaving the screen without waiting for the next full pass.
struct WindowSignature: Equatable, Sendable {
    var all: Set<UInt32> = []
    var onScreen: Set<UInt32> = []

    static func read() -> Self {
        Self(all: ids([.optionAll, .excludeDesktopElements]),
             onScreen: ids([.optionOnScreenOnly, .excludeDesktopElements]))
    }

    /// `CGWindowListCreate` is a public Quartz call that returns only the window numbers,
    /// which is far cheaper than a dictionary per window. Swift does not import it.
    private typealias Lister = @convention(c) (UInt32, UInt32) -> Unmanaged<CFArray>?
    private static let lister: Lister? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreate")
        .map { unsafeBitCast($0, to: Lister.self) }

    private static func ids(_ options: CGWindowListOption) -> Set<UInt32> {
        guard let lister, let list = lister(options.rawValue, kCGNullWindowID)?.takeRetainedValue() else {
            let rows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
            return Set(rows.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value })
        }
        var result = Set<UInt32>()
        for index in 0..<CFArrayGetCount(list) {
            // The array holds the numbers themselves, not objects.
            result.insert(UInt32(truncatingIfNeeded: UInt(bitPattern: CFArrayGetValueAtIndex(list, index))))
        }
        return result
    }
}

/// Remembers the last signature between looks.
@MainActor
final class WindowWatch {
    private var last = WindowSignature()

    /// True when windows opened, closed or changed screens since the last call.
    func changed() async -> Bool {
        let now = await Task.detached(priority: .utility) { WindowSignature.read() }.value
        defer { last = now }
        return now != last
    }
}
