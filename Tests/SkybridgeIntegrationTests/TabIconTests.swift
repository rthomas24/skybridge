import AppKit
import SkybridgeCore
import Testing
@testable import Skybridge

@MainActor @Suite struct TabIconTests {
    private let window = CGRect(x: 100, y: 50, width: 800, height: 600)
    private let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), blue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
    private let binding = WindowBinding(processID: 5, windowID: 9)

    private func source(_ binding: WindowBinding, title: String? = nil) -> Source {
        var source = Source(callsign: Callsign("SF")!, alias: "", appName: "Browser", bundleID: "test.browser", binding: binding)
        source.windowTitle = title.map { UntrustedText($0) }
        return source
    }
    private func tab(_ index: Int, _ title: String, window: Int = 0, x: CGFloat? = nil, width: CGFloat = 200) -> BrowserTab {
        BrowserTab(processID: 5, appName: "Browser", window: window, index: index, title: title, isSelected: index == 0,
                   place: CGRect(x: x ?? 80 + CGFloat(index) * 200, y: 0, width: width, height: 41))
    }
    /// A window whose tabs are gray with one solid square each, where Chrome draws the icon.
    private func picture(_ colors: [NSColor?], scale: CGFloat = 1) -> CGImage {
        let size = CGSize(width: window.width * scale, height: window.height * scale)
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        for (i, color) in colors.enumerated() {
            guard let color else { continue }
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: (100 + CGFloat(i) * 200) * scale, y: size.height - 28 * scale, width: 16 * scale, height: 16 * scale))
        }
        return context.makeImage()!
    }
    private func color(_ image: NSImage?) -> [Int]? {
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cg, in: CGRect(x: -8, y: -8, width: 16, height: 16))
        let bytes = context.data!.bindMemory(to: UInt8.self, capacity: 4)
        return (0..<3).map { Int((Double(bytes[$0]) / 255 * 4).rounded()) }
    }
    private func look(_ icons: TabIcons, _ tabs: [BrowserTab], after: [BrowserTab]? = nil, allowed: Bool = true,
                      taken: @escaping () -> Void = {}, _ image: CGImage?) async {
        await icons.look(tabs: tabs, strips: [BrowserStrip(processID: 5, window: 0, frame: window)],
                         sources: allowed ? [source(binding)] : [],
                         windows: [StackNeighbor(binding: binding, frame: window)],
                         picture: { _ in taken(); return image }, reread: { after ?? tabs })
    }

    @Test func theIconIsCutWithoutTheTabsColor() throws {
        for scale in [1.0, 2.0] {
            let image = picture([.systemRed, nil], scale: scale)
            let rect = try #require(TabIconCrop.rect(tab: tab(0, "A").place!, window: window.size,
                                                     image: CGSize(width: image.width, height: image.height)))
            #expect(rect == CGRect(x: 98 * scale, y: 10 * scale, width: 20 * scale, height: 20 * scale))
            #expect(try #require(TabIconCrop.cut(image, rect)).width == Int(16 * scale))
            let empty = try #require(TabIconCrop.rect(tab: tab(1, "B").place!, window: window.size,
                                                      image: CGSize(width: image.width, height: image.height)))
            #expect(TabIconCrop.cut(image, empty) == nil)
        }
    }

    @Test func aLayoutThatIsNotKnownGivesNothing() {
        let size = CGSize(width: 800, height: 600)
        #expect(TabIconCrop.rect(tab: CGRect(x: 80, y: 0, width: 50, height: 41), window: size, image: size) == nil)
        #expect(TabIconCrop.rect(tab: CGRect(x: 700, y: 0, width: 200, height: 41), window: size, image: size) == nil)
        #expect(TabIconCrop.rect(tab: tab(0, "A").place!, window: size, image: CGSize(width: 800, height: 500)) == nil)
        #expect(!TabIconCrop.isRow([CGRect(x: 0, y: 40, width: 200, height: 36), CGRect(x: 0, y: 80, width: 200, height: 36)]))
    }

    @Test func eachTabGetsItsOwnIconAndKeepsItWhenItMoves() async {
        let icons = TabIcons(now: { 0 })
        await look(icons, [tab(0, "Red"), tab(1, "Blue")], picture([red, blue]))
        #expect(color(icons.icon(for: tab(0, "Red"))) == [4, 0, 0])
        #expect(color(icons.icon(for: tab(1, "Blue"))) == [0, 0, 4])
        // A page that changed waits for a new picture rather than wear the old site's icon.
        #expect(icons.icon(for: tab(0, "Other")) == nil)
        await look(icons, [tab(0, "Blue"), tab(1, "Red")], nil)
        #expect(color(icons.icon(for: tab(1, "Red"))) == [4, 0, 0] && color(icons.icon(for: tab(0, "Blue"))) == [0, 0, 4])
    }

    @Test func picturesAreTakenOnlyWhenSomethingChanged() async {
        var time = 0.0, taken = 0
        let icons = TabIcons(now: { time })
        let tabs = [tab(0, "Red")]
        for _ in 0..<30 { await look(icons, tabs, taken: { taken += 1 }, picture([red])); time += 1 }
        // Once at first and once more for an icon that loads late.
        #expect(taken == 2)
        await look(icons, [tab(0, "News")], taken: { taken += 1 }, picture([red]))
        #expect(taken == 3)
    }

    @Test func tabsThatMovedDuringThePictureAreNotMixedUp() async {
        let icons = TabIcons(now: { 0 })
        await look(icons, [tab(0, "Red"), tab(1, "Blue")], after: [tab(0, "Blue"), tab(1, "Red")], picture([red, blue]))
        #expect(icons.icon(for: tab(0, "Red")) == nil && icons.icon(for: tab(1, "Blue")) == nil)
    }

    @Test func anOutOfDatePictureKeepsTheIconsAndIsTakenAgain() async {
        var time = 0.0, taken = 0
        let icons = TabIcons(now: { time })
        await look(icons, [tab(0, "Red")], picture([red]))
        let old = CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()
        for _ in 0..<3 {
            time += TabIcons.settle
            await look(icons, [tab(0, "Red")], taken: { taken += 1 }, old)
            #expect(icons.icon(for: tab(0, "Red")) != nil)
        }
        #expect(taken == 3)
    }

    @Test func aTitleWithTheAppsNameAddedStillMatches() {
        #expect(LiveSiloSystem.same("News - Google Chrome", "News") && LiveSiloSystem.same("News", "News"))
        #expect(!LiveSiloSystem.same("Newsroom - Google Chrome", "News") && !LiveSiloSystem.same("Mail", ""))
        #expect(!LiveSiloSystem.same(nil, "News"))
    }

    @Test func aWindowThatMayNotBeShownGivesNoIcons() async {
        let icons = TabIcons(now: { 0 })
        var taken = 0
        await look(icons, [tab(0, "Red")], allowed: false, taken: { taken += 1 }, picture([red]))
        #expect(taken == 0 && icons.icon(for: tab(0, "Red")) == nil)
        await look(icons, [tab(0, "Red")], picture([red]))
        #expect(icons.icon(for: tab(0, "Red")) != nil)
        await look(icons, [tab(0, "Red")], allowed: false, picture([red]))
        #expect(icons.icon(for: tab(0, "Red")) == nil)
        await look(icons, [tab(0, "Red")], picture([red]))
        icons.clear()
        #expect(icons.icon(for: tab(0, "Red")) == nil)
    }

    @Test func twoWindowsInOnePlaceAreToldApartByTitleOrNotAtAll() {
        let other = WindowBinding(processID: 5, windowID: 10)
        let windows = [StackNeighbor(binding: binding, frame: window), StackNeighbor(binding: other, frame: window)]
        let strip = BrowserStrip(processID: 5, window: 0, frame: window)
        let both = [source(binding, title: "Mail - Browser"), source(other, title: "News - Browser")]
        #expect(TabIcons.match(strip, selected: "News", sources: both, windows: windows)?.binding == other)
        #expect(TabIcons.match(strip, selected: "Video", sources: both, windows: windows) == nil)
        // Only one of them may be shown: the strip could still be the other one's.
        #expect(TabIcons.match(strip, selected: "News", sources: [both[0]], windows: windows) == nil)
        #expect(TabIcons.match(strip, selected: nil, sources: both, windows: windows) == nil)
    }
}
