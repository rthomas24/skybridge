import SkybridgeCore
import SwiftUI

/// The plan card: editable ordered steps plus the last verified result.
///
/// The card holds no copy of the plan. Every draw reads the current task from the store
/// and every edit goes straight back to it, so after a task switch or a relaunch the
/// card shows what was saved.
public struct PlanCardView: View {
    private let store: WorkspaceStore
    @State private var newStepText = ""
    @State private var verifying: PlanStep.ID?
    @State private var verifySummary = ""
    @State private var verifyByReview = true
    @State private var reviewer = ""
    @State private var mismatchDetail = ""
    @State private var resumedAt = Date()

    public init(store: WorkspaceStore) {
        self.store = store
    }

    private var actions: PlanCardActions { PlanCardActions(store: store) }

    public var body: some View {
        if let task = store.currentTask {
            card(for: task)
                .onChange(of: store.currentTaskID) { resumed() }
        } else {
            Text("No task. Choose a task on the Map to see its plan.")
                .font(NavStyle.body)
                .foregroundStyle(.secondary)
        }
    }

    private func resumed() {
        resumedAt = Date()
        verifying = nil
    }

    private func card(for task: WorkTask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PLAN · LAST VERIFIED STEP").font(NavStyle.heading)

            VStack(alignment: .leading, spacing: 3) {
                Text("LAST VERIFIED").font(NavStyle.bodyStrong)
                Text(PlanCardSummary.lastVerified(task.plan))
                    .font(NavStyle.title)
                    .textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary, lineWidth: 2))

            VStack(alignment: .leading, spacing: 2) {
                Text("Where things stood when this task was opened at "
                    + StatusStripContent.clock(resumedAt, .current))
                    .font(NavStyle.bodyStrong)
                ForEach(PlanCardSummary.resumeLines(for: task.plan, status: store.status), id: \.self) {
                    Text($0).font(NavStyle.body)
                }
            }

            Divider()

            if task.plan.steps.isEmpty {
                Text("No steps yet.").font(NavStyle.body).foregroundStyle(.secondary)
            }
            ForEach(Array(task.plan.steps.enumerated()), id: \.element.id) { index, step in
                stepRow(step, index: index, count: task.plan.steps.count)
                if verifying == step.id { verifyPanel(step) }
            }

            HStack(spacing: 8) {
                TextField("Add a step", text: $newStepText)
                    .textFieldStyle(.roundedBorder)
                    .font(NavStyle.body)
                    .onSubmit(addStep)
                Button("Add step", action: addStep)
                    .disabled(newStepText.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if task.plan.stopsAtDraft {
                Text(PlanCardSummary.stopsAtDraftRule)
                    .font(NavStyle.bodyStrong)
                    .padding(.top, 2)
            }
        }
        .font(NavStyle.body)
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.3)))
    }

    private func addStep() {
        actions.addStep(newStepText)
        newStepText = ""
    }

    private func stepRow(_ step: PlanStep, index: Int, count: Int) -> some View {
        HStack(spacing: 8) {
            Text(PlanCardSummary.marker(for: step.state))
                .font(NavStyle.heading)
                .frame(width: 18)
                .accessibilityLabel(PlanCardSummary.label(for: step.state))
            TextField(
                "Step", text: Binding(
                    get: { step.text }, set: { actions.editStep(step.id, text: $0) }))
                .textFieldStyle(.roundedBorder)
                .font(step.state == .now ? NavStyle.bodyStrong : NavStyle.body)

            Menu(PlanCardSummary.label(for: step.state)) {
                ForEach([PlanStep.State.todo, .now, .attempted, .skipped], id: \.self) { state in
                    Button(PlanCardSummary.label(for: state)) { actions.setState(state, for: step.id) }
                }
                Divider()
                Button("Mark verified…") { beginVerifying(step) }
            }
            .fixedSize()

            if step.state == .attempted || step.state == .now {
                Button("Mark verified…") { beginVerifying(step) }
            }
            Button("Up") { actions.moveStep(step.id, by: -1) }.disabled(index == 0)
            Button("Down") { actions.moveStep(step.id, by: 1) }.disabled(index == count - 1)
            Button("Remove") { actions.removeStep(step.id) }
        }
    }

    private func beginVerifying(_ step: PlanStep) {
        verifying = step.id
        verifySummary = step.text
        mismatchDetail = ""
    }

    /// Marking a step verified always says how it was verified. There is no default
    /// that claims more than a person looking.
    private func verifyPanel(_ step: PlanStep) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What was observed, and how?").font(NavStyle.bodyStrong)
            TextField("What you saw, in your own words", text: $verifySummary)
                .textFieldStyle(.roundedBorder)
            Picker("How", selection: $verifyByReview) {
                Text("Someone looked at the result").tag(true)
                Text("Marked by hand, nothing checked").tag(false)
            }
            .pickerStyle(.radioGroup)
            if verifyByReview {
                TextField("Reviewed by (name)", text: $reviewer).textFieldStyle(.roundedBorder)
            }
            Text("This records what was seen on screen. It does not say the document was saved or anything was sent.")
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Record as verified") {
                    actions.markVerified(
                        step.id, summary: verifySummary,
                        how: verifyByReview ? .visuallyReviewed(by: reviewer) : .userMarked)
                    verifying = nil
                }
                Button("Cancel") { verifying = nil }
            }
            Divider()
            HStack(spacing: 8) {
                TextField("If it is not as expected, what is different?", text: $mismatchDetail)
                    .textFieldStyle(.roundedBorder)
                Button("Record as not as expected") {
                    actions.markNotAsExpected(step.id, detail: mismatchDetail)
                    verifying = nil
                }
            }
        }
        .font(NavStyle.body)
        .padding(10)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.primary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .padding(.leading, 26)
    }
}
