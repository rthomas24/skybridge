import SkybridgeCore
import SkybridgeLenses
import SkybridgeMap
import SkybridgeNavigation
import SwiftUI

/// The shell: a header that never moves, the status strip, one of three views, and the
/// command field. Back, the view switcher and the command field keep the same place in
/// every view so a pointer can find them without re-reading the screen.
struct RootView: View {
    @Bindable var store: WorkspaceStore
    @State private var panel: WorkPanel?

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(store: store) {
                if panel == nil { panel = WorkPanel(store: store, screen: NSApp.mainWindow?.screen) }
                panel?.orderFront(nil)
            }
            Divider()
            if let warning = store.persistenceWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.body.bold()).padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.15))
            }
            StatusStripView(store: store)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                switch store.selectedView {
                case .map:
                    MapFeatureView(store: store)
                case .compare:
                    CompareFeatureView(store: store)
                case .work:
                    WorkFeatureView(store: store) { LensColumnView(store: store) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            CommandBar(store: store)
        }
        .onDisappear { panel?.close() }
        .onChange(of: store.selectedView) {
            if store.selectedView != .work { panel?.close() }
        }
        .onChange(of: store.snapshot()) {
            try? store.save()
        }
    }
}

private struct HeaderBar: View {
    @Bindable var store: WorkspaceStore
    let openPanel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let task = store.currentTask {
                CallsignBadge(callsign: task.callsign)
                Text(task.name).font(.title3.weight(.semibold)).lineLimit(1)
            } else {
                Text("No task").font(.title3).foregroundStyle(.secondary)
            }
            Spacer()
            ForEach(WorkspaceView.allCases, id: \.self) { view in
                Button(view.title) { run(.show(view), "header.\(view.rawValue)") }
                    .buttonStyle(HeaderButtonStyle(isSelected: store.selectedView == view))
                    .accessibilityAddTraits(store.selectedView == view ? .isSelected : [])
            }
            if store.selectedView == .work, store.currentTask != nil {
                Button("Float Work", action: openPanel)
                    .buttonStyle(HeaderButtonStyle(isSelected: false))
                    .help("Keep the status, plan and references beside your editor")
            }
            Divider().frame(height: 20)
            Button("Back") { run(.back, "header.back") }
                .buttonStyle(HeaderButtonStyle(isSelected: false))
            Button("Hide sources") { run(.hideSources, "header.hide") }
                .buttonStyle(HeaderButtonStyle(isSelected: false))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func run(_ command: Command, _ control: String) {
        Task { await store.perform(command, origin: .chrome(control: control)) }
    }
}

/// Large, labelled, high-contrast targets. Selection is shown by weight and an underline
/// as well as colour.
private struct HeaderButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(isSelected ? .bold : .regular))
            .underline(isSelected)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06)))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(Color.primary.opacity(isSelected ? 0.5 : 0.15)))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

struct CallsignBadge: View {
    let callsign: Callsign

    var body: some View {
        Text(callsign.rawValue)
            .font(.system(.body, design: .monospaced).weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .accessibilityLabel("Callsign \(callsign.spoken)")
    }
}

/// The command field. It accepts text only while it visibly holds keyboard focus, and
/// what is typed goes through the fixed grammar in `CommandParser`: never to a shell.
private struct CommandBar: View {
    @Bindable var store: WorkspaceStore
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text("›").font(.system(.title3, design: .monospaced))
            TextField("type a callsign or a command — go LD · compare LP LR · back", text: $text)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .monospaced))
                .focused($isFocused)
                .onSubmit(submit)
                .accessibilityLabel("Skybridge command field")
            if let feedback = store.lastFeedback {
                Text(prefix(for: feedback) + feedback.text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .overlay(alignment: .top) {
            // Focus is shown by a visible bar, not only by the caret.
            Rectangle().fill(isFocused ? Color.accentColor : .clear).frame(height: 2)
        }
        .background {
            Button("Focus command field") { isFocused = true }
                .keyboardShortcut("k", modifiers: .command)
                .hidden()
        }
    }

    private func submit() {
        guard isFocused else { return }
        let typed = CommandFieldText(typed: text)
        text = ""
        Task { await store.submit(typed) }
    }

    private func prefix(for feedback: CommandFeedback) -> String {
        switch feedback {
        case .done: return "Done · "
        case .needsAttention: return "Attention · "
        case .refused: return "Not done · "
        }
    }
}
