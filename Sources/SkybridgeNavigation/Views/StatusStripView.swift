import SkybridgeCore
import SwiftUI

/// The status strip: plain text, one of four states. Hosted by the shell above every view.
///
/// The state is carried by the heading in words, with an icon and a border pattern as a
/// second cue. No state is drawn in a colour or frame that suggests a write is safe:
/// "active" describes one check at one moment and nothing more.
public struct StatusStripView: View {
    private let store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        if let status = store.status {
            // Redrawn every second so an aged-out check is never left on screen as active.
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                strip(for: status, now: timeline.date)
            }
        } else {
            Text("No target chosen")
                .font(NavStyle.body)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
        }
    }

    private func context(for status: StatusState) -> StripContext {
        let controller = store.navigationController
        let showsText = store.source(status.target.sourceID)
            .map(store.privacy.mayShowWindowTitle(of:)) ?? false
        return StripContext(
            showsSourceText: showsText,
            accessibilityState: controller?.accessibilityState ?? .optedOut,
            unresolvedAttemptAt: controller?.unresolvedAttemptAt,
            recheckArmed: controller?.recheckArmedUntil != nil,
            maxAge: controller?.maxAge ?? FocusEvidence.defaultMaxAge)
    }

    private func strip(for status: StatusState, now: Date) -> some View {
        let context = context(for: status)
        let content = StatusStripContent.make(status: status, now: now, context: context)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: Self.symbol(for: content.cue))
                .font(.system(size: 18))
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(content.heading).font(NavStyle.heading)
                    if let callsign = store.source(status.target.sourceID)?.callsign {
                        NavCallsignBadge(callsign: callsign)
                    }
                }
                Text(Self.attributed(content.target)).font(NavStyle.bodyStrong)
                Text(Self.attributed(content.detail)).font(NavStyle.body)
                ForEach(content.notes, id: \.self) { note in
                    Text(note).font(NavStyle.body).foregroundStyle(.secondary)
                }
                accessibilityControls(context.accessibilityState)
            }
            .textSelection(.enabled)
            Spacer(minLength: 12)
            Button("Recheck target") {
                Task { await store.perform(.recheckTarget, origin: .chrome(control: "strip.recheck")) }
            }
            .font(NavStyle.body)
            .controlSize(.large)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Self.rule(for: content.cue)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Status strip: \(content.heading)")
    }

    @ViewBuilder
    private func accessibilityControls(_ state: AccessibilityState) -> some View {
        if let controller = store.navigationController {
            switch state {
            case .optedOut:
                Button("Use Accessibility for focus checks…") { controller.optInToAccessibility() }
                    .font(NavStyle.body)
                    .help("Lets Skybridge read which window, field and selection have focus. Read-only. macOS will ask you to allow it.")
            case .notGranted:
                HStack(spacing: 10) {
                    Button("Ask macOS for Accessibility access…") { controller.optInToAccessibility() }
                    Button("Stop using Accessibility") { controller.optOutOfAccessibility() }
                }
                .font(NavStyle.body)
            case .available:
                Button("Stop using Accessibility") { controller.optOutOfAccessibility() }
                    .font(NavStyle.body)
            }
        }
    }

    /// Skybridge's words are plain. Text from another app is quoted, italic and
    /// dot-underlined, so it cannot pass for part of the strip.
    static func attributed(_ segments: [StripSegment]) -> AttributedString {
        var result = AttributedString()
        for segment in segments {
            switch segment.voice {
            case .skybridge:
                result += AttributedString(segment.text)
            case .source:
                var quoted = AttributedString("“\(segment.text)”")
                quoted.font = .system(size: 13, design: .serif).italic()
                quoted.underlineStyle = Text.LineStyle(pattern: .dot)
                result += quoted
            }
        }
        return result
    }

    static func symbol(for cue: StatusStripContent.Cue) -> String {
        switch cue {
        case .unknown: return "questionmark.diamond"
        case .active: return "text.cursor"
        case .recheck: return "exclamationmark.triangle"
        case .result: return "doc.text.magnifyingglass"
        }
    }

    /// A neutral rule under the strip whose pattern differs by state. Same colour for all.
    private static func rule(for cue: StatusStripContent.Cue) -> some View {
        let dash: [CGFloat]
        switch cue {
        case .unknown: dash = [2, 4]
        case .active: dash = []
        case .recheck: dash = [10, 4]
        case .result: dash = [10, 3, 2, 3]
        }
        return StripRule()
            .stroke(Color.primary.opacity(0.55), style: StrokeStyle(lineWidth: 2, dash: dash))
            .frame(height: 2)
    }
}

private struct StripRule: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// The floating panel shares the strip's evidence expiry and privacy rules. It has no
/// controls that can activate a target or grant a permission.
public struct WorkSummary: View {
    private let store: WorkspaceStore
    private let task: WorkTask

    public init(store: WorkspaceStore, task: WorkTask) {
        self.store = store
        self.task = task
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("\(task.callsign.rawValue) · \(task.name)").font(NavStyle.heading).lineLimit(1)
            if let status = store.status, task.targetSourceID == status.target.sourceID,
               let source = store.source(status.target.sourceID) {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    let content = StatusStripContent.make(
                        status: status, now: tick.date,
                        context: StripContext(
                            accessibilityState: store.navigationController?.accessibilityState ?? .optedOut,
                            unresolvedAttemptAt: store.navigationController?.unresolvedAttemptAt,
                            recheckArmed: store.navigationController?.recheckArmedUntil != nil,
                            maxAge: store.navigationController?.maxAge ?? FocusEvidence.defaultMaxAge))
                    Text("\(source.callsign.rawValue) · \(content.plainText)")
                        .font(NavStyle.bodyStrong).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("No confirmed target · focus unknown").font(NavStyle.bodyStrong)
            }
            Divider()
            Text("Last verified · " + PlanCardSummary.lastVerified(task.plan))
                .lineLimit(3)
            if let step = task.plan.currentStep {
                Text("\(PlanCardSummary.label(for: step.state)) · \(step.text)")
                    .font(NavStyle.bodyStrong).lineLimit(3)
            }
        }
        .font(NavStyle.body)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
