import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

private typealias Row = StatementWriter.Row

/// What the final audit and the rehearsal found about positions, previews and History (`PLAN.md` A89). Every statement is invented.
@Suite("KeelCore A89: positions, previews and History")
@MainActor
struct PositionsPreviewsAndHistoryTests {
    private static func withStore(
        language: AppLanguageChoice = .english, _ body: @MainActor (KeelStore, SimulatedBroker) async throws -> Void
    ) async throws {
        let clock = TestClock(), broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, initialSettings: KeelSettings(language: language)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        await store.setHoldPrices(true)
        try await body(store, broker)
        await store.shutdown()
    }

    private static func statement(_ rows: [Row]) -> Data {
        StatementWriter(
            period: "January 2, 2026 - December 3, 2026", generated: "2026-12-04, 06:00:00 EST", rows: rows,
            stocks: [("NVDA", "4815747"), ("NFLX", "15124833"), ("KO", "8894")]
        ).data
    }

    // MARK: - 1. Cards

    @Test("The card of a stock still held says its diluted cost and follows it; without one the change of today stands there")
    func cardOfAHolding() async throws {
        try await Self.withStore { store, broker in
            @MainActor func card() throws -> CardPage.Card { try #require(store.cards.model()?.page.card) }
            let held = try #require(store.livePositions.first {
                $0.contract.kind != .option && $0.quantity > 0 && $0.unrealizedPnL != nil && store.dilutedCost(of: $0)?.cost == nil
            })
            let symbol = held.contract.symbol
            store.setSelection(.position(id: held.id))
            store.cards.open()
            #expect(try card().l3 != "Diluted cost")
            store.cards.close()

            let trades = [
                Row(symbol: symbol, time: "2026-03-02, 10:15:00", quantity: "100", price: "100", commission: "0"),
                Row(symbol: symbol, time: "2026-05-04, 10:15:00", quantity: "-100", price: "150", commission: "0"),
                Row(symbol: symbol, time: "2026-10-26, 10:15:00", quantity: "\(held.quantity)", price: "1000", commission: "0")
            ]
            await store.tradeHistory.importStatement(Self.statement(trades))
            let cost = try #require(store.dilutedCost(of: held)?.cost?.perShare)
            #expect(abs(cost - (1000 - 5000 / held.quantity)) < 0.0001)
            store.setSelection(.position(id: held.id))
            store.cards.open()
            #expect(try card().l3 == "Diluted cost" && card().n3 == CardWords.price(cost))

            // One more share is bought while the card is open.
            let more = try Position(
                id: held.id, accountId: "DU0000000", contract: held.contract, quantity: held.quantity + 1, averagePrice: 900,
                marketPrice: held.marketPrice, previousClose: held.previousClose, unrealizedPnL: 1
            )
            broker.publishForTests([
                .positionsUpdated(accountId: "DU0000000", positions: store.livePositions.map { $0.id == held.id ? more : $0 }),
                .executionRecorded(try OrderExecution(
                    execId: "a89.1", orderId: 9_100, accountId: "DU0000000", contract: held.contract, side: .buy, quantity: 1, price: 600,
                    venue: "SMART", timestamp: store.clock.now, commission: 0
                ))
            ])
            await store.flushBrokerEvents()
            let now = try #require(store.livePositions.first { $0.id == held.id })
            let next = try #require(store.dilutedCost(of: now)?.cost?.perShare)
            #expect(next < cost)
            #expect(try card().n3 == CardWords.price(next))
        }
    }

    // MARK: - 2. Explanations

    @Test("Every figure of the account is explained in the language on show, also cushion and day trades in the margin outlook")
    func explanations() async throws {
        var texts: [[String]] = []
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await Self.withStore(language: language) { store, _ in
                let header = await store.portfolioViewModel().accountHeader
                let outlook = header.marginOutlook
                texts.append(
                    header.tiles.map(\.helpTooltip) + header.detailFigures.map(\.helpTooltip)
                        + [outlook.cushionHelpText, outlook.dayTradesHelpText, outlook.smaHelpText]
                )
                let excess = try #require(header.tiles.first { $0.id == .excessLiquidity })
                #expect(excess.helpTooltip.contains(store.localizer.string("portfolio.figure.help.click")))
            }
        }
        #expect(texts[0].count == texts[1].count && texts[0].count >= 14)
        for (english, chinese) in zip(texts[0], texts[1]) {
            #expect(!english.isEmpty && !english.contains("portfolio.figure") && english != chinese)
            #expect(!chinese.contains("portfolio.figure") && !chinese.contains(/[a-z]{4,} [a-z]{3,}/), "\(chinese)")
        }
        for id in AccountFigureId.allCases where id != .lookAhead && id != .postExpiration {
            #expect(AccountHeaderViewModel.help(id, .english) == id.helpText())
        }
    }

    // MARK: - 3. Ended Orders for Options

    private static func values(_ rows: [PeekFactRowViewModel]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: rows.map { row in
            switch row.kind {
            case .text(let value, _, _, _, _): (row.id, value)
            case .sentence(let text, _): (row.id, text)
            default: (row.id, "")
            }
        })
    }

    @Test("The preview of an ended order for an option speaks of the option: contract, multiplier, and no level on the chart of the stock", arguments: [
        CompletedOrderOutcome.cancelled, .rejected
    ])
    func endedOptionOrder(outcome: CompletedOrderOutcome) async throws {
        try await Self.withStore { store, broker in
            let put = try CanonicalMarket.optionContract(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put)
            let order = try Order(
                id: "a89", orderId: 9_200, clientId: 1, accountId: "DU0000000", contract: put, side: .buy, orderType: "LMT", totalQuantity: 2, limitPrice: 1.5
            )
            let ended = CompletedOrder(order: order, completedAt: store.clock.now.addingTimeInterval(-600), outcome: outcome, statusText: "Because")
            broker.publishForTests([.ordersSnapshot(accountId: "DU0000000", open: store.liveOpenOrders, completed: store.liveCompletedOrders + [ended])])
            await store.flushBrokerEvents()
            store.selectPortfolioTab(outcome == .rejected ? .orders : .cancelled)
            store.setSelection(.cancelledOrder(id: "a89"))
            store.openPeek()
            let panel = await store.settledPeekPanel()
            #expect(panel.kind == .cancelledOrder && panel.titleBar.title == put.displayLabel)
            #expect(panel.head.eyebrowBold == "TSLA" && "TSLA \(panel.head.eyebrowMuted)" == put.displayLabel, "the symbol once: \(panel.head.eyebrowMuted)")
            #expect(panel.stage.rail.count == 1, "only the last price of the stock")
            #expect(panel.head.answerValue == "Buy 2 @ 1.50")
            let facts = Self.values(panel.overviewFacts), held = store.livePositions.first { $0.contract.id == put.id }
            #expect(panel.overviewFacts.count == 6 && facts["f-px"] == "1.50" && facts["f-notional"] == "300.00")
            #expect(facts["f-held"] == held.map { "\(KeelFormat.quantity($0.quantity)) contracts" } ?? "None")
            let details = Self.values(panel.detailGroups.flatMap(\.rows))
            #expect(details["do-qty"] == "2 contracts" && details["do-sent"] == "Buy 2 \(put.displayLabel), limit 1.50, day.")
            #expect(details["dh-before"] == nil && details["dh-px"] == nil && details["f-undthen"] != nil)
        }
    }

    @Test("An ended combination names what it was and counts the shares behind its legs; in Chinese no English word is left")
    func endedCombination() async throws {
        try await Self.withStore(language: .simplifiedChinese) { store, broker in
            let legs = try [(620.0, OrderSide.buy), (630.0, .sell)].map { strike, side in
                try ComboOrderLeg(
                    conId: Int(strike), ratio: 1, side: side,
                    contract: CanonicalMarket.optionContract(underlying: "SPY", expiry: "20261218", strike: strike, right: .call)
                )
            }
            let order = try Order(
                id: "a89c", orderId: 9_201, clientId: 1, accountId: "DU0000000", contract: .stock("SPY"), comboLegs: legs, side: .buy,
                orderType: "LMT", totalQuantity: 3, limitPrice: 2
            )
            let ended = CompletedOrder(order: order, completedAt: store.clock.now.addingTimeInterval(-600), outcome: .cancelled)
            broker.publishForTests([.ordersSnapshot(accountId: "DU0000000", open: store.liveOpenOrders, completed: store.liveCompletedOrders + [ended])])
            await store.flushBrokerEvents()
            store.selectPortfolioTab(.cancelled)
            store.setSelection(.cancelledOrder(id: "a89c"))
            store.openPeek()
            let panel = await store.settledPeekPanel()
            #expect(panel.kind == .cancelledOrder && panel.stage.rail.count == 1)
            #expect(Self.values(panel.overviewFacts)["f-notional"] == "600.00")
            #expect(panel.titleBar.title.hasPrefix("SPY ") && panel.titleBar.title.count > 4)
            let sentence = try #require(Self.values(panel.detailGroups.flatMap(\.rows))["do-sent"])
            #expect(!sentence.contains(/[a-z]{3,}/), "\(sentence)")
        }
    }

    // MARK: - 4. Since 8:00 PM

    @Test("Since 8:00 PM is a dash until the candles of the night are there", arguments: [true, false])
    func sinceEvening(isPosition: Bool) async throws {
        try await Self.withStore { store, _ in
            var symbol = "AMD"
            let id = isPosition ? "d-night" : "dq-night", other = isPosition ? "d-reg" : "dq-reg"
            if isPosition {
                let held = try #require(store.livePositions.first { $0.contract.kind != .option && $0.contract.symbol != store.activeSymbol })
                symbol = held.contract.symbol
                store.setSelection(.position(id: held.id))
            } else {
                store.setSelection(.symbol("AMD"))
            }
            @MainActor func rows(_ panel: PeekPanelViewModel) -> [String: String] { Self.values(panel.detailGroups.flatMap(\.rows)) }
            store.openPeek()
            let later = rows(await store.settledPeekPanel())
            #expect(later[id]?.contains("\u{2013}") == true && later[other]?.contains("\u{2013}") == true, "\(later)")
            // The candles are gone, as while History is asked for again; the prices are still there.
            let contract = try #require(store.market.knownContract(symbol)), hour = MarketBarSeriesKey(contract: contract, interval: .hour1, extendedHours: false)
            _ = store.market.seriesStore.forgetBars(ofContract: contract.id, except: hour)
            store.cachedPeekPanelEntry = nil
            let first = rows(store.peekPanelViewModel())
            #expect(first[id] == KeelFormat.emDash && first[other] == later[other], "\(first)")
        }
    }

    // MARK: - 7. History

    @Test("The page knows the longest quantity of the trades on show, a fraction as it is")
    func longestQuantity() async throws {
        try await Self.withStore { store, _ in
            await store.tradeHistory.importStatement(Self.statement([
                Row(symbol: "KO", time: "2026-03-02, 10:15:00", quantity: "10.0371", price: "60"),
                Row(symbol: "NVDA", time: "2026-03-03, 10:15:00", quantity: "1200", price: "100")
            ]))
            @MainActor func longest() -> String { store.tradeHistory.viewModel(localizer: store.localizer).longestQuantity }
            #expect(longest() == "10.0371")
            store.tradeHistory.choose(stock: "NVDA")
            #expect(longest() == "1,200")
        }
    }

    @Test("A replay changes nothing on History: the same trades, sums, shares and cost, and a fill of today keeps its preview", arguments: [-1, 0])
    func historyInAReplay(day: Int) async throws {
        try await Self.withStore { store, _ in
            await store.navigate(to: .history)
            store.tradeHistory.choose(stock: "NVDA")
            @MainActor func page() -> HistoryViewModel { store.tradeHistory.viewModel(localizer: store.localizer) }
            let before = page(), fill = try #require(store.liveExecutions.first { $0.contract.symbol == "NVDA" })
            #expect(before.row(of: .fill(id: fill.id)) != nil)
            let closing = try #require(store.liveExecutions.first { ($0.realizedPnL ?? 0) != 0 })
            @MainActor func card() throws -> CardPage.Card {
                store.setSelection(nil)
                store.tradeHistory.choose(stock: closing.contract.symbol)
                store.cards.open()
                defer { store.cards.close() }
                let model = try #require(store.cards.model())
                #expect(model.subject == .stock(closing.contract.symbol))
                return model.page.card
            }
            let cardBefore = try card()
            #expect(store.enterReplay(dayOffset: day, relativeMinuteET: 400))
            await store.market.settled()
            await store.navigate(to: .history)
            store.tradeHistory.choose(stock: "NVDA")
            let during = page()
            #expect(during.rowCount == before.rowCount && during.tiles == before.tiles && during.stocks == before.stocks)
            store.setSelection(.fill(id: fill.id))
            store.openPeek()
            let panel = await store.settledPeekPanel()
            #expect(panel.kind == .fill && panel.titleBar.title == "NVDA")
            store.closePeek()
            #expect(try card() == cardBefore, "it counts the fills of today as the page does")
            #expect(store.shownFills.count < store.liveExecutions.count, "everything else shows the moment of the replay")
        }
    }

    @Test("Typing over the stock in the field Symbol looks for the text; its x shows all stocks again")
    func stockInTheField() async throws {
        try await Self.withStore { store, _ in
            let history = store.tradeHistory
            history.choose(stock: "NVDA")
            history.setQueryInsteadOfStock("")
            #expect(history.page.stock == nil && history.query.isEmpty)
            history.choose(stock: "NVDA")
            history.setQueryInsteadOfStock("AM")
            #expect(history.page.stock == nil && history.query == "AM")
        }
    }

    // MARK: - 8. Show on Chart

    @Test("Show on Chart is dimmed only for a stock that IBKR does not know, not for a day without prices")
    func showOnChart() async throws {
        try await Self.withStore { store, _ in
            await store.tradeHistory.importStatement(StatementWriter(rows: [
                Row(symbol: "ZZGONE", time: "2026-06-01, 10:15:00", quantity: "1", price: "3"),
                Row(symbol: "AAPL", time: "2019-06-03, 10:15:00", quantity: "1", price: "3")
            ], stocks: []).data)
            await store.navigate(to: .history)
            for (symbol, isOnChart) in [("AAPL", true), ("ZZGONE", false)] {
                let trade = try #require(store.tradeHistory.content.trades.first { $0.contract.symbol == symbol })
                store.setSelection(.trade(trade.id))
                for _ in 0..<2 {
                    store.setHistoryRowsLookedAt(hovered: nil, selected: .trade(trade.id))
                    await store.market.settled()
                }
                let menu = store.historyMenu(for: .trade(trade.id))
                let replay = try #require(menu.first { $0.id == "replay-history" }), chart = try #require(menu.first { $0.id == "chart-history" })
                #expect(!replay.isEnabled && replay.disabledReason != nil)
                #expect(chart.isEnabled == isOnChart && (chart.disabledReason == nil) == isOnChart, "\(symbol)")
            }
        }
    }
}
