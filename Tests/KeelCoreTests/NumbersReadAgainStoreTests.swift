import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// The figures of `docs/dev/reviews/READ-2.md`, "Numbers and time" and "What the joining of the steps left behind", on the pages.
@Suite("A85: one figure in every place, and a dash while IBKR has not sent it")
@MainActor
struct NumbersReadAgainStoreTests {
    private typealias Fixture = TradingFixture

    private static func open(_ body: @MainActor (KeelStore, SimulatedBroker, TestClock) async throws -> Void) async throws {
        let clock = TestClock()
        // Quotes and figures come only when a test asks for them.
        let broker = SimulatedBroker(clock: clock, tickInterval: .seconds(86_400))
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        try await body(store, broker, clock)
        await store.shutdown()
    }

    /// IBKR has named the account and not its profit of the day; the rows that are held lack a figure too.
    private static func holdBack(_ store: KeelStore, _ broker: SimulatedBroker) async throws {
        let account = try #require(store.liveAccount)
        await broker.say([
            .accountPnLUpdated(accountId: account.accountId, pnl: LiveAccountPnLUpdate()),
            .accountUpdated(account.withLive(dayPnL: 0, unrealizedPnL: account.unrealizedPnL).marked(missing: [.dayPnL], isAccountReady: true))
        ])
        await store.flushBrokerEvents()
    }

    @Test("NUM2-2: card, bar of the day, alerts and preview know a day's result only when there is one")
    func knownDay() async throws {
        try await Self.open { store, broker, _ in
            await store.navigate(to: .portfolio)
            store.selectPortfolioTab(.filled)
            store.setSelection(.tradeDay(id: "d-0"))
            @MainActor func hasCardOfToday() -> Bool {
                store.cards.open(about: .today)
                defer { store.cards.close() }
                return store.cards.model()?.choices.joined().contains { $0.subject == .today } ?? false
            }
            #expect(hasCardOfToday() && store.replayTimelineViewModel().isDayPnLKnown)

            try await Self.holdBack(store, broker)
            #expect(store.knownDayPnL == nil)
            #expect(!hasCardOfToday())
            let bar = store.replayTimelineViewModel()
            #expect(!bar.isDayPnLKnown && bar.formattedDayPnL == KeelFormat.emDash)
            #expect(!store.makeCurrentAlertMarketSnapshot(onlyAccount: true).isDayPnLKnown)
            #expect(store.accountHeaderViewModel().tiles.first { $0.id == .dayPnL }?.formattedValue == KeelFormat.emDash)
            #expect(await store.settledPeekPanel().head.answerValue == KeelFormat.emDash)

            let account = try #require(store.liveAccount?.accountId)
            await broker.say([.accountPnLUpdated(accountId: account, pnl: LiveAccountPnLUpdate(dayPnL: 1_000))])
            await store.flushBrokerEvents()
            #expect(hasCardOfToday() && store.knownDayPnL == 1_000)
            #expect(store.replayTimelineViewModel().formattedDayPnL == "+1,000.00")
            #expect(store.makeCurrentAlertMarketSnapshot(onlyAccount: true).isDayPnLKnown)
            #expect(await store.settledPeekPanel().head.answerValue == "+1,000.00")
        }
    }

    @Test("NUM2-4: in both languages What If names what its sums lack, in the table and in its pane")
    func whatIfNames() async throws {
        try await Self.open { store, broker, _ in
            let account = try #require(store.liveAccount?.accountId)
            // Nobody has a quote of ZZQA yet, and IBKR has not valued it.
            let unpriced = try Position(contract: Contract.stock("ZZQA"), quantity: 10, averagePrice: 5)
            let held = try #require(store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind != .option })
            await broker.say([.positionsUpdated(accountId: account, positions: [held, unpriced])])
            await store.flushBrokerEvents()
            store.setWhatIfOpen(true)
            store.setWhatIfMovePercent(-5)
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                try await store.setLanguage(language == .english ? .english : .simplifiedChinese)
                let pane = store.accountHeaderViewModel().whatIf, page = store.portfolioViewModelImmediate().positionsTab
                let note = try #require(pane.sumNote)
                #expect(note.contains(store.localizer.string("portfolio.whatif.unmovedOne")), "\(note)")
                #expect(pane.totalPnLText.hasPrefix("* \u{2212}") && pane.afterAccountMetrics.allSatisfy { $0.formattedValue.hasPrefix("* ") })
                let total = try #require(page.totalFooterRow.cells.first { $0.columnKey == "pf-th-spnl" })
                #expect(total.text.hasPrefix("* \u{2212}") && total.tooltip == note)
                let row = try #require(page.rows.first { $0.positionId == unpriced.id }?.cells.filter { ["pf-th-spnl", "pf-th-share"].contains($0.columnKey) })
                #expect(row.count == 2 && row.allSatisfy { $0.text == KeelFormat.emDash && $0.tooltip == store.localizer.string("portfolio.whatif.noPrice") })
            }
        }
    }

    @Test("NUM2-5: a sale of the evening leaves Filled at midnight and stays in Realized today until 8:00 PM")
    func saleOfTheEvening() async throws {
        try await Self.open { store, broker, clock in
            let account = try #require(store.liveAccount?.accountId)
            let held = try #require(store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind != .option })
            let monday = TradeDate(year: 2026, month: 12, day: 7)
            @MainActor func wait(until moment: Date) async {
                clock.advance(by: .seconds(moment.timeIntervalSince(clock.now)))
                for _ in 0..<4_000 { await Task.yield() }
                await store.flushBrokerEvents()
            }
            await wait(until: monday.easternDate(hour: 21, minute: 30))
            let sale = try OrderExecution(
                execId: "a85.1", orderId: 77, accountId: account, contract: held.contract, side: .sell, quantity: 100, price: 190,
                venue: "OVERNIGHT", timestamp: clock.now, realizedPnL: 500
            )
            await broker.say([.executionRecorded(sale)])
            await store.flushBrokerEvents()
            @MainActor func realized() -> Double? { store.currentPortfolioPositionRows().first { $0.id == held.id }?.realizedTodayPnL }
            #expect(store.shownFills.map(\.execId) == ["a85.1"] && realized() == 500)

            await wait(until: monday.addingCalendarDays(1).easternDate(hour: 0, minute: 1))
            #expect(store.shownFills.isEmpty && realized() == 500)
            #expect(await store.portfolioViewModel().filledTab.daySections.isEmpty)
            // The replay of the running trade date counts it and has its mark.
            let tuesday = monday.addingCalendarDays(1)
            #expect(store.replayEngine.source?.replayTradeCount(on: tuesday) == 1)
            #expect(store.replayEngine.source?.replayEvents(on: tuesday).filter { $0.kind == .fill }.map(\.referenceId) == [sale.id])
            await wait(until: tuesday.easternDate(hour: 20, minute: 1))
            #expect(realized() == nil)
            await wait(until: monday.addingCalendarDays(2).easternDate(hour: 0, minute: 1))
            #expect(!store.liveExecutions.contains { $0.execId == "a85.1" })
        }
    }

    @Test("NUM2-6: the margin of a change counts what the order can still fill, as the buying power beside it does")
    func marginOfAChange() throws {
        let contract = try Fixture.nvda(), account = try Fixture.account()
        func margin(_ side: OrderSide, held: Int) throws -> (margin: Double, power: Double?) {
            let order = try Fixture.workingOrder(side: side, type: "LMT", quantity: 1_000, filled: 600, aux: nil, limit: 10, contract: contract)
            let ticket = OrderTicketViewModel(modifying: order, environment: try Fixture.environment(
                contract, quote: Fixture.quote(last: 10, bid: 9.99, ask: 10.01), held: held, averagePrice: 10, account: account
            ))
            return (ticket.metrics.marginChange, ticket.metrics.buyingPowerAfter)
        }
        let buying = try margin(.buy, held: 600)
        #expect(buying.margin == 1_000)
        #expect(buying.power == OrderEstimates.buyingPower(of: account, taking: 1_000))
        #expect(try margin(.sell, held: 400).margin == -1_000)
        // The window of a new order shows that figure.
        var new = try Fixture.ticket(environment: Fixture.environment(account: account))
        new.type("400", in: .size)
        #expect(new.commit(.size) == true)
        #expect(new.footer.cells.first { $0.id == "margin" }?.value == KeelFormat.signed(new.metrics.marginChange) && new.metrics.marginChange > 0)
    }

    @Test("JOIN2-X4: a size in percent has nothing to be a part of while IBKR has not sent the buying power")
    func sizeWithoutBuyingPower() throws {
        let whole = try Fixture.account()
        for (account, isMissing) in [(whole, false), (whole.marked(missing: [.buyingPower], isAccountReady: true), true)] {
            var ticket = try Fixture.ticket(environment: Fixture.environment(account: account))
            ticket.type("50%", in: .size)
            #expect(ticket.commit(.size) == !isMissing)
            #expect(String(describing: ticket).contains(Localizer.english.string("ticket.size.noBase")) == isMissing)
        }
    }

    @Test("JOIN2-9: the outlook says how Keel works out the cushion and names no figure of IB")
    func cushionIsKeels() {
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            let text = Localizer(language: language).string("portfolio.margin.cushionSource")
            #expect(!text.contains("IB") && text.contains("/"), "\(text)")
        }
    }

    @Test("JOIN2-X5: a line dragged on the chart and a click in the book keep to the price steps that IBKR sent")
    func stepsOfIBKR() async throws {
        try await Self.open { store, _, _ in
            await store.navigate(to: .trade)
            await store.selectSymbol("NVDA")
            let contract = try #require(store.chartContract(forSymbol: "NVDA"))
            store.trading.facts[contract.id] = ContractMetadata(contract: contract, priceIncrementRule: try PriceIncrementRule(
                ruleId: 26, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.0001), PriceIncrementBand(lowEdge: 1, increment: 0.05)]
            ))
            #expect(contract.minTick == 0.01)
            #expect(store.chartPriceStep(forSymbol: "NVDA", at: 0.4) == 0.0001 && store.chartPriceStep(forSymbol: "NVDA", at: 180) == 0.05)

            #expect(store.clickOrderBookLevel(side: .bid, price: 0.4321, symbol: "NVDA"))
            #expect(store.activeOrderDraft?.limitPrice == 0.4321)
            #expect(store.clickOrderBookLevel(side: .bid, price: 184.03, symbol: "NVDA"))
            #expect(store.activeOrderDraft?.limitPrice == 184.05)
            // Already the tag of the line that is being dragged says the price that the order would get.
            store.moveTradeChartTag(.draftLimit, from: 184.05, to: 183.98)
            #expect(store.tradeChartState.tagDrag?.currentPrice == 184)
            for (price, kept) in [(0.4321, 0.4321), (184.03, 184.05)] {
                store.moveTradeChartTag(.draftLimit, from: 184.05, to: price)
                await store.endTradeChartTagDrag()
                #expect(store.activeOrderDraft?.limitPrice == kept)
            }
        }
    }
}
