import AppKit
import SkybridgeCore
import SkybridgeLenses
import SkybridgeNavigation
import SwiftUI

/// Keep the real editor in charge of keyboard focus. This panel follows the current
/// workspace on its own display and never moves or resizes another app's windows.
@MainActor
final class WorkPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(store: WorkspaceStore, screen: NSScreen?) {
        let bounds = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 700)
        let height = min(850, bounds.height - 60)
        super.init(contentRect: NSRect(x: bounds.maxX - 396, y: bounds.midY - height / 2,
                                       width: 380, height: height),
                   styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "Skybridge · Work"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        level = .floating
        isRestorable = false
        contentView = NSHostingView(rootView: WorkCompanion(store: store))
        contentMinSize = NSSize(width: 340, height: 480)
    }
}

private struct WorkCompanion: View {
    let store: WorkspaceStore

    var body: some View {
        VStack(spacing: 0) {
            if let task = store.currentTask {
                WorkSummary(store: store, task: task)
                Divider()
                if store.sourcesHidden {
                    Label("Sources hidden", systemImage: "eye.slash").padding()
                    Spacer()
                } else {
                    LensColumnView(store: store)
                }
            } else {
                ContentUnavailableView("Choose a task on the Map", systemImage: "macwindow")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
