import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A221 through real hidden windows: dragging an order line on Trade (both left-side and right-side tags)
/// or changing an order in the Order Window keeps the × button in one fixed place across pointer moves,
/// gap clicks do nothing, clicking where the × was first drawn drops the change, and VoiceOver exposes the same rect.
@Suite("Using the app: the × beside a tag stays where it is (A221)", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct UsingDropButtonStaysA221Tests {
    private func spot(_ rect: CGRect, in view: NSView) -> Spot {
        let place = userRect(rect, of: view)
        return .at(place.midX, place.midY)
    }

    private func spotAt(_ point: CGPoint, in view: NSView) -> Spot {
        let winPt = view.convert(point, to: nil)
        return .at(winPt.x, (view.window?.frame.height ?? 0) - winPt.y)
    }

    private func userRect(_ rect: CGRect, of view: NSView) -> CGRect {
        let frame = view.convert(rect, to: nil)
        return CGRect(x: frame.minX, y: (view.window?.frame.height ?? 0) - frame.maxY, width: frame.width, height: frame.height)
    }

    private func parked(_ id: String, _ user: AppUser) -> BrokerOrderPatch? {
        user.store.portfolioState.pendingModificationsByOrderId[id]?.patch
    }

    private func opensTradeAndDragsOrder(tagsAtLeft: Bool, _ user: AppUser) async throws -> (canvas: ChartCanvasView, orderId: String) {
        await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        if tagsAtLeft {
            user.store.selectTradeChartInterval("D")
        } else {
            user.store.selectTradeChartInterval("5m")
        }
        let canvas = user.controller.tradePageViewController.chartCanvasView
        #expect(await user.waits { canvas.placedTags.contains { $0.lineId?.hasPrefix("o:") == true } })
        await user.settle()
        let line = try #require(canvas.model.lines.first { $0.isDraggable && $0.id.hasPrefix("o:") })
        let entry = try #require(canvas.currentOverlayPlan.plotLineEntries.first { $0.line.id == line.id })
        let pill = try #require(entry.pillRect)
        try await user.holdMouse(on: spot(pill, in: canvas))
        await user.dragPointer(by: CGVector(dx: 0, dy: -16))
        await user.letGo()
        let orderId = String(line.id.dropFirst(2))
        #expect(await user.waits { parked(orderId, user) != nil })
        #expect(await user.waits { canvas.placedTags.contains { $0.lineId == line.id && $0.dropButtonFrame != nil } })
        await user.settle()
        return (canvas, orderId)
    }

    @Test("Trade real window: drag order line, move pointer point by point from label to ×, click where × was first drawn, change drops", arguments: [
        (true, AppLanguageChoice.english),
        (true, AppLanguageChoice.simplifiedChinese),
        (false, AppLanguageChoice.english)
    ])
    func tradeSlowWalkAndClickWhereDropWasFirstDrawn(tagsAtLeft: Bool, language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let ordersBefore = await user.broker.openOrders()
            let (canvas, orderId) = try await opensTradeAndDragsOrder(tagsAtLeft: tagsAtLeft, user)
            let lineId = "o:\(orderId)"

            // Move pointer away from the tag first so we measure where × is drawn at rest.
            let plot = canvas.currentLayout.frame.plot
            let plotMidX = (plot.minX + plot.maxX) * 0.5
            try await user.hover(over: spotAt(CGPoint(x: plotMidX, y: plot.maxY - 12), in: canvas))

            let firstEntry = try #require(canvas.currentOverlayPlan.plotLineEntries.first { $0.line.id == lineId })
            let firstPill = try #require(firstEntry.pillRect)
            let firstDrop = try #require(firstEntry.dropButtonRect)
            #expect(firstEntry.showsGripDots)
            #expect(firstDrop.size == CGSize(width: ChartButtonLook.miniHeight, height: ChartButtonLook.miniHeight))
            #expect(abs(firstDrop.minX - (firstPill.maxX + 3.0)) < 0.001)
            if tagsAtLeft {
                #expect(firstPill.minX < CGFloat(plotMidX))
            } else {
                #expect(firstDrop.maxX > CGFloat(plotMidX))
            }

            let expectedDropTip = user.store.localizer.string("chart.tip.dropChange")
            let y = firstDrop.midY
            var litTransitions = 0
            var wasLit = false

            // Move point by point from inside the label, over the 3 pt gap, onto the ×.
            let startX = Int(floor(firstPill.maxX)) - 14
            let endX = Int(floor(firstDrop.maxX)) - 1
            for xInt in startX...endX {
                let pt = CGPoint(x: CGFloat(xInt) + 0.5, y: y)
                try await user.hover(over: spotAt(pt, in: canvas))
                let now = try #require(canvas.currentOverlayPlan.plotLineEntries.first { $0.line.id == lineId })
                #expect(now.pillRect == firstPill, "x=\(pt.x): pill moved from \(firstPill) to \(String(describing: now.pillRect))")
                #expect(now.dropButtonRect == firstDrop, "x=\(pt.x): drop moved from \(firstDrop) to \(String(describing: now.dropButtonRect))")

                let isLit = canvas.toolTip == expectedDropTip
                if pt.x >= firstPill.maxX && pt.x < firstDrop.minX {
                    #expect(!isLit, "x=\(pt.x): × must not light in the 3 pt gap")
                    #expect(canvas.toolTip == nil, "x=\(pt.x): gap should show no tooltip")
                } else if firstDrop.contains(pt) {
                    #expect(isLit, "x=\(pt.x): × must stay lit on the button")
                }
                if isLit != wasLit {
                    litTransitions += 1
                    wasLit = isLit
                }
            }
            #expect(litTransitions == 1, "Expected single enter transition onto × without flicker, got \(litTransitions)")

            // Click in the 3 pt gap: does nothing (change stays, no review sheet, no pinned bar).
            let gapMid = CGPoint(x: firstPill.maxX + 1.5, y: y)
            try await user.click(spotAt(gapMid, in: canvas))
            #expect(parked(orderId, user) != nil, "Clicking in the gap must not drop the change")
            #expect(user.store.overlays.sheet == nil && user.store.trading.review == nil, "Clicking in the gap must not open review")
            #expect(canvas.model.pinnedBar == nil, "Clicking in the gap must not pin a bar")

            // Click where the × was FIRST drawn: the change is dropped cleanly.
            try await user.click(spot(firstDrop, in: canvas))
            #expect(await user.waits { parked(orderId, user) == nil })
            #expect(await user.waits { !canvas.placedTags.contains { $0.lineId == lineId && $0.dropButtonFrame != nil } })

            // ⌘Z brings the dropped change back (A109 / A217).
            await user.press("z", .command)
            #expect(await user.waits { parked(orderId, user) != nil })
            #expect(await user.broker.openOrders() == ordersBefore)
        }
    }

    @Test("Trade real window: VoiceOver exposes × button at exact drawn rect and pressing it drops the change")
    func tradeVoiceOverDropButton() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let (canvas, orderId) = try await opensTradeAndDragsOrder(tagsAtLeft: true, user)
            let lineId = "o:\(orderId)"
            let entry = try #require(canvas.currentOverlayPlan.plotLineEntries.first { $0.line.id == lineId })
            let pill = try #require(entry.pillRect)
            let drop = try #require(entry.dropButtonRect)

            let expectedScreenRect = canvas.keelAccessibilityScreenFrame(for: drop)
            let button = try #require(
                (canvas.accessibilityChildren() ?? [])
                    .compactMap { $0 as? KeelChoiceElement }
                    .first { $0.accessibilityRole() == .button && $0.accessibilityFrame() == expectedScreenRect }
            )
            #expect(button.accessibilityLabel() == user.store.localizer.string("chart.tip.dropChange"))

            let dropScreenPt = user.window.convertPoint(toScreen: canvas.convert(CGPoint(x: drop.midX, y: drop.midY), to: nil))
            let hitDrop = canvas.accessibilityHitTest(dropScreenPt) as? NSAccessibilityElement
            #expect(hitDrop?.accessibilityRole() == .button)
            #expect(hitDrop?.accessibilityFrame() == expectedScreenRect)

            let gapScreenPt = user.window.convertPoint(toScreen: canvas.convert(CGPoint(x: pill.maxX + 1.5, y: drop.midY), to: nil))
            let hitGap = canvas.accessibilityHitTest(gapScreenPt) as? NSAccessibilityElement
            #expect(hitGap == nil)

            #expect(button.accessibilityPerformPress())
            #expect(await user.waits { parked(orderId, user) == nil })
        }
    }

    @Test("Order window chart: changed order × stays put, shows tooltip, ignores gap clicks, and drops on click")
    func orderWindowChartDropButton() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let order = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == "AAPL" && $0.limitPrice != nil && $0.status.isWorking })
            #expect(await user.store.openOrderChange(id: order.id))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.settle()

            let limit = try #require(order.limitPrice)
            let limitLabel = user.store.localizer.string("ticket.change.limitPrice")
            let field = try #require(
                user.sight.views(of: NSTextField.self, in: user.controller.orderWindowSheetController.view)
                    .compactMap { $0 as? NSTextField }
                    .first { $0.accessibilityLabel() == limitLabel || $0.cell?.accessibilityLabel() == limitLabel }
            )
            try await user.click(.view(field))
            await user.press("a", .command)
            await user.type(KeelFormat.price(limit + 1))
            await user.settle()

            let canvas = user.controller.orderWindowSheetController.leftColumnView.chartCanvasView
            #expect(await user.waits { canvas.placedTags.contains { $0.dropButtonFrame != nil } })
            let entry = try #require(canvas.currentOverlayPlan.plotLineEntries.first { $0.dropButtonRect != nil })
            let firstPill = try #require(entry.pillRect)
            let firstDrop = try #require(entry.dropButtonRect)
            #expect(entry.showsGripDots)
            #expect(firstDrop.size == CGSize(width: ChartButtonLook.miniHeight, height: ChartButtonLook.miniHeight))

            try await user.hover(over: spot(firstPill, in: canvas))
            let onLabel = try #require(canvas.currentOverlayPlan.plotLineEntries.first { $0.line.id == entry.line.id })
            #expect(onLabel.pillRect == firstPill && onLabel.dropButtonRect == firstDrop)

            try await user.hover(over: spotAt(CGPoint(x: firstPill.maxX + 1.5, y: firstDrop.midY), in: canvas))
            #expect(canvas.toolTip == nil)
            try await user.click(spotAt(CGPoint(x: firstPill.maxX + 1.5, y: firstDrop.midY), in: canvas))
            #expect(parked(order.id, user) != nil)

            try await user.hover(over: spot(firstDrop, in: canvas))
            #expect(canvas.toolTip == user.store.localizer.string("chart.tip.dropChange"))
            let onDrop = try #require(canvas.currentOverlayPlan.plotLineEntries.first { $0.line.id == entry.line.id })
            #expect(onDrop.pillRect == firstPill && onDrop.dropButtonRect == firstDrop)

            try await user.click(spot(firstDrop, in: canvas))
            #expect(await user.waits { parked(order.id, user) == nil })
        }
    }

    // MARK: - Pictures

    @Test("Pictures a221-*: Trade with a changed order (pointer elsewhere, on label, on ×) in dark and light", arguments: [
        AppearanceThemeChoice.dark,
        AppearanceThemeChoice.light
    ])
    func pictures(theme: AppearanceThemeChoice) async throws {
        guard let place = ProcessInfo.processInfo.environment["KEEL_A221_PICTURES"] else { return }
        try FileManager.default.createDirectory(atPath: place, withIntermediateDirectories: true)
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(theme: theme, language: .english)) { user in
            user.marketMoves = false
            let (canvas, orderId) = try await opensTradeAndDragsOrder(tagsAtLeft: true, user)
            let lineId = "o:\(orderId)"
            let entry = try #require(canvas.currentOverlayPlan.plotLineEntries.first { $0.line.id == lineId })
            let pill = try #require(entry.pillRect)
            let drop = try #require(entry.dropButtonRect)
            let plot = canvas.currentLayout.frame.plot
            let plotMidX = (plot.minX + plot.maxX) * 0.5

            // 1. Pointer elsewhere
            try await user.hover(over: spotAt(CGPoint(x: plotMidX, y: plot.maxY - 24), in: canvas))
            try user.takesPicture(to: URL(fileURLWithPath: "\(place)/a221-trade-elsewhere-\(theme.rawValue).png"))

            // 2. Pointer on the label
            try await user.hover(over: spot(pill, in: canvas))
            try user.takesPicture(to: URL(fileURLWithPath: "\(place)/a221-trade-label-\(theme.rawValue).png"))

            // 3. Pointer on the ×
            try await user.hover(over: spot(drop, in: canvas))
            try user.takesPicture(to: URL(fileURLWithPath: "\(place)/a221-trade-drop-\(theme.rawValue).png"))
        }
    }
}
