import SkybridgeCore
import SwiftUI

/// One source on the Map. Names first: callsign, alias, app, then the state in words.
///
/// The upper part of the tile is one large Skybridge button that issues `go <callsign>`.
/// A thumbnail inside it is only a picture: a click on it is a click on the Skybridge
/// tile, is never forwarded to the other app, and nothing shown in the picture or in a
/// window title can become a command.
struct SourceTileView: View {
    let model: MapModel
    let store: WorkspaceStore
    let source: Source
    @State private var isEditing = false
    @State private var draftAlias = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await model.activate(source.callsign) }
            } label: {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    summary(now: context.date)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                "Go to \(source.callsign.spoken), \(store.privacy.displayName(for: source)), \(source.appName)")

            controls
        }
        .padding(10)
        .frame(width: MapStyle.tileSize.width, height: MapStyle.tileSize.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.45)))
    }

    @ViewBuilder
    private func summary(now: Date) -> some View {
        let line = model.stateLine(for: source, now: now)
        let frame = model.thumbnail(for: source)
        let freshness = model.freshness(for: source, now: now)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                MapCallsignBadge(callsign: source.callsign)
                Text(store.privacy.displayName(for: source))
                    .font(MapStyle.alias).lineLimit(1)
            }
            Text(source.appName).font(MapStyle.body).foregroundStyle(.secondary).lineLimit(1)
            if let title = model.visibleTitle(of: source) {
                // From the app, not from Skybridge: quoted, italic and marked as such.
                Text("Title from app: “\(title)”")
                    .font(MapStyle.body.italic())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel("Window title reported by the app: \(title)")
            }
            Label(line.text, systemImage: line.symbolName)
                .font(MapStyle.label)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            // The picture area is always reserved, so allowing or revoking pixels never
            // changes the size of a tile or moves its neighbours.
            ZStack {
                if let frame {
                    Image(decorative: frame.image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .opacity(freshness.isPaused ? 0.45 : 1)
                    if freshness.isPaused {
                        Text("PAUSED · OLD PICTURE")
                            .font(MapStyle.label)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color(nsColor: .windowBackgroundColor))
                            .overlay(Rectangle().strokeBorder(Color.primary))
                    }
                } else {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color.primary.opacity(0.25),
                                      style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    Text("No picture").font(MapStyle.body).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: MapStyle.thumbnailHeight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var isExcluded: Bool { store.privacy.isExcluded(source) }

    private var controls: some View {
        HStack(spacing: 6) {
            if isExcluded {
                Text("Never captured").font(MapStyle.body).foregroundStyle(.secondary)
            } else if source.pixelConsent == .pixelsAllowed,
                      model.capture.mode == .fullMap || model.capture.hasPicked(source) {
                Button("Revoke pixels") { model.revokePixels(for: source.id) }
                    .buttonStyle(MapButtonStyle())
            } else if model.capture.mode == .curated {
                // Opens the system picker. The window chosen there is the one shared.
                Button("Pick to show…") { Task { await model.pickWindow() } }
                    .buttonStyle(MapButtonStyle())
            } else {
                Button("Allow pixels") { model.allowPixels(for: source.id) }
                    .buttonStyle(MapButtonStyle())
                    .disabled(source.binding == nil)
            }
            Spacer(minLength: 0)
            Button("Edit…") {
                draftAlias = source.alias
                isEditing = true
            }
            .buttonStyle(MapButtonStyle())
            .popover(isPresented: $isEditing, arrowEdge: .bottom) { editor }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(source.callsign.rawValue) · \(source.appName)").font(MapStyle.label)

            Text("Name").font(MapStyle.label)
            HStack(spacing: 8) {
                TextField("Name shown on the Map", text: $draftAlias)
                    .textFieldStyle(.roundedBorder).font(MapStyle.body).frame(width: 200)
                    .onSubmit { model.setAlias(draftAlias, for: source.id) }
                Button("Save name") { model.setAlias(draftAlias, for: source.id) }
                    .buttonStyle(MapButtonStyle())
            }

            Text("Tasks").font(MapStyle.label)
            let tasks = store.tasks.filter(\.isConfirmed)
            if tasks.isEmpty {
                Text("No tasks yet.").font(MapStyle.body).foregroundStyle(.secondary)
            }
            ForEach(tasks) { task in
                Toggle(isOn: Binding(
                    get: { store.task(task.id)?.sourceIDs.contains(source.id) ?? false },
                    set: { model.setMembership(of: source.id, in: task.id, isMember: $0) }
                )) {
                    Text("\(task.callsign.rawValue) · \(task.name)").font(MapStyle.body)
                }
                .toggleStyle(.checkbox)
            }

            Divider()
            HStack(spacing: 8) {
                if source.pixelConsent == .pixelsAllowed {
                    Button("Revoke pixels") { model.revokePixels(for: source.id) }
                        .buttonStyle(MapButtonStyle())
                }
                Button("Remove from Map") {
                    isEditing = false
                    model.removeSource(source.id)
                }
                .buttonStyle(MapButtonStyle())
            }
            Text("Removing never closes the window. Its callsign is retired, not reused.")
                .font(MapStyle.body).foregroundStyle(.secondary)
                .frame(width: 300, alignment: .leading)
        }
        .padding(14)
    }
}
