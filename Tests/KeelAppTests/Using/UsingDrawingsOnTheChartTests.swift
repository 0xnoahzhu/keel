import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` `G07`: what was drawn stays where it was drawn, a slow swipe moves the chart, and what stands on it can be asked.
@Suite("Using the app: drawings, swipes and tags of the chart")
@MainActor
struct UsingDrawingsOnTheChartTests {
    private func chart(_ user: AppUser) -> ChartCanvasView { user.controller.tradePageViewController.chartCanvasView }

    private func opensTrade(_ user: AppUser, _ interval: String = "5 minutes") async throws {
        try await user.chooses("View", "Trade")
        try await user.click(.named(interval))
        await user.store.market.settled()
        await user.settle()
    }

    /// The moments and prices the drawing on the chart stands on.
    private func drawn(_ user: AppUser) -> [String]? {
        let model = chart(user).model
        return model.toolOverlay.map { overlay in
            [overlay.start, overlay.end].map {
                "\(EasternWallTime(date: model.bars[$0.barIndex].timestamp).minuteOfDay) \(KeelFormat.price($0.price))"
            }
        }
    }

    @Test("A ruler stays on its moments: 15m, 1D, another symbol, older candles, Extended Hours, a new candle, a replay")
    func rulerStays() async throws {
        try await AppUser.opensKeel { user in
            try await opensTrade(user)
            try await user.click("Measure")
            try await user.click(.row("Ruler"))
            try await user.drag(.view(chart(user)).part(0.5, 0.5), to: .view(chart(user)).part(0.75, 0.3))
            let first = try #require(drawn(user))
            let firstOverlay = try #require(chart(user).model.toolOverlay)
            let texts = firstOverlay.ruleTexts
            let moment = chart(user).model.bars[firstOverlay.start.barIndex].timestamp

            try await user.click("15 minutes")
            await user.store.market.settled()
            await user.settle()
            let model = chart(user).model
            let start = try #require(model.toolOverlay?.start.barIndex)
            #expect(model.bars[start].timestamp <= moment && model.bars[start + 1].timestamp > moment)
            #expect(model.toolOverlay?.ruleTexts != texts, "the numbers are those of the candles it stands on now")

            try await user.click("Day")
            await user.store.market.settled()
            await user.settle()
            let daily = chart(user).model
            let day = try #require(daily.toolOverlay?.start.barIndex)
            #expect(day >= daily.bars.count - 3)

            try await user.click("5 minutes")
            await user.store.market.settled()
            await user.settle()
            #expect(drawn(user) == first)
            #expect(chart(user).model.toolOverlay?.ruleTexts == texts)

            // Another symbol does not show it.
            await user.store.selectSymbol("AAPL", page: .trade)
            await user.store.market.settled()
            await user.settle()
            #expect(chart(user).model.toolOverlay == nil)
            await user.store.selectSymbol("NVDA", page: .trade)
            await user.store.market.settled()
            await user.settle()
            #expect(drawn(user) == first)

            // Older candles join on the left.
            let count = chart(user).model.bars.count
            for _ in 0..<3 {
                chart(user).simulateScroll(deltaX: 3_000, deltaY: 0, at: CGPoint(x: 300, y: 100))
                await user.store.market.settled()
                await user.settle()
            }
            #expect(chart(user).model.bars.count > count)
            #expect(drawn(user) == first)

            // A new candle.
            let newest = try #require(chart(user).model.bars.last?.timestamp)
            user.clock.setNow(user.clock.now.addingTimeInterval(600))
            await user.marketMovesOnce()
            await user.store.market.settled()
            await user.settle()
            #expect(try #require(chart(user).model.bars.last?.timestamp) >= newest)
            #expect(drawn(user) == first)
        }
    }

    @Test("A ruler from before the open goes with Extended Hours and comes back; a replay before its end does not show it")
    func rulerOfTheMorning() async throws {
        try await AppUser.opensKeel { user in
            try await opensTrade(user)
            let bars = chart(user).model.bars
            @MainActor func bar(_ minute: Int) throws -> Int {
                try #require(bars.lastIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == minute })
            }
            let (start, end) = (try bar(8 * 60), try bar(11 * 60))
            user.store.drawOnTradeChart(.measure(.ruler), from: (start, bars[start].low), to: (end, bars[end].high), of: bars)
            await user.settle()
            let first = try #require(drawn(user))
            #expect(first.map { $0.prefix(3) } == ["480", "660"])

            user.store.setTradeChartExtendedHours(false)
            await user.store.market.settled()
            await user.settle()
            #expect(!chart(user).model.bars.isEmpty && chart(user).model.toolOverlay == nil)
            user.store.setTradeChartExtendedHours(true)
            await user.store.market.settled()
            await user.settle()
            #expect(drawn(user) == first)

            #expect(user.store.enterReplay(dayOffset: 0, relativeMinuteET: 10 * 60))
            await user.store.market.settled()
            await user.settle()
            #expect(!chart(user).model.bars.isEmpty && chart(user).model.toolOverlay == nil)
            #expect(user.store.enterReplay(dayOffset: 0, relativeMinuteET: 12 * 60))
            await user.store.market.settled()
            await user.settle()
            #expect(drawn(user) == first)
            _ = user.store.returnToLive()
            await user.store.market.settled()
            await user.settle()
            #expect(drawn(user) == first)
        }
    }

    @Test("Forty small steps of a swipe go as far as one of forty points, on Trade and on a tile")
    func slowSwipe() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            @MainActor func swipes(_ chart: ChartCanvasView, _ steps: [CGFloat]) async throws -> Double {
                let before = chart.shownPart.left
                let first = try #require(chart.model.bars.first?.timestamp)
                for step in steps { try await user.scroll(over: .view(chart).part(0.4, 0.4), right: step) }
                let joined = chart.model.bars.firstIndex { $0.timestamp == first } ?? 0
                return chart.shownPart.left - Double(joined) - before
            }
            @MainActor func checks(_ chart: ChartCanvasView) async throws {
                for _ in 0..<3 { chart.simulateMagnify(0.5, at: CGPoint(x: 200, y: 60)) }
                await user.settle()
                // A point the other way first: what is left of the swipe before is forgotten when the finger turns round.
                _ = try await swipes(chart, [-90])
                let quick = try await swipes(chart, [1, -40])
                let slow = try await swipes(chart, [1] + Array(repeating: -1, count: 40))
                #expect(quick < 0 && abs(slow - quick) < 1e-6, "\(quick) \(slow)")
                _ = try await swipes(chart, [1])
                let toAndFro = try await swipes(chart, Array(repeating: -1, count: 30) + Array(repeating: 1, count: 30))
                #expect(abs(toAndFro) < 1e-6, "\(toAndFro)")
            }
            try await opensTrade(user)
            try await checks(chart(user))

            try await user.chooses("View", "Charts")
            // At this width the set can stand in the menu behind the tabs (`A186`).
            let tabs = user.controller.chartsPageViewController.setTabs
            if tabs.overflowLabel != nil, !tabs.tabs.contains(where: { $0.name == "Index ETFs" }) {
                try await user.click(.named(tabs.overflowToolTip, in: ChartsSetTabsView.self))
                try await user.click(.named("Index ETFs", in: KeelMenuView.self))
            } else {
                try await user.click(.named("Index ETFs", in: ChartsSetTabsView.self))
            }
            await user.store.market.settled()
            await user.settle()
            let tile = try #require(canvases(in: user.window.contentView).first)
            try await checks(tile)
        }
    }

    /// A place on the chart, whatever lies there: the crosshair of the pointer may.
    private func spot(_ point: CGPoint, in canvas: ChartCanvasView) -> Spot {
        let place = canvas.convert(point, to: nil)
        return .at(place.x, (canvas.window?.frame.height ?? 0) - place.y)
    }

    private func canvases(in view: NSView?) -> [ChartCanvasView] {
        guard let view, !view.isHidden else { return [] }
        return (view as? ChartCanvasView).map { [$0] } ?? view.subviews.flatMap { canvases(in: $0) }
    }

    @Test("Every tag on the chart and the figures in the head say what they are; an order of TWS says why it stays")
    func toolTips() async throws {
        try await AppUser.opensKeel { user in
            try await opensTrade(user)
            await user.broker.addOrder(ofOtherProgram: try Order(
                id: "tws-1", orderId: 0, permId: 900_001, clientId: 0,
                contract: try #require(user.store.chartContract(forSymbol: "NVDA")), side: .buy, orderType: "LMT",
                totalQuantity: 10, limitPrice: 179.5
            ))
            #expect(await user.waits { chart(user).model.lines.contains { $0.id == "o:tws-1" } })
            user.marketMoves = false
            let canvas = chart(user)
            @MainActor func tip(at point: CGPoint) async throws -> String? {
                try await user.hover(over: spot(point, in: canvas))
                return canvas.toolTip
            }
            var kinds: Set<String> = []
            for line in canvas.model.lines {
                guard let tag = canvas.placedTags.first(where: { $0.lineId == line.id }) else { continue }
                let shown = try await tip(at: CGPoint(x: tag.frame.midX, y: tag.frame.midY))
                #expect(shown == line.tooltip && shown?.isEmpty == false, "\(line.id)")
                kinds.insert(String(line.id.prefix(2)))
            }
            #expect(kinds.isSuperset(of: ["o:", "a:"]), "\(kinds)")
            let foreign = try #require(canvas.model.lines.first { $0.id == "o:tws-1" })
            #expect(foreign.tooltip == user.store.phraseBook.outsideKeel && !foreign.isDraggable)

            let last = try #require(canvas.placedTags.first { $0.id == "axis-last-price" })
            #expect(try await tip(at: CGPoint(x: last.frame.midX, y: last.frame.midY)) == "Last price; time left in this bar")

            // The line itself, beside its label; nothing while it is held.
            let plot = canvas.currentLayout.frame.plot
            let own = try #require(canvas.model.lines.first {
                $0.isDraggable && (plot.minY + 20...plot.maxY - 20).contains(canvas.currentLayout.frame.y(forPrice: $0.price))
            })
            let y = canvas.currentLayout.frame.y(forPrice: own.price)
            let place = spot(CGPoint(x: canvas.bounds.width * 0.3, y: y), in: canvas)
            try await user.hover(over: place)
            #expect(canvas.toolTip == own.tooltip)
            // Only the label moves it, and it says nothing while it is held.
            let label = try #require(canvas.placedTags.first { $0.lineId == own.id })
            try await user.holdMouse(on: spot(CGPoint(x: label.frame.midX, y: label.frame.midY), in: canvas))
            await user.dragPointer(by: CGVector(dx: 0, dy: 12))
            #expect(canvas.toolTip == nil)
            await user.press(.escape)
            await user.letGo()

            let head = user.controller.tradePageViewController.quoteHeaderView
            var texts: Set<String> = []
            for x in stride(from: 4.0, to: head.bounds.width * 0.6, by: 8) {
                try await user.hover(over: .view(head).part(x / head.bounds.width, 0.5))
                if let text = head.toolTip { texts.insert(text) }
            }
            #expect(texts.contains { $0.hasPrefix("Last trade at ") }, "\(texts)")
        }
    }

    @Test("A tile says what a line is and does not ask for a drag that a tile does not have")
    func toolTipsOfATile() async throws {
        try await AppUser.opensKeel { user in
            let list = try await user.store.watchlistStore.createList(name: "Two", symbols: ["NVDA", "AAPL"])
            await user.store.navigate(to: .charts)
            await user.store.selectWatchlist(id: list.id)
            await user.store.market.settled()
            await user.settle()
            user.marketMoves = false
            let tile = try #require(user.controller.chartsPageViewController.gridView.tileViews.first)
            let canvas = try #require(tile.canvas)
            let y = canvas.currentLayout.frame.y(forPrice: 190)
            try await user.hover(over: spot(CGPoint(x: canvas.bounds.width * 0.3, y: y), in: canvas))
            #expect(tile.toolTip == "NVDA rises above 190.00")
            let lines = tile.content.context.lines
            #expect(lines.first { $0.kind == .order }?.tooltip.hasPrefix("Sell stop 172.00") == true, "\(lines.map(\.tooltip))")
            #expect(!lines.contains { $0.tooltip.contains("Drag") })
        }
    }

    @Test("Zoom In on 1Y begins from the year and clears the range without a jump; Zoom Out gives it back and loads older daily candles")
    func zoomOfAYear() async throws {
        try await AppUser.opensKeel { user in
            try await opensTrade(user)
            user.store.selectTradeChartRange(.oneYear)
            await user.store.market.settled()
            await user.settle()
            @MainActor func shown() -> Int { chart(user).currentLayout.frame.visibleCount }
            @MainActor func zoomItem(_ title: String) async throws -> Bool {
                try await user.rightClick(.view(chart(user)).part(0.4, 0.4))
                let item = try #require(user.store.overlays.contextMenu?.items.first { $0.title == title })
                if item.isEnabled { try await user.click(.row(title)) } else { await user.press(.escape) }
                await user.store.market.settled()
                await user.settle()
                return item.isEnabled
            }
            let year = shown()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)
            #expect(user.store.tradeChartState.instance().intervalId == "D" && year > 40)
            #expect(try await zoomItem("Zoom In"))
            // Range goes out while D stays lit; a quarter fewer candles (`A119`), empty room included.
            #expect(user.store.tradeChartState.instance().rangeId == nil && user.store.tradeChartState.instance().intervalId == "D")
            #expect(abs(chart(user).shownPart.count - Double(year + 3) / 1.25) < 1e-6 && shown() < year)
            #expect(try await zoomItem("Zoom Out"))
            #expect(shown() == year)
            var steps = 0
            while try await zoomItem("Zoom In"), steps < 25 { steps += 1 }
            #expect(abs(chart(user).shownPart.count - 5) < 1e-6 && steps < 25)
        }
    }

    @Test("After a restart the Trade chart has its interval and the option chain its columns; a file without them loads")
    func restart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-chart-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var file: URL?
        try await AppUser.opensKeel(folder: folder) { user in
            try await opensTrade(user, "15 minutes")
            user.store.chooseOptionChainColumns([.bid, .ask, .theta])
            await user.settle()
            await user.store.saveWorkspaceLayout()
            file = user.store.diskStore.layoutFileURL
        }
        try await AppUser.opensKeel(folder: folder) { user in
            #expect(user.store.tradeChartState.instance().intervalId == "15m")
            #expect(user.store.optionChainColumns.contains(.theta) && !user.store.optionChainColumns.contains(.delta))
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            await user.settle()
            let page = user.controller.tradePageViewController.optionChainViewController
            #expect(page.viewModel.chosenColumns == user.store.optionChainColumns)
        }
        let layout = try #require(file)
        var record = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: layout)) as? [String: Any])
        #expect(record.removeValue(forKey: "tradeInterval") as? String == "15m")
        #expect(record.removeValue(forKey: "chainColumns") != nil)
        try JSONSerialization.data(withJSONObject: record).write(to: layout)
        try await AppUser.opensKeel(folder: folder) { user in
            #expect(user.store.tradeChartState.instance().intervalId == "5m")
            #expect(user.store.optionChainColumns.contains(.delta))
        }
    }

    @Test("A pinned lens goes with its set, and the next Esc closes what is open", arguments: ["tabs", "sidebar", "another set deleted"])
    func lensAndEscape(way: String) async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Charts")
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            await user.store.market.settled()
            await user.settle()
            #expect(await user.store.toggleChartsLens())
            try await user.click(.kind(ChartTileView.self, number: 1))
            #expect(await user.waits { user.store.chartsGridState.pinnedLensIndex == 0 })
            #expect(user.store.overlays.activeTransientToolId == "charts.lens")

            let sets = await user.store.chartsGridViewModel().visibleTabSets
            let old = try #require(sets.first { $0.isSelected })
            let other = try #require(sets.first { !$0.isSelected })
            switch way {
            case "tabs": try await user.click(.named(other.name, in: ChartsSetTabsView.self))
            case "sidebar": #expect(await user.store.selectWatchlist(id: other.id))
            default:
                user.store.chartsGridState.pendingDeleteSetId = old.id
                #expect(await user.store.confirmPendingChartsSetDeletion())
            }
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.chartsGridState.activeSetId != old.id)
            #expect(user.store.chartsGridState.pinnedLensIndex == nil)

            user.store.toggleQuickLook()
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen }, "Esc went to a lens that is not there any more")
        }
    }
}
