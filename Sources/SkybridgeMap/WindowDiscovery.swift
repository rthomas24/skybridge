import AppKit
import CoreGraphics
import Foundation
import SkybridgeCore

/// One row of the system window list, reduced to plain values so the filtering rules can
/// be tested without a window server.
public struct RawWindowInfo: Hashable, Sendable {
    public var windowID: UInt32
    public var processID: Int32
    /// The window-server layer. Ordinary document and app windows are on layer 0.
    public var layer: Int
    public var bounds: CGRect
    public var alpha: Double
    /// True only when the window server says the window is on screen right now.
    public var isOnScreen: Bool
    /// Nil when the system did not report a title (it withholds titles without Screen
    /// Recording permission). An empty string means the window is known to be untitled.
    public var title: String?
    public var appName: String?
    public var bundleID: String?
    /// True for apps with a Dock icon (`NSApplication.ActivationPolicy.regular`).
    public var isRegularApp: Bool
    public var displayID: UInt32?

    public init(
        windowID: UInt32, processID: Int32, layer: Int = 0,
        bounds: CGRect = CGRect(x: 0, y: 0, width: 800, height: 600), alpha: Double = 1,
        isOnScreen: Bool = true, title: String? = nil, appName: String? = nil,
        bundleID: String? = nil, isRegularApp: Bool = true, displayID: UInt32? = nil
    ) {
        self.windowID = windowID
        self.processID = processID
        self.layer = layer
        self.bounds = bounds
        self.alpha = alpha
        self.isOnScreen = isOnScreen
        self.title = title
        self.appName = appName
        self.bundleID = bundleID
        self.isRegularApp = isRegularApp
        self.displayID = displayID
    }
}

/// Where the raw window list comes from: windows on screen first, from front to back. The real one asks Quartz; tests supply values.
public protocol WindowListProviding: Sendable {
    func windowList() -> [RawWindowInfo]
}

/// Decides which system windows are worth a place on the Map. Pure.
///
/// Kept: layer-0 windows of regular apps that are big enough to be a real window.
/// Dropped: Skybridge's own windows, menu-bar and overlay layers, background and
/// accessory processes, fully transparent windows, tiny helpers, and windows that are both
/// off screen and known to be untitled (apps keep many such placeholder windows).
public struct WindowFilter: Sendable {
    public var ownProcessID: Int32
    public var minimumSize: CGSize

    public init(
        ownProcessID: Int32 = ProcessInfo.processInfo.processIdentifier,
        minimumSize: CGSize = CGSize(width: 120, height: 80)
    ) {
        self.ownProcessID = ownProcessID
        self.minimumSize = minimumSize
    }

    public func accepts(_ info: RawWindowInfo) -> Bool {
        guard info.layer == 0, info.isRegularApp, info.processID != ownProcessID else {
            return false
        }
        guard info.alpha > 0 else { return false }
        guard info.bounds.width >= minimumSize.width, info.bounds.height >= minimumSize.height
        else { return false }
        if let title = info.title, !info.isOnScreen,
           title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        return true
    }

    /// The windows to offer the Map, in window-ID order so the result does not depend on
    /// the front-to-back order of the moment. Titles are wrapped as untrusted text here and
    /// never leave that wrapper.
    public func discoveredWindows(from list: [RawWindowInfo]) -> [DiscoveredWindow] {
        let covered = WindowFilter.covered(in: list)
        var seen = Set<UInt32>()
        return list
            .filter(accepts)
            .sorted { $0.windowID < $1.windowID }
            .filter { seen.insert($0.windowID).inserted }
            .map { info in
                let name = info.appName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return DiscoveredWindow(
                    binding: WindowBinding(
                        processID: info.processID, windowID: info.windowID,
                        displayID: info.displayID),
                    appName: name.isEmpty ? "Unknown app" : name,
                    bundleID: info.bundleID,
                    title: info.title.flatMap { $0.isEmpty ? nil : UntrustedText($0) },
                    isOnScreen: info.isOnScreen,
                    // The public window list does not say whether a window is minimised.
                    isMinimized: nil,
                    isCovered: covered.contains(info.windowID))
            }
    }

    /// Windows that one solid window further front hides completely. The list runs from front
    /// to back. Several windows that hide one only together are not noticed.
    static func covered(in list: [RawWindowInfo]) -> Set<UInt32> {
        var front: [RawWindowInfo] = [], covered = Set<UInt32>()
        for window in list where window.isOnScreen && window.layer == 0 {
            if front.contains(where: { $0.bounds.contains(window.bounds) }) {
                covered.insert(window.windowID)
            }
            if window.alpha >= 1 { front.append(window) }
        }
        return covered
    }
}

/// Reads the public Quartz window list and joins it to running apps for name and bundle
/// ID. It reads metadata only: no pixels, no Accessibility, and nothing about Spaces,
/// because macOS has no public API for them.
public struct QuartzWindowListProvider: WindowListProviding {
    public init() {}

    public func windowList() -> [RawWindowInfo] {
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID)
            as? [[String: Any]] else { return [] }

        // The full list has no useful order. Only the list of windows on screen runs from
        // front to back.
        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let places = Dictionary(onScreen.enumerated().compactMap { place, entry in
            (entry[kCGWindowNumber as String] as? NSNumber).map { ($0.uint32Value, place) }
        }, uniquingKeysWith: min)

        var apps: [Int32: (name: String?, bundleID: String?, regular: Bool)] = [:]
        let windows = list.compactMap { entry -> RawWindowInfo? in
            guard let windowID = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            else { return nil }

            let app: (name: String?, bundleID: String?, regular: Bool)
            if let known = apps[pid] {
                app = known
            } else {
                let running = NSRunningApplication(processIdentifier: pid)
                app = (running?.localizedName, running?.bundleIdentifier,
                       running?.activationPolicy == .regular)
                apps[pid] = app
            }

            var bounds = CGRect.zero
            if let dictionary = entry[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: dictionary) {
                bounds = rect
            }
            let isOnScreen = (entry[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
            return RawWindowInfo(
                windowID: windowID, processID: pid,
                layer: (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1,
                bounds: bounds,
                alpha: (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
                isOnScreen: isOnScreen,
                title: entry[kCGWindowName as String] as? String,
                appName: app.name ?? (entry[kCGWindowOwnerName as String] as? String),
                bundleID: app.bundleID, isRegularApp: app.regular,
                displayID: isOnScreen ? QuartzWindowListProvider.display(containing: bounds) : nil)
        }
        return windows.sorted { places[$0.windowID, default: .max] < places[$1.windowID, default: .max] }
    }

    private static func display(containing bounds: CGRect) -> UInt32? {
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        guard CGGetDisplaysWithPoint(centre, 1, &display, &count) == .success, count > 0 else {
            return nil
        }
        return display
    }
}

/// The Map's `WindowDiscovering`: the raw list, filtered.
public struct SystemWindowDiscovery: WindowDiscovering {
    private let provider: any WindowListProviding
    private let filter: WindowFilter

    public init(
        provider: any WindowListProviding = QuartzWindowListProvider(),
        filter: WindowFilter = WindowFilter()
    ) {
        self.provider = provider
        self.filter = filter
    }

    public func discoverWindows() async throws -> [DiscoveredWindow] {
        filter.discoveredWindows(from: provider.windowList())
    }
}
