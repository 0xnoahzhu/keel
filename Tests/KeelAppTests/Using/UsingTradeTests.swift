import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// The Trade page: chart, options, exercising. T1 to T4 are findings of `docs/dev/reviews/WALK-1.md`.
@Suite("Using the app: Trade")
@MainActor
struct UsingTradeTests {
    @Test("T1: Modify after dragging an order line leads to the review of the change")
    func modifyDraggedOrderLine() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("Day")
            try await user.drag(.named("Sell stop 172", in: ChartCanvasView.self), by: CGVector(dx: 0, dy: 20))
            try await user.click(.named("→", in: ChartCanvasView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.sees("Review Change"))
        }
    }

    @Test("T2: Exercise… in the menu of a held option opens the review")
    func exerciseHeldOption() async throws {
        try await AppUser.opensKeel { user in
            let put = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261211", strike: 170, right: .put)
            _ = try await user.store.placeOrder(BrokerOrderRequest(contract: put, side: .buy, orderType: "MKT", quantity: 1))
            let row = Spot.row("NVDA Dec 11 170 Put", in: PortfolioTableView.self)
            #expect(await user.nowSees(row))
            try await user.rightClick(row)
            #expect(await user.nowSees(.row("Exercise…")))
            for _ in 0..<5 { await user.press(.down) }
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.sees("Exercise Option"))
        }
    }

    @Test("T3: the chart stays where the wheel has put it while prices move")
    func chartStaysZoomed() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("5 minutes")
            let chart = user.controller.tradePageViewController.chartCanvasView
            let before = chart.currentLayout.frame.visibleCount
            for _ in 0..<3 { try await user.scroll(over: .view(chart), down: -5) }
            let zoomed = chart.currentLayout.frame.visibleCount
            #expect(zoomed < before)
            await user.marketMovesOnce()
            await user.waits(.seconds(1))
            #expect(chart.currentLayout.frame.visibleCount == zoomed)
            // Neither a click that pins a bar nor the next price gives the old view back.
            let from = chart.currentLayout.frame.fromIndex
            try await user.click(.view(chart).part(0.4, 0.5))
            await user.marketMovesOnce()
            #expect(chart.currentLayout.frame.visibleCount == zoomed)
            #expect(chart.currentLayout.frame.fromIndex == from)
        }
    }

    nonisolated static let intervals: [(String, Double)] = [
        ("10 seconds", 10), ("45 seconds", 45), ("2 minutes", 120), ("3 minutes", 180), ("10 minutes", 600),
        ("2 hours", 7_200), ("3 hours", 10_800), ("Quarter", 91 * 86_400)
    ]

    @Test("T6: every interval shows its own bars", arguments: intervals)
    func intervalShowsItsOwnBars(_ name: String, seconds: Double) async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            if name == "Quarter" {
                try await user.click(.named(name, in: ChartToolbarView.self))
            } else {
                try await user.click(.named("More", in: ChartToolbarView.self))
                try await user.click(.named(name, in: ChartIntervalPopover.self))
            }
            let chart = user.controller.tradePageViewController.chartCanvasView
            #expect(await user.waits { chart.model.interval.rawValue != "5m" && chart.model.bars.count > 5 })
            let steps = zip(chart.model.bars, chart.model.bars.dropFirst()).map { $1.timestamp.timeIntervalSince($0.timestamp) }.sorted()
            let usual = steps[steps.count / 2]
            #expect(abs(usual - seconds) < seconds * 0.03, "\(name): one bar every \(usual) s")
        }
    }

    @Test("T7: in a replay the news, the range of the day and the marks know nothing of later")
    func replayKnowsNothingOfLater() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click(.named("Analyst actions", in: ReplayTrackView.self))
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            // Where the fill of 9:41 and the news of 10:02 touch they are one mark: each click goes on to the next of the two.
            for _ in 0..<4 where user.store.replayEngine.moment.relativeMinuteET < 602 {
                try await user.click(.named("Analyst actions", in: ReplayTrackView.self))
                await user.settle()
            }
            #expect(user.store.replayEngine.moment.relativeMinuteET == 602)
            try await user.click("News")
            #expect(await user.nowSees(.named("Analyst actions", in: NewsReaderView.self)))
            #expect(await user.nowMisses(.named("Semiconductors lead", in: NewsReaderView.self)))
            let past = await user.store.tradeDetailViewModel()
            let activity = past.activity.dayGroups.flatMap(\.rows)
            #expect(activity.contains { $0.summaryText.contains("181.20") })
            #expect(!activity.contains { $0.summaryText.contains("195.00") }, "the order was cancelled at 11:05")
            #expect(!activity.contains { $0.summaryText.contains("183.00") }, "the alert went off at 11:32")
        }
    }

    @Test("T8: in the smallest window a click on Ask adds the leg to a strategy in plain sight")
    func builderInSmallWindow() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            #expect(await user.nowSees("Long call"))
            try await user.click(.named("Add to the strategy: buy one NVDA Dec 11 185 Call"))
            #expect(await user.nowSees(.named("Buy 1 Dec 11 185 Call")))
            let builder = try await user.frame(of: .kind(StrategyBuilderView.self))
            let ask = try await user.frame(of: .named("Add to the strategy: buy one NVDA Dec 11 185 Put"))
            #expect(builder.maxX <= 961)
            #expect(ask.maxX <= builder.minX + 1)
        }
    }

    @Test("C7: Space previews the option under the cursor of the chain; the arrow keys take both along")
    func spacePreviewsOptionOfChain() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            try await user.click(.named("Add to the strategy: buy one NVDA Dec 11 185 Call"))
            await user.press(.space)
            #expect(await user.waits { user.store.previewedChainContract?.longDisplayLabel == "NVDA Dec 11 2026 185 Call" && user.store.overlays.isPeekOpen })
            await user.press(.down)
            #expect(await user.waits { user.store.previewedChainContract?.option?.strike == 187.5 })
            #expect(user.optionChain.viewModel.cursor?.strike == 187.5)
            // A click on another price brings the panel along.
            try await user.click(.named("Add to the strategy: buy one NVDA Dec 11 190 Put"))
            #expect(await user.waits { user.store.previewedChainContract?.longDisplayLabel == "NVDA Dec 11 2026 190 Put" })
        }
    }

    @Test("C7: the arrow to another expiry leaves the keyboard in the chain", arguments: [600.0, 900.0])
    func chainKeepsKeyboardOverExpiries(height: Double) async throws {
        try await AppUser.opensKeel(width: height * 1.6, height: height) { user in
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            try await user.click(.named("Add to the strategy: buy one NVDA Dec 11 185 Call"))
            await user.press(.right)
            #expect(await user.nowSees(.named("Add to the strategy: buy one NVDA Dec 18 185 Call")))
            await user.press(.space)
            #expect(await user.waits { user.store.previewedChainContract?.longDisplayLabel == "NVDA Dec 18 2026 185 Call" })
            #expect(user.draft == nil, "Space on a button would open an order for shares")
        }
    }

    @Test("T13: the tag of a dragged line shows the price it would get")
    func draggedTagShowsNewPrice() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            let chart = user.controller.tradePageViewController.chartCanvasView
            let frame = chart.currentLayout.frame
            try await user.holdMouse(on: .named("Sell stop 172", in: ChartCanvasView.self))
            await user.dragPointer(by: CGVector(dx: 0, dy: 20))
            // The stop is far below the prices of the day: it moves by the pixels of the pointer, and the scale stands still.
            let price = 172 - 20 * (frame.price(atY: 100) - frame.price(atY: 101))
            #expect(await user.nowSees(.named("\((price * 100).rounded() / 100)", in: ChartCanvasView.self)))
            #expect(await user.nowMisses(.named("172.00", in: ChartCanvasView.self)))
            #expect(chart.currentLayout.frame.minPrice == frame.minPrice)
            await user.press(.escape)
            await user.letGo()
        }
    }

    @Test("JOIN2-X5, A115: where IBKR's price steps are finer than a cent, the line keeps to them and its tag has two decimals")
    func draggedTagShowsFinePrice() async throws {
        try await AppUser.opensKeel { user in
            let store = user.store
            let contract = try #require(store.chartContract(forSymbol: "NVDA"))
            store.trading.facts[contract.id] = ContractMetadata(contract: contract, priceIncrementRule: try PriceIncrementRule(
                ruleId: 26, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.0005)]
            ))
            try await user.chooses("View", "Trade")
            let chart = user.controller.tradePageViewController.chartCanvasView
            #expect(await user.waits { chart.model.priceStep == 0.0005 && chart.model.decimals == 2 })
            try await user.holdMouse(on: .named("Sell stop 172", in: ChartCanvasView.self))
            await user.dragPointer(by: CGVector(dx: 0, dy: 20))
            let price = try #require(store.tradeChartState.tagDrag?.currentPrice)
            // The owner, 2026-12-24: "For amounts it is enough to show two decimals." What is sent keeps the step of IBKR.
            #expect(abs(price * 2_000 - (price * 2_000).rounded()) < 1e-6)
            #expect(await user.nowSees(.named(KeelFormat.decimal(price, decimals: 2), in: ChartCanvasView.self)))
            await user.press(.escape)
            await user.letGo()
        }
    }

    @Test("T16: after a half day the chart names its real close")
    func halfDayNamesItsClose() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            for _ in 0..<5 { try await user.click("Previous trading day") }
            #expect(await user.waits { user.store.replayEngine.moment.tradeDate == TradeDate(year: 2026, month: 11, day: 27) })
            let header = user.controller.tradePageViewController.quoteHeaderView
            #expect(await user.waits { header.displayModel?.extendedCloseComparisonLine?.contains("1:00 PM") == true })
            #expect(header.displayModel?.extendedCloseComparisonLine?.contains("4:00 PM") == false)
        }
    }

    @Test("T19: bars of one second move, and the time axis tells the seconds")
    func secondBars() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click(.named("More", in: ChartToolbarView.self))
            try await user.click(.named("1 second", in: ChartIntervalPopover.self))
            let chart = user.controller.tradePageViewController.chartCanvasView
            #expect(await user.waits { chart.model.interval == .second1 && chart.model.bars.count > 10 })
            let frame = chart.currentLayout.frame
            #expect(frame.xTicks.count >= 2)
            #expect(frame.xTicks.contains { $0.label.split(separator: ":").count == 3 }, "\(frame.xTicks.map(\.label))")
            let shown = chart.model.bars[frame.fromIndex...frame.toIndex]
            let high = try #require(shown.map(\.high).max()), low = try #require(shown.map(\.low).min())
            #expect(high > low)
            #expect((high - low) / (frame.maxPrice - frame.minPrice) > 0.2, "the candles are a flat line")
        }
    }

    @Test("T20: VoiceOver finds the rows, the expiries, the templates and the legs, and presses them")
    func voiceOverUsesTheChain() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            @MainActor func press(_ name: String) async throws {
                #expect(await user.nowSees(Spot.named(name)), "\(name)")
                let isPressed = user.voiceOverPresses(name)
                #expect(isPressed, "\(name)")
                await user.settle()
            }
            try await press("Dec 18")
            #expect(user.optionChain.viewModel.expiryId == "20261218")
            #expect(await user.nowSees("Strike 185"))
            try await press("Add to the strategy: sell one NVDA Dec 18 185 Put")
            #expect(await user.nowSees("Sell 1 Dec 18 185 Put"))
            try await press("Add one more, Sell 1 Dec 18 185 Put")
            #expect(await user.nowSees("Sell 2 Dec 18 185 Put"))
            try await press("Remove this leg, Sell 2 Dec 18 185 Put")
            try await press("Add a leg that buys 100 NVDA shares")
            try await press("Straddle")
            #expect(user.optionChain.viewModel.builder.legs.count >= 2)
            try await press("Columns")
            try await press("Gamma")
            #expect(user.optionChain.viewModel.chosenColumns.contains(.gamma))
        }
    }

    @Test("T20: buttons whose title comes later have a name: Back in an article, Back to Today")
    func namesOfButtons() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("News")
            try await user.click(.named("Semiconductors lead", in: NewsReaderView.self))
            #expect(await user.nowSees("Back"))
            try await user.click("Previous trading day")
            #expect(await user.nowSees("Back to Today"))
            try await user.click("Back to Today")
            await user.store.selectSymbol("NDX", page: .trade, tradeSubView: .chart)
            #expect(await user.nowSees("Show QQQ"))
        }
    }

    @Test("T21: Left moves the vertical line and the time tag with the values")
    func arrowMovesLineAndTag() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            let chart = user.controller.tradePageViewController.chartCanvasView
            try await user.click(.view(chart).part(0.5, 0.4))
            await user.settle()
            let before = chart.currentOverlayPlan.timeAxisPills.map(\.primaryText)
            #expect(!before.isEmpty)
            await user.press(.left)
            await user.press(.left)
            let after = chart.currentOverlayPlan.timeAxisPills.map(\.primaryText)
            #expect(after != before)
            #expect(after.count == 1)
            let clock = try #require(after.first?.components(separatedBy: " ET").first)
            let readout = try #require(user.controller.tradePageViewController.chartReadoutView.displayModel).timeLabel
            #expect(readout.contains(clock), "the values are of \(readout), the tag says \(clock)")
        }
    }

    @Test("S18: Depth and Time & Sales of the Trade menu opens the Book tab")
    func depthOpensBook() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("News")
            #expect(await user.nowMisses("Time & sales"))
            try await user.chooses("Trade", "Depth and Time & Sales")
            #expect(await user.nowSees("Time & sales"))
        }
    }

    @Test("A15: the page says how many books are open, and none is when the Book tab is not on show")
    func budgetCountsWhatIsOpen() async throws {
        try await AppUser.opensKeel { user in
            /// What the page says about the lines of the depth budget.
            @MainActor func budgetLine() async -> String {
                await user.store.tradeDetailViewModel().book.footerLines.first { $0.id == "budget" }?.text ?? ""
            }
            try await user.chooses("View", "Trade")
            #expect(await user.waits { user.store.dataBudget.depthLinesUsed == 1 && user.store.dataBudget.tickByTickStreamsUsed == 1 })
            #expect(await budgetLine() == "Depth lines 1 of 3 (shared with TWS)")
            try await user.click("Facts")
            #expect(await user.waits { user.store.dataBudget.depthLinesUsed == 0 && user.store.dataBudget.tickByTickStreamsUsed == 0 })
            #expect(await budgetLine() == "Depth lines 0 of 3 (shared with TWS)")
        }
    }

    @Test("T4: Reduce Position… in the right-click menu opens the order window on a click")
    func reducePositionByMouse() async throws {
        try await AppUser.opensKeel { user in
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.row("Reduce Position…"))
            #expect(await user.nowSees("Sell NVDA"))
        }
    }

    @Test("T25: Undo names a strategy once")
    func undoNamesStrategy() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
            try await user.click(.named("Straddle"))
            await user.waits(.seconds(1))
            try await user.chooses("Edit", "Undo Straddle")
        }
    }

    @Test("T5: the menus of the chart and of its toolbar open at the pointer", arguments: [CGSize(width: 1440, height: 900), CGSize(width: 960, height: 600)])
    func menusOfChartOpenAtPointer(size: CGSize) async throws {
        try await AppUser.opensKeel(width: size.width, height: size.height) { user in
            try await user.chooses("View", "Trade")
            let chart = Spot.view(user.controller.tradePageViewController.chartCanvasView)
            for share in [0.2, 0.7] {
                try await user.rightClick(chart.part(0.4, share))
                try await user.expectsMenuAtPointer("the chart at \(share)")
                await user.press(.escape)
            }
            for name in ["Indicators", "Measure", "Patterns"] where user.sees(.named(name)) {
                let button = try await user.frame(of: .named(name))
                try await user.click(.named(name))
                #expect(try await user.distance(from: .kind(KeelMenuView.self), to: button) <= 8, "\(name)")
                await user.press(.escape)
            }
        }
    }

    @Test("T5: the menu of a contract in the chain opens at the pointer")
    func menuOfContractOpensAtPointer() async throws {
        try await AppUser.opensKeel(width: 1100, height: 700) { user in
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            let chain = Spot.view(user.controller.tradePageViewController.optionChainViewController.view)
            for share in [0.5, 0.8] {
                try await user.rightClick(chain.part(0.2, share))
                try await user.expectsMenuAtPointer("the chain at \(share)")
                await user.press(.escape)
            }
        }
    }

    @Test("T15: the number beside Alert… opens the alerts of this symbol, beside the number")
    func numberOpensAlertsOfSymbol() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            let number = Spot.named("1", in: TradeQuoteHeaderView.self)
            let place = try await user.frame(of: number)
            try await user.click(number)
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            let bell = user.controller.alertsCoordinator.notifications
            #expect(bell.tab == .alerts)
            #expect(bell.alertSymbol == "NVDA")
            #expect(try await user.distance(from: .kind(BellPopoverBodyView.self), to: place) <= 24)
        }
    }

    @Test("T24, A124: an alert that was set on the chart is told once at the bell, and Command-Z takes it back")
    func alertOnTheChartIsToldOnce() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.rightClick(.view(user.controller.tradePageViewController.chartCanvasView).part(0.4, 0.3))
            let item = try #require(user.sight.things().first { $0.name.hasPrefix("Alert at") })
            try await user.click(.row(item.name))
            #expect(await user.waits { user.notes("NVDA").count == 1 })
            #expect(await user.waits { user.capsule?.notice?.title.hasPrefix("Alert set on NVDA at") == true } && !user.sees("Undo"), "\(user.store.toldNotices.map(\.spoken))")
            let alerts = user.store.alertEngineState.rules.count
            await user.press("z", .command)
            #expect(await user.waits { user.store.alertEngineState.rules.count == alerts - 1 })
            #expect(user.notes("NVDA").count == 1)
        }
    }

    @Test("T10: Return confirms the review of a combo, and not in its first moment")
    func returnConfirmsCombo() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            try await user.click(.named("Iron condor"))
            try await user.click(.named("Review…", in: StrategyBuilderView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            // On a busy Mac the first moment may have passed before the user can press.
            if user.isReviewYoung {
                await user.press(.return)
                #expect(user.sees(.kind(OrderReviewView.self)))
            }
            #expect(await user.waits { !user.isReviewYoung })
            await user.press(.return)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            #expect(!user.store.isOrderReviewOpen)
        }
    }

    @Test("T11: one press of an arrow key is one tile")
    func arrowInTradeGallery() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("Show this list as tiles")
            let list = user.symbolsOfList
            try await user.click(.at(393, 192))  // the first tile
            #expect(user.store.selection == .symbol(list[0]))
            for symbol in list.dropFirst().prefix(3) {
                await user.press(.right)
                #expect(user.store.selection == .symbol(symbol))
            }
        }
    }

    @Test("T12: after a day of the calendar the arrow keys move the playhead, and Option-Left goes back one trading day")
    func arrowsAfterCalendar() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click(.view(user.controller.tradePageViewController.replayTimelineBarView.dateButton))
            #expect(await user.nowSees(.kind(ReplayCalendarPopover.self)))
            let calendar = user.controller.tradePageViewController.replayTimelineBarView.calendarPopover
            try await user.click(.view(calendar.previousMonthButton))
            #expect(await user.waits { calendar.viewModel.month == 11 })
            let friday = try #require(calendar.monthView.cellFrame(forDayOffset: -7)), month = calendar.monthView.bounds
            try await user.click(Spot.view(calendar.monthView).part(friday.midX / month.width, friday.midY / month.height))
            #expect(await user.nowMisses(.kind(ReplayCalendarPopover.self)))
            let start = user.store.replayEngine.moment
            #expect(start.tradeDayOffset < 0)
            await user.press(.left)
            #expect(user.store.replayEngine.moment.relativeMinuteET == start.relativeMinuteET - 5)
            await user.press(.left, .option)
            #expect("\(start.tradeDate) \(user.store.replayEngine.moment.tradeDate)" == "2026-11-27 2026-11-25")  // over Thanksgiving
        }
    }

    @Test("T14: Esc leaves the tool of the chart in one press")
    func escapeLeavesTool() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("Measure")
            try await user.click(.row("Ruler"))
            #expect(user.store.tradeChartState.instance().activeTool != nil)
            await user.press(.escape)
            #expect(user.store.tradeChartState.instance().activeTool == nil)

            // Also with the keyboard on the chart.
            try await user.click("Measure")
            try await user.click(.row("Ruler"))
            try await user.click(.view(user.controller.tradePageViewController.chartCanvasView))
            #expect(user.store.tradeChartState.instance().activeTool != nil)
            await user.press(.escape)
            #expect(user.store.tradeChartState.instance().activeTool == nil)
        }
    }

    // MARK: A32: what covers a call, the curve, the last day

    @Test("T17: a call sold on the shares in the account is covered: no warning, a loss with an end, no buying power")
    func soldCallIsCovered() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
            try await user.click(.at(543, 502))  // the bid of the call at 190
            #expect(await user.waits { user.builder?.legRows.count == 1 })
            let builder = try #require(user.builder)
            #expect(builder.legRows.first?.sideTitle == "Sell")
            #expect(!builder.warnings.contains { $0.hasPrefix("Naked short call") })
            #expect(builder.figures.first { $0.id == .largestLoss }?.value.hasPrefix("\u{2212}$") == true)
            // Keel's own estimate is nothing, and so is IBKR's preview: what stands here leaves the commission out.
            #expect(builder.figures.first { $0.id == .buyingPower }?.value == "$0")
        }
    }

    @Test("T23: the lowest point of a straddle's picture is its largest loss")
    func straddlePicture() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
            try await user.click(.named("Straddle"))
            #expect(await user.waits { user.builder?.legRows.count == 2 })
            let builder = try #require(user.builder)
            let loss = builder.figures.first { $0.id == .largestLoss }?.value
            #expect(loss != nil && builder.payoff(in: ChartBox(width: 300, height: 110))?.lowText == loss)
        }
    }

    @Test("money-10: on the last day an option costs now what it is worth now")
    func lastDayOfOption() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.at(366, 176))  // Dec 4, today
            #expect(await user.waits { user.builder != nil })
            try await user.click(.named("Long call"))
            #expect(await user.waits { user.builder?.legRows.count == 1 })
            var builder = try #require(user.builder)
            let box = ChartBox(width: 300, height: 110)
            builder.point(atX: try #require(builder.payoff(in: box)).spotX, in: box)
            let today = try #require(builder.payoff(in: box)?.pointer?.today)
            let price = try #require(builder.netPrice) * 100
            #expect(builder.legRows.first?.nameText.hasPrefix("Dec 4") == true)
            #expect(abs(today) < price * 0.25, "\(today) of \(price)")
        }
    }

    @Test("T22: with scroll bars that always show, no pane of the app has content under its bar", arguments: [true, false])
    func nothingUnderScrollBars(isLarge: Bool) async throws {
        try await AppUser.opensKeel(width: isLarge ? 1440 : 960, height: isLarge ? 900 : 600) { user in
            @MainActor func look(_ place: String, atLeast number: Int = 1) async throws {
                await user.showsScrollBarsAlways()
                let panes = try user.expectsNothingUnderScrollBars()
                #expect(panes >= number, "\(place): \(panes)")
            }
            if !isLarge { try await look("positions") }
            await user.press("2", .command)
            await user.settle()
            for tab in ["News", "Facts", "Activity"] {
                try await user.click(.named(tab))
                // The orders and fills of today have room in the large window.
                try await look(tab, atLeast: isLarge && tab == "Activity" ? 0 : 1)
            }
            await user.press("o", .command)
            #expect(await user.nowSees(.kind(OptionChainTableView.self)))
            try await user.click("Straddle")
            try await look("strategy", atLeast: isLarge ? 0 : 2)

            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await look("order", atLeast: 0)
            await user.press(.escape)
            await user.press("k", .command)
            await user.type("n")
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            // Its eight rows have room in the large window.
            try await look("palette", atLeast: isLarge ? 0 : 1)
            await user.press(.escape)
        }
    }

    // MARK: - WALK-2, A39

    @Test("N15: whoever goes quickly through twenty expiries and four symbols costs no price on the screen its line")
    func manyExpiries() async throws {
        try await AppUser.opensKeel { user in
            let store = user.store
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            try await user.click(.named("Add to the strategy: buy one NVDA Dec 11 185 Call"))
            let watched = try ["NVDA", "AAPL", "SPY", "TSLA", "SPX"].map { try #require(store.market.knownContract($0)) }
            @MainActor func frozen() -> [String] { watched.filter { store.quote(for: $0)?.feedKind != .live }.map(\.symbol) }
            for key in Array(repeating: Key.right, count: 12) + Array(repeating: Key.left, count: 8) {
                await user.press(key)
                #expect(frozen().isEmpty, "\(user.optionChain.viewModel.expiryId ?? ""): \(frozen())")
            }
            for symbol in ["AAPL", "META", "TSLA", "NVDA"] {
                try await user.click(.row(symbol))
                #expect(frozen().isEmpty, "\(symbol)")
            }
            let budget = await user.broker.gatewayInfo().budget
            #expect(budget.marketDataLinesUsed <= budget.marketDataLinesLimit)
            // Prices go on: the chain in front and the list beside it.
            let nvidia = try #require(store.quote(for: watched[0])?.last)
            let head = try #require(user.optionChain.viewModel.snapshot?.rows.first?.call.bid)
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(store.quote(for: watched[0])?.last != nvidia)
            #expect(user.optionChain.viewModel.snapshot?.rows.first?.call.bid != head)
        }
    }

    @Test("N16: without volume every candle stands at its price")
    func volumeOff() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            let chart = user.controller.tradePageViewController.chartCanvasView
            try await user.click(.named("Indicators", in: ChartToolbarView.self))
            try await user.click(.row("Volume"))
            #expect(await user.waits { chart.currentLayout.frame.volumeBox == nil })
            let shown = try OffscreenRenderer.renderBitmap(view: chart, size: chart.bounds.size, appearance: .darkAqua, scale: 1)
            let fresh = ChartCanvasView(frame: chart.bounds, model: chart.model, style: chart.style, theme: chart.theme)
            let expected = try OffscreenRenderer.renderBitmap(view: fresh, size: chart.bounds.size, appearance: .darkAqua, scale: 1)
            // The pointer and its lines are only in the chart of the user.
            let plot = chart.currentLayout.frame.plot
            var wrong = 0
            for x in stride(from: 4, to: Int(plot.maxX) / 6, by: 1) {
                for y in stride(from: 4, to: Int(plot.maxY), by: 1) where shown.colorAt(x: x, y: y) != expected.colorAt(x: x, y: y) { wrong += 1 }
            }
            #expect(wrong < 400, "\(wrong) points are of another picture")
        }
    }

    @Test("N17: when the countdown ends, the chart begins a new candle")
    func newCandle() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click(.named("More", in: ChartToolbarView.self))
            try await user.click(.named("1 minute", in: ChartIntervalPopover.self))
            let chart = user.controller.tradePageViewController.chartCanvasView
            #expect(await user.waits { chart.model.interval == .minute1 && !chart.model.bars.isEmpty })
            await user.marketMovesOnce()
            let first = try #require(chart.model.bars.last)
            for _ in 0..<3 {
                user.clock.advance(by: .seconds(20))
                await user.marketMovesOnce()
            }
            #expect(await user.waits { chart.model.bars.last?.timestamp == first.timestamp.addingTimeInterval(60) })
            #expect(chart.model.bars.dropLast().last?.timestamp == first.timestamp)
        }
    }

    @Test("N18: in the review of an option order the quote under the chart is the one in the head")
    func quoteInTheReview() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            try await user.rightClick(.named("Add to the strategy: buy one NVDA Dec 11 185 Call"))
            try await user.click(.row("Buy NVDA Dec 11 185 Call\u{2026}"))
            try await user.click("Review\u{2026}")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let option = try #require(user.draft?.contract)
            let left = try await user.finds(.kind(OrderLeftChartAndBookView.self)).view
            var bids: Set<String> = []
            for _ in 0..<4 {
                await user.marketMovesOnce()
                let quote = try #require(user.store.quote(for: option))
                let bid = KeelFormat.decimal(quote.bid, decimals: 2), ask = KeelFormat.decimal(quote.ask, decimals: 2)
                let texts = Set(drawnTexts(of: left).map(\.text))
                #expect(texts.contains(bid) && texts.contains(ask), "\(bid) and \(ask) are not in \(texts.sorted())")
                bids.insert(bid)
            }
            #expect(bids.count > 1, "The price did not move.")
        }
    }

    @Test("N19: the first candle of a chart has no candle before it, so no change")
    func firstCandle() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click(.named("Month", in: ChartToolbarView.self))
            let chart = user.controller.tradePageViewController.chartCanvasView
            #expect(await user.waits { chart.model.interval == .month1 && chart.model.bars.count > 3 })
            let frame = chart.currentLayout.frame
            try await user.hover(over: .view(chart).part(frame.x(forBarAt: 0) / chart.bounds.width, 0.4))
            let first = KeelFormat.decimal(try #require(chart.model.bars.first).close, decimals: 2)
            #expect(await user.waits { user.describesWindow("C \(first)").contains("C \(first) \u{2014} Vol") }, "\(user.describesWindow("Vol"))")
            try await user.hover(over: .view(chart).part(frame.x(forBarAt: 1) / chart.bounds.width, 0.4))
            let bars = chart.model.bars
            let change = KeelFormat.signed(bars[1].close - bars[0].close, decimals: 2)
            #expect(await user.waits { user.describesWindow("Vol").contains(change) }, "\(user.describesWindow("Vol"))")
        }
    }

    @Test("N20, N21: builder, review, note, list and notification call a strategy by one name and say that it is good till cancelled")
    func oneNameForAStrategy() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click(.row("AAPL"))
            try await user.click("Options")
            try await user.click(.named("Straddle"))
            #expect(user.builder?.name == "Straddle")
            #expect(user.builder?.hoursText == "Regular hours, until 4:00 PM ET")
            try await user.click("GTC")
            #expect(await user.waits { user.builder?.hoursText == "Good till cancelled, regular hours" })
            // Below the market, so that the order stays in the list.
            try await user.click(.named("Net limit price"))
            await user.press("a", .command)
            await user.type("6.33")
            await user.press(.tab)
            try await user.click(.named("Review\u{2026}", in: StrategyBuilderView.self))
            let sentence = "Buy AAPL Straddle, 2 legs, net debit 6.33"
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let review = try #require(user.store.openedReview()).review
            #expect(review.sentence.hasPrefix(sentence) && review.sentence.hasSuffix("good till cancelled, regular hours (9:30 AM to 4:00 PM ET)"), "\(review.sentence)")
            #expect(await user.waits { !user.isReviewYoung })
            await user.press(.return)
            #expect(await user.waits { user.notes("Sent: Buy AAPL Straddle").contains { $0.text.contains("good till cancelled") } }, "\(user.store.toldNotices.map(\.spoken))")
            let order = try #require(user.store.liveOpenOrders.first { $0.isCombo })
            try await user.chooses("View", "Notifications")
            try await user.click(.named("Orders, ", in: NotificationCategoriesView.self))
            #expect(await user.nowSees(.named("Buy AAPL Straddle \u{00D7} 1 placed", in: NotificationListView.self)))
            try await user.chooses("View", "Portfolio")
            try await user.click("Orders 5")
            let table = user.controller.portfolioPageViewController.tableView
            let row = try #require(table.portfolioViewModel.ordersTab.workingRows.first { $0.orderId == order.id })
            #expect(row.titleText == "Buy AAPL Straddle")
            #expect(row.distanceText == KeelFormat.emDash)
        }
    }

    @Test("N94: a replay of the evening before names one day everywhere")
    func oneDayOfAReplay() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            // 11:45 PM on Thursday begins the trade date of Friday.
            #expect(user.store.enterReplay(dayOffset: 0, relativeMinuteET: -15))
            await user.settle()
            let days = user.sight.things().flatMap { [$0.name, $0.value] }.filter { $0.contains("11:45") || $0.contains("Replaying") }
            let right = days.filter { $0.contains("Dec 3") }
            #expect(!right.isEmpty, "\(days)")
            let wrong = days.filter { $0.contains("Dec 4") }
            #expect(wrong.isEmpty, "\(wrong)")
        }
    }

    @Test("N97: Trade and the order window call the same things by the same words in Chinese")
    func sameWordsInChinese() async throws {
        let chinese = Localizer(language: .simplifiedChinese)
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese)) { user in
            await user.press("2", .command)
            await user.settle()
            let trade = Set(user.drawnTexts().map(\.text))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.settle()
            let window = Set(user.drawnTexts(in: user.controller.orderWindowSheetController.view).map(\.text))
            // Best bid, and the subscriptions of market depth.
            for word in ["\u{6700}\u{4F18}\u{4E70}", "\u{6DF1}\u{5EA6}\u{8BA2}\u{9605}"] {
                let (one, other) = (trade.filter { $0.contains(word) }, window.filter { $0.contains(word) })
                #expect(!one.isEmpty && !other.isEmpty, "\(one) \(other)")
            }
            // The line of the draft on both charts.
            for (inWindow, onTrade) in [("limit.buy", "buyLimit"), ("limit.sell", "sellLimit"), ("stop.buy", "buyStop"),
                                        ("limitOnOpen.sell", "sellLimitOnOpen"), ("limitOnClose.buy", "buyLimitOnClose")] {
                #expect(chinese.string("ticket.chart.\(inWindow)") == chinese.string("trade.fact.line.\(onTrade)"))
            }
            // `Sell stop` is one word wherever the engine names it; `Sell NVDA` keeps its space.
            let stop = chinese.string("trade.fact.line.sellStop").prefix(4)
            #expect(user.store.explained("Closing cancels Sell stop 172.00 \u{00D7} 600.").contains("\(stop) 172.00"))
            #expect(user.store.explained("Sell NVDA").hasSuffix(" NVDA"))
            #expect(chinese.string("ticket.title.sellType").contains("%@"))
            #expect(!chinese.string("ticket.title.sellType").contains(" %@"))
            // The head of an index says in the same language why it has no Buy and Sell.
            await user.press(.escape)
            await user.settle()
            await user.store.selectSymbol("SPX", page: .trade)
            await user.settle()
            #expect(user.drawnTexts().contains { $0.text == user.store.phraseBook.indexNotTradable })
        }
    }

    @Test("N23: in the review of a combination every Buy is green and every Sell red, in both languages", arguments: [SupportedLanguage.english, .simplifiedChinese])
    func coloursOfTheLegs(language: SupportedLanguage) async throws {
        let words = Localizer(language: language)
        try await AppUser.opensKeel(settings: KeelSettings(language: language == .english ? .english : .simplifiedChinese)) { user in
            await user.press("2", .command)
            try await user.click(.named(words.string("trade.options")))
            try await user.click(.named(words.string("options.template.iron-condor"), in: StrategyBuilderView.self))
            try await user.click(.named(words.string("options.ui.review"), in: StrategyBuilderView.self))
            let well = try #require(try await user.finds(.kind(ReviewComboLegsWellView.self)).view as? ReviewComboLegsWellView)
            #expect(well.legs.count == 4)
            let picture = try OffscreenRenderer.renderBitmap(view: well, size: well.bounds.size, appearance: .darkAqua, scale: 1)
            for (index, leg) in well.legs.enumerated() {
                var green = 0, red = 0
                for x in 10..<40 {
                    for y in (6 + index * 24)..<(28 + index * 24) {
                        guard let color = picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        if color.greenComponent > color.redComponent + 0.2 { green += 1 }
                        if color.redComponent > color.greenComponent + 0.2 { red += 1 }
                    }
                }
                #expect(leg.side == .buy ? green > 5 && red == 0 : red > 5 && green == 0, "\(leg.sideText): \(green) green, \(red) red")
            }
        }
    }

    @Test("N27: the replayed day stands whole beside the buttons of the chart, or it is left out", arguments: [960.0, 1040, 1440])
    func replayBadge(width: Double) async throws {
        try await AppUser.opensKeel(width: width) { user in
            try await user.chooses("View", "Trade")
            try await user.chooses("Trade", "Previous Day")
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            await user.settle()
            let toolbar = try await user.finds(.kind(ChartToolbarView.self)).view
            let badge = drawnTexts(of: toolbar).first { $0.text.hasPrefix("Replaying") }
            let lastButton = try #require(toolbar.subviews.filter { !$0.isHidden }.map(\.frame.maxX).max())
            #expect((badge != nil) == (lastButton + 8 + (badge?.neededSize.width ?? 150) + 10 <= toolbar.bounds.width), "\(lastButton) of \(toolbar.bounds.width)")
            #expect(badge?.isCutOff != true)
        }
    }

    @Test("T22: Replay This Moment in a selected row of Activity stands beside where the row comes from")
    func activityBesideScrollBar() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            await user.press("2", .command)
            try await user.click("Activity")
            let activity = try #require(try await user.finds(.kind(SymbolActivityView.self)).view as? SymbolActivityView)
            let id = try #require(activity.viewModel?.dayGroups.flatMap(\.rows).first(where: \.canReplayMoment)?.id)
            await user.showsScrollBarsAlways()
            #expect(activity.list.rowWidth < activity.bounds.width)
            let place = try #require(activity.list.frame(ofItem: id))
            try await user.click(Spot.view(activity.list).part(0.5, place.midY / activity.list.bounds.height))
            #expect(await user.waits { activity.row(id: id)?.isSelected == true })
            let row = try #require(activity.row(id: id))
            let link = try #require(activity.replayLinkRange(for: row, inWidth: activity.list.rowWidth))
            #expect(link.upperBound + activity.sourceWidth(for: row) <= activity.list.rowWidth - SymbolActivityView.rowLeading)
            // It is pressed where it is drawn.
            try await user.click(Spot.view(activity.list).part((link.lowerBound + 8) / activity.list.bounds.width, place.midY / activity.list.bounds.height))
            #expect(await user.waits { user.store.replayEngine.isReplaying })
        }
    }
}

extension AppUser {
    fileprivate var builder: StrategyBuilderViewModel? {
        let chain = controller.tradePageViewController.optionChainViewController
        return chain.strategyBuilderView.builder
    }
}

@MainActor
private extension AppUser {
    var optionChain: OptionChainViewController { controller.tradePageViewController.optionChainViewController }

    /// Presses what VoiceOver finds under `name`, without the mouse.
    func voiceOverPresses(_ name: String) -> Bool {
        func search(_ element: Any) -> NSAccessibilityProtocol? {
            guard let element = element as? NSAccessibilityProtocol else { return nil }
            if (element as? NSView)?.isHiddenOrHasHiddenAncestor == true { return nil }
            if element.accessibilityRole() == .button, element.isAccessibilityEnabled(), element.accessibilityLabel()?.hasPrefix(name) == true { return element }
            return (element.accessibilityChildren() ?? []).lazy.compactMap(search).first
        }
        return window.contentView.flatMap(search)?.accessibilityPerformPress() ?? false
    }
}

/// The texts `view` draws, with the room each of them has.
@MainActor
private func drawnTexts(of view: NSView) -> Set<DrawnText> {
    DrawnTextRecorder.start()
    if let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: picture) }
    return DrawnTextRecorder.stop()
}
