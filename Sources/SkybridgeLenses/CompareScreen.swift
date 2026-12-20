import SkybridgeCore
import SwiftUI

/// Compare: lenses for `store.comparedSourceIDs`, in that order, side by side.
///
/// Every control here is Skybridge's own chrome, drawn outside the excerpt pictures.
/// Pictures and text that came from a source are inert.
struct CompareScreen: View {
    let store: WorkspaceStore
    let service: LensCaptureService?

    private var compared: [Source] { store.comparedSourceIDs.compactMap(store.source) }

    private var enlarged: Source? {
        guard let id = store.enlargedSourceID, store.comparedSourceIDs.contains(id) else { return nil }
        return store.source(id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            if store.sourcesHidden { hiddenBanner }
            if service == nil {
                Text("Lens capture is not installed. Saved lens labels are shown without pictures.")
                    .font(LensFont.labelStrong).padding(.horizontal, 16).padding(.bottom, 8)
            }
            Divider()
            if let service, let selection = service.selection {
                RegionSelectionPanel(store: store, service: service, selection: selection)
                    .id(selection.capturedAt)
            } else if compared.isEmpty {
                SourceChooser(store: store)
            } else {
                columns
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(FreshnessKeeper(store: store, service: service))
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Text("COMPARE").font(LensFont.heading)
            Text(summary).font(LensFont.label).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if enlarged != nil {
                Button("Back to side by side") { store.enlargedSourceID = nil }
                    .buttonStyle(LensButtonStyle(prominent: true))
            }
            if compared.count == 2, enlarged == nil {
                Button("Swap order") { store.comparedSourceIDs.reverse() }
                    .buttonStyle(LensButtonStyle())
            }
            let addable = addableSources
            if !compared.isEmpty, !addable.isEmpty {
                Menu("Add source") {
                    ForEach(addable) { source in
                        Button("\(source.callsign.rawValue) · \(store.privacy.displayName(for: source))") {
                            store.comparedSourceIDs.append(source.id)
                        }
                    }
                }
                .font(LensFont.label)
                .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var summary: String {
        if let enlarged { return "Enlarged: \(enlarged.callsign.rawValue)" }
        if compared.isEmpty { return "Nothing chosen" }
        return compared.map(\.callsign.rawValue).joined(separator: " · ")
    }

    private var addableSources: [Source] {
        let pool = store.currentTask.map(store.sources(in:)) ?? store.sources
        return pool.filter { !store.comparedSourceIDs.contains($0.id) }
    }

    private var hiddenBanner: some View {
        HStack(spacing: 12) {
            Label("Sources hidden — pictures are not drawn. Labels only.", systemImage: "eye.slash")
                .font(LensFont.labelStrong)
            Button("Show sources") { store.sourcesHidden = false }
                .buttonStyle(LensButtonStyle(prominent: true))
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var columns: some View {
        GeometryReader { geometry in
            let shown = enlarged.map { [$0] } ?? compared
            let spacing: CGFloat = 16
            let fitted = (geometry.size.width - 32 - spacing * CGFloat(shown.count - 1)) / CGFloat(max(shown.count, 1))
            let width = max(360, fitted)
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(shown) { source in
                        SourceColumn(
                            store: store, service: service, source: source, width: width,
                            isEnlarged: enlarged?.id == source.id)
                            .frame(width: width, alignment: .topLeading)
                    }
                }
                .padding(16)
            }
        }
    }
}

/// Shown when nothing is being compared: the current task's sources to choose from.
private struct SourceChooser: View {
    let store: WorkspaceStore

    var body: some View {
        let task = store.currentTask
        let pool = task.map(store.sources(in:)) ?? store.sources
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Nothing is being compared yet.").font(LensFont.title)
                if pool.isEmpty {
                    Text(task == nil
                        ? "There are no sources. Add windows on the Map first."
                        : "This task has no sources. Add windows to it on the Map first.")
                        .font(LensFont.label)
                } else {
                    Text(task.map { "Choose sources from \($0.name):" } ?? "Choose sources:")
                        .font(LensFont.label)
                    ForEach(pool) { source in
                        HStack(spacing: 10) {
                            LensCallsignBadge(callsign: source.callsign)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.privacy.displayName(for: source)).font(LensFont.labelStrong)
                                Text("\(source.appName) · \(LensAvailabilityText.describe(source.availability))")
                                    .font(LensFont.label).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 12)
                            Button("Add \(source.callsign.rawValue) to Compare") {
                                store.comparedSourceIDs.append(source.id)
                            }
                            .buttonStyle(LensButtonStyle())
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.2)))
                    }
                    if pool.count >= 2 {
                        Button("Compare the first two: \(pool[0].callsign.rawValue) and \(pool[1].callsign.rawValue)") {
                            store.comparedSourceIDs = [pool[0].id, pool[1].id]
                        }
                        .buttonStyle(LensButtonStyle(prominent: true))
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 720, alignment: .leading)
        }
    }
}

/// One compared source: its header, its lenses and the control to capture another.
private struct SourceColumn: View {
    let store: WorkspaceStore
    let service: LensCaptureService?
    let source: Source
    let width: CGFloat
    let isEnlarged: Bool

    var body: some View {
        let excerpts = store.excerpts(for: source.id)
        VStack(alignment: .leading, spacing: 12) {
            header
            if let notice = service?.notices[source.id] {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Label(notice, systemImage: "exclamationmark.circle").font(LensFont.labelStrong)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Dismiss") { service?.clearNotice(for: source.id) }.buttonStyle(LensButtonStyle())
                }
            }
            if excerpts.isEmpty {
                Text("No lens from this source yet.").font(LensFont.label)
                Button("Open original") { openOriginal(store: store, source: source) }
                    .buttonStyle(LensButtonStyle())
            }
            ForEach(excerpts) { excerpt in
                LensCard(
                    store: store, service: service, excerpt: excerpt, source: source,
                    width: width - 26, isEnlarged: isEnlarged)
            }
            captureControl
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                LensCallsignBadge(callsign: source.callsign)
                Text(store.privacy.displayName(for: source)).font(LensFont.title).lineLimit(2)
            }
            Text("\(source.appName) · \(LensAvailabilityText.describe(source.availability))")
                .font(LensFont.label).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !isEnlarged {
                HStack(spacing: 8) {
                    let index = store.comparedSourceIDs.firstIndex(of: source.id)
                    Button("Move left") { move(by: -1) }
                        .buttonStyle(LensButtonStyle())
                        .disabled(index == nil || index == 0)
                    Button("Move right") { move(by: 1) }
                        .buttonStyle(LensButtonStyle())
                        .disabled(index == nil || index == store.comparedSourceIDs.count - 1)
                    Button("Take out of Compare") {
                        store.comparedSourceIDs.removeAll { $0 == source.id }
                        if store.enlargedSourceID == source.id { store.enlargedSourceID = nil }
                    }
                    .buttonStyle(LensButtonStyle())
                }
            }
        }
    }

    @ViewBuilder private var captureControl: some View {
        if let service {
            if store.privacy.mayShowPixels(of: source) {
                if store.services.capture == nil {
                    Text("No picture available: capture is not installed or not running.")
                        .font(LensFont.label)
                } else {
                    let busy = service.busySourceIDs.contains(source.id)
                    Button(busy ? "Taking a still of \(source.callsign.rawValue)…" : "New lens from \(source.callsign.rawValue)") {
                        Task { await service.beginSelection(for: source.id) }
                    }
                    .buttonStyle(LensButtonStyle(prominent: true))
                    .disabled(store.sourcesHidden || !service.busySourceIDs.isEmpty)
                }
            } else {
                Text(cannotCaptureReason).font(LensFont.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var cannotCaptureReason: String {
        if store.privacy.isExcluded(source) {
            return "No lens: this source is excluded and is never captured."
        }
        if source.pixelConsent != .pixelsAllowed {
            return "No lens: pixels are not allowed for this source. Allow them on the Map to capture a lens."
        }
        return "No lens can be captured now: \(LensAvailabilityText.describe(source.availability).lowercased())."
    }

    private func move(by offset: Int) {
        guard let index = store.comparedSourceIDs.firstIndex(of: source.id) else { return }
        let target = index + offset
        guard store.comparedSourceIDs.indices.contains(target) else { return }
        store.comparedSourceIDs.swapAt(index, target)
    }
}

/// "Open original": the one command a lens issues, from Skybridge's own button.
@MainActor
func openOriginal(store: WorkspaceStore, source: Source) {
    Task { await store.perform(.go(source.callsign), origin: .chrome(control: "lens.open")) }
}

/// One lens with its controls.
struct LensCard: View {
    let store: WorkspaceStore
    let service: LensCaptureService?
    let excerpt: Excerpt
    let source: Source
    let width: CGFloat
    let isEnlarged: Bool

    @State private var isEditingLabel = false
    @State private var labelDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LensFacts(
                store: store, service: service, excerpt: excerpt, source: source,
                availableWidth: width, enlarged: isEnlarged)
            if let service, let candidate = service.images.candidate(for: excerpt.id) {
                comparison(service: service, candidate: candidate)
            }
            controls
            if isEditingLabel { labelEditor }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.25)))
    }

    private var controls: some View {
        let callsign = source.callsign.rawValue
        let busy = service?.busySourceIDs.contains(source.id) ?? false
        let canCapture = service != nil && store.services.capture != nil
            && store.privacy.mayShowPixels(of: source)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(isEnlarged ? "Back to side by side" : "Enlarge \(callsign)") {
                    store.enlargedSourceID = isEnlarged ? nil : source.id
                }
                .buttonStyle(LensButtonStyle())
                Button(busy ? "Taking a still…" : "Recapture") {
                    Task { await service?.recapture(excerpt.id) }
                }
                .buttonStyle(LensButtonStyle())
                .disabled(store.sourcesHidden || service?.busySourceIDs.isEmpty != true || !canCapture)
                Button("Open original") { openOriginal(store: store, source: source) }
                    .buttonStyle(LensButtonStyle())
            }
            HStack(spacing: 8) {
                Button(excerpt.locator.userLabel == nil ? "Add label" : "Edit label") {
                    labelDraft = excerpt.locator.userLabel ?? ""
                    isEditingLabel = true
                }
                .buttonStyle(LensButtonStyle())
                .disabled(service == nil || isEditingLabel)
                Button("Remove lens") { remove() }
                    .buttonStyle(LensButtonStyle())
            }
            if !canCapture {
                Text("Recapture is not available: \(cannotRecaptureReason)")
                    .font(LensFont.label).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var cannotRecaptureReason: String {
        if service == nil || store.services.capture == nil { return "capture is not installed or not running." }
        if store.privacy.isExcluded(source) { return "this source is excluded." }
        if source.pixelConsent != .pixelsAllowed { return "pixels are not allowed for this source." }
        return LensAvailabilityText.describe(source.availability).lowercased() + "."
    }

    private var labelEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Locator label — what you type is shown as typed; Skybridge does not check it.")
                .font(LensFont.label)
            HStack(spacing: 8) {
                TextField("e.g. p. 6 · §4, or row 18", text: $labelDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 14))
                    .onSubmit(saveLabel)
                Button("Save label", action: saveLabel).buttonStyle(LensButtonStyle(prominent: true))
                Button("Cancel") { isEditingLabel = false }.buttonStyle(LensButtonStyle())
            }
        }
    }

    private func saveLabel() {
        service?.setLabel(labelDraft, for: excerpt.id)
        isEditingLabel = false
    }

    private func remove() {
        if let service {
            service.removeLens(excerpt.id)
        } else {
            store.removeExcerpt(excerpt.id)
        }
    }

    /// "Compare with current": the cited snapshot beside a fresh still of the same region.
    /// The lens keeps citing the old snapshot until the user replaces it.
    @ViewBuilder
    private func comparison(service: LensCaptureService, candidate: LensImageStore.Picture) -> some View {
        let alias = store.privacy.displayName(for: source)
        let now = Date()
        VStack(alignment: .leading, spacing: 8) {
            Text("COMPARE WITH RECAPTURE").font(LensFont.heading)
            Text("Skybridge has not compared these pictures. Look at both. The lens keeps citing "
                + "the snapshot above until you replace it.")
                .font(LensFont.label).fixedSize(horizontal: false, vertical: true)
            Text("RECAPTURE · captured \(LensFreshnessText.timeText(candidate.capturedAt, now: now)) · not cited")
                .font(LensFont.labelStrong)
            if store.sourcesHidden || !LensPictureState.mayDrawStoredPicture(of: source, policy: store.privacy) {
                LensPicturePlaceholder(
                    state: store.sourcesHidden ? .sourcesHidden : .pixelsNotAllowed)
            } else {
                LensPicture(picture: candidate, alias: alias, availableWidth: width - 20, enlarged: isEnlarged)
            }
            HStack(spacing: 8) {
                Button("Use this recapture") { service.replaceWithCurrent(excerpt.id) }
                    .disabled(store.sourcesHidden || !store.privacy.mayShowPixels(of: source))
                    .buttonStyle(LensButtonStyle(prominent: true))
                Button("Keep cited snapshot") { service.keepCited(excerpt.id) }
                    .buttonStyle(LensButtonStyle())
            }
        }
        .padding(10)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.5), lineWidth: 1.5))
    }
}
