import AppKit
import Testing
import KeelCore
@testable import KeelUI

/// A page, a pane or the veil behind a sheet is a colour: it lies in the layer, and nothing as large as the window is painted for it.
@Suite("KeelUI: grounds", .serialized)
@MainActor
struct GroundViewTests {
    private class Ground: KeelGroundView {
        var color = KeelTheme.default.background
        var words = ["Order held"]
        var columnEnd: CGFloat = 120

        override var ground: NSColor { color }
        override var lines: [KeelGroundLine] { [KeelGroundLine(CGRect(x: columnEnd, y: 0, width: 1, height: bounds.height), KeelTheme.default.line)] }
        override var paintedParts: [CGRect] { words.indices.map { CGRect(x: 20, y: 20 + CGFloat($0) * 60, width: 160, height: 24) } }

        override func paint(_ dirtyRect: CGRect) {
            for (word, place) in zip(words, paintedParts) {
                KeelTypography.drawSingleLine(word, in: place, font: KeelTypography.font(.body), color: KeelTheme.default.text, alignment: .left)
            }
        }

        var parts: [NSView] { subviews.filter { !$0.isHidden } }
    }

    /// All that a ground shows, painted as one picture.
    private final class Painted: KeelFlippedView {
        let model: Ground

        init(_ model: Ground) {
            self.model = model
            super.init(frame: CGRect(origin: .zero, size: GroundViewTests.size))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Programmatic AppKit only") }

        override func draw(_ dirtyRect: NSRect) {
            model.ground.setFill()
            bounds.fill()
            for line in model.lines {
                line.color.setFill()
                line.place.fill(using: .sourceOver)
            }
            model.paint(bounds)
        }
    }

    /// Something on a ground with a shadow that falls down.
    private final class Card: KeelFlippedView {
        override func draw(_ dirtyRect: NSRect) {
            KeelLayerCard.draw(bounds.insetBy(dx: 120, dy: 110), radius: 12, theme: .default)
        }
    }

    private static func ground() -> Ground { Ground(frame: CGRect(origin: .zero, size: size)) }

    private static let size = CGSize(width: 400, height: 300)

    /// The view in a window that is never shown. It has been drawn once unless `isNew`.
    private func inWindow(_ view: NSView, _ name: NSAppearance.Name = .darkAqua, isNew: Bool = false) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: name)
        window.contentView = view
        guard !isNew else { return window }
        view.wantsLayer = true
        // As macOS does it: the parts come with the layout, and only the window has one before it draws.
        window.layoutIfNeeded()
        view.displayIfNeeded()
        return window
    }

    private func picture(_ view: NSView) throws -> NSBitmapImageRep {
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        return picture
    }

    /// What the layers show, as on the screen.
    private func shown(_ view: NSView) throws -> NSBitmapImageRep {
        CATransaction.flush()
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds)), context = try #require(NSGraphicsContext(bitmapImageRep: picture))
        try #require(view.layer).render(in: context.cgContext)
        context.flushGraphics()
        return picture
    }

    /// The largest difference between two pictures of one size, 1 being all of a colour.
    private func difference(_ one: NSBitmapImageRep, _ other: NSBitmapImageRep) throws -> CGFloat {
        try #require(one.pixelsWide == other.pixelsWide && one.pixelsHigh == other.pixelsHigh)
        var most: CGFloat = 0
        for y in stride(from: 0, to: one.pixelsHigh, by: 2) {
            for x in 0..<one.pixelsWide {
                guard let a = one.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), let b = other.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                most = max(most, abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent))
            }
        }
        return most
    }

    @Test("A ground in a window looks the same as one that is painted", arguments: [NSAppearance.Name.darkAqua, .aqua])
    func looksPainted(_ name: NSAppearance.Name) throws {
        let kept = Self.ground(), painted = Painted(kept)
        let windows = [inWindow(kept, name), inWindow(painted, name)]
        #expect(windows.map(\.contentView) == [kept, painted])
        #expect(kept.parts.count == 1)
        let firstShown = try shown(kept)
        #expect(try hasMultipleColors(firstShown), "the window actually drew the ground, line and words")
        #expect(try difference(firstShown, shown(painted)) < 0.005)
        #expect(try difference(picture(kept), picture(painted)) < 0.005)
        // A picture leaves nothing behind.
        #expect(kept.layer?.contents == nil && kept.wantsUpdateLayer)
        #expect(try difference(shown(kept), shown(painted)) < 0.005)
    }

    private func hasMultipleColors(_ image: NSBitmapImageRep) throws -> Bool {
        var seen: Set<String> = []
        for y in stride(from: 0, to: image.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: image.pixelsWide, by: 4) {
                guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert("\(Int((c.redComponent * 255).rounded())),\(Int((c.greenComponent * 255).rounded())),\(Int((c.blueComponent * 255).rounded()))")
                if seen.count > 2 { return true }
            }
        }
        return false
    }

    @Test("In a picture that is made without a window the shadows fall as they do on a painted ground", arguments: [NSAppearance.Name.darkAqua, .aqua])
    func shadowsInPictures(_ name: NSAppearance.Name) throws {
        func picture(_ ground: NSView) throws -> NSBitmapImageRep {
            ground.addSubview(Card(frame: ground.bounds))
            return try OffscreenRenderer.renderBitmap(view: ground, appearance: name)
        }
        #expect(try difference(picture(Self.ground()), picture(Painted(Self.ground()))) < 0.005)
    }

    @Test("It keeps no picture of its own: only what is written on it is painted, in places as small as the words")
    func keepsNoLargePicture() {
        let ground = Self.ground(), window = inWindow(ground)
        #expect(window.contentView === ground && ground.wantsUpdateLayer)
        #expect(ground.layer?.contents == nil)
        #expect(ground.parts.map(\.frame) == ground.paintedParts)
        ground.words = []
        ground.needsDisplay = true
        ground.displayIfNeeded()
        #expect(ground.parts.isEmpty)
    }

    @Test("Colour, lines and words follow a change")
    func followsChanges() throws {
        let ground = Self.ground(), window = inWindow(ground)
        func line() throws -> CALayer { try #require(ground.layer?.sublayers?.first { $0.zPosition == -1 && !$0.isHidden }) }
        #expect(try line().frame == CGRect(x: 120, y: 0, width: 1, height: 300))
        let dark = ground.layer?.backgroundColor
        ground.columnEnd = 200
        ground.words = ["Order held", "Numbers keep updating"]
        ground.needsDisplay = true
        ground.displayIfNeeded()
        #expect(try line().frame.minX == 200)
        #expect(ground.parts.count == 2)
        window.appearance = NSAppearance(named: .aqua)
        ground.displayIfNeeded()
        #expect(ground.layer?.backgroundColor != dark)
        ground.color = KeelTheme.default.scrim
        ground.needsDisplay = true
        ground.displayIfNeeded()
        #expect((ground.layer?.backgroundColor?.alpha ?? 1) < 1)
    }

    /// Where the words stand is known only after its layout, as on every page.
    private final class Page: Ground {
        private var hasPlaced = false
        override var paintedParts: [CGRect] { hasPlaced ? super.paintedParts : super.paintedParts.map { _ in .zero } }
        override func layout() {
            super.layout()
            hasPlaced = true
        }
    }

    @Test("The first picture has the words, in a window that nobody has seen yet and without any window", arguments: [true, false])
    func firstPicture(hasWindow: Bool) throws {
        let page = Page(frame: CGRect(origin: .zero, size: Self.size)), painted = Painted(Self.ground())
        let windows = hasWindow ? [page, painted].map { inWindow($0, isNew: true) } : []
        for view in [page, painted] {
            view.appearance = NSAppearance(named: .darkAqua)
            view.layoutSubtreeIfNeeded()
        }
        #expect(try difference(picture(page), picture(painted)) < 0.005)
        #expect(windows.count == (hasWindow ? 2 : 0))
    }

    @Test("Clicks go to the ground, not to the words on it, and what lies on it covers the words")
    func liesBelowEverything() {
        let ground = Self.ground(), button = NSView(frame: CGRect(x: 30, y: 20, width: 40, height: 24))
        ground.addSubview(button)
        let window = inWindow(ground)
        #expect(window.contentView === ground)
        #expect(ground.subviews.last === button)
        func hit(_ x: CGFloat, _ y: CGFloat) -> NSView? { ground.hitTest(ground.convert(CGPoint(x: x, y: y), to: ground.superview)) }
        #expect(hit(50, 30) === button)
        #expect(hit(150, 30) === ground)
    }

    /// Where the words stand is unknown (empty) before layout, like PortfolioGalleryView.hintRect or HistoryView.
    private final class EmptyBeforeLayoutPage: Ground {
        private var hasPlaced = false
        override var paintedParts: [CGRect] { hasPlaced ? super.paintedParts : [] }
        override func layout() {
            super.layout()
            hasPlaced = true
        }
    }

    @Test("Words whose paintedParts are empty before layout appear on the first picture and in a window", arguments: [true, false])
    func wordsEmptyBeforeLayout(hasWindow: Bool) throws {
        let page = EmptyBeforeLayoutPage(frame: CGRect(origin: .zero, size: Self.size)), painted = Painted(Self.ground())
        let windows = hasWindow ? [page, painted].map { inWindow($0, isNew: true) } : []
        for view in [page, painted] {
            view.appearance = NSAppearance(named: .darkAqua)
            view.layoutSubtreeIfNeeded()
        }
        #expect(try difference(picture(page), picture(painted)) < 0.005)
        if hasWindow {
            page.wantsLayer = true
            painted.wantsLayer = true
            page.displayIfNeeded()
            painted.displayIfNeeded()
            #expect(try difference(shown(page), shown(painted)) < 0.005)
        }
        #expect(windows.count == (hasWindow ? 2 : 0))
    }

    @Test("Words added after an empty draw appear in pictures and in a window without another layout")
    func wordsAddedAfterEmptyDraw() throws {
        let kept = Self.ground()
        kept.words = []
        let painted = Painted(kept)
        let windows = [inWindow(kept, .darkAqua), inWindow(painted, .darkAqua)]
        #expect(windows.count == 2)
        #expect(kept.parts.isEmpty)

        kept.words = ["Order held", "Numbers keep updating"]
        kept.needsDisplay = true
        painted.needsDisplay = true
        #expect(try difference(picture(kept), picture(painted)) < 0.005)
        kept.displayIfNeeded()
        painted.displayIfNeeded()
        #expect(kept.parts.count == 2)
        #expect(try difference(shown(kept), shown(painted)) < 0.005)
    }

    /// Asymmetric horizontal line near the top, plus resizing and appearance changes.
    private final class AsymmetricGround: Ground {
        override var lines: [KeelGroundLine] {
            [
                KeelGroundLine(CGRect(x: columnEnd, y: 0, width: 1, height: bounds.height), KeelTheme.default.line),
                KeelGroundLine(CGRect(x: 10, y: 12, width: max(0, bounds.width - 20), height: 1), KeelTheme.default.line)
            ]
        }
        override var paintedParts: [CGRect] {
            words.indices.map { CGRect(x: 20, y: 20 + CGFloat($0) * 60, width: max(0, bounds.width - 40), height: 24) }
        }
    }

    @Test("Resizing and switching appearance update ground, asymmetric hairlines and painted words")
    func resizeAndAppearance() throws {
        let kept = AsymmetricGround(frame: CGRect(origin: .zero, size: Self.size))
        let painted = Painted(kept)
        let windows = [inWindow(kept, .darkAqua), inWindow(painted, .darkAqua)]
        #expect(try difference(shown(kept), shown(painted)) < 0.005)

        // Resize without setting needsDisplay manually.
        let bigger = CGSize(width: 520, height: 420)
        for w in windows { w.setContentSize(bigger) }
        kept.setFrameSize(bigger)
        painted.setFrameSize(bigger)
        kept.layoutSubtreeIfNeeded()
        painted.layoutSubtreeIfNeeded()
        kept.displayIfNeeded()
        painted.displayIfNeeded()
        #expect(kept.parts.first?.frame.width == bigger.width - 40)
        let lines = (kept.layer?.sublayers ?? []).filter { $0.zPosition == -1 && !$0.isHidden }
        #expect(lines.count == 2)
        #expect(lines.contains { $0.frame == CGRect(x: 120, y: 0, width: 1, height: bigger.height) })
        #expect(lines.contains { $0.frame == CGRect(x: 10, y: 12, width: bigger.width - 20, height: 1) })
        #expect(try difference(shown(kept), shown(painted)) < 0.005)

        // Switch appearance from dark to light without setting needsDisplay manually.
        for w in windows { w.appearance = NSAppearance(named: .aqua) }
        kept.displayIfNeeded()
        painted.displayIfNeeded()
        #expect(try difference(shown(kept), shown(painted)) < 0.005)
    }

    /// A view whose paintedParts frame grows in layout() without setting needsDisplay (like PortfolioTableView).
    private final class GrowingPartPage: Ground {
        var extraHeight: CGFloat = 0
        private var placedHeight: CGFloat = 24
        override var paintedParts: [CGRect] { [CGRect(x: 20, y: 20, width: 160, height: placedHeight)] }
        override func layout() {
            super.layout()
            placedHeight = 24 + extraHeight
        }
    }

    @Test("A paintedPart whose frame changes during layout updates without needsDisplay")
    func layoutUpdatesPartFrame() {
        let page = GrowingPartPage(frame: CGRect(origin: .zero, size: Self.size))
        let window = inWindow(page, .darkAqua)
        #expect(window.contentView === page)
        #expect(page.parts.first?.frame.height == 24)
        page.extraHeight = 40
        page.needsLayout = true
        page.layoutSubtreeIfNeeded()
        page.viewWillDraw()
        #expect(page.parts.first?.frame.height == 64)
    }

    private final class CountingGround: Ground {
        var paintCountByPart: [CGRect: Int] = [:]
        var paintCountByContextAndPart: [ObjectIdentifier: [CGRect: Int]] = [:]

        func resetCounts() {
            paintCountByPart = [:]
            paintCountByContextAndPart = [:]
        }

        override func paint(_ dirtyRect: CGRect) {
            let contextID = NSGraphicsContext.current.map { ObjectIdentifier($0.cgContext) }
            for part in paintedParts where part.intersects(dirtyRect) {
                paintCountByPart[part, default: 0] += 1
                if let contextID {
                    paintCountByContextAndPart[contextID, default: [:]][part, default: 0] += 1
                }
            }
            super.paint(dirtyRect)
        }
    }

    @Test("In a picture each part is painted exactly once, for a ground alone and a ground on a ground", arguments: [false, true])
    func paintsEachPartOnceInPictures(hasWindow: Bool) throws {
        // 1. Ground alone with two painted parts.
        let alone = CountingGround(frame: CGRect(origin: .zero, size: Self.size))
        alone.words = ["Order held", "Numbers keep updating"]
        let aloneWindow = hasWindow ? inWindow(alone, .darkAqua) : nil
        alone.layoutSubtreeIfNeeded()
        alone.resetCounts()
        _ = try OffscreenRenderer.renderBitmap(view: alone, appearance: .darkAqua)
        #expect(alone.paintCountByPart.count == 2)
        if !hasWindow {
            for (rect, count) in alone.paintCountByPart {
                #expect(count == 1, "ground alone painted \(rect) \(count) times")
            }
        }
        #expect(!alone.paintCountByContextAndPart.isEmpty)
        for (_, counts) in alone.paintCountByContextAndPart {
            for (rect, count) in counts {
                #expect(count == 1, "ground alone painted \(rect) \(count) times into the same CGContext")
            }
        }
        _ = aloneWindow

        // 2. A ground nested inside another ground.
        let outer = CountingGround(frame: CGRect(origin: .zero, size: Self.size))
        outer.words = ["Outer word"]
        let inner = CountingGround(frame: CGRect(x: 40, y: 120, width: 260, height: 140))
        inner.words = ["Inner word"]
        outer.addSubview(inner)
        let nestedWindow = hasWindow ? inWindow(outer, .darkAqua) : nil
        outer.layoutSubtreeIfNeeded()
        outer.resetCounts()
        inner.resetCounts()
        _ = try OffscreenRenderer.renderBitmap(view: outer, appearance: .darkAqua)
        if !hasWindow {
            #expect(outer.paintCountByPart.values.allSatisfy { $0 == 1 } && outer.paintCountByPart.count == 1, "\(outer.paintCountByPart)")
            #expect(inner.paintCountByPart.values.allSatisfy { $0 == 1 } && inner.paintCountByPart.count == 1, "\(inner.paintCountByPart)")
        }
        #expect(!outer.paintCountByContextAndPart.isEmpty)
        #expect(!inner.paintCountByContextAndPart.isEmpty)
        for (_, counts) in outer.paintCountByContextAndPart {
            #expect(counts.values.allSatisfy { $0 == 1 } && counts.count == 1, "\(counts)")
        }
        for (_, counts) in inner.paintCountByContextAndPart {
            #expect(counts.values.allSatisfy { $0 == 1 } && counts.count == 1, "\(counts)")
        }
        _ = nestedWindow
    }

    /// Compares two bitmaps pixel-for-pixel and returns the exact number of differing pixels.
    private func differingPixels(_ one: NSBitmapImageRep, _ other: NSBitmapImageRep) throws -> Int {
        try #require(one.pixelsWide == other.pixelsWide && one.pixelsHigh == other.pixelsHigh)
        var diff = 0
        for y in 0..<one.pixelsHigh {
            for x in 0..<one.pixelsWide {
                guard let a = one.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      let b = other.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if abs(a.redComponent - b.redComponent) > 1e-4
                    || abs(a.greenComponent - b.greenComponent) > 1e-4
                    || abs(a.blueComponent - b.blueComponent) > 1e-4
                    || abs(a.alphaComponent - b.alphaComponent) > 1e-4 {
                    diff += 1
                }
            }
        }
        return diff
    }

    @Test("Letters on a ground match letters in a plain view to the pixel", arguments: [NSAppearance.Name.darkAqua, .aqua])
    func lettersMatchPlainViewToThePixel(_ name: NSAppearance.Name) throws {
        let kept = Self.ground()
        kept.words = ["NVDA 184.35 +3.34%", "1:50-1:55 PM O 184.94"]
        let plain = Painted(kept)
        kept.layoutSubtreeIfNeeded()
        plain.layoutSubtreeIfNeeded()
        let a = try OffscreenRenderer.renderBitmap(view: kept, appearance: name)
        let b = try OffscreenRenderer.renderBitmap(view: plain, appearance: name)
        #expect(try differingPixels(a, b) == 0, "letters on a ground must match a plain view to the pixel")

        // Also in a layer-backed window: `cacheDisplay` must still paint letters identically to the pixel.
        let windows = [inWindow(kept, name), inWindow(plain, name)]
        #expect(windows.count == 2)
        #expect(try differingPixels(picture(kept), picture(plain)) == 0, "windowed cacheDisplay letters must match to the pixel")
    }
}
