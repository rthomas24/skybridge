import AppKit
import SkybridgeCore

/// The sharing callback delivers a filter, not a guarantee that macOS has
/// finished ordering the selected window. Observe only the two window IDs.
struct PickerReturn {
    enum Action { case wait, raise, ready, yieldFocus }
    let source: WindowBinding
    let gridID: CGWindowID
    let skybridgePID: pid_t

    // A picker host may remain frontmost even after its filter has arrived.
    // Allow one Launch Services request only during this same handoff.
    struct Activation {
        let initialPID: pid_t?
        private(set) var finished = false

        mutating func shouldReopen(frontPID: pid_t?, active: Bool, userActed: Bool) -> Bool {
            guard !finished else { return false }
            finished = true
            return !active && !userActed && frontPID == initialPID
        }
    }

    func action(frontPID: pid_t?, ordered: [WindowBinding], gridIsKey: Bool) -> Action {
        // macOS may temporarily report no front app or a picker host. Do
        // nothing to it, but keep sampling for the remainder of the handoff.
        guard frontPID == skybridgePID || frontPID == source.processID else { return .yieldFocus }
        guard let grid = ordered.firstIndex(where: {
            $0.windowID == gridID && $0.processID == skybridgePID
        }), let picked = ordered.firstIndex(where: {
            $0.windowID == source.windowID && $0.processID == source.processID
        }) else { return .wait }
        if picked < grid || frontPID == source.processID || !gridIsKey { return .raise }
        return .ready
    }

    @MainActor func check(_ window: NSWindow, frontPID: pid_t?) -> Action {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        let ordered = rows.compactMap { row -> WindowBinding? in
            guard let number = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  number == gridID || number == source.windowID,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { return nil }
            return WindowBinding(processID: pid, windowID: number)
        }
        return action(frontPID: frontPID,
                      ordered: ordered, gridIsKey: window.isKeyWindow)
    }
}
