import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelUI

/// Step A221: tests that the × beside a changed order tag keeps one width and one place across all hot spots,
/// both tag sides, narrow plots, close pairs, off-scale prices, slow pointer movement over the 3 pt gap,
/// VoiceOver, and incremental live-tick views.
@Suite("KeelUI A221 — The × Beside a Tag Stays Where It Is")
@MainActor
struct ChartDropButtonStaysA221Tests {
    private static func makeBars(interval: BarInterval, count: Int = 90) -> [Bar] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        let start = calendar.date(from: DateComponents(year: 2026, month: 9, day: 1, hour: 9, minute: 30)) ?? Date()
        let stepSeconds: TimeInterval = interval.isIntraday ? 300 : 86_400
        var bars: [Bar] = []
        bars.reserveCapacity(count)
        var px = 180.0
        for i in 0..<count {
            let delta = sin(Double(i) * 0.25) * 0.8 + (i.isMultiple(of: 3) ? 0.3 : -0.2)
            let open = px
            let close = px + delta
            let high = max(open, close) + 0.6
            let low = min(open, close) - 0.5
            bars.append(Bar(
                timestamp: start.addingTimeInterval(Double(i) * stepSeconds),
                open: open,
                high: high,
                low: low,
                close: close,
                volume: 100_000 + i * 1_500,
                interval: interval
            ))
            px = close
        }
        return bars
    }

    private static func makeModel(
        interval: BarInterval,
        lines: [ChartTaggedLine],
        bars: [Bar]? = nil,
        part: ChartPart? = nil,
        gapRightBars: Double = 3.0
    ) -> ChartCanvasModel {
        let series = bars ?? makeBars(interval: interval)
        let last = series.last?.close ?? 182.0
        var model = ChartCanvasModel(
            bars: series,
            interval: interval,
            decimals: 2,
            previousClose: series.first?.open ?? 180.0,
            lastPrice: last,
            lastPriceIsUp: true,
            countdownText: interval.isIntraday ? "2:15" : nil,
            averages: [.ma(20)],
            showsVolume: true,
            lines: lines,
            gapRightBars: gapRightBars
        )
        model.part = part
        model.dropChangeTooltip = "Drop the change; the order stays as it is"
        model.today = EasternWallTime(date: series.last?.timestamp ?? Date()).calendarDate
        return model
    }

    private static func hostCanvas(_ canvas: ChartCanvasView, appearance: NSAppearance? = nil) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: canvas.frame.size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.colorSpace = .sRGB
        if let appearance {
            window.appearance = appearance
            canvas.appearance = appearance
        }
        window.contentView?.addSubview(canvas)
        canvas.layoutSubtreeIfNeeded()
        return window
    }

    private static func entry(for lineId: String, in plan: ChartOverlayPlan) throws -> ResolvedPlotLineOverlay {
        try #require(plan.plotLineEntries.first { $0.line.id == lineId }, "Missing overlay entry for \(lineId)")
    }

    private static func tag(for lineId: String, in plan: ChartOverlayPlan) throws -> ChartPlacedTag {
        try #require(plan.placedTags.first { $0.lineId == lineId }, "Missing placed tag for \(lineId)")
    }

    // MARK: - 1. One Width and One Place Across All Hot Spots, Both Sides

    @Test("Changed order tag and × keep one width and one place across all hot spots on both sides", arguments: [
        ("left-daily", BarInterval.day1, nil as ChartPart?, true),
        ("left-paged-back", BarInterval.minute5, ChartPart(left: 5, count: 40), true),
        ("right-intraday", BarInterval.minute5, nil as ChartPart?, false)
    ])
    func dropButtonStaysPutAcrossAllHotSpots(
        caseName: String,
        interval: BarInterval,
        part: ChartPart?,
        expectLeft: Bool
    ) throws {
        let bars = Self.makeBars(interval: interval)
        let midPrice = bars[bars.count / 2].close
        let changed = ChartTaggedLine(
            id: "o:1",
            price: midPrice,
            label: "\u{2192} \(KeelFormat.price(midPrice)) \u{00B7} Modify\u{2026}",
            tone: .sellOrder,
            tagPlacement: .plotTrailing,
            isDraggable: true,
            isSelected: true,
            showsPendingDropButton: true,
            tooltip: "Click to review the change; drag to adjust it."
        )
        let other = ChartTaggedLine(
            id: "a:1",
            price: midPrice + 3.0,
            label: "Alert \(KeelFormat.price(midPrice + 3.0))",
            tone: .alert,
            tagPlacement: .plotTrailing,
            isDraggable: true,
            showsBellIcon: true
        )
        let model = Self.makeModel(interval: interval, lines: [changed, other], bars: bars, part: part)
        let size = CGSize(width: 760, height: 340)
        let layout = ChartResolvedLayout.build(model: model, style: .full, size: size)
        let plotRect = ChartMath.safeRect(x: layout.frame.plot.x, y: layout.frame.plot.y, width: layout.frame.plot.width, height: layout.frame.plot.height)

        let baselinePlan = ChartOverlays.plan(model: model, layout: layout, hotSpot: nil)
        let baseline = try Self.entry(for: "o:1", in: baselinePlan)
        let baselinePill = try #require(baseline.pillRect)
        let baselineDrop = try #require(baseline.dropButtonRect)
        let baselineTag = try Self.tag(for: "o:1", in: baselinePlan)

        #expect(baseline.showsGripDots, "\(caseName): changed draggable order should show grip at rest")
        #expect(baselineDrop.size == CGSize(width: ChartButtonLook.miniHeight, height: ChartButtonLook.miniHeight),
                "\(caseName): drop button must match drawn square (\(ChartButtonLook.miniHeight)x\(ChartButtonLook.miniHeight)), got \(baselineDrop.size)")
        #expect(abs(baselineDrop.minX - (baselinePill.maxX + 3.0)) < 0.001, "\(caseName): gap must be 3 pt")
        #expect(baselineTag.dropButtonFrame == baselineDrop)
        if expectLeft {
            #expect(baselinePill.minX < plotRect.midX, "\(caseName): expected tag on left")
        } else {
            #expect(baselineDrop.maxX > plotRect.midX, "\(caseName): expected tag on right")
        }

        let hotSpots: [ChartHotSpot?] = [
            nil,
            .label("o:1"),
            .drop("o:1"),
            .label("a:1"),
            .drop("a:1"),
            .clearTool,
            .emptyAction
        ]
        for spot in hotSpots {
            let plan = ChartOverlays.plan(model: model, layout: layout, hotSpot: spot)
            let current = try Self.entry(for: "o:1", in: plan)
            let currentTag = try Self.tag(for: "o:1", in: plan)
            #expect(current.showsGripDots, "\(caseName) spot=\(String(describing: spot)): grip must stay visible")
            #expect(current.pillRect == baselinePill, "\(caseName) spot=\(String(describing: spot)): pill moved from \(baselinePill) to \(String(describing: current.pillRect))")
            #expect(current.dropButtonRect == baselineDrop, "\(caseName) spot=\(String(describing: spot)): drop moved from \(baselineDrop) to \(String(describing: current.dropButtonRect))")
            #expect(currentTag.dropButtonFrame == baselineDrop)
        }

        // Active drag at the same price keeps the exact same pill width and drop rect.
        let dragPlan = ChartOverlays.plan(model: model, layout: layout, activeDragPriceByLineId: ["o:1": midPrice], hotSpot: .label("o:1"))
        let dragged = try Self.entry(for: "o:1", in: dragPlan)
        #expect(dragged.pillRect == baselinePill, "\(caseName): pill moved during active drag")
        #expect(dragged.dropButtonRect == baselineDrop, "\(caseName): drop moved during active drag")
    }

    // MARK: - 2. Point-by-Point Walk, Gap Click, Exact Hit Rect, Tooltip & VoiceOver

    @Test("Slow 1 pt walk from label over 3 pt gap to × has zero flicker, gap click does nothing, and VoiceOver matches drawn rect", arguments: [
        ("left-daily", BarInterval.day1),
        ("right-intraday", BarInterval.minute5)
    ])
    func slowWalkFromLabelOverGapToDropAndVoiceOver(caseName: String, interval: BarInterval) throws {
        let bars = Self.makeBars(interval: interval)
        let midPrice = bars[bars.count / 2].close
        let changed = ChartTaggedLine(
            id: "o:1",
            price: midPrice,
            label: "\u{2192} \(KeelFormat.price(midPrice)) \u{00B7} Modify\u{2026}",
            tone: .buyOrder,
            tagPlacement: .plotTrailing,
            isDraggable: true,
            showsPendingDropButton: true,
            tooltip: "Click to review the change; drag to adjust it."
        )
        let model = Self.makeModel(interval: interval, lines: [changed], bars: bars)
        let canvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 760, height: 340), model: model, style: .full)
        let window = Self.hostCanvas(canvas)
        defer { window.orderOut(nil) }

        var droppedIds: [String] = []
        var selectedIds: [String] = []
        var pinCount = 0
        canvas.onLinePendingDrop = { droppedIds.append($0) }
        canvas.onLineSelected = { selectedIds.append($0) }
        canvas.onPinBar = { if $0 != nil { pinCount += 1 } }

        let initial = try Self.entry(for: "o:1", in: canvas.currentOverlayPlan)
        let pill = try #require(initial.pillRect)
        let drop = try #require(initial.dropButtonRect)
        #expect(drop.size == CGSize(width: ChartButtonLook.miniHeight, height: ChartButtonLook.miniHeight))
        #expect(abs(drop.minX - (pill.maxX + 3.0)) < 0.001)

        // Walk point-by-point from inside the label across the 3 pt gap, through the ×, and past its right edge.
        let y = drop.midY
        var dropLitTransitions = 0
        var wasDropLit = false
        let startX = Int(floor(pill.minX)) + 1
        let endX = Int(ceil(drop.maxX)) + 8
        for xInt in startX...endX {
            let pt = CGPoint(x: CGFloat(xInt) + 0.5, y: y)
            canvas.simulateHover(at: pt)
            let plan = canvas.currentOverlayPlan
            let now = try Self.entry(for: "o:1", in: plan)
            #expect(now.pillRect == pill, "\(caseName) x=\(pt.x): pill moved")
            #expect(now.dropButtonRect == drop, "\(caseName) x=\(pt.x): drop moved")

            let inPill = pill.contains(pt)
            let inDrop = drop.contains(pt)
            let inGap = pt.x >= pill.maxX && pt.x < drop.minX
            let tip = canvas.toolTipText(at: pt)

            let screenPt = window.convertPoint(toScreen: canvas.convert(pt, to: nil))
            let axHit = canvas.accessibilityHitTest(screenPt) as? NSAccessibilityElement

            if inPill {
                #expect(tip == changed.tooltip, "\(caseName) x=\(pt.x): expected label tooltip")
                #expect(axHit?.accessibilityRole() == .staticText, "\(caseName) x=\(pt.x): VoiceOver should hit label text")
            } else if inGap {
                #expect(tip == nil, "\(caseName) x=\(pt.x): gap should have no tooltip, got \(String(describing: tip))")
                #expect(axHit == nil, "\(caseName) x=\(pt.x): VoiceOver should not hit label or button in gap")
            } else if inDrop {
                #expect(tip == model.dropChangeTooltip, "\(caseName) x=\(pt.x): expected drop tooltip")
                #expect(axHit?.accessibilityRole() == .button, "\(caseName) x=\(pt.x): VoiceOver should hit drop button")
                #expect(axHit?.accessibilityFrame() == canvas.keelAccessibilityScreenFrame(for: drop),
                        "\(caseName) x=\(pt.x): VoiceOver button rect must equal drawn drop rect")
            } else {
                // Past the right edge of the drawn 18x18 button (including the old 24pt phantom strip!)
                #expect(tip != model.dropChangeTooltip, "\(caseName) x=\(pt.x): phantom drop tooltip outside drawn rect")
                #expect(axHit?.accessibilityRole() != .button, "\(caseName) x=\(pt.x): phantom VoiceOver button outside drawn rect")
            }

            let isDropLit = tip == model.dropChangeTooltip
            if isDropLit != wasDropLit {
                dropLitTransitions += 1
                wasDropLit = isDropLit
            }
        }
        // Exactly one entry into drop and one exit out of drop: zero flicker.
        #expect(dropLitTransitions == 2, "\(caseName): expected 2 lit transitions (enter/exit), got \(dropLitTransitions)")

        // Click in the 3 pt gap does nothing (no drop, no line selection, no bar pin).
        let gapMid = CGPoint(x: pill.maxX + 1.5, y: y)
        canvas.simulateHover(at: gapMid)
        canvas.simulateClick(at: gapMid)
        #expect(droppedIds.isEmpty, "\(caseName): clicking in gap must not drop")
        #expect(selectedIds.isEmpty, "\(caseName): clicking in gap must not select line")
        #expect(pinCount == 0, "\(caseName): clicking in gap must not pin a bar")

        // Click in the 2 pt strip directly above the drop button (inside union, outside drawn 18x18) does nothing.
        let aboveDrop = CGPoint(x: drop.midX, y: pill.minY + 0.5)
        canvas.simulateClick(at: aboveDrop)
        #expect(droppedIds.isEmpty && selectedIds.isEmpty && pinCount == 0, "\(caseName): clicking above drop must do nothing")

        // Click 2 pt past the right edge of the drawn 18x18 button does NOT drop.
        let pastDrop = CGPoint(x: drop.maxX + 2.0, y: y)
        canvas.simulateClick(at: pastDrop)
        #expect(droppedIds.isEmpty, "\(caseName): clicking outside drawn 18x18 button must not drop")

        // Click inside the drawn drop rect drops exactly "o:1".
        let dropCenter = CGPoint(x: drop.midX, y: drop.midY)
        canvas.simulateHover(at: dropCenter)
        canvas.simulateClick(at: dropCenter)
        #expect(droppedIds == ["o:1"])

        // VoiceOver accessibilityPerformPress() on the drop button element also drops "o:1".
        let dropButtonElement = try #require(
            (canvas.accessibilityChildren() ?? [])
                .compactMap { $0 as? KeelChoiceElement }
                .first { $0.accessibilityRole() == .button }
        )
        #expect(dropButtonElement.accessibilityLabel() == model.dropChangeTooltip)
        #expect(dropButtonElement.accessibilityFrame() == canvas.keelAccessibilityScreenFrame(for: drop))
        #expect(dropButtonElement.accessibilityPerformPress())
        #expect(droppedIds == ["o:1", "o:1"])
    }

    // MARK: - 3. Narrow Plot

    @Test("Narrow plot keeps tag, grip and × strictly inside plot; text shortens, never the ×", arguments: [
        ("left-daily", BarInterval.day1),
        ("right-intraday", BarInterval.minute5)
    ])
    func narrowPlotKeepsTagGripAndDropInsidePlot(caseName: String, interval: BarInterval) throws {
        let bars = Self.makeBars(interval: interval, count: 40)
        let midPrice = bars[bars.count / 2].close
        let longLabel = "\u{2192} \(KeelFormat.price(midPrice)) \u{00B7} Modify\u{2026}"
        let changed = ChartTaggedLine(
            id: "o:1",
            price: midPrice,
            label: longLabel,
            tone: .sellOrder,
            tagPlacement: .plotTrailing,
            isDraggable: true,
            showsPendingDropButton: true
        )
        let model = Self.makeModel(interval: interval, lines: [changed], bars: bars)

        for canvasWidth in [CGFloat(220), 170, 140, 118] {
            let size = CGSize(width: canvasWidth, height: 260)
            let layout = ChartResolvedLayout.build(model: model, style: .full, size: size)
            let plotRect = ChartMath.safeRect(x: layout.frame.plot.x, y: layout.frame.plot.y, width: layout.frame.plot.width, height: layout.frame.plot.height)
            guard plotRect.width >= 48 else { continue }

            let basePlan = ChartOverlays.plan(model: model, layout: layout, hotSpot: nil)
            let base = try Self.entry(for: "o:1", in: basePlan)
            let pill = try #require(base.pillRect)
            let drop = try #require(base.dropButtonRect)

            #expect(base.showsGripDots, "\(caseName) w=\(Int(canvasWidth)): grip must stay visible")
            #expect(drop.size == CGSize(width: ChartButtonLook.miniHeight, height: ChartButtonLook.miniHeight),
                    "\(caseName) w=\(Int(canvasWidth)): × must never shorten, got \(drop.size)")
            #expect(pill.minX >= plotRect.minX && pill.maxX <= plotRect.maxX,
                    "\(caseName) w=\(Int(canvasWidth)): pill \(pill) outside plot \(plotRect)")
            #expect(drop.minX >= plotRect.minX && drop.maxX <= plotRect.maxX,
                    "\(caseName) w=\(Int(canvasWidth)): drop \(drop) outside plot \(plotRect)")
            let gripBox = CGRect(x: pill.minX + 6.0, y: pill.midY - 6.5, width: 13.0, height: 13.0)
            #expect(pill.contains(gripBox) && plotRect.contains(gripBox),
                    "\(caseName) w=\(Int(canvasWidth)): grip \(gripBox) outside pill \(pill) or plot \(plotRect)")

            // On the narrowest widths, text must have shortened rather than pushing the × out.
            if plotRect.width < 130 {
                #expect(base.displayText.count < longLabel.count,
                        "\(caseName) w=\(Int(canvasWidth)) plotW=\(plotRect.width): expected shortened text, got '\(base.displayText)'")
            }

            // Same rects under every hot spot.
            for spot in [ChartHotSpot.label("o:1"), ChartHotSpot.drop("o:1")] {
                let hovered = try Self.entry(for: "o:1", in: ChartOverlays.plan(model: model, layout: layout, hotSpot: spot))
                #expect(hovered.pillRect == pill, "\(caseName) w=\(Int(canvasWidth)) spot=\(spot): pill shifted")
                #expect(hovered.dropButtonRect == drop, "\(caseName) w=\(Int(canvasWidth)) spot=\(spot): drop shifted")
            }
        }
    }

    // MARK: - 4. Two Changed Orders Close Together

    @Test("Two changed orders close together never overlap, never shift, and each × drops only its own change", arguments: [
        ("left-daily", BarInterval.day1),
        ("right-intraday", BarInterval.minute5)
    ])
    func twoChangedOrdersCloseTogether(caseName: String, interval: BarInterval) throws {
        let bars = Self.makeBars(interval: interval)
        let px = bars[bars.count / 2].close
        let o1 = ChartTaggedLine(
            id: "o:1",
            price: px,
            label: "\u{2192} \(KeelFormat.price(px)) \u{00B7} Modify\u{2026}",
            tone: .buyOrder,
            tagPlacement: .plotTrailing,
            isDraggable: true,
            showsPendingDropButton: true
        )
        let o2 = ChartTaggedLine(
            id: "o:2",
            price: px - 0.05,
            label: "\u{2192} \(KeelFormat.price(px - 0.05)) \u{00B7} Modify\u{2026}",
            tone: .sellOrder,
            tagPlacement: .plotTrailing,
            isDraggable: true,
            showsPendingDropButton: true
        )
        let model = Self.makeModel(interval: interval, lines: [o1, o2], bars: bars)
        let canvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 760, height: 340), model: model, style: .full)
        let window = Self.hostCanvas(canvas)
        defer { window.orderOut(nil) }

        var dropped: [String] = []
        canvas.onLinePendingDrop = { dropped.append($0) }

        let plan0 = canvas.currentOverlayPlan
        let e1 = try Self.entry(for: "o:1", in: plan0)
        let e2 = try Self.entry(for: "o:2", in: plan0)
        let p1 = try #require(e1.pillRect)
        let d1 = try #require(e1.dropButtonRect)
        let p2 = try #require(e2.pillRect)
        let d2 = try #require(e2.dropButtonRect)

        #expect(!p1.union(d1).intersects(p2.union(d2)), "\(caseName): close tags overlapped")

        // Hover across every piece of both tags and confirm neither tag nor × moves.
        for pt in [
            CGPoint(x: p1.midX, y: p1.midY),
            CGPoint(x: p1.maxX + 1.5, y: p1.midY),
            CGPoint(x: d1.midX, y: d1.midY),
            CGPoint(x: p2.midX, y: p2.midY),
            CGPoint(x: p2.maxX + 1.5, y: p2.midY),
            CGPoint(x: d2.midX, y: d2.midY)
        ] {
            canvas.simulateHover(at: pt)
            let now1 = try Self.entry(for: "o:1", in: canvas.currentOverlayPlan)
            let now2 = try Self.entry(for: "o:2", in: canvas.currentOverlayPlan)
            #expect(now1.pillRect == p1 && now1.dropButtonRect == d1, "\(caseName): o:1 moved at \(pt)")
            #expect(now2.pillRect == p2 && now2.dropButtonRect == d2, "\(caseName): o:2 moved at \(pt)")
        }

        // Clicking o:2's × drops only o:2; clicking o:1's × drops only o:1.
        canvas.simulateHover(at: CGPoint(x: d2.midX, y: d2.midY))
        canvas.simulateClick(at: CGPoint(x: d2.midX, y: d2.midY))
        #expect(dropped == ["o:2"])

        canvas.simulateHover(at: CGPoint(x: d1.midX, y: d1.midY))
        canvas.simulateClick(at: CGPoint(x: d1.midX, y: d1.midY))
        #expect(dropped == ["o:2", "o:1"])
    }

    // MARK: - 5. Price Far Off the Scale

    @Test("Changed orders far above and far below the price scale keep fixed × inside plot", arguments: [
        ("left-daily", BarInterval.day1),
        ("right-intraday", BarInterval.minute5)
    ])
    func priceFarOffScaleKeepsFixedDropInsidePlot(caseName: String, interval: BarInterval) throws {
        let bars = Self.makeBars(interval: interval)
        let highOff = ChartTaggedLine(
            id: "o:high",
            price: 420.0,
            label: "\u{2192} 420.00 \u{00B7} Modify\u{2026}",
            tone: .sellOrder,
            tagPlacement: .plotTrailing,
            isDraggable: true,
            showsPendingDropButton: true,
            includeInAutoScale: false
        )
        let lowOff = ChartTaggedLine(
            id: "o:low",
            price: 45.0,
            label: "\u{2192} 45.00 \u{00B7} Modify\u{2026}",
            tone: .buyOrder,
            tagPlacement: .plotTrailing,
            isDraggable: true,
            showsPendingDropButton: true,
            includeInAutoScale: false
        )
        let model = Self.makeModel(interval: interval, lines: [highOff, lowOff], bars: bars)
        let canvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 760, height: 340), model: model, style: .full)
        let window = Self.hostCanvas(canvas)
        defer { window.orderOut(nil) }

        var dropped: [String] = []
        canvas.onLinePendingDrop = { dropped.append($0) }

        let layout = canvas.currentLayout
        let plotRect = ChartMath.safeRect(x: layout.frame.plot.x, y: layout.frame.plot.y, width: layout.frame.plot.width, height: layout.frame.plot.height)
        let plan0 = canvas.currentOverlayPlan
        let highEntry = try Self.entry(for: "o:high", in: plan0)
        let lowEntry = try Self.entry(for: "o:low", in: plan0)
        #expect(highEntry.offRange == .above)
        #expect(lowEntry.offRange == .below)

        let highPill = try #require(highEntry.pillRect)
        let highDrop = try #require(highEntry.dropButtonRect)
        let lowPill = try #require(lowEntry.pillRect)
        let lowDrop = try #require(lowEntry.dropButtonRect)

        #expect(plotRect.contains(highPill) && plotRect.contains(highDrop))
        #expect(plotRect.contains(lowPill) && plotRect.contains(lowDrop))

        for (id, pill, drop) in [("o:high", highPill, highDrop), ("o:low", lowPill, lowDrop)] {
            canvas.simulateHover(at: CGPoint(x: pill.midX, y: pill.midY))
            let onLabel = try Self.entry(for: id, in: canvas.currentOverlayPlan)
            #expect(onLabel.pillRect == pill && onLabel.dropButtonRect == drop, "\(caseName) \(id): moved on label hover")

            canvas.simulateHover(at: CGPoint(x: drop.midX, y: drop.midY))
            let onDrop = try Self.entry(for: id, in: canvas.currentOverlayPlan)
            #expect(onDrop.pillRect == pill && onDrop.dropButtonRect == drop, "\(caseName) \(id): moved on drop hover")

            canvas.simulateClick(at: CGPoint(x: drop.midX, y: drop.midY))
        }
        #expect(dropped == ["o:high", "o:low"])
    }

    // MARK: - 6. Labels Without × Behave As Today

    @Test("Labels without × keep existing grip behavior: draggable grows on hover, avg cost and tile never grow")
    func labelsWithoutDropButtonKeepExistingBehavior() throws {
        let bars = Self.makeBars(interval: .day1)
        let px = bars[bars.count / 2].close
        let alertLine = ChartTaggedLine(id: "a:1", price: px + 2.0, label: "Alert \(KeelFormat.price(px + 2.0))", tone: .alert, tagPlacement: .plotTrailing, isDraggable: true, showsBellIcon: true)
        let avgLine = ChartTaggedLine(id: "avg", price: px - 2.0, label: "Avg \(KeelFormat.price(px - 2.0)) \u{00B7} 600", tone: .averageCost, tagPlacement: .plotTrailing, isDraggable: false)
        let model = Self.makeModel(interval: .day1, lines: [alertLine, avgLine], bars: bars)
        let size = CGSize(width: 760, height: 340)

        let fullLayout = ChartResolvedLayout.build(model: model, style: .full, size: size)
        let restPlan = ChartOverlays.plan(model: model, layout: fullLayout, hotSpot: nil)
        let alertRest = try Self.entry(for: "a:1", in: restPlan)
        let avgRest = try Self.entry(for: "avg", in: restPlan)
        #expect(!alertRest.showsGripDots && alertRest.dropButtonRect == nil)
        #expect(!avgRest.showsGripDots && avgRest.dropButtonRect == nil)

        let alertHoverPlan = ChartOverlays.plan(model: model, layout: fullLayout, hotSpot: .label("a:1"))
        let alertHover = try Self.entry(for: "a:1", in: alertHoverPlan)
        #expect(alertHover.showsGripDots)
        #expect(abs((try #require(alertHover.pillRect).width) - ((try #require(alertRest.pillRect).width) + 16.0)) < 0.001)
        #expect(try Self.entry(for: "avg", in: alertHoverPlan).pillRect == avgRest.pillRect)

        // Average cost never shows grip even if hotSpot mentions it.
        let avgHover = try Self.entry(for: "avg", in: ChartOverlays.plan(model: model, layout: fullLayout, hotSpot: .label("avg")))
        #expect(!avgHover.showsGripDots && avgHover.pillRect == avgRest.pillRect)

        // Charts tile never shows grip, even for draggable lines.
        let tileLayout = ChartResolvedLayout.build(model: model, style: .tile, size: CGSize(width: 420, height: 240))
        let tileHover = try Self.entry(for: "a:1", in: ChartOverlays.plan(model: model, layout: tileLayout, hotSpot: .label("a:1")))
        #expect(!tileHover.showsGripDots)
    }

    // MARK: - 7. ChartLiveTickViews Parity With Changed Order Tag & ×

    @Test("ChartLiveTickViews matches single-pass rendering for changed order tag and × across hover and live ticks", arguments: [
        ("right-intraday-dark", BarInterval.minute5, true),
        ("right-intraday-light", BarInterval.minute5, false),
        ("left-daily-dark", BarInterval.day1, true)
    ])
    func liveTickViewsMatchSinglePassForChangedOrderDropButton(
        caseName: String,
        interval: BarInterval,
        isDark: Bool
    ) throws {
        var bars = Self.makeBars(interval: interval, count: 80)
        let last = try #require(bars.last).close
        // Put the changed order right at the last price so the dotted last-price hairline crosses both pill and ×!
        let changed = ChartTaggedLine(
            id: "o:1",
            price: last,
            label: "\u{2192} \(KeelFormat.price(last)) \u{00B7} Modify\u{2026}",
            tone: .sellOrder,
            tagPlacement: .plotTrailing,
            isDraggable: true,
            showsPendingDropButton: true
        )
        let size = CGSize(width: 680, height: 320)
        let appearance = try #require(NSAppearance(named: isDark ? .darkAqua : .aqua))
        let model = Self.makeModel(interval: interval, lines: [changed], bars: bars, gapRightBars: 2.0)
        let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: .full, theme: .default)
        canvas.backingScaleOverrideForTests = 2.0
        let window = Self.hostCanvas(canvas, appearance: appearance)
        defer { window.orderOut(nil) }

        let initial = try Self.entry(for: "o:1", in: canvas.currentOverlayPlan)
        let drop = try #require(initial.dropButtonRect)
        let pill = try #require(initial.pillRect)

        // Hover the × button so hotSpot == .drop("o:1"), then apply live ticks crossing the button.
        canvas.simulateHover(at: CGPoint(x: drop.midX, y: drop.midY))
        appearance.performAsCurrentDrawingAppearance {
            window.contentView?.displayIfNeeded()
        }

        for tick in 1...6 {
            var forming = bars[bars.count - 1]
            let nextClose = last + Double(tick - 3) * 0.04
            forming = Bar(
                timestamp: forming.timestamp,
                open: forming.open,
                high: max(forming.high, nextClose),
                low: min(forming.low, nextClose),
                close: nextClose,
                volume: forming.volume + 500,
                interval: forming.interval
            )
            bars[bars.count - 1] = forming
            var nextModel = canvas.model
            nextModel.bars = bars
            nextModel.lastPrice = nextClose
            appearance.performAsCurrentDrawingAppearance {
                canvas.model = nextModel
            }
        }

        // After live ticks, the × rect must still be identical and pixels must match single-pass drawing.
        let after = try Self.entry(for: "o:1", in: canvas.currentOverlayPlan)
        #expect(after.pillRect == pill && after.dropButtonRect == drop, "\(caseName): tag or × moved on live ticks")

        let composite = Self.renderCompositeWithStrips(canvas: canvas, scale: 2.0, appearance: appearance)
        let single = Self.renderSinglePass(model: canvas.model, theme: .default, size: size, scale: 2.0, appearance: appearance, hotSpot: .drop("o:1"))
        // Compare pixels inside the drop button region (expanded by 4 pt) to verify exact single-pass parity.
        let diff = Self.maxChannelDiff(composite, single, inPoints: drop.insetBy(dx: -4, dy: -4), scale: 2.0)
        #expect(diff.maxDiff <= 2, "\(caseName): live-tick strip mismatch on × button: maxDiff=\(diff.maxDiff) at \(diff.firstSpot)")
    }

    // MARK: - Bitmap Parity Helpers

    private static func makeBitmapRep(size: CGSize, scale: CGFloat) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(round(size.width * scale)),
            pixelsHigh: Int(round(size.height * scale)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 32
        )!
        let srgb = rep.retagging(with: .sRGB) ?? rep
        srgb.size = size
        return srgb
    }

    private static func renderSinglePass(
        model: ChartCanvasModel,
        theme: KeelTheme,
        size: CGSize,
        scale: CGFloat,
        appearance: NSAppearance,
        hotSpot: ChartHotSpot?
    ) -> NSBitmapImageRep {
        let rep = makeBitmapRep(size: size, scale: scale)
        let layout = ChartResolvedLayout.build(model: model, style: .full, size: size)
        let plan = ChartOverlays.plan(model: model, layout: layout, hotSpot: hotSpot)
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        appearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            ChartDrawing.drawStaticHistoricalLayer(in: cg, model: model, layout: layout, theme: theme)
            ChartDrawing.drawLiveLastBarLayer(in: cg, model: model, layout: layout, theme: theme)
            ChartOverlays.draw(in: cg, model: model, layout: layout, plan: plan, theme: theme, hotSpot: hotSpot, pressed: nil, skipLiveTickOverlays: false)
            NSGraphicsContext.restoreGraphicsState()
        }
        return rep
    }

    private static func renderCompositeWithStrips(
        canvas: ChartCanvasView,
        scale: CGFloat,
        appearance: NSAppearance
    ) -> NSBitmapImageRep {
        let size = canvas.bounds.size
        let rep = makeBitmapRep(size: size, scale: scale)
        canvas.backingScaleOverrideForTests = scale
        canvas.appearance = appearance
        canvas.layoutSubtreeIfNeeded()
        canvas.viewWillDraw()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        appearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            canvas.draw(canvas.bounds)
            @MainActor func drawTree(_ view: NSView) {
                for sub in view.subviews where !sub.isHidden && sub.frame.width > 0 && sub.frame.height > 0 {
                    // Compare `ChartCanvasView` + `ChartLiveTickViews` strips against single-pass (excluding `ChartPointerViews` crosshair overlays).
                    let name = String(describing: type(of: sub))
                    guard name.contains("ChartLiveStrip") else { continue }
                    cg.saveGState()
                    cg.translateBy(x: sub.frame.minX, y: sub.frame.minY)
                    cg.clip(to: CGRect(origin: .zero, size: sub.frame.size))
                    if !sub.wantsUpdateLayer { sub.draw(sub.bounds) }
                    drawTree(sub)
                    cg.restoreGState()
                }
            }
            drawTree(canvas)
            NSGraphicsContext.restoreGraphicsState()
        }
        return rep
    }

    private static func maxChannelDiff(
        _ a: NSBitmapImageRep,
        _ b: NSBitmapImageRep,
        inPoints rect: CGRect,
        scale: CGFloat
    ) -> (maxDiff: Int, firstSpot: String) {
        let minX = max(0, Int(floor(rect.minX * scale)))
        let maxX = min(min(a.pixelsWide, b.pixelsWide), Int(ceil(rect.maxX * scale)))
        let minY = max(0, Int(floor(rect.minY * scale)))
        let maxY = min(min(a.pixelsHigh, b.pixelsHigh), Int(ceil(rect.maxY * scale)))
        guard let da = a.bitmapData, let db = b.bitmapData, minX < maxX, minY < maxY else { return (255, "empty") }
        var maxD = 0
        var first = ""
        for y in minY..<maxY {
            let rowA = da.advanced(by: y * a.bytesPerRow)
            let rowB = db.advanced(by: y * b.bytesPerRow)
            for x in minX..<maxX {
                let off = x * 4
                let d = max(
                    abs(Int(rowA[off]) - Int(rowB[off])),
                    max(abs(Int(rowA[off + 1]) - Int(rowB[off + 1])), abs(Int(rowA[off + 2]) - Int(rowB[off + 2])))
                )
                if d > maxD {
                    maxD = d
                    first = "(\(x),\(y)) A=(\(rowA[off]),\(rowA[off + 1]),\(rowA[off + 2])) B=(\(rowB[off]),\(rowB[off + 1]),\(rowB[off + 2]))"
                }
            }
        }
        return (maxD, first)
    }
}
