import SkybridgeCore
import SwiftUI

/// Explicit region selection: the user drags a rectangle over a still of the window, and
/// only that rectangle is kept. The drag selects pixels; it is never read as a command.
struct RegionSelectionPanel: View {
    let store: WorkspaceStore
    let service: LensCaptureService
    let selection: PendingRegionSelection

    @State private var region: UnitRect?
    @State private var label: String
    @State private var problem: String?

    init(store: WorkspaceStore, service: LensCaptureService, selection: PendingRegionSelection) {
        self.store = store
        self.service = service
        self.selection = selection
        _region = State(initialValue: selection.suggestedRegion)
        _label = State(initialValue: selection.prefilledLabel)
    }

    var body: some View {
        let source = store.source(selection.sourceID)
        let alias = source.map(store.privacy.displayName(for:)) ?? "Source removed"
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let source { LensCallsignBadge(callsign: source.callsign) }
                    Text(selection.replacing == nil
                        ? "Choose the region for a new lens from \(alias)"
                        : "Choose the region again for this lens from \(alias)")
                        .font(LensFont.title)
                }
                Text("Still taken \(LensFreshnessText.timeText(selection.capturedAt, now: Date())). "
                    + "Drag a rectangle over the picture. Only the rectangle is kept; the rest of the "
                    + "still is discarded when you create the lens or cancel.")
                    .font(LensFont.label).fixedSize(horizontal: false, vertical: true)
                Label("The whole window is drawn here while you choose. Anything watching this screen can see it.",
                      systemImage: "eye")
                    .font(LensFont.labelStrong).fixedSize(horizontal: false, vertical: true)
                if let note = selection.note {
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(LensFont.labelStrong).fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.16)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(
                            Color.primary.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                }

                still(alias: alias)

                Text(region.map { "Selected: \(LensLocatorText.regionDescription($0))" } ?? "No region selected yet.")
                    .font(LensFont.labelStrong)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Locator label (optional). Skybridge does not read the picture: a page, row "
                        + "or cell appears only if you type it.")
                        .font(LensFont.label).fixedSize(horizontal: false, vertical: true)
                    if let previous = selection.previousLabel, selection.prefilledLabel.isEmpty {
                        Text("Earlier label, typed by the user: \(previous). Retype it only if it still applies.")
                            .font(LensFont.label).fixedSize(horizontal: false, vertical: true)
                    }
                    TextField("e.g. p. 6 · §4, or row 18", text: $label)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 14))
                        .frame(maxWidth: 420)
                }

                if let problem { Label(problem, systemImage: "exclamationmark.circle").font(LensFont.labelStrong) }

                HStack(spacing: 8) {
                    Button(selection.replacing == nil ? "Create lens" : "Replace lens with this region") { commit() }
                        .buttonStyle(LensButtonStyle(prominent: true))
                        .disabled(store.sourcesHidden || region == nil)
                    Button("Select whole window") { region = .full }
                        .buttonStyle(LensButtonStyle())
                    Button("Cancel") { service.cancelSelection() }
                        .buttonStyle(LensButtonStyle())
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func still(alias: String) -> some View {
        if store.sourcesHidden {
            LensPicturePlaceholder(state: .sourcesHidden)
        } else if let still = service.images.pendingStill, still.sourceID == selection.sourceID {
            let aspect = CGFloat(still.image.width) / CGFloat(max(still.image.height, 1))
            Image(still.image, scale: 1, label: Text("Still of \(alias) for choosing a region"))
                .resizable()
                .interpolation(.high)
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxWidth: 960, maxHeight: 540, alignment: .topLeading)
                .overlay {
                    GeometryReader { geometry in
                        ZStack(alignment: .topLeading) {
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                        .onChanged { value in
                                            if let dragged = RegionSelectionMath.unitRect(
                                                from: value.startLocation, to: value.location, in: geometry.size) {
                                                region = dragged
                                                problem = nil
                                            }
                                        })
                            if let region {
                                selectionOutline(region, in: geometry.size)
                            }
                        }
                    }
                }
                .overlay(Rectangle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1))
        } else {
            LensPicturePlaceholder(state: .cleared)
        }
    }

    /// Dark and light dashes together, so the outline shows on any content.
    private func selectionOutline(_ region: UnitRect, in size: CGSize) -> some View {
        let rect = CGRect(
            x: region.x * size.width, y: region.y * size.height,
            width: region.width * size.width, height: region.height * size.height)
        return ZStack {
            Rectangle().fill(Color.accentColor.opacity(0.12))
            Rectangle().strokeBorder(Color.black, lineWidth: 2)
            Rectangle().strokeBorder(Color.white, style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
        }
        .frame(width: rect.width, height: rect.height)
        .offset(x: rect.minX, y: rect.minY)
        .allowsHitTesting(false)
    }

    private func commit() {
        guard let region else { return }
        do {
            try service.commitSelection(region: region, label: label)
        } catch let error as LensCaptureError {
            problem = error.message
        } catch {
            problem = LensCaptureError.captureFailed.message
        }
    }
}
