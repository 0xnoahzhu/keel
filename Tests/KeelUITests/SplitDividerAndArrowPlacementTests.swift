import AppKit
import KeelCore
@testable import KeelUI
import Testing

/// Unit tests for step A151 in `KeelUI`: unified `KeelSplitDividerView` and centered-arrow `KeelPlacement`.
@Suite("KeelUI A151: split divider and centered popover arrows")
@MainActor
struct SplitDividerAndArrowPlacementTests {
    // MARK: - Part 2: Arrow-centered Placement

    @Test("Arrow minimum corner inset equals corner radius plus half the arrow base from KeelLayerCard.outline")
    func arrowCornerInsetMatchesDrawnOutline() {
        let cardSize = CGSize(width: 380, height: 240)
        let expected = KeelMetrics.popoverCornerRadius + KeelMetrics.popoverArrowWidth * 0.5
        let inset = KeelLayerCard.Arrow.minimumCornerInset(forSideLength: cardSize.width, cardSize: cardSize)
        #expect(inset == expected)

        // With center == inset, the left base of the arrow sits right where the corner arc ends (x == radius).
        let card = CGRect(x: 0, y: KeelMetrics.popoverArrowHeight, width: cardSize.width, height: cardSize.height)
        let path = KeelLayerCard.outline(card, radius: KeelMetrics.popoverCornerRadius, arrow: .init(side: .top, center: inset))
        #expect(abs(path.bounds.minY - 0) <= 0.1)
        #expect(abs(path.bounds.width - cardSize.width) <= 0.1)
    }

    @Test("Arrowed panel gives way so tip stands at the middle of narrow controls on all 4 sides")
    func arrowedPanelMovesToCenterTipOnAllSides() {
        let bounds = CGRect(x: 8, y: 8, width: 1424, height: 884)
        let inset = KeelLayerCard.Arrow.minimumCornerInset(forSideLength: 380, cardSize: CGSize(width: 380, height: 260))

        // Bottom with trailing alignment (like Bell and Trade alert count): panel shifts right so tip hits anchor.midX.
        let bellAnchor = CGRect(x: 1344, y: 8, width: 36, height: 36)
        let bellPop = KeelPopoverView(contentView: KeelFlippedView())
        let bellPlaced = bellPop.place(
            at: bellAnchor, bodySize: CGSize(width: 380, height: 260),
            preferredSide: .bottom, alignment: .end, gap: 8, bounds: bounds
        )
        #expect(bellPlaced.side == .bottom)
        #expect(abs((bellPop.frame.minX + bellPop.arrowTipPoint.x) - bellAnchor.midX) <= 0.5)
        #expect(bellPlaced.arrowCenterOffset <= 380 - inset + 0.01)

        // Bottom with leading alignment (like Settings + button): panel shifts left so tip hits anchor.midX.
        let plusAnchor = CGRect(x: 222, y: 310, width: 26, height: 24)
        let plusPop = KeelPopoverView(contentView: KeelFlippedView())
        let plusPlaced = plusPop.place(
            at: plusAnchor, bodySize: CGSize(width: 280, height: 220),
            preferredSide: .bottom, alignment: .start, gap: 6, bounds: bounds
        )
        #expect(plusPlaced.side == .bottom)
        #expect(abs((plusPop.frame.minX + plusPop.arrowTipPoint.x) - plusAnchor.midX) <= 0.5)
        #expect(plusPlaced.arrowCenterOffset >= inset - 0.01)

        // Top side (flipped near bottom edge)
        let lowAnchor = CGRect(x: 1300, y: 840, width: 24, height: 24)
        let topPop = KeelPopoverView(contentView: KeelFlippedView())
        let topPlaced = topPop.place(
            at: lowAnchor, bodySize: CGSize(width: 300, height: 200),
            preferredSide: .bottom, alignment: .end, gap: 6, bounds: bounds
        )
        #expect(topPlaced.side == .top)
        #expect(abs((topPop.frame.minX + topPop.arrowTipPoint.x) - lowAnchor.midX) <= 0.5)

        // Left side (like GTD and Conditions in Order Window): panel shifts vertically so tip hits anchor.midY.
        let gtdAnchor = CGRect(x: 920, y: 260, width: 88, height: 22)
        let leftPop = KeelPopoverView(contentView: KeelFlippedView())
        let leftPlaced = leftPop.place(
            at: gtdAnchor, bodySize: CGSize(width: 236, height: 160),
            preferredSide: .left, alignment: .start, gap: 8, bounds: bounds
        )
        #expect(leftPlaced.side == .left)
        #expect(abs((leftPop.frame.minY + leftPop.arrowTipPoint.y) - gtdAnchor.midY) <= 0.5)
        #expect(leftPlaced.arrowCenterOffset >= inset - 0.01)

        // Right side: panel shifts vertically so tip hits anchor.midY.
        let rightAnchor = CGRect(x: 80, y: 260, width: 40, height: 22)
        let rightPop = KeelPopoverView(contentView: KeelFlippedView())
        let rightPlaced = rightPop.place(
            at: rightAnchor, bodySize: CGSize(width: 220, height: 160),
            preferredSide: .right, alignment: .start, gap: 8, bounds: bounds
        )
        #expect(rightPlaced.side == .right)
        #expect(abs((rightPop.frame.minY + rightPop.arrowTipPoint.y) - rightAnchor.midY) <= 0.5)
        #expect(rightPlaced.arrowCenterOffset >= inset - 0.01)
    }

    @Test("Only when the window edge leaves no room does the tip stand beside the middle, by exactly what is missing")
    func windowEdgeOffsetEqualsExactMissingRoom() {
        let bounds = CGRect(x: 8, y: 8, width: 1424, height: 884) // maxX = 1432, maxY = 892
        let size = CGSize(width: 380, height: 240)
        let inset = KeelLayerCard.Arrow.minimumCornerInset(forSideLength: size.width, cardSize: size) // 25

        // Control right at the trailing window edge: anchorMid = 1420, needs panel maxX = 1420 + 25 = 1445 (13 pt past 1432).
        let rightEdgeAnchor = CGRect(x: 1410, y: 12, width: 20, height: 24)
        let rightPlaced = KeelPlacement.place(
            anchor: rightEdgeAnchor, size: size, preferredSide: .bottom, alignment: .end, gap: 8, bounds: bounds, hasArrow: true
        )
        let missingRight = (rightEdgeAnchor.midX + inset) - bounds.maxX
        #expect(missingRight == 13)
        #expect(rightPlaced.frame.maxX == bounds.maxX)
        let rightTipX = rightPlaced.frame.minX + rightPlaced.arrowCenterOffset
        #expect(abs((rightEdgeAnchor.midX - rightTipX) - missingRight) <= 0.01)

        // Control right at the leading window edge: anchorMid = 18, needs panel minX = 18 - 25 = -7 (15 pt left of 8).
        let leftEdgeAnchor = CGRect(x: 8, y: 12, width: 20, height: 24)
        let leftPlaced = KeelPlacement.place(
            anchor: leftEdgeAnchor, size: size, preferredSide: .bottom, alignment: .start, gap: 8, bounds: bounds, hasArrow: true
        )
        let missingLeft = bounds.minX - (leftEdgeAnchor.midX - inset)
        #expect(missingLeft == 15)
        #expect(leftPlaced.frame.minX == bounds.minX)
        let leftTipX = leftPlaced.frame.minX + leftPlaced.arrowCenterOffset
        #expect(abs((leftTipX - leftEdgeAnchor.midX) - missingLeft) <= 0.01)

        // Vertical control near top window edge for a .left popover: anchorMidY = 18, needs minY = 18 - 25 = -7 (15 pt above 8).
        let topEdgeAnchor = CGRect(x: 800, y: 8, width: 40, height: 20)
        let topPlaced = KeelPlacement.place(
            anchor: topEdgeAnchor, size: CGSize(width: 240, height: 180),
            preferredSide: .left, alignment: .start, gap: 8, bounds: bounds, hasArrow: true
        )
        let missingTop = bounds.minY - (topEdgeAnchor.midY - inset)
        #expect(missingTop == 15)
        #expect(topPlaced.frame.minY == bounds.minY)
        let topTipY = topPlaced.frame.minY + topPlaced.arrowCenterOffset
        #expect(abs((topTipY - topEdgeAnchor.midY) - missingTop) <= 0.01)
    }

    @Test("Menus and arrowless panels keep lining up with the edge of their control")
    func arrowlessPanelsKeepEdgeAlignment() {
        let bounds = CGRect(x: 8, y: 8, width: 1424, height: 884)
        let narrowEndAnchor = CGRect(x: 1344, y: 8, width: 24, height: 24)
        let menuEnd = KeelPlacement.place(
            anchor: narrowEndAnchor, size: CGSize(width: 260, height: 180),
            preferredSide: .bottom, alignment: .end, gap: 6, bounds: bounds, hasArrow: false
        )
        #expect(menuEnd.frame.maxX == narrowEndAnchor.maxX)

        let narrowStartAnchor = CGRect(x: 200, y: 40, width: 24, height: 24)
        let menuStart = KeelPlacement.place(
            anchor: narrowStartAnchor, size: CGSize(width: 260, height: 180),
            preferredSide: .bottom, alignment: .start, gap: 6, bounds: bounds, hasArrow: false
        )
        #expect(menuStart.frame.minX == narrowStartAnchor.minX)

        let arrowless = KeelPopoverView(contentView: KeelFlippedView(), showsArrow: false)
        let placed = arrowless.place(
            at: narrowEndAnchor, bodySize: CGSize(width: 260, height: 180),
            preferredSide: .bottom, alignment: .end, gap: 6, bounds: bounds
        )
        #expect(placed.frame.maxX == narrowEndAnchor.maxX)
    }

    // MARK: - Part 1: KeelSplitDividerView

    @Test("KeelSplitDividerView preserves grab point, coalesces to one layout per frame, cancels on Esc, and handles keyboard & VoiceOver")
    func splitDividerBehavior() throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let window = KeelWindow(
            contentRect: CGRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 600, height: 500))
        window.contentView = host

        var value: CGFloat = 312
        var dragUpdates: [CGFloat] = []
        var resetCount = 0
        var lastCancelled: Bool?

        let divider = KeelSplitDividerView(orientation: .horizontal)
        divider.accessibilityTitle = "Height of Book, News, Facts and Activity"
        divider.frame = CGRect(x: 0, y: 184, width: 600, height: KeelSplitDividerView.stripThickness)
        divider.drivesFramesItself = false
        divider.valueProvider = { value }
        divider.boundsProvider = { 120...420 }
        divider.onDrag = { next in
            value = min(420, max(120, next))
            dragUpdates.append(value)
        }
        divider.onEndDrag = { cancelled, _, origin in
            lastCancelled = cancelled
            if cancelled { value = origin }
        }
        divider.onReset = {
            resetCount += 1
            value = 312
        }
        divider.onStep = { delta in
            value = min(420, max(120, value + delta))
        }
        divider.onJumpToLimit = { limit in
            value = (limit == .low) ? 120 : 420
        }
        host.addSubview(divider)

        func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat, clicks: Int = 1) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: clicks, pressure: 1
            ))
        }

        // Grab 3 pt below the divider line (no jump at first move), burst 5 moves inside 1 screen frame -> at most 1 layout!
        divider.mouseDown(with: try mouse(.leftMouseDown, x: 200, y: 310))
        #expect(divider.isDragging && value == 312)
        for step in 1...5 {
            divider.mouseDragged(with: try mouse(.leftMouseDragged, x: 200, y: 310 + CGFloat(step * 4)))
        }
        #expect(dragUpdates == [316], "Burst inside one frame must trigger at most one layout (first move immediate, rest coalesced)")
        divider.flushDragFrame()
        #expect(dragUpdates == [316, 332], "Next screen frame flushes the latest coalesced position once")

        // Escape cancels drag and gives back exact pre-drag height (312).
        #expect(divider.cancelDrag())
        #expect(!divider.isDragging && lastCancelled == true && value == 312)

        // Double click triggers reset.
        value = 220
        divider.mouseDown(with: try mouse(.leftMouseDown, x: 200, y: 312, clicks: 2))
        #expect(resetCount == 1 && value == 312)

        // VoiceOver role, orientation, label, value, min/max, increment/decrement by 16.
        #expect(divider.isAccessibilityElement())
        #expect(divider.accessibilityRole() == .splitter)
        #expect(divider.accessibilityOrientation() == .horizontal)
        #expect(divider.accessibilityLabel() == "Height of Book, News, Facts and Activity")
        #expect((divider.accessibilityValue() as? NSNumber)?.intValue == 312)
        #expect((divider.accessibilityMinValue() as? NSNumber)?.intValue == 120)
        #expect((divider.accessibilityMaxValue() as? NSNumber)?.intValue == 420)
        #expect(divider.accessibilityPerformIncrement())
        #expect(value == 328)
        #expect(divider.accessibilityPerformDecrement())
        #expect(value == 312)

        // Keyboard Up/Down ±16, Home -> high limit (420), End -> low limit (120).
        func key(_ code: UInt16) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
            ))
        }
        divider.keyDown(with: try key(126)) // Up
        #expect(value == 328)
        divider.keyDown(with: try key(125)) // Down
        #expect(value == 312)
        divider.keyDown(with: try key(115)) // Home
        #expect(value == 420)
        divider.keyDown(with: try key(119)) // End
        #expect(value == 120)

        // Offscreen rendering: idle is blank (transparent), hovered draws accent line.
        let idleImg = try OffscreenRenderer.renderPNGData(view: divider, appearance: .darkAqua)
        let enterEvent = try #require(NSEvent.enterExitEvent(
            with: .mouseEntered,
            location: NSPoint(x: 200, y: 312),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            trackingNumber: 1,
            userData: nil
        ))
        divider.mouseEntered(with: enterEvent)
        #expect(divider.isHovered)
        let hoverImg = try OffscreenRenderer.renderPNGData(view: divider, appearance: .darkAqua)
        #expect(idleImg != hoverImg)
    }
}
