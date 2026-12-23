import Foundation
import Testing
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire

/// The connection and the account of `IBBroker`: figures, outages, the nightly restart.
@Suite("T20: the session over IB Gateway", .timeLimit(.minutes(2)))
struct IBBrokerSessionTests {
    private static let apple = BrokerRig.apple

    @Test("The figures of the account, from three sources: values by the segment and currency, the summary, the running profit")
    func figures() async throws {
        let rig = try await BrokerRig.connected()
        try await rig.until("the profit is there") { await (rig.broker.accountFigures(of: .sample)?.dayPnL ?? 0) != 0 }
        let figures = await rig.broker.accountFigures()
        #expect(figures.netLiquidation == 248_840.30 && figures.excessLiquidity == 122_059.00 && figures.buyingPower == 382_250)
        #expect(figures.initialMargin == 153_278 && figures.maintenanceMargin == 126_782 && figures.cash == -237_295.70, "\(figures.cash)")
        #expect(figures.equityWithLoan == 248_840.50 && figures.availableFunds == 95_562.50 && figures.leverage == 1.97)
        #expect(figures.accruedInterest == -42.38 && figures.accruedDividends == 42.18 && figures.sma == 96_410)
        #expect(abs(figures.cushion - 0.490511) < 0.000_01 && figures.dayTradesRemaining == 3 && figures.isMarginLoan)
        #expect(figures.stockMarketValue > 400_000 && figures.optionMarketValue < 0 && figures.realizedPnL == 412.60)
        #expect(figures.lookAhead != nil && figures.postExpiration != nil && figures.asOfTimestamp != nil)

        let next: AccountFigures = try await rig.after {
            await rig.gateway.setAccount(money: ["NetLiquidation": 250_000], plain: ["Cushion": "0.5"])
        } until: { if case .accountUpdated(let figures) = $0, figures.netLiquidation == 250_000 { figures } else { nil } }
        #expect(abs(next.cushion - 122_059.0 / 250_000) < 0.000_01, "Worked out: IB rounds its own, now and then to 1.")
        await rig.end()
    }

    @Test("Eight positions with their profit; a trade moves the profit of the position and of the account")
    func positions() async throws {
        let rig = try await BrokerRig.connected()
        let positions = await rig.broker.positions()
        #expect(positions.count == 8 && positions.first { $0.contract.symbol == "NVDA" }?.averagePrice == 176.20)
        #expect(positions.first { $0.contract.symbol == "AAPL" }?.realizedPnL == 412.60, "From today's commission report.")
        let start = await rig.log.count
        await rig.gateway.trade("AAPL", price: 224.50)
        let update: (Double?, Double?) = try await rig.log.first(from: start) {
            if case .positionPnLUpdated(_, let id, let price, _, let open, _) = $0, id == Self.apple.id, price == 224.50 { (price, open) } else { nil }
        }
        #expect(abs((update.1 ?? 0) - 3_000) < 0.5, "300 shares, ten dollars above the cost.")
        await rig.end()
    }

    @Test("IB's servers go away and come back with the lines kept (1102): every order call fails meanwhile, the lines go on")
    func upstreamKept() async throws {
        let rig = try await BrokerRig.connected()
        try await Self.follow(rig)
        let start = await rig.log.count
        await rig.gateway.loseServer()
        try await rig.until("the app knows") { await rig.broker.connectionState().isReconnecting }
        await #expect(throws: BrokerError.notConnected) { try await rig.broker.cancelAllOrders() }
        await rig.gateway.restoreServer(keepingData: true)
        let summary: BrokerOutageRecoverySummary = try await rig.log.first(from: start) {
            if case .outageRecovered(let summary) = $0 { summary } else { nil }
        }
        #expect(summary.subscriptionsPreservedByGateway && summary.missedFillsCount == 0 && summary.restoredAt > summary.lostAt)
        #expect(await rig.broker.connectionState().isConnected)
        #expect(await !rig.log.since(start).contains { if case .nightlyRestart = $0 { true } else { false } })
        let quote: Quote = try await rig.after { await rig.gateway.trade("AAPL", price: 222) } until: {
            if case .quoteUpdated(Self.apple.id, let quote) = $0, quote.last == 222 { quote } else { nil }
        }
        #expect(quote.last == 222)
        await rig.end()
    }

    @Test("Quotes asked for in the moment the servers go away, and while they are gone, come after 1102")
    func quotesAskedForInTheOutage() async throws {
        let rig = try await BrokerRig.connected()
        let nvidia = try Contract.stock("NVDA")
        let start = await rig.log.count
        await rig.gateway.loseServer()
        await rig.broker.subscribeQuotes([Self.apple])
        try await rig.until("the app knows") { await rig.broker.connectionState().isReconnecting }
        await rig.broker.subscribeQuotes([nvidia])
        await rig.gateway.restoreServer(keepingData: true)
        for id in [Self.apple.id, nvidia.id] {
            _ = try await rig.log.first(from: start) {
                if case .quoteUpdated(id, let quote) = $0, quote.last != nil { true } else { nil }
            }
        }
        await rig.end()
    }

    @Test("The connection breaks while an order fills: connected again, the missed fill and the bars of the gap are counted and told")
    func brokenConnection() async throws {
        let rig = try await BrokerRig.connected()
        try await Self.follow(rig)
        _ = try await rig.broker.bars(contract: Self.apple, interval: .minute1, query: .latest(), extendedHours: false, keepUpToDate: true)
        let order = try await rig.broker.placeOrder(
            BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)
        )
        let start = await rig.log.count
        await rig.gateway.failConnections(with: .connectionRefused("gateway.test"))
        await rig.gateway.dropConnections()
        try await rig.until("two attempts failed") {
            if case .reconnecting(_, let attempt) = await rig.broker.connectionState() { attempt >= 2 } else { false }
        }
        await Self.threeMinutes(of: rig)
        await rig.gateway.fill(orderId: order.orderId, price: 200)
        await rig.gateway.failConnections(with: nil)
        let summary: BrokerOutageRecoverySummary = try await rig.log.first(from: start) {
            if case .outageRecovered(let summary) = $0 { summary } else { nil }
        }
        #expect(!summary.subscriptionsPreservedByGateway && summary.missedFillsCount == 1 && summary.retryAttempts >= 2)
        #expect(summary.backfilledBarsCount >= 2, "Three minutes were missed.")
        let told = await rig.log.since(start)
        #expect(told.count { if case .executionRecorded(let fill) = $0 { fill.orderId == order.orderId } else { false } } == 1)
        #expect(await rig.broker.completedOrders().contains { $0.order.permId == order.permId && $0.outcome == .filled })
        #expect(await rig.broker.positions().first { $0.contract.symbol == "AAPL" }?.quantity == 305)
        let quote: Quote = try await rig.after { await rig.gateway.trade("AAPL", price: 223) } until: {
            if case .quoteUpdated(Self.apple.id, let quote) = $0, quote.last == 223 { quote } else { nil }
        }
        #expect(quote.last == 223, "The line is open again.")
        await rig.end()
    }

    @Test("1101: the lines are gone and asked for again, while the broker goes on answering")
    func dataLost() async throws {
        let rig = try await BrokerRig.connected()
        try await Self.follow(rig)
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        _ = try await rig.broker.bars(contract: Self.apple, interval: .minute1, query: .latest(), extendedHours: false, keepUpToDate: true)
        let start = await rig.log.count
        await rig.gateway.loseServer()
        try await rig.until("the app knows") { await rig.broker.connectionState().isReconnecting }
        await Self.threeMinutes(of: rig)
        await rig.gateway.restoreServer(keepingData: false)
        let summary: BrokerOutageRecoverySummary = try await rig.log.first(from: start) {
            if case .outageRecovered(let summary) = $0 { summary } else { nil }
        }
        #expect(!summary.subscriptionsPreservedByGateway && summary.backfilledBarsCount >= 2, "Three minutes were missed.")
        let book: OrderBookSnapshot = try await rig.log.first(from: start) {
            if case .depthUpdated(_, let book) = $0, !book.bids.isEmpty { book } else { nil }
        }
        #expect(book.bids.count <= 5)
        _ = try await rig.after { await rig.gateway.trade("AAPL", price: 224) } until: {
            if case .liveBarUpdated(_, .minute1, _, let bar) = $0, bar.close == 224 { true } else { nil }
        }
        await rig.end()
    }

    /// Follows a stock and waits until its line is open.
    private static func follow(_ rig: BrokerRig) async throws {
        try await rig.after { await rig.broker.subscribeQuotes([apple]) } until: {
            if case .quoteUpdated(apple.id, let quote) = $0, quote.last != nil { true } else { nil }
        }
    }

    /// The market goes on while Keel is away.
    private static func threeMinutes(of rig: BrokerRig) async {
        for price in [221.5, 221.7, 221.9] {
            await rig.gateway.trade("AAPL", price: price)
            rig.clock.advance(seconds: 60)
        }
    }

    @Test("The nightly restart is known by its minute, and finished orders are not told a second time")
    func nightlyRestart() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 4).easternDate(minuteOfDay: 23 * 60 + 45)
        let rig = try await BrokerRig.connected(scenario)
        #expect(await rig.broker.gatewayInfo().nightlyRestartMinuteET == 23 * 60 + 45)
        let start = await rig.log.count
        let finished = await rig.broker.completedOrders().count
        await rig.gateway.restart()
        let times: (Date, Date) = try await rig.log.first(from: start) {
            if case .nightlyRestart(let restarted, let reconnected) = $0 { (restarted, reconnected) } else { nil }
        }
        #expect(times.1 > times.0)
        let told = await rig.log.since(start)
        #expect(told.contains { if case .outageRecovered = $0 { true } else { false } }, "It ends the notice of the outage.")
        #expect(!told.contains { event in
            switch event {
            case .orderCancelled, .orderRejected, .executionRecorded: true
            default: false
            }
        })
        #expect(await rig.broker.completedOrders().count == finished)
        #expect(await rig.broker.openOrders().count == 4)
        await rig.end()
    }

    @Test("A Gateway that is not running: connecting fails at once and leaves nothing open")
    func noGateway() async throws {
        let rig = await BrokerRig()
        await rig.gateway.failConnections(with: .connectionRefused("gateway.test"))
        await #expect(throws: BrokerError.self) { try await rig.broker.connect() }
        #expect(await rig.broker.connectionState() == .disconnected)
        #expect(await rig.broker.accountFigures(of: .sample) == nil)
        await rig.gateway.failConnections(with: nil)
        try await rig.broker.connect()
        #expect(await rig.broker.positions().count == 8)
        await rig.end()
    }

    @Test("Another session of the login takes the market data: the pane says so, orders still work")
    func competingSession() async throws {
        let rig = try await BrokerRig.connected()
        try await Self.follow(rig)
        try await rig.until("the line is open") { await rig.gateway.requests(named: "MarketDataRequest").count >= 1 }
        await rig.gateway.compete(true)
        try await rig.until("the pane says so") { await rig.broker.gatewayInfo().usEquitiesPermission == .competingSessionPaused }
        let order = try await rig.broker.placeOrder(
            BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 150)
        )
        #expect(order.status.isWorking)
        await rig.end()
    }

    @Test("The quote at a fill comes from IB's history")
    func quoteAtFill() async throws {
        let rig = try await BrokerRig.connected()
        let fill = try #require(await rig.broker.executions().first { $0.contract.symbol == "AAPL" })
        let quote = try #require(await rig.broker.quoteAtFill(contract: fill.contract, at: fill.timestamp))
        #expect(quote.bid > 0 && quote.ask > quote.bid && quote.timestamp <= fill.timestamp.addingTimeInterval(1))
        await rig.end()
    }
}
