import Foundation
import Testing
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire

/// The market data of `IBBroker` over the wire, with the ways of a real Gateway.
@Suite("T20: the market over IB Gateway", .timeLimit(.minutes(2)))
struct IBBrokerMarketTests {
    private static let apple = BrokerRig.apple

    @Test("A stock without a live subscription: Keel asks for delayed data, and the quote says so; the others stay live")
    func delayed() async throws {
        let rig = await BrokerRig()
        await rig.gateway.setAccess("AAPL", .delayed)
        try await rig.broker.connect()
        let nvidia = try Contract.stock("NVDA")
        let start = await rig.log.count
        await rig.broker.subscribeQuotes([Self.apple, nvidia])
        let quote: Quote = try await rig.log.first(from: start) {
            if case .quoteUpdated(Self.apple.id, let quote) = $0, quote.last != nil { quote } else { nil }
        }
        #expect(quote.feedKind == .delayed && quote.last == 221.26)
        let live: Quote = try await rig.log.first(from: start) {
            if case .quoteUpdated(nvidia.id, let quote) = $0, quote.last != nil { quote } else { nil }
        }
        #expect(live.feedKind == .live)
        try await rig.until("the pane lists it") { await rig.broker.gatewayInfo().delayedSymbols == ["AAPL"] }
        await rig.end()
    }

    @Test("Volumes are shares; the 52 weeks, the shortable shares and the dividend come with the quote")
    func slowFigures() async throws {
        let rig = try await BrokerRig.connected()
        let start = await rig.log.count
        await rig.broker.subscribeQuotes([Self.apple])
        let quote: Quote = try await rig.log.first(from: start) {
            guard case .quoteUpdated(_, let quote) = $0, quote.averageVolume != nil, quote.week52High != nil, quote.shortableShares != nil,
                  quote.optionImpliedVolatility != nil, quote.volume != nil else { return nil }
            return quote
        }
        // Tick 21 counts hundreds on older Gateways and shares since the size rule changed: AAPL trades about 54 million a day.
        #expect((quote.averageVolume ?? 0) > 20_000_000 && (quote.averageVolume ?? 0) < 200_000_000, "\(quote.averageVolume ?? 0)")
        #expect((quote.shortableShares ?? 0) > 100_000_000 && (quote.shortableLevel ?? 0) > 2.5)
        #expect((quote.week52High ?? 0) >= 221.26 && (quote.week52Low ?? 999) <= 221.26)
        #expect(abs((quote.changePercent ?? 0) + 2.14) < 0.02)

        // The fee is a question of its own that the facts wait a second for, and the dividend a tick of its own: on a busy Mac either comes later
        // than the first answer. The app asks again until the fee is there.
        var metadata = try await rig.broker.contractMetadata(for: Self.apple)
        try await rig.until("the fee and the dividend are there") {
            if metadata.borrowFeeRate != nil, metadata.dividend != nil { return true }
            metadata = try await rig.broker.contractMetadata(for: Self.apple)
            return false
        }
        #expect(metadata.dividend?.nextAmount == 0.26 && metadata.dividend?.nextExTradeDate == TradeDate(year: 2027, month: 2, day: 8))
        #expect(metadata.borrowFeeRate == 0.25 && metadata.week52High == quote.week52High && metadata.contract.kind == .stock)
        #expect(metadata.schedule.hasExtendedSessions)

        let halted: Bool = try await rig.after { await rig.gateway.halt("AAPL") } until: {
            if case .quoteUpdated(Self.apple.id, let quote) = $0, quote.isHalted { true } else { nil }
        }
        #expect(halted)
        await rig.end()
    }

    @Test("An option quote with IB's greeks, for a position of the account")
    func optionQuote() async throws {
        let rig = try await BrokerRig.connected()
        let option = try #require(await rig.broker.positions().first { $0.contract.kind == .option }?.contract)
        #expect(option.option?.strike == 340 && option.option?.right == .put && option.symbol == "TSLA")
        let greeks: OptionGreeks = try await rig.after { await rig.broker.subscribeQuotes([option]) } until: {
            if case .optionGreeksUpdated(let contract, let greeks) = $0, contract.id == option.id { greeks } else { nil }
        }
        #expect((greeks.delta ?? 0) < 0 && (greeks.delta ?? -1) > -1 && greeks.theta != nil)
        try await rig.until("the position has them") { await rig.broker.positions().first { $0.contract.id == option.id }?.greeks != nil }
        await rig.end()
    }

    @Test("The side of a print is judged by the quote of its moment; prints of before have none; parts of a share are left out")
    func printSides() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.quote("AAPL", bid: 221.20, ask: 221.30)
        let start = await rig.log.count
        await rig.broker.subscribeTimeAndSales(Self.apple)
        try await rig.until("the quote is there") { await rig.log.since(start).contains {
            if case .quoteUpdated(_, let quote) = $0 { quote.bid == 221.20 && quote.ask == 221.30 } else { false }
        } }
        let before = await rig.log.since(start).compactMap { if case .tradePrint(_, let print) = $0 { print } else { nil } }
        #expect(before.allSatisfy { $0.side == .unknown })
        for (price, side) in [(221.30, PrintSide.buy), (221.20, .sell), (221.25, .mid)] {
            let print: TradePrint = try await rig.after {
                await rig.gateway.trade("AAPL", price: price, size: 0.5)
                await rig.gateway.trade("AAPL", price: price, size: 200)
            } until: { if case .tradePrint(_, let print) = $0, print.price == price, print.size != 100 { print } else { nil } }
            #expect(print.side == side && print.size == 200 && print.venue == "NASDAQ", "\(print)")
        }
        await rig.end()
    }

    @Test("An order book follows its rows; an index has none, and says so")
    func depth() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.setBook(
            "AAPL", bids: [.init(221.20, 300, "ARCA"), .init(221.19, 500, "NASDAQ")], asks: [.init(221.30, 100, "ARCA"), .init(221.31, 900, "BATS")]
        )
        let start = await rig.log.count
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        let book: OrderBookSnapshot = try await rig.log.first(from: start) {
            if case .depthUpdated(Self.apple.id, let book) = $0, book.bids.count == 2, book.asks.count == 2 { book } else { nil }
        }
        #expect(book.bids.map(\.price) == [221.20, 221.19] && book.asks.map(\.size) == [100, 900] && book.bids[0].marketMaker == "ARCA")
        await rig.gateway.setBook("AAPL", bids: [.init(221.21, 200, "NASDAQ")], asks: [.init(221.30, 100, "ARCA")])
        try await rig.until("the rows changed") {
            let last = await rig.log.since(start).last { if case .depthUpdated = $0 { true } else { false } }
            guard case .depthUpdated(_, let book)? = last else { return false }
            return book.bids.map(\.price) == [221.21] && book.asks.map(\.price) == [221.30]
        }
        let index = try #require(Contract.builtInIndices.first)
        let none: OrderBookSnapshot = try await rig.after { await rig.broker.subscribeDepth(index, rows: 5) } until: {
            if case .depthUpdated(index.id, let book) = $0 { book } else { nil }
        }
        #expect(none.limitation == .indexHasNoOrderBook && none.bids.isEmpty)
        await rig.end()
    }

    // MARK: - Bars

    @Test("A live chart: the history answers the call, then every trade moves the running bar, until nobody looks")
    func liveBars() async throws {
        let rig = try await BrokerRig.connected()
        let history = try await rig.broker.bars(
            contract: Self.apple, interval: .minute5, query: .latest(), extendedHours: false, keepUpToDate: true
        )
        #expect(history.count > 40 && history.allSatisfy { $0.tradeDayOffset == 0 })
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").last?.flag("keepUpToDate") == true)
        let bar: Bar = try await rig.after { await rig.gateway.trade("AAPL", price: 229) } until: {
            if case .liveBarUpdated(let contract, .minute5, false, let bar) = $0, contract == Self.apple { bar } else { nil }
        }
        #expect(bar.high == 229 && bar.close == 229 && bar.timestamp >= (history.last?.timestamp ?? .distantFuture))
        await rig.broker.stopLiveBars(contract: Self.apple, interval: .minute5, extendedHours: false)
        let start = await rig.log.count
        await rig.gateway.trade("AAPL", price: 230)
        _ = try await rig.broker.searchSymbols(query: "AAPL")
        #expect(await !rig.log.since(start).contains { if case .liveBarUpdated = $0 { true } else { false } })
        await rig.end()
    }

    @Test("A whole trade date with its first hour, which only the exchange EARLY keeps")
    func earlyBars() async throws {
        let rig = try await BrokerRig.connected(WireScenarioBuilder.recordedNight())
        let bars = try await rig.broker.bars(
            contract: Self.apple, interval: .minute5, query: .tradeDay(TradeDate(year: 2026, month: 12, day: 22)), extendedHours: true,
            keepUpToDate: false
        )
        let minutes = bars.map { EasternWallTime(date: $0.timestamp).minuteOfDay }
        #expect(minutes.first == 1_200 && minutes.count { $0 >= 1_200 && $0 < 1_260 } == 12, "\(minutes.prefix(14))")
        #expect(minutes.contains { $0 >= 1_260 } && zip(bars, bars.dropFirst()).allSatisfy { $0.timestamp < $1.timestamp })
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").suffix(2).compactMap { $0.group("contract")?.text("exchange") } == ["SMART", "EARLY"])
        await rig.end()
    }

    @Test("A43: an answer of several trade dates has the first hour too, and says when it could not get it")
    func earlyHourOfSeveralDays() async throws {
        let rig = try await BrokerRig.connected(WireScenarioBuilder.recordedNight())
        func answer(_ count: Int) async throws -> BarAnswer {
            try await rig.broker.barAnswer(
                contract: Self.apple, interval: .minute5, query: .latest(count: count), extendedHours: true, keepUpToDate: false
            )
        }
        let whole = try await answer(900)
        #expect(!whole.misses)
        let early = Dictionary(grouping: whole.bars.filter { $0.session == SessionKind.early.rawValue }) { $0.tradeDayOffset ?? 0 }
        // The evenings before the running trade date and before Friday the 18th. Until `A101` the past ones were taken for closed and left out.
        #expect(early[0]?.count == 12 && early[-4]?.count == 12, "\(early.mapValues(\.count))")
        #expect(Set(whole.bars.map(\.tradeDayOffset)).count == 4)
        #expect(zip(whole.bars, whole.bars.dropFirst()).allSatisfy { $0.timestamp < $1.timestamp })

        // The hour is asked for once a trade date (`A100`); farther back than it was asked for, it is a new question.
        await rig.gateway.setEarlyHistory(isAnswering: false)
        let short = try await answer(1_800)
        #expect(short.misses && !short.bars.isEmpty)
        #expect(short.bars.allSatisfy { $0.session != SessionKind.early.rawValue })
        await rig.end()
    }

    @Test("An index has daily bars without volume and no order book, and its volume profile is empty")
    func indexBars() async throws {
        let rig = try await BrokerRig.connected()
        let index = try #require(Contract.builtInIndices.first)
        let bars = try await rig.broker.bars(contract: index, interval: .day1, query: .latest(count: 30), extendedHours: false, keepUpToDate: false)
        #expect(bars.count == 30 && bars.allSatisfy { $0.volume == 0 && $0.close > 1_000 })
        #expect(try await rig.broker.volumeProfile(contract: index, regularHoursOnly: true).isEmpty)
        await rig.end()
    }

    @Test("The past sessions of an option: the days of its underlying, at its own hours")
    func optionSessions() async throws {
        let rig = try await BrokerRig.connected()
        let fund = try Contract.option(underlying: "SPY", expiry: "20261218", strike: 610, right: .call)
        let days = try await rig.broker.tradingSchedule(for: fund, lastDays: 8)
        let friday = try #require(days.first { $0.tradeDate == TradeDate(year: 2026, month: 11, day: 27) })
        #expect(days.count == 8 && friday.regularCloseMinute == 795, "Fund options close at 1:15 PM on a half day.")
        #expect(days.last?.regularCloseMinute == 975 && days.allSatisfy { $0.regularOpenMinute == 570 })
        let requests = await rig.gateway.requests(named: "HistoricalDataRequest").filter { $0.text("whatToShow") == "SCHEDULE" }
        #expect(!requests.isEmpty && requests.allSatisfy { $0.group("contract")?.text("secType") == "STK" })
        await rig.end()
    }

    // MARK: - News

    @Test("A headline that comes while its stock is followed is told once, without IB's marks")
    func liveNews() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeQuotes([Self.apple])
        let start = await rig.log.count
        let news = WireHeadline(
            at: rig.clock.now, provider: "BRFG", article: "BRFG$live1", text: "{A:800015:L:en:K:n/a:C:0.99}Apple rises", symbols: ["AAPL"], body: "Apple rose."
        )
        try await rig.until("the line is open") { await rig.gateway.requests(named: "MarketDataRequest").contains { $0.group("contract")?.integer("conId") == 265_598 } }
        await rig.gateway.publish(news)
        let headline: NewsHeadline = try await rig.log.first(from: start) { if case .headlineReceived(let headline) = $0 { headline } else { nil } }
        #expect(headline.headline == "Apple rises" && headline.relatedSymbols == ["AAPL"] && headline.providerCode == "BRFG")
        let bulletin: ExchangeBulletin = try await rig.after {
            await rig.gateway.publish(WireBulletin(number: 77, kind: 2, text: "ISLAND is not available", exchange: "ISLAND"))
        } until: { if case .bulletinReceived(let bulletin) = $0 { bulletin } else { nil } }
        #expect(bulletin.kind == .exchange && bulletin.originatingExchange == "ISLAND")
        #expect(await rig.broker.bulletins().first?.id == bulletin.id)
        await rig.end()
    }

    // MARK: - Contracts

    @Test("What IB says of a contract stays with it: an ETF is one, an option knows whether it settles in shares or in cash")
    func contracts() async throws {
        let rig = try await BrokerRig.connected()
        #expect(try await rig.broker.contractMetadata(for: try Contract.stock("SPY")).contract.kind == .etf)
        #expect(await rig.broker.positions().first { $0.contract.symbol == "QQQ" }?.contract.kind == .etf)
        let option = try Contract.option(underlying: "AAPL", expiry: "20270115", strike: 220, right: .call)
        let known = try await rig.broker.contractMetadata(for: option).contract
        #expect(known.option?.settlement == .delivery && known.conId != nil && known.marketRuleIds.contains(32))
        await rig.end()
    }

    @Test("The meters of the Connection pane follow what is open")
    func meters() async throws {
        let rig = try await BrokerRig.connected()
        let before = await rig.broker.gatewayInfo().budget
        await rig.broker.subscribeQuotes([Self.apple])
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        await rig.broker.subscribeTimeAndSales(Self.apple)
        try await rig.until("all three are counted") {
            let budget = await rig.broker.gatewayInfo().budget
            return budget.marketDataLinesUsed > before.marketDataLinesUsed && budget.depthLinesUsed == 1 && budget.tickByTickStreamsUsed == 1
        }
        await rig.broker.unsubscribeDepth(Self.apple)
        try await rig.until("the book is given back") { await rig.broker.gatewayInfo().budget.depthLinesUsed == 0 }
        await rig.end()
    }
}
