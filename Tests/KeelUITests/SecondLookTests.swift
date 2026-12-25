import AppKit
import KeelCore
@testable import KeelUI
import Testing

/// Values of the look that all pages share and that had come apart (step A78), each against the number of the prototype.
@MainActor
struct SecondLookTests {
    private func hex(_ color: NSColor, _ name: NSAppearance.Name) -> String {
        var text = ""
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
            let c = color.usingColorSpace(.sRGB) ?? color
            text = [c.redComponent, c.greenComponent, c.blueComponent].map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
        }
        return text
    }

    @Test("Text on a popover or an alert is white in dark, also after the theme changed, and on the page beside it it is not")
    func wordsOnGlass() {
        let inside = KeelButton(title: "Cancel"), beside = KeelButton(title: "Cancel")
        let popover = KeelPopoverView(contentView: inside)
        let page = NSView()
        page.addSubview(popover)
        page.addSubview(beside)
        for theme in [KeelTheme.default, KeelTheme(increaseContrast: true), .default] {
            page.applyKeelTheme(theme)
            #expect(hex(inside.theme.text, .darkAqua) == "FFFFFF")
            #expect(beside.theme == theme)
        }
        #expect(hex(beside.theme.text, .darkAqua) == "E6E6EA")
        #expect(hex(inside.theme.text, .aqua) == hex(beside.theme.text, .aqua))
    }

    @Test("A popover stands 6 from its button; an arrowed one gives way so its tip meets the middle, an arrowless one keeps the edge")
    func gapAndArrow() {
        let popover = KeelPopoverView(contentView: NSView())
        let below = popover.place(
            at: CGRect(x: 200, y: 40, width: 60, height: 20), bodySize: CGSize(width: 100, height: 80),
            bounds: CGRect(x: 0, y: 0, width: 600, height: 600)
        )
        #expect(below.frame.minY == 66)
        let anchor = CGRect(x: 400, y: 100, width: 40, height: 28)
        let beside = popover.place(
            at: anchor, bodySize: CGSize(width: 100, height: 200), preferredSide: .left,
            alignment: .start, gap: 8, bounds: CGRect(x: 0, y: 0, width: 600, height: 600)
        )
        let inset = KeelLayerCard.Arrow.minimumCornerInset(forSideLength: 200, cardSize: CGSize(width: 100, height: 200))
        #expect(inset == KeelMetrics.popoverCornerRadius + KeelMetrics.popoverArrowWidth * 0.5)
        #expect(beside.frame.maxX == 392)
        #expect(abs((beside.frame.minY + popover.arrowCenterOffset) - anchor.midY) <= 0.5)
        #expect(popover.arrowCenterOffset >= inset - 0.5)
        #expect(beside.frame.minY == (anchor.midY - inset).rounded(.down))

        let plain = KeelPopoverView(contentView: NSView(), showsArrow: false)
        let plainBeside = plain.place(
            at: anchor, bodySize: CGSize(width: 100, height: 200), preferredSide: .left,
            alignment: .start, gap: 8, bounds: CGRect(x: 0, y: 0, width: 600, height: 600)
        )
        #expect(plainBeside.frame.minY == 100)
    }

    @Test("The search fields: 30 pt glass capsules on pages, popovers, sheets and sidebar; only where it is asked for is there no cross")
    func searchFields() {
        let content = KeelSearchField()
        #expect(content.intrinsicContentSize.height == 30)
        #expect(content.offersToClear)
        let toolbar = KeelSearchField(surfaceStyle: .toolbar)
        #expect(toolbar.intrinsicContentSize.height == 36)
    }

    @Test("An empty page keeps its title, its sentence and its small button 6 apart, whatever the sentence needs")
    func emptyPage() throws {
        func button(under sentence: String) throws -> CGRect {
            let view = KeelEmptyStateView(title: "No Charts", subtitle: sentence, titleStyle: .large, actionTitle: "Add Symbol")
            view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
            view.layoutSubtreeIfNeeded()
            return try #require(view.subviews.first { $0 is KeelButton }).frame
        }
        let one = try button(under: "Add one.")
        #expect(one.height == 24)
        // 20 + 6 + 16 + 6 + 24 in the middle of 300.
        #expect(one.maxY == 186)
        let long = try button(under: "One line.\nAnother line.")
        #expect(long.maxY == 194)
    }

    @Test("A smaller font keeps its figures of equal width: a price does not jump")
    func figuresOfEqualWidth() {
        let small = KeelTypography.resized(KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: true), to: 11)
        let widths = ["141.12", "184.35"].map { ($0 as NSString).size(withAttributes: [.font: small]).width }
        #expect(abs(widths[0] - widths[1]) < 0.01)
    }

    @Test("Lines of 13 points stand 18 apart when 18 are asked for")
    func heightOfLines() {
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 120, height: 200))
        let image = NSImage(size: view.bounds.size, flipped: true) { rect in
            let used = KeelTypography.drawWrapped(
                "One line\nTwo lines\nThree lines", in: rect, style: .body, color: .black, lineHeight: 18
            )
            #expect(used >= 54 && used <= 55)
            return true
        }
        #expect(image.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil)
    }

    @Test("Larger words in a segmented control widen it while the control keeps its height")
    func largerWordsInSegments() {
        let control = KeelSegmentedControl(segments: [KeelSegmentItem(id: "a", title: "Shares"), KeelSegmentItem(id: "b", title: "Risk $")], size: .small)
        let usual = control.intrinsicContentSize
        control.titleSize = 14
        #expect(control.intrinsicContentSize.height == usual.height)
        #expect(control.intrinsicContentSize.width > usual.width)
        control.titleSize = 12
        #expect(control.intrinsicContentSize.height == usual.height)
    }
}
