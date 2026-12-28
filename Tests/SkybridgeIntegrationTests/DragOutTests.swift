import AppKit
import SwiftUI
import Testing
@testable import Skybridge

/// Drags a card with events given only to this test's own window. Nothing is sent to macOS.
@MainActor @Suite struct DragOutTests {
    private struct Card: Identifiable { let id: String }

    private final class Log {
        var opened: [String] = [], carried: [String] = [], dropped: [String] = [], orders: [[String]] = []
        var ended = 0
        /// Where the pointer is, in the window. Right of 200 points is outside the list.
        var pointer = CGPoint.zero
    }

    private struct Harness: View {
        let log: Log
        var body: some View {
            let frames = (0..<3).map { CGRect(x: 0, y: CGFloat($0) * 100, width: 200, height: 90) }
            ReorderList(items: ["a", "b", "c"].map(Card.init), frames: frames, size: CGSize(width: 200, height: 300), scrolls: false,
                        moved: { log.orders.append($0) }, ended: {},
                        exit: ReorderExit(carry: { id in
                            guard log.pointer.x > 200 else { return false }
                            log.carried.append(id)
                            return true
                        }, drop: { log.dropped.append($0) }, ended: { log.ended += 1 })) { card, clicks in
                Button { clicks.click { log.opened.append(card.id) } } label: { Color.gray.contentShape(Rectangle()) }.buttonStyle(.plain)
            }.frame(width: 200, height: 300)
        }
    }

    /// Presses at the first point, moves through the others and lets go at the last.
    private func drag(_ points: [CGPoint]) async throws -> Log {
        _ = NSApplication.shared
        let log = Log()
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 200, height: 300), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Harness(log: log))
        window.orderFrontRegardless()
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        func send(_ type: NSEvent.EventType, _ point: CGPoint) async throws {
            log.pointer = point
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: point.x, y: 300 - point.y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(20))
        }
        try await send(.leftMouseDown, points[0])
        for point in points.dropFirst() { try await send(.leftMouseDragged, point) }
        try await send(.leftMouseUp, points[points.count - 1])
        try await Task.sleep(for: .milliseconds(50))
        return log
    }

    @Test func aCardDraggedOutIsDroppedThereAndTheListKeepsItsOrder() async throws {
        let log = try await drag([CGPoint(x: 100, y: 45), CGPoint(x: 120, y: 60), CGPoint(x: 160, y: 250), CGPoint(x: 260, y: 250), CGPoint(x: 700, y: 200)])
        #expect(log.dropped == ["a"] && log.carried.last == "a" && log.orders.isEmpty && log.opened.isEmpty && log.ended > 0)
    }

    @Test func aCardDraggedOutAndBackIsOnlyReordered() async throws {
        let log = try await drag([CGPoint(x: 100, y: 45), CGPoint(x: 300, y: 45), CGPoint(x: 150, y: 200), CGPoint(x: 100, y: 245)])
        #expect(log.carried == ["a"] && log.dropped.isEmpty && log.orders == [["b", "c", "a"]] && log.opened.isEmpty)
    }

    @Test func aClickStillOpens() async throws {
        let log = try await drag([CGPoint(x: 100, y: 145)])
        #expect(log.opened == ["b"] && log.dropped.isEmpty && log.orders.isEmpty)
    }
}
