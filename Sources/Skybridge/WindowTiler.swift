import AppKit
import ApplicationServices
import SkybridgeCore

struct TileFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum TileGrid {
    /// AppKit uses lower left, Accessibility uses upper left, both relative to
    /// the menu bar display. Work in points, including for mixed Retina setups.
    static func frames(count: Int, visible: CGRect, primaryHeight: CGFloat, focus: Bool = false) throws -> [CGRect] {
        guard (2...6).contains(count) else { throw TileFailure("Choose two to six windows.") }
        let area = CGRect(x: visible.minX, y: primaryHeight - visible.maxY + 72,
                          width: visible.width, height: visible.height - 72)
        let frames = DesktopLayout.frames(count: count, in: area.size, focus: focus)
        guard frames.count == count, frames.allSatisfy({ $0.width >= 252 && $0.height >= 152 }) else {
            throw TileFailure("Choose fewer windows or a larger display.")
        }
        return frames.map {
            CGRect(x: area.minX + $0.minX.rounded(), y: area.minY + $0.minY.rounded(),
                   width: floor($0.width), height: floor($0.height))
        }
    }

    /// Keep small windows at their actual size when the whole group fits.
    static func placement(_ original: CGRect, in cell: CGRect) -> CGRect {
        CGRect(x: (cell.midX - original.width/2).rounded(), y: (cell.midY - original.height/2).rounded(),
               width: original.width, height: original.height)
    }

    static func describe(_ rect: CGRect?) -> String {
        guard let rect else { return "unavailable" }
        return String(format: "%.1f×%.1f at %.1f,%.1f", rect.width, rect.height, rect.minX, rect.minY)
    }

    /// AX setters can return before the app has committed the final frame.
    /// Retry reads only, on the identical element. No sleep on immediate success.
    /// `patience` is how long the first look may be behind the last one.
    static func verify(_ expected: CGRect, label: String, patience: TimeInterval = 0.23,
                       pause: (TimeInterval) -> Void = Thread.sleep(forTimeInterval:),
                       read: () -> CGRect?) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + patience
        var last: CGRect?
        for delay in [0.0, 0.01, 0.02, 0.03, 0.04, 0.05, 0.06] {
            if delay > 0 {
                guard ProcessInfo.processInfo.systemUptime + delay <= deadline else { break }
                pause(delay)
            }
            if let current = read() {
                if matches(current, expected) { return }
                last = current
            }
        }
        throw TileFailure("\(label) requested \(describe(expected)), observed \(describe(last)). Try fewer windows.")
    }

    static func matches(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 1 && abs(lhs.minY - rhs.minY) <= 1
            && abs(lhs.width - rhs.width) <= 1 && abs(lhs.height - rhs.height) <= 1
    }

    static func uniqueIndex(_ frame: CGRect, in frames: [CGRect?]) -> Int? {
        let hits = frames.indices.filter { frames[$0].map { matches($0, frame) } ?? false }
        return hits.count == 1 ? hits.first : nil
    }
}

/// Record each undo before the first mutation, including a failed partial resize.
/// Only failed undos are retained for the next restore attempt.
@MainActor
final class TileTransaction {
    struct Move {
        var preflight: () throws -> Void = {}
        let apply: () throws -> Void
        let undo: () throws -> Void
    }
    private var pending: [() throws -> Void] = []
    var hasLayout: Bool { !pending.isEmpty }

    func run(_ moves: [Move]) throws {
        guard !hasLayout else { throw TileFailure("Restore the previous layout first.") }
        do {
            for move in moves {
                try move.preflight()
                pending.append(move.undo)
                try move.apply()
            }
        } catch {
            let original = error
            do { try restore() }
            catch { throw TileFailure("\(original.localizedDescription) \(error.localizedDescription)") }
            throw original
        }
    }

    func restore() throws {
        var failures: [String] = []
        for index in pending.indices.reversed() {
            do {
                try pending[index]()
                pending.remove(at: index)
            } catch { failures.append(error.localizedDescription) }
        }
        if hasLayout {
            throw TileFailure("Could not restore \(pending.count) window(s). \(failures.joined(separator: " ")) Retry Restore.")
        }
    }
}

@MainActor
final class WindowTiler {
    private let transaction = TileTransaction()
    var hasLayout: Bool { transaction.hasLayout }

    func restore() throws { try transaction.restore() }

    func arrange(_ sources: [Source], on screen: NSScreen, visible: CGRect, focus: Bool = false) throws {
        guard let primary = NSScreen.screens.first else { throw TileFailure("No display found.") }
        let destinations = try TileGrid.frames(count: sources.count, visible: visible,
                                               primaryHeight: primary.frame.height, focus: focus)
        guard AXIsProcessTrusted() else {
            throw TileFailure("Allow Skybridge in System Settings → Privacy & Security → Accessibility to arrange real windows.")
        }
        guard Set(sources.compactMap { $0.binding?.windowID }).count == sources.count else {
            throw TileFailure("Choose distinct, connected windows.")
        }
        // Resolve the entire group before moving any window.
        let windows = try sources.map { try Self.resolve($0) }
        let fits = !focus && zip(windows, destinations).allSatisfy {
            $0.original.width <= $1.width && $0.original.height <= $1.height
        }
        try transaction.run(zip(windows, destinations).map { window, cell in
            let destination = fits ? TileGrid.placement(window.original, in: cell) : cell
            return TileTransaction.Move(preflight: {
                guard let current = Self.frame(window.element),
                      TileGrid.matches(current, window.original) else {
                    throw TileFailure("\(window.label) changed during layout. Refresh and retry.")
                }
            }, apply: {
                try window.move(to: destination)
                guard AXUIElementPerformAction(window.element, kAXRaiseAction as CFString) == .success else {
                    throw TileFailure("Could not raise \(window.label).")
                }
            }, undo: {
                // Never resolve a replacement window by name, bounds or a reused ID.
                guard !window.app.isTerminated else { return }
                let (status, _) = Self.attribute(window.element, kAXRoleAttribute)
                if status == .invalidUIElement { return }
                guard status == .success else { throw TileFailure("\(window.label) unavailable.") }
                try window.move(to: window.original)
            })
        })
    }

    @MainActor private struct Window {
        let app: NSRunningApplication
        let element: AXUIElement
        let original: CGRect
        let label: String

        func move(to frame: CGRect) throws {
            if let current = WindowTiler.frame(element), TileGrid.matches(current, frame) { return }
            var size = frame.size
            var point = frame.origin
            guard let dimensions = AXValueCreate(.cgSize, &size),
                  let origin = AXValueCreate(.cgPoint, &point) else { throw TileFailure("Invalid frame.") }
            if WindowTiler.frame(element)?.size == frame.size {
                let result = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, origin)
                guard result == .success else { throw TileFailure("Could not move \(label) (\(result.rawValue)).") }
                try TileGrid.verify(frame, label: label) { WindowTiler.frame(element) }
                return
            }
            // Reassert the origin after the last size change. A resize can
            // initially clamp a window to the wrong edge of its display.
            for (key, value) in [(kAXSizeAttribute, dimensions), (kAXPositionAttribute, origin),
                                 (kAXSizeAttribute, dimensions), (kAXPositionAttribute, origin)] {
                let result = AXUIElementSetAttributeValue(element, key as CFString, value)
                guard result == .success else {
                    let actual = WindowTiler.frame(element)
                    throw TileFailure("\(label) \(key) failed (\(result.rawValue)). Requested \(TileGrid.describe(frame)), observed \(TileGrid.describe(actual)).")
                }
            }
            try TileGrid.verify(frame, label: label) { WindowTiler.frame(element) }
        }
    }

    private static func resolve(_ source: Source) throws -> Window {
        let failure = TileFailure("Cannot uniquely match or resize \(source.alias). Check overlapping windows, full screen and sheets.")
        guard source.kind == .window, source.availability == .available,
              !PrivacyPolicy.default.isExcluded(source), let binding = source.binding,
              binding.processID != ProcessInfo.processInfo.processIdentifier,
              let app = NSRunningApplication(processIdentifier: binding.processID),
              app.bundleIdentifier == source.bundleID, !app.isHidden,
              let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]
        else { throw failure }

        let owned = list.filter {
            ($0[kCGWindowOwnerPID as String] as? Int32) == binding.processID
                && ($0[kCGWindowLayer as String] as? Int) == 0
        }
        let bounds = owned.map { item -> CGRect? in
            guard let rect = item[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: rect as CFDictionary)
        }
        guard let index = owned.firstIndex(where: {
            ($0[kCGWindowNumber as String] as? UInt32) == binding.windowID
        }), owned[index][kCGWindowIsOnscreen as String] as? Bool == true,
              let rect = bounds[index], TileGrid.uniqueIndex(rect, in: bounds) == index
        else { throw failure }

        let application = AXUIElementCreateApplication(binding.processID)
        AXUIElementSetMessagingTimeout(application, 0.3)
        guard let elements = axElements(attribute(application, kAXWindowsAttribute).1),
              let hit = TileGrid.uniqueIndex(rect, in: elements.map(frame)) else { throw failure }
        let element = elements[hit]
        AXUIElementSetMessagingTimeout(element, 0.3)
        guard attribute(element, kAXSubroleAttribute).1 as? String == kAXStandardWindowSubrole,
              attribute(element, kAXMinimizedAttribute).1 as? Bool == false,
              attribute(element, kAXModalAttribute).1 as? Bool == false,
              attribute(element, "AXFullScreen").1 as? Bool != true,
              let children = axElements(attribute(element, kAXChildrenAttribute).1),
              !children.contains(where: { attribute($0, kAXRoleAttribute).1 as? String == kAXSheetRole })
        else { throw failure }
        for key in [kAXPositionAttribute, kAXSizeAttribute] {
            var writable: DarwinBoolean = false
            guard AXUIElementIsAttributeSettable(element, key as CFString, &writable) == .success,
                  writable.boolValue else { throw failure }
        }
        return Window(app: app, element: element, original: rect, label: source.alias)
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> (AXError, CFTypeRef?) {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, key as CFString, &value)
        return (status, value)
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let position = attribute(element, kAXPositionAttribute).1,
              let dimensions = attribute(element, kAXSizeAttribute).1,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(dimensions) == AXValueGetTypeID(),
              AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeBitCast(dimensions, to: AXValue.self), .cgSize, &size)
        else { return nil }
        return CGRect(origin: point, size: size)
    }
}
