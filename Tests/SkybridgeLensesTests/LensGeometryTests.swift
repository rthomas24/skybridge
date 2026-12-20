import CoreGraphics
import Foundation
import SkybridgeCore
import Testing
@testable import SkybridgeLenses

@Suite struct RegionCroppingTests {
    let ten = PixelSize(width: 10, height: 10)

    @Test func wholeWindowAndExactRegions() {
        #expect(RegionCropping.pixelRect(for: .full, in: ten) == CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(RegionCropping.pixelRect(for: UnitRect(x: 0.1, y: 0.2, width: 0.5, height: 0.5), in: ten)
            == CGRect(x: 1, y: 2, width: 5, height: 5))
        // 0.1 + 0.2 and 0.7 * 10 are not exact in floating point; the result still is.
        #expect(RegionCropping.pixelRect(for: UnitRect(x: 0.1, y: 0.1, width: 0.2, height: 0.6), in: ten)
            == CGRect(x: 1, y: 1, width: 2, height: 6))
    }

    @Test func partialPixelsGrowOutwardAndStayInside() {
        #expect(RegionCropping.pixelRect(for: UnitRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), in: ten)
            == CGRect(x: 2, y: 2, width: 6, height: 6))
        #expect(RegionCropping.pixelRect(for: UnitRect(x: 0.9, y: 0.95, width: 0.1, height: 0.05), in: ten)
            == CGRect(x: 9, y: 9, width: 1, height: 1))
        // A sliver still yields at least one pixel.
        #expect(RegionCropping.pixelRect(for: UnitRect(x: 0.5, y: 0.5, width: 0.0001, height: 0.0001), in: ten)
            == CGRect(x: 5, y: 5, width: 1, height: 1))
        // The tolerance in `UnitRect.isValid` must not produce pixels outside the image.
        let rect = RegionCropping.pixelRect(
            for: UnitRect(x: 0.5, y: 0.5, width: 0.5000005, height: 0.5000005), in: ten)
        #expect(rect == CGRect(x: 5, y: 5, width: 5, height: 5))
    }

    @Test func invalidRegionsAreRefused() {
        let invalid = [
            UnitRect(x: 0, y: 0, width: 0, height: 1), UnitRect(x: 0, y: 0, width: 1, height: 0),
            UnitRect(x: -0.1, y: 0, width: 0.5, height: 0.5), UnitRect(x: 0, y: -0.1, width: 0.5, height: 0.5),
            UnitRect(x: 0.6, y: 0, width: 0.5, height: 0.5), UnitRect(x: 0, y: 0.6, width: 0.5, height: 0.5),
            UnitRect(x: 0, y: 0, width: -0.5, height: 0.5), UnitRect(x: 2, y: 2, width: 1, height: 1),
            UnitRect(x: .nan, y: 0, width: 0.5, height: 0.5), UnitRect(x: 0, y: 0, width: .infinity, height: 0.5),
            UnitRect(x: 0, y: 0, width: 0.5, height: .nan),
        ]
        for region in invalid {
            #expect(RegionCropping.pixelRect(for: region, in: ten) == nil, "\(region)")
            #expect(RegionCropping.crop(SyntheticImage.make(width: 10, height: 10), to: region) == nil)
        }
        #expect(RegionCropping.pixelRect(for: .full, in: PixelSize(width: 0, height: 10)) == nil)
        #expect(RegionCropping.pixelRect(for: .full, in: PixelSize(width: 10, height: 0)) == nil)
    }

    @Test func cropHoldsTheSelectedPixelsWithTopLeftOrigin() throws {
        let image = SyntheticImage.make(width: 100, height: 80)
        let crop = try #require(RegionCropping.crop(image, to: UnitRect(x: 0.2, y: 0.25, width: 0.3, height: 0.5)))
        #expect(crop.width == 30)
        #expect(crop.height == 40)
        let topLeft = SyntheticImage.pixel(crop, x: 0, y: 0)
        #expect(topLeft.r == 20 && topLeft.g == 20)
        let bottomRight = SyntheticImage.pixel(crop, x: 29, y: 39)
        #expect(bottomRight.r == 49 && bottomRight.g == 59)
    }

    @Test func cropDoesNotKeepTheFullFrameAlive() throws {
        let counter = ReleaseCounter()
        var crop: CGImage?
        autoreleasepool {
            let frame = SyntheticImage.make(width: 100, height: 80, counter: counter)
            crop = RegionCropping.crop(frame, to: UnitRect(x: 0, y: 0, width: 0.1, height: 0.1))
        }
        #expect(crop?.width == 10)
        #expect(counter.released == 1)
    }
}

@Suite struct RegionSelectionMathTests {
    let size = CGSize(width: 400, height: 200)

    @Test func dragInAnyDirectionGivesTheSameRegion() {
        let expected = UnitRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        #expect(RegionSelectionMath.unitRect(from: CGPoint(x: 100, y: 50), to: CGPoint(x: 300, y: 150), in: size) == expected)
        #expect(RegionSelectionMath.unitRect(from: CGPoint(x: 300, y: 150), to: CGPoint(x: 100, y: 50), in: size) == expected)
        #expect(RegionSelectionMath.unitRect(from: CGPoint(x: 100, y: 150), to: CGPoint(x: 300, y: 50), in: size) == expected)
    }

    @Test func dragsPastTheEdgeAreClampedToThePicture() throws {
        let region = try #require(RegionSelectionMath.unitRect(
            from: CGPoint(x: -50, y: -20), to: CGPoint(x: 900, y: 100), in: size))
        #expect(region == UnitRect(x: 0, y: 0, width: 1, height: 0.5))
        #expect(region.isValid)
    }

    @Test func strayClicksAndEmptyPicturesSelectNothing() {
        #expect(RegionSelectionMath.unitRect(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 12, y: 90), in: size) == nil)
        #expect(RegionSelectionMath.unitRect(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 90, y: 12), in: size) == nil)
        #expect(RegionSelectionMath.unitRect(from: CGPoint(x: 500, y: 300), to: CGPoint(x: 900, y: 900), in: size) == nil)
        #expect(RegionSelectionMath.unitRect(from: .zero, to: CGPoint(x: 50, y: 50), in: .zero) == nil)
        #expect(RegionSelectionMath.unitRect(from: CGPoint(x: CGFloat.nan, y: 0), to: CGPoint(x: 50, y: 50), in: size) == nil)
    }
}

@Suite struct AnchorAndSizingTests {
    @Test func anchorNeedsTheSameFrameSize() {
        let reference = PixelSize(width: 1600, height: 1200)
        #expect(AnchorCheck.evaluate(reference: reference, current: reference) == .matches)
        let resized = PixelSize(width: 1600, height: 1000)
        #expect(AnchorCheck.evaluate(reference: reference, current: resized)
            == .geometryChanged(from: reference, to: resized))
        #expect(AnchorCheck.evaluate(reference: reference, current: PixelSize(width: 1601, height: 1200)) != .matches)
        #expect(AnchorCheck.evaluate(reference: nil, current: reference) == .unknownReference)
    }

    @Test func excerptsAreNeverDrawnSmallerThanTheSource() {
        // 1200 px at 2× is 600 pt wide; in a 400 pt card it keeps its size and scrolls.
        let wide = LensSizing.layout(
            pixelSize: PixelSize(width: 1200, height: 200), backingScale: 2, availableWidth: 400, enlarged: false)
        #expect(wide.size == CGSize(width: 600, height: 100))
        #expect(wide.magnification == 1)
        #expect(wide.scrollsHorizontally)
    }

    @Test func shortExcerptsAreEnlargedUpToTheLimit() {
        let small = PixelSize(width: 200, height: 60)  // 100 × 30 pt at 2×
        let sideBySide = LensSizing.layout(pixelSize: small, backingScale: 2, availableWidth: 400, enlarged: false)
        #expect(sideBySide.size == CGSize(width: 200, height: 60))
        #expect(!sideBySide.scrollsHorizontally)
        let enlarged = LensSizing.layout(pixelSize: small, backingScale: 2, availableWidth: 1000, enlarged: true)
        #expect(enlarged.size == CGSize(width: 400, height: 120))
        let fitted = LensSizing.layout(pixelSize: small, backingScale: 2, availableWidth: 150, enlarged: false)
        #expect(fitted.size == CGSize(width: 150, height: 45))
        // Nonsense inputs fall back to natural size rather than zero or infinity.
        let odd = LensSizing.layout(pixelSize: small, backingScale: 0, availableWidth: .infinity, enlarged: false)
        #expect(odd.size == CGSize(width: 200, height: 60))
    }
}
