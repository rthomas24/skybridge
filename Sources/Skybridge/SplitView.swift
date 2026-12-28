import AppKit
import SkybridgeCore
import SwiftUI

/// A card on its way from the switcher to the stage.
struct SiloDrag {
    let window: WindowBinding
    let title: String
    let icon: NSImage?
    let picture: CGImage?
    /// In Accessibility coordinates, like the stage.
    var pointer: CGPoint
    var drop: SplitDrop?
    var replaced: String?
}

/// What the switcher needs to split the stage. The Stack beside other apps has none.
@MainActor
struct SplitControls {
    /// The windows of the split, on show or waiting behind a window opened alone.
    let members: Set<SourceID>
    let showing: Bool
    /// The workspace that already holds exactly these windows.
    let saved: String?
    let notice: String?
    let canAdd: Bool
    /// True while the pointer is over the stage rather than the switcher.
    let carry: (Source) -> Bool
    let drop: (Source) -> Void
    let cancel: () -> Void
    /// The same for a browser tab, which gets a window of its own first.
    let carryTab: (BrowserTab) -> Bool
    let dropTab: (BrowserTab) -> Void
    let addTab: (BrowserTab) -> Void
    let add: (Source) -> Void
    let takeOut: (Source) -> Void
    let save: () -> Void
}

/// One slim row in the switcher, only while a split is on show, so it covers no window.
struct SplitRow: View {
    let controls: SplitControls

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if controls.showing {
                if let saved = controls.saved {
                    Label { Text(verbatim: "Saved as " + saved) } icon: { Image(systemName: "checkmark") }
                        .foregroundStyle(.secondary).lineLimit(1).frame(height: 26)
                } else {
                    Button(action: controls.save) {
                        Label("Save as workspace", systemImage: "plus")
                            .padding(.horizontal, 10).frame(height: 26)
                            .background(.white.opacity(0.14), in: Capsule()).contentShape(Capsule())
                    }
                    .help("Keep these windows together as a workspace")
                }
            }
            if let notice = controls.notice {
                Text(verbatim: notice).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.bottom, controls.showing || controls.notice != nil ? 8 : 0)
    }
}

/// Drawn over the windows during a drag: where the card would land, and the card itself.
struct SplitDropView: View {
    let silo: Silo
    /// The upper left of this display, in Accessibility coordinates.
    let origin: CGPoint
    private static let card = CGSize(width: 190, height: 130)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let drag = silo.drag {
                let accent = DesktopBackdrop.currentAccent
                if let drop = drag.drop {
                    let box = drop.region.offsetBy(dx: -origin.x, dy: -origin.y)
                    let edge = RoundedRectangle(cornerRadius: 14)
                    edge.fill(accent.opacity(0.28))
                        .overlay(edge.strokeBorder(accent, lineWidth: 3))
                        .overlay(alignment: .bottom) {
                            if let replaced = drag.replaced {
                                Text(verbatim: "Replaces " + replaced).font(.headline).lineLimit(1)
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(.black.opacity(0.7), in: Capsule()).padding(16)
                            }
                        }
                        .frame(width: box.width, height: box.height)
                        .offset(x: box.minX, y: box.minY)
                        .animation(reduceMotion ? nil : .spring(duration: 0.22, bounce: 0.05), value: box)
                }
                card(drag)
                    .offset(x: drag.pointer.x - origin.x - Self.card.width / 2, y: drag.pointer.y - origin.y - Self.card.height / 2)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .accessibilityHidden(true)
    }

    private func card(_ drag: SiloDrag) -> some View {
        let edge = RoundedRectangle(cornerRadius: 13)
        return VStack(spacing: 0) {
            Group {
                if let picture = drag.picture {
                    Image(decorative: picture, scale: 1).resizable().scaledToFit()
                } else {
                    AppIcon(image: drag.icon, size: 48)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 6) {
                AppIcon(image: drag.icon, size: 16)
                Text(verbatim: drag.title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).frame(height: 24).background(.black.opacity(0.5))
        }
        .frame(width: Self.card.width, height: Self.card.height)
        .background(.black.opacity(0.75)).clipShape(edge)
        .overlay(edge.strokeBorder(.white.opacity(0.9)))
        .shadow(color: .black.opacity(0.5), radius: 18, y: 10)
    }
}
