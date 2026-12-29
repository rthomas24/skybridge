import AppKit
import SkybridgeCore
import SwiftUI

/// The icon of each app with a window or tab on show. Looked up and drawn small once, then
/// kept, because the names beside it are redrawn far more often than an icon ever changes.
@MainActor
final class AppIcons {
    static var shared = AppIcons()
    /// The name is part of the key: macOS gives a process number to another app later.
    private struct Key: Hashable { let processID: Int32, name: String }
    private var kept: [Key: NSImage] = [:]
    private let lookUp: (Int32) -> NSImage?
    static let limit = 200

    init(lookUp: @escaping (Int32) -> NSImage? = { NSRunningApplication(processIdentifier: $0)?.icon }) {
        self.lookUp = lookUp
    }

    func icon(processID: Int32, name: String) -> NSImage? {
        let key = Key(processID: processID, name: name)
        if let known = kept[key] { return known }
        guard let found = lookUp(processID) else { return nil }
        let small = Self.small(found)
        if kept.count >= Self.limit { kept = [:] }
        kept[key] = small
        return small
    }

    /// Nothing for a window the person has made private, as with its name.
    func icon(for source: Source, policy: PrivacyPolicy) -> NSImage? {
        guard let binding = source.binding, !policy.isExcluded(source) else { return nil }
        return icon(processID: binding.processID, name: source.appName)
    }

    /// One 64 pixel picture: sharp at 20 points on a Retina display, and cheap to draw.
    private static func small(_ icon: NSImage) -> NSImage {
        let side = 64
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return icon }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: side / 2, height: side / 2))
        image.addRepresentation(bitmap)
        return image
    }
}

/// An app's icon beside its name. Hidden from VoiceOver, which reads the name.
struct AppIcon: View {
    let image: NSImage?
    let size: CGFloat
    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}
