import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Step A64: the bar and the head of the chart, its labels and its cards answer the way the prototype does.
@Suite("Using the app: the bar, the labels and the cards of the chart")
@MainActor
struct UsingTheChartBarTests {
    private func page(_ user: AppUser) -> TradePageViewController { user.controller.tradePageViewController }
    private func chart(_ user: AppUser) -> ChartCanvasView { page(user).chartCanvasView }
    private func bar(_ user: AppUser) -> ChartToolbarView { page(user).chartToolbarView }

    private func opensTrade(_ user: AppUser) async throws {
        try await user.chooses("View", "Trade")
        await user.store.market.settled()
        await user.settle()
    }

    private func spot(_ rect: CGRect, in canvas: ChartCanvasView) -> Spot {
        let place = canvas.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        return .at(place.x, (canvas.window?.frame.height ?? 0) - place.y)
    }

    @Test("A button of the bar acts when it is let go over it, not when it is pressed and not when the pointer has left")
    func actsWhenLetGo() async throws {
        try await AppUser.opensKeel { user in
            try await opensTrade(user)
            #expect(user.store.tradeChartState.instance().intervalId == "5m")
            try await user.holdMouse(on: .named("15 minutes"))
            #expect(user.store.tradeChartState.instance().intervalId == "5m")
            await user.letGo()
            #expect(user.store.tradeChartState.instance().intervalId == "15m")

            try await user.holdMouse(on: .named("5 minutes"))
            await user.dragPointer(by: CGVector(dx: 0, dy: 90))
            await user.letGo()
            #expect(user.store.tradeChartState.instance().intervalId == "15m")

            try await user.holdMouse(on: .named("5 minutes"))
            #expect(user.store.tradeChartState.instance().intervalId == "15m")
            await user.letGo()
            #expect(user.store.tradeChartState.instance().intervalId == "5m")
        }
    }

    @Test("Tab goes through the three bar groups: Space presses what has the ring, the arrows choose inside each group; a click takes no focus")
    func keyboard() async throws {
        try await AppUser.opensKeel { user in
            try await opensTrade(user)
            let bar = self.bar(user)
            try await user.click(.named("15 minutes"))
            #expect(user.window.firstResponder !== bar.pinnedStripView)
            user.store.selectTradeChartInterval("5m")
            await user.settle()

            let rangeFirst: NSView = bar.rangePullButton.isHidden ? bar.rangeStripView : bar.rangePullButton
            #expect(user.window.makeFirstResponder(bar.pinnedStripView))
            await user.press(.right)
            #expect(user.store.tradeChartState.instance().intervalId == "15m")
            await user.press(.left)
            #expect(user.store.tradeChartState.instance().intervalId == "5m")

            // Group 2 includes More at the right end via arrows + Space.
            await user.press(.right) // 15m
            await user.press(.right) // 1h
            await user.press(.right) // More
            await user.press(.space)
            #expect(await user.nowSees(.kind(ChartIntervalPopover.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ChartIntervalPopover.self)))
            user.store.selectTradeChartInterval("5m")
            await user.settle()

            #expect(user.window.makeFirstResponder(rangeFirst))
            var seen: [NSView] = [rangeFirst]
            for _ in 0..<2 {
                await user.press(.tab)
                if let view = user.window.firstResponder as? NSView { seen.append(view) }
            }
            #expect(seen == [
                rangeFirst, bar.pinnedStripView, bar.toolsGroupView
            ])
            await user.press(.space)
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))
        }
    }

    @Test("More looks pressed as long as its popover is open")
    func moreStaysPressed() async throws {
        try await AppUser.opensKeel { user in
            try await opensTrade(user)
            #expect(!bar(user).pinnedStripView.isMoreShowingOpen)
            try await user.click("More")
            #expect(bar(user).pinnedStripView.isMoreShowingOpen)
            await user.press(.escape)
            #expect(!bar(user).pinnedStripView.isMoreShowingOpen)
        }
    }

    @Test("A label shows its grip under the pointer and moves its line; a tool gets the drag that begins on the line itself")
    func labelsAndTools() async throws {
        try await AppUser.opensKeel { user in
            try await opensTrade(user)
            user.marketMoves = false
            let canvas = chart(user)
            let line = try #require(canvas.model.lines.first { $0.isDraggable && $0.tone == .alert })
            @MainActor func tag() throws -> ChartPlacedTag { try #require(canvas.placedTags.first { $0.lineId == line.id }) }
            let narrow = try tag().frame
            try await user.hover(over: spot(narrow, in: canvas))
            #expect(try tag().frame.width == narrow.width + 16)
            try await user.hover(over: .view(canvas).part(0.3, 0.9))
            #expect(try tag().frame == narrow)

            let frame = canvas.currentLayout.frame
            let onLine = CGRect(x: canvas.bounds.width * 0.4, y: frame.y(forPrice: line.price), width: 0, height: 0)
            try await user.click("Measure")
            try await user.click(.row("Ruler"))
            try await user.holdMouse(on: spot(onLine, in: canvas))
            await user.dragPointer(by: CGVector(dx: 120, dy: 60))
            // While it is being drawn the card has its title, its words and its button.
            let live = try #require(canvas.currentOverlayPlan.toolDrawing)
            #expect(live.title == "Ruler" && live.clearButtonTitle == "Clear" && !live.rules.isEmpty)
            await user.letGo()
            #expect(canvas.model.lines.first { $0.id == line.id }?.price == line.price)
            #expect(canvas.model.toolOverlay != nil)

            // Clear says what it does and does it when it is let go.
            let clear = try #require(canvas.currentOverlayPlan.toolClearButtonRect)
            try await user.hover(over: spot(clear, in: canvas))
            #expect(canvas.toolTip == "Clear this drawing")
            try await user.holdMouse(on: spot(clear, in: canvas))
            #expect(canvas.model.toolOverlay != nil)
            await user.letGo()
            #expect(canvas.model.toolOverlay == nil)
        }
    }

    @Test("The cross beside a changed price says that it drops the change, and drops it")
    func dropsTheChange() async throws {
        try await AppUser.opensKeel { user in
            try await opensTrade(user)
            user.marketMoves = false
            let canvas = chart(user)
            let line = try #require(canvas.model.lines.first { $0.isDraggable && $0.id.hasPrefix("o:") })
            let tag = try #require(canvas.placedTags.first { $0.lineId == line.id })
            try await user.holdMouse(on: spot(tag.frame, in: canvas))
            await user.dragPointer(by: CGVector(dx: 0, dy: -16))
            await user.letGo()
            #expect(await user.waits { canvas.placedTags.contains { $0.dropButtonFrame != nil } })
            let cross = try #require(canvas.placedTags.compactMap(\.dropButtonFrame).first)
            #expect(cross.size == CGSize(width: ChartButtonLook.miniHeight, height: ChartButtonLook.miniHeight))
            try await user.hover(over: spot(cross, in: canvas))
            #expect(canvas.toolTip == "Drop the change; the order stays as it is")
            try await user.click(spot(cross, in: canvas))
            #expect(await user.waits { !canvas.placedTags.contains { $0.dropButtonFrame != nil } })
            #expect(canvas.model.lines.first { $0.id == line.id }?.price == line.price)
        }
    }

    @Test("The figures and buttons in the head say what they are")
    func headTips() async throws {
        try await AppUser.opensKeel { user in
            try await opensTrade(user)
            let head = page(user).quoteHeaderView
            var texts: Set<String> = []
            for x in stride(from: 4.0, to: head.buyButton.frame.minX - 4, by: 8) {
                try await user.hover(over: .view(head).part(x / head.bounds.width, 0.5))
                if let text = head.toolTip { texts.insert(text) }
            }
            #expect(texts.contains("Bid × ask, sizes in shares"), "\(texts)")
            let name = try #require(head.displayModel?.name)
            #expect(texts.contains(name), "\(texts)")
            #expect(head.optionsButton.toolTip == "Show the option chain")
            #expect(head.alertButton.toolTip?.hasPrefix("New Alert for NVDA:") == true)
        }
    }
}
