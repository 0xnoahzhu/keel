import Foundation
import Testing
import KeelDomain
import KeelIB
import KeelMock
import KeelSimulate
import KeelTestSupport
import KeelWire

/// What every `KeelBroker` promises the app, asked of both: the simulated one the interface is built on, and `IBBroker` over the wire.
/// The numbers of the two worlds differ, the promises do not.
@Suite("T20: one behavior for every broker", .timeLimit(.minutes(2)))
struct IBBrokerConformanceTests {
    enum Subject: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case simulated
        case gateway

        var testDescription: String { rawValue }
    }

    /// A connected broker of either kind, and how to end it.
    struct Bench {
        let broker: any KeelBroker
        let log: BrokerEventLog
        let rig: BrokerRig?
        let simulated: SimulatedBroker?
        private let listener: Task<Void, Never>?

        init(_ subject: Subject) async throws {
            switch subject {
            case .gateway:
                let rig = try await BrokerRig.connected()
                (broker, log, self.rig, simulated, listener) = (rig.broker, rig.log, rig, nil, nil)
            case .simulated:
                let simulated = SimulatedBroker(clock: TestClock())
                let log = BrokerEventLog()
                let events = simulated.events()
                listener = Task { for await event in events { await log.record(event) } }
                try await simulated.connect()
                (broker, self.log, rig, self.simulated) = (simulated, log, nil, simulated)
            }
        }

        func after<T: Sendable>(
            sourceLocation: SourceLocation = #_sourceLocation, _ body: () async throws -> Void, until pick: @escaping @Sendable (BrokerEvent) -> T?
        ) async throws -> T {
            let start = await log.count
            try await body()
            return try await log.first(from: start, sourceLocation: sourceLocation, pick)
        }

        /// Lets the market move once.
        func trade(_ symbol: String, _ price: Double) async {
            await rig?.gateway.trade(symbol, price: price)
            await simulated?.stepTick()
        }

        func end() async {
            await rig?.end()
            await simulated?.disconnect()
            listener?.cancel()
        }
    }

    private static func stock(_ symbol: String) -> Contract { try! Contract.stock(symbol) }

    @Test("Connected: the state names the account, and the account, the positions and the orders are there", arguments: Subject.allCases)
    func connected(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let state = await broker.connectionState()
        let accountId = try #require(state.accountId)
        #expect(state.isConnected && !state.isReadOnly && state.mode == .paper && accountId.mode == .paper)
        let info = await broker.gatewayInfo()
        #expect(info.accountId == accountId && info.serverVersion == state.serverVersion && info.serverVersion >= 228)

        let figures = await broker.accountFigures()
        #expect(figures.accountId == accountId && figures.currency == "USD" && figures.netLiquidation > 0)
        #expect(figures.cushion > 0 && figures.cushion <= 1, "A fraction, on the wire and here.")
        #expect(abs(figures.cushion - figures.excessLiquidity / figures.netLiquidation) < 0.01)

        let positions = await broker.positions()
        #expect(!positions.isEmpty && positions.allSatisfy { $0.quantity != 0 && $0.averagePrice > 0 && $0.accountId == accountId })
        #expect(Set(positions.map(\.contract.id)).count == positions.count)
        let option = try #require(positions.first { $0.contract.kind == .option })
        #expect(option.multiplier == 100 && option.averagePrice < 100, "The average price of one share, not of the contract.")

        let open = await broker.openOrders()
        let completed = await broker.completedOrders()
        #expect(!open.isEmpty && open.allSatisfy { $0.status.isWorking && $0.totalQuantity > 0 && $0.accountId == accountId })
        #expect(!completed.isEmpty && completed.allSatisfy { !$0.order.status.isWorking && $0.completedAt != nil })
        #expect(Set(open.map(\.id)).isDisjoint(with: completed.map(\.order.id)))
        let fills = await broker.executions()
        #expect(!fills.isEmpty && fills.allSatisfy { $0.quantity > 0 && $0.price > 0 && $0.commission != nil })
        await bench.end()
    }

    @Test("A resting order: placed, listed, changed, cancelled, and told each time", arguments: Subject.allCases)
    func restingOrder(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let request = BrokerOrderRequest(contract: Self.stock("AAPL"), side: .buy, orderType: "LMT", quantity: 10, limitPrice: 150)
        let placed = try await broker.placeOrder(request)
        #expect(placed.status.isWorking && placed.limitPrice == 150 && placed.totalQuantity == 10 && placed.contract.symbol == "AAPL")
        #expect(await broker.openOrders().contains { $0.id == placed.id })

        let changed = try await broker.modifyOrder(id: placed.id, patch: BrokerOrderPatch(quantity: 12, limitPrice: 151))
        #expect(changed.id == placed.id && changed.limitPrice == 151 && changed.totalQuantity == 12)
        #expect(await broker.openOrders().first { $0.id == placed.id }?.limitPrice == 151)

        let cancelled: String = try await bench.after {
            try await broker.cancelOrder(id: placed.id)
            await bench.trade("AAPL", 232)
        } until: {
            if case .orderCancelled(_, let id, _, _) = $0 { id } else { nil }
        }
        #expect(cancelled == placed.id)
        #expect(await !broker.openOrders().contains { $0.id == placed.id })
        #expect(await broker.completedOrders().contains { $0.order.id == placed.id && $0.outcome == .cancelled })
        await #expect(throws: BrokerError.orderNotFound(id: placed.id)) { try await broker.cancelOrder(id: placed.id) }
        await bench.end()
    }

    @Test("A market order fills: the fill is told once, with its commission, and the position grows", arguments: Subject.allCases)
    func fill(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let before = await broker.positions().first { $0.contract.symbol == "NVDA" }?.quantity ?? 0
        let start = await bench.log.count
        let order = try await broker.placeOrder(BrokerOrderRequest(contract: Self.stock("NVDA"), side: .buy, orderType: "MKT", quantity: 7))
        await bench.trade("NVDA", 178)
        let fill: OrderExecution = try await bench.log.first(from: start) { if case .executionRecorded(let fill) = $0 { fill } else { nil } }
        #expect(fill.orderId == order.orderId && fill.quantity == 7 && fill.side == .buy && fill.contract.symbol == "NVDA")
        #expect((fill.commission ?? 0) > 0)
        let held: Decimal = try await bench.log.first(from: start) {
            guard case .positionsUpdated(_, let positions) = $0 else { return nil }
            let size = positions.first { $0.contract.symbol == "NVDA" }?.quantity
            return size == before + 7 ? size : nil
        }
        #expect(held == before + 7)
        #expect(await broker.completedOrders().contains { $0.order.id == order.id && $0.outcome == .filled })
        #expect(await broker.executions().count { $0.id == fill.id } == 1)
        await bench.end()
    }

    @Test("Quotes, depth and prints come only for what is followed, and stop when nobody does", arguments: Subject.allCases)
    func lines(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let apple = Self.stock("AAPL")
        let quote: Quote = try await bench.after {
            await broker.subscribeQuotes([apple])
            await bench.trade("AAPL", 233)
            // Bid and ask come one after the other: while the price moves, the new bid can stand beside the old ask for a moment.
        } until: { if case .quoteUpdated(apple.id, let quote) = $0, let bid = quote.bid, let ask = quote.ask, bid < ask, quote.last != nil,
            quote.volume != nil, quote.previousClose != nil { quote } else { nil } }
        #expect(quote.symbol == "AAPL" && (quote.bid ?? 0) < (quote.ask ?? 0) && (quote.previousClose ?? 0) > 0)
        #expect((quote.volume ?? 0) > 1_000_000, "Shares, not hundreds.")

        let book: OrderBookSnapshot = try await bench.after {
            await broker.subscribeDepth(apple, rows: 5)
            await bench.trade("AAPL", 233.05)
        } until: { if case .depthUpdated(apple.id, let book) = $0, !book.bids.isEmpty, !book.asks.isEmpty { book } else { nil } }
        #expect(book.bids.count <= 5 && zip(book.bids, book.bids.dropFirst()).allSatisfy { $0.price >= $1.price })
        #expect(zip(book.asks, book.asks.dropFirst()).allSatisfy { $0.price <= $1.price })

        let print: TradePrint = try await bench.after {
            await broker.subscribeTimeAndSales(apple)
            await bench.trade("AAPL", 233.10)
        } until: { if case .tradePrint(apple.id, let print) = $0 { print } else { nil } }
        #expect(print.size > 0 && print.price > 0 && !print.venue.isEmpty)

        await broker.unsubscribeTimeAndSales(apple)
        await broker.unsubscribeDepth(apple)
        await broker.unsubscribeQuotes([apple])
        // The events of one broker come in order: what is read after the quote of another stock came is read in time.
        let other = Self.stock("MSFT")
        func passes(_ price: Double) async throws {
            _ = try await bench.after {
                await broker.subscribeQuotes([other])
                await bench.trade("MSFT", price)
            } until: { if case .quoteUpdated(other.id, _) = $0 { true } else { nil } }
            await broker.unsubscribeQuotes([other])
        }
        try await passes(451)
        let start = await bench.log.count
        await bench.trade("AAPL", 233.20)
        try await passes(452)
        let later = await bench.log.since(start)
        #expect(!later.contains {
            switch $0 {
            case .quoteUpdated(apple.id, _), .depthUpdated(apple.id, _), .tradePrint(apple.id, _): true
            default: false
            }
        })
        await bench.end()
    }

    @Test("A contract two parts of the app follow stays until both let go", arguments: Subject.allCases)
    func quoteReaders(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let apple = Self.stock("AAPL")
        await broker.subscribeQuotes([apple], for: .foreground)
        await broker.subscribeQuotes([apple], for: .alert)
        await broker.unsubscribeQuotes([apple], for: .foreground)
        let quote: Quote = try await bench.after { await bench.trade("AAPL", 234) } until: {
            if case .quoteUpdated(apple.id, let quote) = $0, quote.last != nil { quote } else { nil }
        }
        #expect(quote.symbol == "AAPL")
        await broker.unsubscribeQuotes([apple], for: .alert)
        await bench.end()
    }

    @Test("Bars: ordered, without doubles, of the day asked for, and no more than asked for", arguments: Subject.allCases)
    func bars(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let apple = Self.stock("AAPL")
        func ask(_ interval: BarInterval, _ query: BarQuery, _ extended: Bool = false) async throws -> [Bar] {
            let bars = try await broker.bars(contract: apple, interval: interval, query: query, extendedHours: extended, keepUpToDate: false)
            #expect(zip(bars, bars.dropFirst()).allSatisfy { $0.timestamp < $1.timestamp }, "\(interval) \(query)")
            #expect(bars.allSatisfy { $0.interval == interval && $0.low <= min($0.open, $0.close) && $0.high >= max($0.open, $0.close) })
            return bars
        }
        let today = try await ask(.minute5, .latest())
        #expect(!today.isEmpty && today.allSatisfy { $0.tradeDayOffset == 0 && $0.session == SessionKind.regular.rawValue })
        #expect(today.first.map { EasternWallTime(date: $0.timestamp).minuteOfDay } == 570)
        let extended = try await ask(.minute5, .latest(), true)
        #expect(extended.count > today.count && extended.contains { $0.session == SessionKind.preMarket.rawValue })
        #expect(try await ask(.minute5, .latest(count: 40)).count == 40)
        let yearly = try await ask(.day1, .latest(count: 250))
        #expect(yearly.count == 250 && yearly.allSatisfy { ($0.tradeDayOffset ?? 1) <= 0 })
        let days = Set(try await ask(.minute30, BarQuery(durationTradingDays: 3)).map(\.tradeDayOffset))
        #expect(days.count == 3)
        let end = (try #require(today.last)).timestamp
        #expect(try await ask(.minute1, .ending(at: end, count: 10)).allSatisfy { $0.timestamp < end })
        await bench.end()
    }

    @Test("A live chart two parts of the app show stays until both let go", arguments: Subject.allCases)
    func liveBarReaders(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let apple = Self.stock("AAPL")
        for query in [BarQuery.latest(), .latest(count: 30)] {
            let bars = try await broker.bars(contract: apple, interval: .minute1, query: query, extendedHours: false, keepUpToDate: true)
            #expect(!bars.isEmpty)
        }
        #expect(await broker.gatewayInfo().budget.liveBarStreamsUsed == 1)
        await broker.stopLiveBars(contract: apple, interval: .minute1, extendedHours: false)
        let bar: Bar = try await bench.after { await bench.trade("AAPL", 222) } until: {
            if case .liveBarUpdated(let contract, .minute1, false, let bar) = $0, contract.id == apple.id { bar } else { nil }
        }
        #expect(bar.close > 0)
        await broker.stopLiveBars(contract: apple, interval: .minute1, extendedHours: false)
        while await broker.gatewayInfo().budget.liveBarStreamsUsed != 0 { try await Task.sleep(for: .milliseconds(3)) }
        await bench.end()
    }

    @Test("Whoever comes late to the events first gets the state of things", arguments: Subject.allCases)
    func lateListener(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let orders = await bench.broker.openOrders()
        var (isConnected, hasAccount, positions) = (false, false, 0)
        for await event in bench.broker.events() {
            switch event {
            case .connectionChanged(let state): isConnected = state.isConnected
            case .accountUpdated: hasAccount = true
            case .positionsUpdated(_, let all): positions = all.count
            default: break
            }
            guard case .ordersSnapshot(_, let open, _) = event else { continue }
            #expect(Set(open.map(\.id)) == Set(orders.map(\.id)))
            break
        }
        #expect(isConnected && hasAccount && positions > 0)
        await bench.end()
    }

    @Test("Past sessions, volatility, volume by price", arguments: Subject.allCases)
    func history(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let apple = Self.stock("AAPL")
        let sessions = try await broker.tradingSchedule(for: apple, lastDays: 10)
        #expect(sessions.count == 10 && zip(sessions, sessions.dropFirst()).allSatisfy { $0.tradeDate < $1.tradeDate })
        #expect(sessions.allSatisfy { $0.regularOpenMinute == 570 && ($0.regularCloseMinute == 960 || $0.regularCloseMinute == 780) })
        #expect(sessions.contains { $0.regularCloseMinute == 780 }, "The day after Thanksgiving was a half day.")
        for kind in [VolatilityKind.implied, .realized] {
            let points = try await broker.volatilityHistory(for: apple, kind: kind, lastDays: 60)
            #expect(points.count == 60 && points.allSatisfy { $0.value > 0.01 && $0.value < 3 })
            #expect(zip(points, points.dropFirst()).allSatisfy { $0.tradeDate < $1.tradeDate })
        }
        let profile = try await broker.volumeProfile(contract: apple, regularHoursOnly: true)
        #expect(profile.count > 3 && profile.count <= 24 && profile.allSatisfy { $0.size >= 0 })
        #expect(zip(profile, profile.dropFirst()).allSatisfy { $0.price < $1.price })
        await bench.end()
    }

    @Test("Option expirations and one chain, with the quotes and greeks of a strike", arguments: Subject.allCases)
    func chain(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let expirations = try await broker.optionExpirations(underlying: "AAPL")
        #expect(!expirations.isEmpty && zip(expirations, expirations.dropFirst()).allSatisfy { $0.tradeDate < $1.tradeDate })
        #expect(expirations.allSatisfy { $0.multiplier == 100 && $0.dte >= 0 && !$0.strikes.isEmpty })
        let month = try #require(expirations.first { $0.dte >= 7 })
        let snapshot = try await broker.optionChain(underlying: "AAPL", expiryId: month.id)
        let chain = snapshot.chain
        #expect(chain.symbol == "AAPL" && chain.expiryDate == month.tradeDate && chain.spot > 0 && !chain.rows.isEmpty)
        #expect(zip(chain.rows, chain.rows.dropFirst()).allSatisfy { $0.strike < $1.strike })
        let atm = chain.rows[chain.atmIndex]
        // The strikes come first; a price is a question of its own (`A97`).
        let option = try Contract.option(underlying: "AAPL", expiry: month.tradeDate.yyyymmdd, strike: atm.strike, right: .call)
        let put = try Contract.option(underlying: "AAPL", expiry: month.tradeDate.yyyymmdd, strike: atm.strike, right: .put)
        let quote = try #require(await broker.quoteOnce(of: option))
        let (bid, ask) = (try #require(quote.bid), try #require(quote.ask))
        #expect(abs(atm.strike - chain.spot) <= chain.strikeStep && bid > 0 && ask > bid)
        let (delta, volatility) = (try #require(quote.greeks?.delta), try #require(quote.greeks?.impliedVolatility))
        #expect(delta > 0.3 && delta < 0.7 && volatility > 0.05 && volatility < 2)
        #expect((await broker.quoteOnce(of: put)?.greeks?.delta ?? 1) < 0)

        let model = try await broker.calculateOptionModel(contract: option, optionPrice: nil, impliedVol: 0.3, spot: chain.spot)
        #expect((model.optionPrice ?? 0) > 0 && model.impliedVolatility == 0.3)

        #expect(try await broker.optionExpirations(underlying: "SPX").isEmpty)
        await #expect(throws: BrokerError.scopeViolation(.indexNotTradable(symbol: "SPX"))) {
            _ = try await broker.optionChain(underlying: "SPX", expiryId: month.id)
        }
        await bench.end()
    }

    @Test("News, scanners, search and what is known of a contract", arguments: Subject.allCases)
    func reference(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        #expect(await !broker.newsProviders().isEmpty)
        let headlines = try await broker.headlines(symbol: "AAPL", limit: 5)
        #expect(!headlines.isEmpty && headlines.count <= 5 && headlines.allSatisfy { !$0.headline.isEmpty && !$0.headline.hasPrefix("{") })
        #expect(try await !broker.headlines(symbol: nil, limit: 5).isEmpty)
        let first = try #require(headlines.first)
        let article = try await broker.newsArticle(providerCode: first.providerCode, articleId: first.articleId)
        #expect(!article.paragraphs.isEmpty && article.headline == first.headline)
        await #expect(throws: BrokerError.articleNotFound(providerCode: "BRFG", articleId: "BRFG$none")) {
            _ = try await broker.newsArticle(providerCode: "BRFG", articleId: "BRFG$none")
        }

        #expect(await broker.scannerDescriptors().count == ScannerPresetCode.allCases.count)
        let rows = try await broker.runScanner(code: "TOP_PERC_GAIN", limit: 5)
        #expect(!rows.isEmpty && rows.count <= 5 && rows.map(\.rank) == Array(1...rows.count))
        await #expect(throws: BrokerError.scannerNotFound(code: "NONE")) { _ = try await broker.runScanner(code: "NONE", limit: 5) }

        let found = try await broker.searchSymbols(query: "AAPL")
        #expect(found.first?.contract.symbol == "AAPL" && found.allSatisfy { $0.contract.currency == "USD" })
        #expect(try await broker.searchSymbols(query: "SPX").contains { $0.contract.kind == .index })

        let apple = try await broker.contractMetadata(for: Self.stock("AAPL"))
        #expect(apple.contract.symbol == "AAPL" && apple.timeZoneId.hasPrefix("America/") || apple.timeZoneId.hasPrefix("US/"))
        #expect(apple.priceIncrementRule.increment(forPrice: 233) == 0.01)
        #expect(apple.schedule.regularCloseMinute(on: try #require(TradeDate(yyyymmdd: "20261204"))) == 960)
        let holiday = try #require(TradeDate(yyyymmdd: "20261126"))
        #expect(apple.schedule.regularCloseMinute(on: holiday) == nil, "Thanksgiving, in the past.")
        #expect(apple.schedule.regularCloseMinute(on: holiday.addingCalendarDays(1)) == 780)
        await #expect(throws: (any Error).self) { _ = try await broker.contractMetadata(for: Self.stock("ZZZZQ")) }
        await bench.end()
    }

    @Test("A preview has margins and a commission and books nothing", arguments: Subject.allCases)
    func preview(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let open = await broker.openOrders().map(\.id)
        let preview = try await broker.previewOrder(
            BrokerOrderRequest(contract: Self.stock("AAPL"), side: .buy, orderType: "LMT", quantity: 10, limitPrice: 200)
        )
        #expect((preview.initMarginAfter ?? 0) > 0 && (preview.commission ?? preview.commissionMax ?? 0) > 0 && preview.rejectReason == nil)
        #expect(await broker.openOrders().map(\.id) == open)
        let index = try #require(Contract.builtInIndices.first)
        await #expect(throws: BrokerError.scopeViolation(.indexNotTradable(symbol: index.symbol))) {
            _ = try await broker.previewOrder(BrokerOrderRequest(contract: index, side: .buy, orderType: "MKT", quantity: 1))
        }
        await bench.end()
    }

    @Test("Without a connection every request says so, and the last picture stays", arguments: Subject.allCases)
    func disconnected(_ subject: Subject) async throws {
        let bench = try await Bench(subject)
        let broker = bench.broker
        let positions = await broker.positions().count
        await broker.disconnect()
        #expect(await broker.connectionState() == .disconnected)
        #expect(await broker.positions().count == positions)
        let request = BrokerOrderRequest(contract: Self.stock("AAPL"), side: .buy, orderType: "MKT", quantity: 1)
        await #expect(throws: BrokerError.notConnected) { _ = try await broker.placeOrder(request) }
        await #expect(throws: BrokerError.notConnected) { _ = try await broker.previewOrder(request) }
        await #expect(throws: BrokerError.notConnected) { try await broker.cancelAllOrders() }
        await #expect(throws: BrokerError.notConnected) { _ = try await broker.headlines(symbol: nil, limit: 3) }
        await #expect(throws: BrokerError.notConnected) {
            _ = try await broker.bars(contract: Self.stock("AAPL"), interval: .day1, query: .latest(), extendedHours: false, keepUpToDate: false)
        }
        try await broker.connect()
        #expect(await broker.connectionState().isConnected)
        await bench.end()
    }
}
