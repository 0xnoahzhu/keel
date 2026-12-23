import AppKit
import Testing
import KeelCore
@testable import KeelUI

/// The rules of the prototype's kit that every page relies on (`docs/dev/reports/A70.md`).
@Suite("KeelUI: the shared look", .serialized)
@MainActor
struct SharedLookTests {
    private func rgba(_ color: NSColor, _ name: NSAppearance.Name) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var found: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
            if let color = color.usingColorSpace(.sRGB) {
                found = (color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent)
            }
        }
        return found
    }

    @Test("The fill of a control lets the ground through, and dimming it makes it weaker, never stronger")
    func fillsAreTranslucent() {
        let theme = KeelTheme.default
        for name in [NSAppearance.Name.darkAqua, .aqua] {
            for color in [theme.controlFill, theme.controlSubtleFill, theme.glassSelectedPill, theme.hoverOverlay] {
                let whole = rgba(color, name), dimmed = rgba(color.faded(by: 0.4), name)
                #expect(whole.a > 0 && whole.a < 0.5)
                #expect(abs(dimmed.a - whole.a * 0.4) < 0.002)
                #expect(abs(dimmed.r - whole.r) < 0.01)
            }
        }
    }

    @Test("Controls have no edge of their own; Show Borders and Increase Contrast give them one")
    func edgesOnlyOnDemand() {
        #expect(KeelTheme.default.controlEdge == nil)
        #expect(KeelTheme(showBorders: true).controlEdge != nil)
        #expect(KeelTheme(increaseContrast: true).controlEdge != nil)
    }

    @Test("Words that rise and fall are drawn in an ink that can be read, candles and areas in the full colour")
    func inkAndFill() {
        let theme = KeelTheme.default, swapped = KeelTheme(riseAndFallSwapped: true)
        for name in [NSAppearance.Name.darkAqua, .aqua] {
            #expect(rgba(theme.rise, name) == rgba(swapped.fall, name))
            #expect(rgba(theme.riseFill, name) == rgba(swapped.fallFill, name))
        }
        #expect(rgba(theme.rise, .aqua).g < rgba(theme.riseFill, .aqua).g)
    }

    @Test("Segments share the room that is left over equally, and a click finds the one that is drawn there")
    func segmentsShareTheRoom() {
        let items = ["All", "Extended Hours"].map { KeelSegmentItem(id: $0, title: $0) }
        let control = KeelSegmentedControl(segments: items, size: .small)
        let natural = control.intrinsicContentSize.width
        control.frame = CGRect(x: 0, y: 0, width: natural + 60, height: 20)
        let font = KeelTypography.systemFont(ofSize: KeelControlSize.small.fontSize)
        let first = KeelTypography.measureSingleLine("All", font: font).width + 18 + 30
        #expect(control.indexAtPoint(CGPoint(x: first - 2, y: 10)) == 0)
        #expect(control.indexAtPoint(CGPoint(x: first + 2, y: 10)) == 1)
    }

    @Test("Tabs are all as wide as the widest, and stand 3 apart")
    func tabsAreEqual() {
        let tabs = KeelTabBar(tabs: [.init(id: "a", title: "Positions", countText: "8"), .init(id: "b", title: "Orders")])
        tabs.frame = CGRect(origin: .zero, size: tabs.intrinsicContentSize)
        let frames = tabs.tabFrames()
        #expect(abs(frames[0].width - frames[1].width) < 0.01)
        #expect(abs(frames[1].minX - frames[0].maxX - 3) < 0.01)
        #expect(frames[0].minX == 3)
    }

    @Test("A question stacks its buttons when their titles do not fit side by side")
    func questionStacksItsButtons() {
        func buttons(_ title: String) -> [CGRect] {
            let question = KeelConfirmationAlertView(overlay: ConfirmationAlertOverlay(
                kind: .informational, title: "Cancel All Orders?", message: "4 orders are working.",
                buttons: [.init(id: "no", title: "Keep Orders", role: .cancel), .init(id: "yes", title: title, role: .destructive)]
            ))
            question.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
            question.layoutSubtreeIfNeeded()
            var found: [CGRect] = []
            func search(_ view: NSView) {
                if view is KeelButton { found.append(view.convert(view.bounds, to: question)) }
                view.subviews.forEach(search)
            }
            search(question)
            return found
        }
        let beside = buttons("Cancel All"), stacked = buttons("Cancel Every Order That Is Working In This Account Right Now")
        #expect(beside.count == 2 && abs(beside[0].minY - beside[1].minY) < 0.5)
        #expect(stacked.count == 2 && abs(stacked[0].minY - stacked[1].minY) > 20)
        #expect(stacked.allSatisfy { $0.width <= 360 })
    }
}
