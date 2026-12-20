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
    static func frames(count: Int, visible: CGRect, primaryHeight: CGFloat) throws -> [CGRect] {
        guard (2...6).contains(count) else { throw TileFailure("Choose two to six windows.") }
        let area = CGRect(x: visible.minX, y: primaryHeight - visible.maxY + 72,
                          width: visible.width, height: visible.height - 72)
        let rows = area.width >= area.height ? (count == 2 ? 1 : 2) : max(2, (count + 1) / 2)
        let height = floor(area.height / CGFloat(rows))
        var frames: [CGRect] = []
        for row in 0..<rows {
            let columns = count / rows + (row < count % rows ? 1 : 0)
            let width = floor(area.width / CGFloat(columns))
            guard width >= 260, height >= 160 else {
                throw TileFailure("Choose fewer windows or a larger display.")
            }
            for column in 0..<columns {
                frames.append(CGRect(x: area.minX + CGFloat(column) * width,
                                     y: area.minY + CGFloat(row) * height,
                                     width: width, height: height).insetBy(dx: 4, dy: 4))
            }
        }
        return frames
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
        let apply: () throws -> Void
        let undo: () throws -> Void
    }
    private var pending: [() throws -> Void] = []
    var hasLayout: Bool { !pending.isEmpty }

    func run(_ moves: [Move]) throws {
        guard !hasLayout else { throw TileFailure("Restore the previous layout first.") }
        do {
            for move in moves {
                pending.append(move.undo)
                try move.apply()
            }
        } catch {
            try restore()
            throw error
        }
    }

    func restore() throws {
        for index in pending.indices.reversed() {
            do {
                try pending[index]()
                pending.remove(at: index)
            } catch { continue }
        }
        if hasLayout {
            throw TileFailure("Could not restore \(pending.count) window(s). Check Accessibility and open sheets, then retry Restore.")
        }
    }
}

@MainActor
final class WindowTiler {
    private let transaction = TileTransaction()
    var hasLayout: Bool { transaction.hasLayout }

    func restore() throws { try transaction.restore() }

    func arrange(_ sources: [Source], on screen: NSScreen) throws {
        guard let primary = NSScreen.screens.first else { throw TileFailure("No display found.") }
        let destinations = try TileGrid.frames(count: sources.count, visible: screen.visibleFrame,
                                               primaryHeight: primary.frame.height)
        guard AXIsProcessTrusted() else {
            throw TileFailure("Allow Skybridge in System Settings → Privacy & Security → Accessibility to arrange real windows.")
        }
        guard Set(sources.compactMap { $0.binding?.windowID }).count == sources.count else {
            throw TileFailure("Choose distinct, connected windows.")
        }
        // Resolve the entire group before moving any window.
        let windows = try sources.map { try Self.resolve($0) }
        try transaction.run(zip(windows, destinations).map { window, destination in
            TileTransaction.Move(apply: {
                guard let current = Self.frame(window.element),
                      TileGrid.matches(current, window.original) else {
                    throw TileFailure("A window changed during layout. Refresh and retry.")
                }
                try window.move(to: destination)
                guard AXUIElementPerformAction(window.element, kAXRaiseAction as CFString) == .success else {
                    throw TileFailure("An app declined to raise its window.")
                }
            }, undo: {
                // Never resolve a replacement window by name, bounds or a reused ID.
                guard !window.app.isTerminated else { return }
                let (status, _) = Self.attribute(window.element, kAXRoleAttribute)
                if status == .invalidUIElement { return }
                guard status == .success else { throw TileFailure("Window unavailable.") }
                try window.move(to: window.original)
            })
        })
    }

    @MainActor private struct Window {
        let app: NSRunningApplication
        let element: AXUIElement
        let original: CGRect

        func move(to frame: CGRect) throws {
            if let current = WindowTiler.frame(element), TileGrid.matches(current, frame) { return }
            var size = frame.size
            var point = frame.origin
            guard let dimensions = AXValueCreate(.cgSize, &size),
                  let origin = AXValueCreate(.cgPoint, &point),
                  AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, dimensions) == .success,
                  AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, origin) == .success,
                  AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, dimensions) == .success,
                  let actual = WindowTiler.frame(element), TileGrid.matches(actual, frame) else {
                throw TileFailure("An app could not fit its tile. Try fewer windows.")
            }
        }
    }

    private static func resolve(_ source: Source) throws -> Window {
        let failure = TileFailure("Cannot uniquely match or resize \(source.callsign). Check overlapping windows, full screen and sheets.")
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
        guard let elements = attribute(application, kAXWindowsAttribute).1 as? [AXUIElement],
              let hit = TileGrid.uniqueIndex(rect, in: elements.map(frame)) else { throw failure }
        let element = elements[hit]
        AXUIElementSetMessagingTimeout(element, 0.3)
        guard attribute(element, kAXSubroleAttribute).1 as? String == kAXStandardWindowSubrole,
              attribute(element, kAXMinimizedAttribute).1 as? Bool == false,
              attribute(element, kAXModalAttribute).1 as? Bool == false,
              attribute(element, "AXFullScreen").1 as? Bool != true,
              let children = attribute(element, kAXChildrenAttribute).1 as? [AXUIElement],
              !children.contains(where: { attribute($0, kAXRoleAttribute).1 as? String == kAXSheetRole })
        else { throw failure }
        for key in [kAXPositionAttribute, kAXSizeAttribute] {
            var writable: DarwinBoolean = false
            guard AXUIElementIsAttributeSettable(element, key as CFString, &writable) == .success,
                  writable.boolValue else { throw failure }
        }
        return Window(app: app, element: element, original: rect)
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
