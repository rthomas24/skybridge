import CoreGraphics
import Foundation
import SkybridgeCore

/// A size in whole pixels.
public struct PixelSize: Hashable, Sendable {
    public var width: Int
    public var height: Int
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Turning a `UnitRect` (0…1, origin top-left) into pixels, and cutting the crop out.
public enum RegionCropping {
    /// The pixel rectangle a region covers, origin top-left, grown outward to whole pixels
    /// and clamped to the image. Nil for an invalid or non-finite region or an empty image.
    static func pixelRect(for region: UnitRect, in size: PixelSize) -> CGRect? {
        guard size.width > 0, size.height > 0 else { return nil }
        let values = [region.x, region.y, region.width, region.height]
        guard values.allSatisfy(\.isFinite), region.isValid else { return nil }

        // 0.1 * 10 must be 1, not 1.0000000000000002 rounded up to 2.
        func snap(_ value: Double) -> Double {
            let rounded = value.rounded()
            return abs(value - rounded) < 1e-6 ? rounded : value
        }
        let width = Double(size.width), height = Double(size.height)
        let x0 = max(0, Int(snap(region.x * width).rounded(.down)))
        let y0 = max(0, Int(snap(region.y * height).rounded(.down)))
        let x1 = min(size.width, Int(snap((region.x + region.width) * width).rounded(.up)))
        let y1 = min(size.height, Int(snap((region.y + region.height) * height).rounded(.up)))
        guard x1 > x0, y1 > y0 else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Copies the region's pixels into a new bitmap.
    ///
    /// `CGImage.cropping(to:)` alone is not enough: its result keeps the whole parent
    /// image alive. Drawing into a fresh context means the returned image owns only the
    /// crop, so the full frame can be released.
    public static func crop(_ image: CGImage, to region: UnitRect) -> CGImage? {
        let size = PixelSize(width: image.width, height: image.height)
        guard let rect = pixelRect(for: region, in: size) else { return nil }
        return autoreleasepool { () -> CGImage? in
            guard let view = image.cropping(to: rect) else { return nil }
            let width = Int(rect.width), height = Int(rect.height)
            var space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            if let original = image.colorSpace, original.model == .rgb, original.supportsOutput {
                space = original
            }
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.interpolationQuality = .none
            context.draw(view, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }
    }
}

/// The drag that selects a region over a still.
public enum RegionSelectionMath {
    /// Drags shorter than this on either axis are treated as a stray click.
    static let minimumDragPoints: CGFloat = 6

    /// The unit rectangle between two points of a drag over a picture drawn at `size`,
    /// clamped to the picture. Nil when the picture has no size or the drag is too small.
    public static func unitRect(from start: CGPoint, to end: CGPoint, in size: CGSize) -> UnitRect? {
        guard size.width > 0, size.height > 0,
              [start.x, start.y, end.x, end.y].allSatisfy(\.isFinite) else { return nil }
        func clamp(_ value: CGFloat, _ limit: CGFloat) -> CGFloat { min(max(value, 0), limit) }
        let x0 = clamp(min(start.x, end.x), size.width)
        let x1 = clamp(max(start.x, end.x), size.width)
        let y0 = clamp(min(start.y, end.y), size.height)
        let y1 = clamp(max(start.y, end.y), size.height)
        guard x1 - x0 >= minimumDragPoints, y1 - y0 >= minimumDragPoints else { return nil }
        let rect = UnitRect(
            x: Double(x0 / size.width), y: Double(y0 / size.height),
            width: Double((x1 - x0) / size.width), height: Double((y1 - y0) / size.height))
        return rect.isValid ? rect : nil
    }
}

/// Whether a recapture can still be laid over the region of the cited snapshot.
enum AnchorVerdict: Equatable {
    /// The window frame has the same pixel size as when the snapshot was taken.
    case matches
    /// The frame's size changed: the same unit region now covers different content.
    case geometryChanged(from: PixelSize, to: PixelSize)
    /// The size at capture is not known (it is not saved between launches).
    case unknownReference
}

/// The only anchor evidence Skybridge has is the pixel size of the captured frame. Any
/// difference counts as changed: wrongly saying "anchor lost" costs a reselection, while
/// wrongly keeping the label would attach it to other content.
///
/// This cannot see a scroll, a tab switch or a zoom inside a window whose size stayed the
/// same. That is why a recapture is never applied on its own: the user compares it with
/// the cited snapshot and chooses.
enum AnchorCheck {
    static func evaluate(reference: PixelSize?, current: PixelSize) -> AnchorVerdict {
        guard let reference else { return .unknownReference }
        return reference == current ? .matches : .geometryChanged(from: reference, to: current)
    }
}

/// How large an excerpt is drawn. A proposal, not a measured rule.
///
/// The crop's natural size is its pixel size divided by the display's backing scale, which
/// is the size the content had in its own window. The excerpt is
/// - never drawn smaller than that (a lens must not make text harder to read than the
///   source did; if it is wider than the card, it scrolls sideways instead of shrinking);
/// - enlarged to fill the card's width, up to 2× natural size side by side and 4× when
///   enlarged, so a short figure such as "240 seats" is shown large.
enum LensSizing {
    static let maxMagnification: CGFloat = 2
    static let maxEnlargedMagnification: CGFloat = 4

    struct Layout: Equatable {
        var size: CGSize
        var magnification: CGFloat
        /// True when the picture is wider than the space and must scroll sideways.
        var scrollsHorizontally: Bool
    }

    static func layout(
        pixelSize: PixelSize, backingScale: CGFloat, availableWidth: CGFloat, enlarged: Bool
    ) -> Layout {
        let scale = backingScale.isFinite && backingScale > 0 ? backingScale : 1
        let natural = CGSize(
            width: CGFloat(max(pixelSize.width, 1)) / scale,
            height: CGFloat(max(pixelSize.height, 1)) / scale)
        let limit = enlarged ? maxEnlargedMagnification : maxMagnification
        let fit = availableWidth.isFinite && availableWidth > 0 ? availableWidth / natural.width : 1
        let magnification = min(max(fit, 1), limit)
        let size = CGSize(width: natural.width * magnification, height: natural.height * magnification)
        return Layout(
            size: size, magnification: magnification,
            scrollsHorizontally: availableWidth.isFinite && size.width > availableWidth + 0.5)
    }
}
