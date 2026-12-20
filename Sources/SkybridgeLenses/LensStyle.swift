import SkybridgeCore
import SwiftUI

/// Sizes used throughout. Nothing Skybridge labels is drawn below 13 pt.
enum LensFont {
    static let label = Font.system(size: 13)
    static let labelStrong = Font.system(size: 13, weight: .semibold)
    static let heading = Font.system(size: 13, weight: .bold)
    static let title = Font.system(size: 16, weight: .semibold)
    static let locator = Font.system(size: 15, weight: .medium)
    /// Text read from a source is set in a different face so it cannot pass for chrome.
    static let untrusted = Font.system(size: 14, design: .serif).italic()
}

/// Large, labelled, bordered targets. Every state they show is in the label's words.
struct LensButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .medium))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.primary.opacity(prominent ? 0.14 : 0.06)))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(Color.primary.opacity(prominent ? 0.6 : 0.3), lineWidth: prominent ? 1.5 : 1))
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
            .contentShape(Rectangle())
    }
}

struct LensCallsignBadge: View {
    let callsign: Callsign

    var body: some View {
        Text(callsign.rawValue)
            .font(.system(size: 14, weight: .bold, design: .monospaced))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .accessibilityLabel("Callsign \(callsign.spoken)")
    }
}

/// What Skybridge can say about where a source is, in words.
enum LensAvailabilityText {
    static func describe(_ availability: SourceAvailability) -> String {
        switch availability {
        case .available: return "Window on screen"
        case .notOnScreen: return "Window not on screen (covered, or on another Space or display)"
        case .paused: return "Window minimised; capture paused"
        case .nameOnly: return "Name only; pixels not shared"
        case .excluded: return "Excluded; never captured"
        case .disconnected: return "Window gone; reconnect it on the Map"
        case .unavailable: return "Cannot be shown"
        }
    }
}

/// The freshness line of a lens. It re-reads the clock every second so the age in words
/// stays true, and it always says its state in text; the symbol and tint only repeat it.
struct LensFreshnessLine: View {
    let excerpt: Excerpt
    let availability: SourceAvailability?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let effective = LensFreshnessRules.evaluate(
                stored: excerpt.freshness, capturedAt: excerpt.capturedAt,
                availability: availability, now: context.date)
            let text = LensFreshnessText.describe(
                effective: effective, capturedAt: excerpt.capturedAt, availability: availability,
                now: context.date)
            VStack(alignment: .leading, spacing: 3) {
                Label(text.headline, systemImage: symbol(text.kind))
                    .font(text.kind == .snapshot ? LensFont.label : LensFont.labelStrong)
                if let detail = text.detail {
                    Text(detail).font(LensFont.label).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(text.kind == .snapshot ? 0 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if text.kind != .snapshot {
                    RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.16))
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.primary.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func symbol(_ kind: LensFreshnessText.Kind) -> String {
        switch kind {
        case .snapshot: return "camera"
        case .stale: return "exclamationmark.triangle"
        case .anchorLost: return "questionmark.square.dashed"
        }
    }
}

/// An excerpt picture. It comes from a source, so it is inert: it takes no clicks, holds no
/// controls and is framed apart from Skybridge's labels.
struct LensPicture: View {
    let picture: LensImageStore.Picture
    let alias: String
    let availableWidth: CGFloat
    let enlarged: Bool

    var body: some View {
        let layout = LensSizing.layout(
            pixelSize: picture.pixelSize, backingScale: picture.backingScale,
            availableWidth: availableWidth, enlarged: enlarged)
        let image = Image(picture.image, scale: 1, label: Text("Excerpt picture from \(alias)"))
            .resizable()
            .interpolation(.high)
            .frame(width: layout.size.width, height: layout.size.height)
            .allowsHitTesting(false)
        Group {
            if layout.scrollsHorizontally {
                ScrollView(.horizontal) { image }
                    .frame(width: availableWidth, height: layout.size.height + 14)
            } else {
                image
            }
        }
        .overlay(Rectangle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1))
    }
}

/// The box drawn where a picture would be, saying in words why there is none.
struct LensPicturePlaceholder: View {
    let state: LensPictureState

    var body: some View {
        Label(text, systemImage: symbol)
            .font(LensFont.labelStrong)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.primary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
    }

    private var text: String {
        switch state {
        case .picture: return ""
        case .sourcesHidden: return "Sources hidden — picture not drawn"
        case .pixelsNotAllowed: return "Pixels are not allowed for this source — labels only"
        case .cleared: return "Picture cleared — recapture to see it again"
        }
    }

    private var symbol: String {
        switch state {
        case .picture, .cleared: return "photo.badge.exclamationmark"
        case .sourcesHidden: return "eye.slash"
        case .pixelsNotAllowed: return "hand.raised"
        }
    }
}

/// Keeps saved freshness in step with the rules while a lens view is on screen.
struct FreshnessKeeper: ViewModifier {
    let store: WorkspaceStore
    let service: LensCaptureService?

    func body(content: Content) -> some View {
        content
            .task {
                while !Task.isCancelled {
                    service?.refreshFreshness(now: Date())
                    try? await Task.sleep(for: .seconds(5))
                }
            }
            .onChange(of: store.sources) {
                service?.refreshFreshness(now: Date())
            }
    }
}

/// The parts of a lens that every lens view shows the same way: who, where, the picture,
/// any text read from it, and how fresh it is. No controls.
struct LensFacts: View {
    let store: WorkspaceStore
    let service: LensCaptureService?
    let excerpt: Excerpt
    let source: Source?
    let availableWidth: CGFloat
    let enlarged: Bool

    var body: some View {
        let alias = source.map(store.privacy.displayName(for:)) ?? "Source removed"
        let line = LensLocatorText.describe(
            locator: excerpt.locator, alias: alias,
            capturedAtText: LensFreshnessText.timeText(excerpt.capturedAt, now: Date()))
        let picture = service?.images.picture(for: excerpt.id)
        let state = LensPictureState.evaluate(
            source: source, hasImage: picture != nil, sourcesHidden: store.sourcesHidden,
            policy: store.privacy)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let source { LensCallsignBadge(callsign: source.callsign) }
                Text(alias).font(LensFont.title).lineLimit(2)
                if let source {
                    Text(source.appName).font(LensFont.label).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                if line.isUserLabel {
                    Text(line.text).font(LensFont.locator)
                    Text("Label typed by the user · \(LensLocatorText.regionDescription(excerpt.locator.region))")
                        .font(LensFont.label).foregroundStyle(.secondary)
                } else {
                    Text(line.text).font(LensFont.locator)
                    Text("No label typed. Skybridge does not read page, row or cell.")
                        .font(LensFont.label).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            if state == .picture, let picture {
                LensPicture(picture: picture, alias: alias, availableWidth: availableWidth, enlarged: enlarged)
            } else {
                LensPicturePlaceholder(state: state)
            }

            if let text = excerpt.text, !text.isEmpty, state != .pixelsNotAllowed, !store.sourcesHidden {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TEXT READ FROM THE PICTURE · MAY BE MISREAD · CHECK THE PICTURE")
                        .font(LensFont.heading)
                    Text(text.displayText)
                        .font(LensFont.untrusted)
                        .fixedSize(horizontal: false, vertical: true)
                        .allowsHitTesting(false)
                }
                .padding(8)
                .overlay(Rectangle().strokeBorder(Color.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [2, 3])))
            }

            LensFreshnessLine(excerpt: excerpt, availability: source?.availability)
        }
    }
}
