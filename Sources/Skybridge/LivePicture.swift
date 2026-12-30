import AppKit
import SkybridgeCore
import SkybridgeMap
import SwiftUI

/// The newest picture of a window, as large as it fits. A new picture goes straight to its
/// layer: SwiftUI, and with it the rest of the card and the grid, has nothing to lay out.
/// Whatever takes the picture away, such as hiding sources or a purge, empties it at once.
struct LivePicture: NSViewRepresentable {
    let source: Source
    let map: MapModel
    /// Rounded corners with a soft shadow, for a picture that stands by itself.
    var stands = false
    /// Called for each new picture. Only for a card that has to change with it.
    var arrived: (() -> Void)?

    func makeNSView(context: Context) -> LivePictureView { LivePictureView() }

    func updateNSView(_ view: LivePictureView, context: Context) {
        view.stands = stands
        view.arrived = arrived
        view.follow(source, map)
    }

    static func dismantleNSView(_ view: LivePictureView, coordinator: ()) { view.stop() }
}

@MainActor
final class LivePictureView: NSView {
    private let picture = CALayer()
    private var source: Source?
    private weak var map: MapModel?
    /// Goes up when another picture is followed, so an earlier wait ends without effect.
    private var round = 0
    private var shown: Date?
    var arrived: (() -> Void)?
    var stands = false { didSet { if stands != oldValue { needsLayout = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        // Smooth when made much smaller, and nothing fades from one picture to the next.
        picture.minificationFilter = .trilinear
        picture.contentsGravity = .resizeAspect
        let still = ["contents", "bounds", "position", "cornerRadius"].map { ($0, NSNull()) }
        picture.actions = Dictionary(uniqueKeysWithValues: still)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        let layer = CALayer()
        layer.addSublayer(picture)
        return layer
    }

    /// Only a picture: a click belongs to the card under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        picture.cornerRadius = stands ? 12 : 0
        picture.masksToBounds = stands
        layer?.masksToBounds = false
        layer?.shadowPath = stands ? CGPath(roundedRect: bounds, cornerWidth: min(12, bounds.width / 2),
                                            cornerHeight: min(12, bounds.height / 2), transform: nil) : nil
        layer?.shadowColor = .black
        layer?.shadowOpacity = stands && picture.contents != nil ? 0.38 : 0
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: -8)
        CATransaction.commit()
    }

    func follow(_ source: Source, _ map: MapModel) {
        self.source = source
        self.map = map
        look()
    }

    func stop() {
        round += 1
        source = nil
        picture.contents = nil
    }

    private func look() {
        guard let source, let map else { return }
        round += 1
        let round = round
        let frame = withObservationTracking { map.thumbnail(for: source) } onChange: { [weak self] in
            // Called just before the change. Look again right after it.
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.round == round else { return }
                self.look()
            } }
        }
        if (frame == nil) != (picture.contents == nil) { needsLayout = true }
        guard frame == nil || frame?.capturedAt != shown || picture.contents == nil else { return }
        shown = frame?.capturedAt
        picture.contents = frame?.image
        if let frame {
            PerfBench.shared?.drew(frame)
            arrived?()
        }
    }

    /// For a still made off screen, which has no layers.
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let source,
              let image = map?.thumbnail(for: source)?.image else { return }
        let scale = min(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
    }
}
