import Foundation
import Testing
@testable import KeelDomain
import KeelTestSupport
@testable import KeelStorage
@testable import KeelCore

/// The details pane, the option chain and the order window over a market that shares no symbol, price or date with the sample.
@Suite("KeelCore A19 — Book, Trades, Options and the Order Window from the Broker")
@MainActor
struct A19BrokerDataTests {

    @MainActor
    private struct Fixture {
        let store: KeelStore
        let broker: OtherMarketBroker
        let clock: TestClock

        static func run(
            language: AppLanguageChoice = .english,
            _ body: @MainActor (Fixture) async throws -> Void
        ) async throws {
            let clock = TestClock(now: OtherMarketBroker.referenceNow)
            let broker = OtherMarketBroker(clock: clock, mode: .normal)
            let (store, root) = try await KeelStore.makeInMemoryTestStore(
                clock: clock,
                broker: broker,
                initialSettings: KeelSettings(language: language),
                seedCanonicalData: false
            )
            defer { try? FileManager.default.removeItem(at: root) }
            try await store.start()
            try await body(Fixture(store: store, broker: broker, clock: clock))
            await store.shutdown()
        }

        func contract(_ symbol: String) -> Contract { OtherMarketBroker.contract(for: symbol) }

        func openDetails(_ symbol: String, _ tab: TradeDetailTabId) async {
            await store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            store.selectTradeDetailTab(tab)
            // The first call asks what the symbol is, the second for what its contract gives.
            for _ in 0..<2 {
                store.syncTradeDetailNeeds(isVisible: true)
                await store.market.settled()
            }
        }

        var details: TradeDetailViewModel {
            store.tradeDetailViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 900, height: 420))
        }

        func step() async {
            await broker.stepTick()
            await store.market.settled()
        }

        /// The hub keeps a line for three seconds after the last surface gave it back.
        func passGrace() async {
            clock.advance(by: .seconds(4))
            await store.market.settled()
        }

        /// The trades stay longer than the rest: IBKR takes the question for them once in 15 seconds (G08).
        func passGraceOfTrades() async {
            clock.advance(by: .seconds(store.market.configuration.tradesGraceSeconds))
            await store.market.settled()
        }

        /// Running candles stay some minutes, so that a page left and opened again asks for nothing (A100).
        func passGraceOfRunningBars() async {
            clock.advance(by: .seconds(store.market.configuration.runningGraceSeconds))
            await store.market.settled()
        }

        func openChain(_ symbol: String) async throws -> OptionChainViewModel {
            let contract = contract(symbol)
            store.syncOptionChainNeeds(symbol: symbol)
            await store.market.settled()
            var page = OptionChainViewModel(environment: store.chainEnvironment(for: contract))
            store.syncOptionChainNeeds(symbol: symbol, expiryIds: Set([page.expiryId].compactMap { $0 }))
            await store.market.settled()
            page.receive(store.chainEnvironment(for: contract))
            return page
        }
    }

    private func fact(_ facts: TradeFactsViewModel, _ id: String) -> TradeFactRowViewModel? {
        facts.sections.flatMap(\.rows).first { $0.id == id }
    }

    // MARK: - Book and Trades

    @Test("The book and the trades come from the broker, move with every message, and hold no line once the pane is hidden")
    func bookAndTrades() async throws {
        try await Fixture.run { f in
            await f.store.selectSymbol("ZZTA", page: .trade, tradeSubView: .chart)
            #expect(f.details.book.unavailableMessage == Localizer.english.string("detail.book.loading"))
            #expect(f.details.tape.unavailableMessage == Localizer.english.string("detail.tape.loading"))
            #expect(f.details.tape.rows.isEmpty)

            await f.openDetails("ZZTA", .book)
            #expect(f.details.book.isUnavailable == false)
            #expect(f.details.book.bids.first?.priceText == "7.33")
            #expect(f.details.book.asksTop.first?.priceText == "7.35")
            #expect(f.details.tape.rows.map(\.price) == [7.34])

            await f.step()
            #expect(f.details.book.bids.first?.priceText == "7.39")
            #expect(f.details.book.asksTop.first?.priceText == "7.41")
            #expect(f.details.tape.rows.map(\.price) == [7.40, 7.34])

            let before = f.details.tape.rows
            f.store.setTapePointerHovered(true, symbol: "ZZTA")
            for _ in 0..<3 { await f.step() }
            #expect(f.details.tape.rows == before)
            #expect(f.details.tape.queuedPrintsCount == 3)
            f.store.setTapePointerHovered(false, symbol: "ZZTA")
            #expect(f.details.tape.rows.count == 5)

            #expect(await f.broker.activeDepthContractIds() == [f.contract("ZZTA").id])
            f.store.syncTradeDetailNeeds(isVisible: false)
            await f.passGrace()
            #expect(await f.broker.activeDepthContractIds().isEmpty)
            await f.passGraceOfTrades()
            #expect(await f.broker.activeTimeAndSalesContractIds().isEmpty)
        }
    }

    @Test("Another tab asks for no book: only the open one holds a subscription")
    func onlyTheOpenTab() async throws {
        try await Fixture.run { f in
            await f.openDetails("ZZTA", .news)
            #expect(await f.broker.counts().subscribeDepth == 0)
            #expect(await f.broker.counts().subscribeTimeAndSales == 0)
            await f.openDetails("ZZTA", .activity)
            #expect(await f.broker.counts().subscribeDepth == 0)
            await f.openDetails("SPX", .book)
            #expect(await f.broker.counts().subscribeDepth == 0)
            #expect(f.details.book.unavailableMessage == "An index has no order book.")
        }
    }

    @Test("A book beyond the third says that IB gives three at a time, in both languages", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func fourthBook(language: AppLanguageChoice) async throws {
        #expect(Localizer.english.string("tradeDetail.refused.threeBooks") == "IB gives three order books at a time.")
        try await Fixture.run(language: language) { f in
            await f.openDetails("ZZTA", .book)
            for symbol in ["QRNX", "VLTX", "KLYR"] {
                f.store.market.setNeeds([.book(f.contract(symbol))], for: .custom(symbol))
                await f.store.market.settled()
            }
            #expect(f.details.book.isUnavailable)
            #expect(f.details.book.unavailableMessage == f.store.localizer.string("tradeDetail.refused.threeBooks"))
        }
    }

    @Test("Which exchanges give no depth is said in IB's own words")
    func depthNotice() async throws {
        try await Fixture.run { f in
            await f.openDetails("ZZTA", .book)
            let notice = "Exchanges - Depth: IEX; Top: BYX, AMEX; Need additional market data permissions - Depth: BATS, ARCA."
            await f.broker.emitNotice(code: 2_152, message: notice)
            await f.store.market.settled()
            #expect(f.details.book.footerLines.first { $0.id == "source" }?.text == notice)
        }
    }

    // MARK: - Facts and News

    @Test("The facts are those of the contract; what IB has not sent is a dash, and a refusal is a sentence")
    func facts() async throws {
        try await Fixture.run { f in
            await f.openDetails("QRNX", .facts)
            let facts = f.details.facts
            #expect(f.details.title == "QRNX \u{00B7} Quorion Matrix Inc")
            #expect(fact(facts, "vol:avg")?.value == KeelFormat.volume(880_000))
            #expect(fact(facts, "vlt:hv")?.value.hasSuffix("%") == true)
            #expect(fact(facts, "short:status")?.value.isEmpty == false)
            #expect(facts.sections.contains { $0.title.contains("Dec") } == false)
            #expect(facts.bannerNotes.isEmpty)
        }
        try await Fixture.run { f in
            await f.broker.setMode(.silent)
            await f.store.selectSymbol("KLYR", page: .trade, tradeSubView: .chart)
            f.store.selectTradeDetailTab(.facts)
            for id in ["price:52w", "vol:avg", "vlt:iv", "vlt:hv", "vlt:diff"] {
                #expect(fact(f.details.facts, id)?.value == "\u{2014}", "\(id)")
            }
        }
        try await Fixture.run { f in
            await f.openDetails("NOPE", .facts)
            #expect(f.details.facts.bannerNotes == ["Unknown symbol NOPE."])
            f.store.selectTradeDetailTab(.book)
            #expect(f.details.book.unavailableMessage == "Unknown symbol NOPE.")
        }
    }

    @Test("Headlines and their sources come from the broker; an article IB refuses says why in the reader")
    func news() async throws {
        try await Fixture.run { f in
            await f.openDetails("ZZTA", .news)
            let news = f.details.news
            #expect(news.headlines.first?.cleanHeadline == "Zeta Turbine expands industrial rotor backlog for Q3")
            #expect(news.providerFilters.map(\.id) == ["ALL", "BRFG", "DJNL"])
            #expect(news.headlines.first?.metadataLine == "10:15 AM ET \u{00B7} Briefing.com")

            await f.broker.setRefusal(.gatewayError(code: 10_172, message: "Failed to request news article."), for: .newsArticle)
            #expect(await f.store.openNewsArticle(id: "OTH-NEWS-1"))
            #expect(f.details.news.openArticle?.paragraphs == ["IBKR (10172): Failed to request news article."])

            // The moment of the headline, on its own day.
            #expect(f.store.replayNewsArticleMoment(id: "ART-701"))
            #expect(f.store.replayEngine.isReplaying)
            #expect(f.store.replayEngine.moment.tradeDayOffset == 0)
            #expect(f.store.replayEngine.state.relativeMinuteET == 10 * 60 + 15)
        }
        try await Fixture.run { f in
            await f.broker.setRefusal(.gatewayError(code: 321, message: "No news subscription."), for: .headlines)
            await f.openDetails("VLTX", .news)
            #expect(f.details.news.emptyMessage == "IBKR (321): No news subscription.")
        }
    }

    // MARK: - Option Chain

    @Test("The chain waits, then shows this market's expiries, days, strikes and rank, and quotes only what is in view")
    func chain() async throws {
        try await Fixture.run { f in
            let zzta = f.contract("ZZTA")
            f.store.syncOptionChainNeeds(symbol: "ZZTA")
            var page = OptionChainViewModel(environment: f.store.chainEnvironment(for: zzta))
            #expect(page.phase == .loading(text: "Loading the option chain\u{2026}"))

            page = try await f.openChain("ZZTA")
            #expect(page.phase == .chain)
            #expect(page.environment.expirations.map(\.dte) == [3, 31, 59])
            #expect(page.expiryId == "20270618")
            let history = try #require(f.store.market.volatility(zzta, kind: .implied).value).map(\.value)
            #expect(page.header.impliedVolatilityRank == BarStatistics.ivRank(values: history))
            #expect(await f.broker.activeQuoteContractIds().contains { $0.hasPrefix("option") } == false)

            let call = try #require(page.contract(strike: 7.5, right: .call))
            f.store.syncOptionChainNeeds(symbol: "ZZTA", expiryIds: ["20270618"], visibleContracts: [call])
            await f.store.market.settled()
            #expect(await f.broker.activeQuoteContractIds().contains(call.id))

            @MainActor func bid() -> String? {
                page.receive(f.store.chainEnvironment(for: zzta))
                for case .strike(let row) in page.rows(width: 1_000) where row.id == 7.5 {
                    return row.calls.first { $0.id == .bid }?.text
                }
                return nil
            }
            let first = bid()
            for _ in 0..<4 { await f.step() }
            #expect(first != nil && bid() != first)
            #expect(page.snapshot?.chain.spot == 7.58)

            // A night later there is one day less, without a new answer.
            f.clock.advance(by: .seconds(24 * 3_600))
            #expect(f.store.chainEnvironment(for: zzta).expirations.map(\.dte) == [2, 30, 58])
            #expect(f.store.chainEnvironment(for: zzta).chains["20270618"]?.chain.dte == 30)

            f.store.syncOptionChainNeeds(symbol: nil)
            await f.passGrace()
            #expect(await f.broker.activeQuoteContractIds().contains(call.id) == false)
        }
    }

    @Test("A refusal of the expiries or of one chain stands in the page in one sentence")
    func refusedChain() async throws {
        let refusal = BrokerError.gatewayError(code: 200, message: "No security definition has been found for the request.")
        for operation in [OtherMarketBroker.OperationKind.optionExpirations, .optionChain] {
            try await Fixture.run { f in
                await f.broker.setRefusal(refusal, for: operation)
                let page = try await f.openChain("ZZTA")
                #expect(page.phase == .unavailable(text: refusal.description))
            }
        }
    }

    @Test("The price at a volatility and the volatility at a price are asked of IB's model, again only when the stock moves")
    func optionModel() async throws {
        try await Fixture.run { f in
            var page = try await f.openChain("ZZTA")
            let spot = try #require(f.store.liveQuote(for: f.contract("ZZTA"))?.last)
            _ = page.builder.apply(.longCall)
            #expect(page.builder.net.modelText.hasSuffix("IV: \u{2014}"))
            #expect(page.builder.net.impliedText == nil)

            page.builder.typeNet("0.60")
            let questions = page.builder.modelQuestions
            #expect(questions.count == 2)
            @MainActor func answer(at spot: Double) async {
                _ = f.store.optionModels(for: questions, spot: spot)
                await f.store.market.settled()
                page.builder.receive(models: f.store.optionModels(for: questions, spot: spot))
            }
            await answer(at: spot)
            let volatility = try #require(questions.compactMap(\.impliedVolatility).first)
            let option = try #require(questions.first?.contract)
            let model = try await f.broker.calculateOptionModel(
                contract: option, optionPrice: nil, impliedVol: volatility, spot: spot
            )
            let price = KeelFormat.decimal(OrderPriceGrid.snap(try #require(model.optionPrice), contract: option), decimals: 2)
            #expect(page.builder.net.modelText.hasSuffix("IV: \(price)"))
            #expect(page.builder.net.impliedText?.hasPrefix("0.60 = IV ") == true)

            let asked = await f.broker.counts().calculateOptionModel
            for _ in 0..<5 { await answer(at: spot) }
            #expect(await f.broker.counts().calculateOptionModel == asked)
            // Once a second is enough for a price that never stands still (`JN4-L5`).
            for step in 1...5 { await answer(at: spot + Double(step) * 0.5) }
            #expect(await f.broker.counts().calculateOptionModel <= asked + 2)
            f.clock.advance(by: .seconds(1))
            await answer(at: spot + 4)
            #expect(await f.broker.counts().calculateOptionModel == asked + 2)
        }
    }

    // MARK: - Order Window

    @Test("The order window reads quote, book, trades and bars of its contract, and gives them back when it closes")
    func orderWindow() async throws {
        try await Fixture.run { f in
            let zzta = f.contract("ZZTA")
            #expect(await f.store.openOrderTicket(for: zzta, side: .buy))
            f.store.syncOrderWindowNeeds()
            await f.store.market.settled()
            let ticket = try #require(f.store.orderTicket())
            #expect(ticket.header.lastText == "7.34")
            #expect(f.store.market.book(zzta).value?.bids.first?.price == 7.33)
            #expect(f.store.orderChartBars(of: zzta).value?.isEmpty == false)

            await f.step()
            #expect(f.store.orderTicket()?.header.lastText == "7.40")
            #expect(f.store.market.trades(zzta).value?.first?.price == 7.40)

            await f.store.closeOrderWindow()
            f.store.syncOrderWindowNeeds()
            await f.passGrace()
            #expect(await f.broker.activeDepthContractIds().isEmpty)
            await f.passGraceOfTrades()
            #expect(await f.broker.activeTimeAndSalesContractIds().isEmpty)
            await f.passGraceOfRunningBars()
            #expect(await f.broker.activeLiveBarSeriesKeys().isEmpty)
        }
    }

    @Test("A silent market leaves the small chart waiting, and a refusal is handed on")
    func orderWindowWithoutBars() async throws {
        try await Fixture.run { f in
            let zzta = f.contract("ZZTA")
            await f.broker.setRefusal(.gatewayError(code: 162, message: "No historical data."), for: .bars)
            #expect(await f.store.openOrderTicket(for: zzta, side: .buy))
            f.store.syncOrderWindowNeeds()
            await f.store.market.settled()
            #expect(f.store.orderChartBars(of: zzta).error?.description == "IBKR (162): No historical data.")
        }
        try await Fixture.run { f in
            let zzta = f.contract("ZZTA")
            #expect(await f.store.openOrderTicket(for: zzta, side: .buy))
            f.store.syncOrderWindowNeeds()
            await f.store.market.settled()
            await f.broker.setMode(.silent)
            f.store.setOrderChartInterval("1h")
            #expect(f.store.orderChartBars(of: zzta).isWaiting)
            #expect(f.store.orderTicket()?.header.lastText == "7.34")
        }
    }
}
