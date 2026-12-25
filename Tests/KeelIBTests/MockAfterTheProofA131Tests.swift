import Foundation
import KeelDomain
import KeelWire
import Testing
@testable import KeelIB
@testable import KeelMock

/// A131 Part 2: mock gateway behaviour checked against `docs/dev/GATEWAY-FACTS.md` for PROOF-1 and PROOF-2 items.
@Suite("A131: mock gateway against Gateway facts", .timeLimit(.minutes(2)))
struct MockAfterTheProofA131Tests {
    private static func accountValues(_ events: [IBEvent], currency: String? = "USD") -> [String: String] {
        var result: [String: String] = [:]
        for case .accountValue(let row) in events where currency == nil || row.currency == currency { result[row.key] = row.value }
        return result
    }

    @Test("PRF-fates-29: closing long and short positions moves gross value, margin and Leverage-S")
    func leverageFollowsClosedLongAndShortPositions() async throws {
        let moment = TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 11, minute: 0)
        let scenario = WireScenarioBuilder.rehearsalDay(at: moment, clientId: 0)
        let rig = await MockGatewayRig(scenario, timing: .immediate)
        try await rig.client.connect()
        _ = try await rig.heard()

        func snapshot() async throws -> (leverage: Double, gross: Double, netLiq: Double, initMargin: Double, maintMargin: Double) {
            let heard = try await rig.heard { try await rig.client.subscribeAccountUpdates(account: scenario.accountId) }
            let dollars = Self.accountValues(heard, currency: "USD")
            let plain = Self.accountValues(heard, currency: "")
            return (
                leverage: try #require(plain["Leverage-S"].flatMap(Double.init)),
                gross: try #require(dollars["GrossPositionValue"].flatMap(Double.init)),
                netLiq: try #require(dollars["NetLiquidation"].flatMap(Double.init)),
                initMargin: try #require(dollars["InitMarginReq"].flatMap(Double.init)),
                maintMargin: try #require(dollars["MaintMarginReq"].flatMap(Double.init))
            )
        }

        let initial = try await snapshot()
        #expect(abs(initial.leverage - (initial.gross / initial.netLiq)) < 0.01)

        // Close long QQQ (100 shares): gross value, margin and leverage all fall.
        let qqq = try IBContractMapper.wire(Contract.stock("QQQ"))
        _ = try await rig.heard {
            try await rig.client.send(MockGatewayOrderTests.place(
                5_001, qqq, IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "MKT")
            ))
        }
        let afterLongClose = try await snapshot()
        #expect(afterLongClose.gross < initial.gross - 10_000)
        #expect(afterLongClose.initMargin < initial.initMargin - 1_000)
        #expect(afterLongClose.leverage < initial.leverage - 0.05)
        #expect(abs(afterLongClose.leverage - (afterLongClose.gross / afterLongClose.netLiq)) < 0.01)

        // Close short TSM (-150 shares): gross value, margin and leverage fall again.
        let tsm = try IBContractMapper.wire(Contract.stock("TSM"))
        _ = try await rig.heard {
            try await rig.client.send(MockGatewayOrderTests.place(
                5_002, tsm, IBWireOrder(action: "BUY", totalQuantity: 150, orderType: "MKT")
            ))
        }
        let afterShortClose = try await snapshot()
        #expect(afterShortClose.gross < afterLongClose.gross - 10_000)
        #expect(afterShortClose.initMargin < afterLongClose.initMargin - 1_000)
        #expect(afterShortClose.maintMargin < afterLongClose.maintMargin - 1_000)
        #expect(afterShortClose.leverage < afterLongClose.leverage - 0.05)
        #expect(abs(afterShortClose.leverage - (afterShortClose.gross / afterShortClose.netLiq)) < 0.01)
        await rig.end()
    }

    @Test("PRF-chain-7: while the price farm is broken, quotes and snapshots stay empty; recovery flushes held lines at once")
    func priceFarmBrokenHoldsQuotesAndRecoveryFlushesThem() async throws {
        let rig = try await BrokerRig.connected()
        let expiries = try await rig.broker.optionExpirations(underlying: "AAPL")
        let expiry = try #require(expiries.first { $0.dte >= 7 })
        let chain = try await rig.broker.optionChain(underlying: "AAPL", expiryId: expiry.id).chain
        let call = try #require(chain.rows[chain.atmIndex].contract(.call))
        let put = try #require(chain.rows[chain.atmIndex].contract(.put))

        await rig.gateway.setPriceFarm(isConnected: false)
        // One-time snapshot returns no prices while the price farm is broken.
        let snapshot = await rig.broker.quoteOnce(of: put)
        #expect(snapshot == nil || (snapshot?.bid == nil && snapshot?.ask == nil && snapshot?.last == nil && snapshot?.greeks == nil))

        // Streaming line opened while the farm is broken receives no prices either.
        await rig.broker.subscribeQuotes([call])
        try? await Task.sleep(for: .milliseconds(60))
        let quoteWhileDown = await rig.log.all.reversed().lazy.compactMap { event -> Quote? in
            if case .quoteUpdated(call.id, let quote) = event { quote } else { nil }
        }.first
        #expect(quoteWhileDown == nil || (quoteWhileDown?.bid == nil && quoteWhileDown?.ask == nil && quoteWhileDown?.greeks == nil))

        // When the price farm comes back, the held line flushes its prices at once without waiting for live().
        await rig.gateway.setPriceFarm(isConnected: true)
        try await rig.until("the held option line delivers its quote") {
            await rig.log.all.reversed().lazy.compactMap { event -> Quote? in
                if case .quoteUpdated(call.id, let quote) = event { quote } else { nil }
            }.first.map { $0.bid != nil && $0.ask != nil && $0.greeks != nil } == true
        }
        await rig.end()

        // Also verify directly over MockGatewayRig (no background clock loop) that setPriceFarm(true) flushes held quotes immediately.
        let wireRig = await MockGatewayRig(WireScenarioBuilder.paperDay(), timing: .immediate)
        try await wireRig.client.connect()
        _ = try await wireRig.heard()
        _ = try await wireRig.heard { await wireRig.gateway.setPriceFarm(isConnected: false) }
        let option = MockGatewayMarketTests.option("AAPL", expiry.id, chain.rows[chain.atmIndex].strike, "C")
        let whileDown = try await wireRig.heard {
            _ = try await wireRig.client.subscribeMarketData(target: IBSubscriptionTarget(wireContract: option, contractId: call.id))
        }
        #expect(!whileDown.contains { if case .tickPrice = $0 { true } else { false } })
        let afterRecovery = try await wireRig.heard { await wireRig.gateway.setPriceFarm(isConnected: true) }
        #expect(afterRecovery.contains { if case .tickPrice = $0 { true } else { false } })
        #expect(afterRecovery.contains { if case .tickOptionComputation = $0 { true } else { false } })
        await wireRig.end()
    }

    @Test("PRF-orders-21: modifying a working order on a halted stock does not fill it")
    func modifiedOrderOnHaltedStockDoesNotFill() async throws {
        let rig = try await BrokerRig.connected()
        let qqq = try Contract.stock("QQQ")
        let order = try await rig.broker.placeOrder(
            BrokerOrderRequest(contract: qqq, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 300)
        )
        await rig.gateway.halt("QQQ")
        _ = try await rig.broker.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: 900))
        try? await Task.sleep(for: .milliseconds(80))
        let open = await rig.broker.openOrders().first { $0.id == order.id }
        #expect(open != nil)
        #expect(open?.limitPrice == 900)
        #expect(open?.filledQuantity == 0)
        await rig.end()
    }

    @Test("PRF-candles-8: live 1D/1W/1M RTH candles ignore extended-hours and weekend trades", arguments: [
        (22, 19, 52),
        (26, 12, 0)
    ])
    func dailyWeeklyMonthlyRthCandlesIgnoreExtendedAndWeekendTrades(_ day: Int, _ hour: Int, _ minute: Int) async throws {
        var scenario = WireScenarioBuilder.paperDay()
        var calendar = WireCalendar.usEquities(longDaysFrom: TradeDate(year: 2026, month: 12, day: 7))
        calendar.weekendsFrom = TradeDate(year: 2026, month: 12, day: 18)
        scenario.calendar = calendar
        scenario.moment = TradeDate(year: 2026, month: 12, day: day).easternDate(hour: hour, minute: minute)
        let rig = try await BrokerRig.connected(scenario)

        for interval in [BarInterval.day1, .week1, .month1] {
            _ = try await rig.broker.barAnswer(
                contract: BrokerRig.apple, interval: interval, query: BarQuery(durationTradingDays: 10),
                extendedHours: false, keepUpToDate: true
            )
        }
        let beforeCount = await rig.log.all.count
        await rig.gateway.trade("AAPL", price: 999, size: 100)
        try? await Task.sleep(for: .milliseconds(80))
        let liveUpdates = await rig.log.all.dropFirst(beforeCount).filter { event in
            if case .liveBarUpdated(let contract, _, false, let bar) = event {
                contract.id == BrokerRig.apple.id && (bar.high >= 999 || bar.close >= 999)
            } else { false }
        }
        #expect(liveUpdates.isEmpty)
        await rig.end()
    }

    @Test("PRF-fates-30: a covered call BAG on NVDA while already holding 600 NVDA shares needs share margin")
    func coveredCallWithExistingSharesUsesShareMargin() async throws {
        let moment = TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 11, minute: 0)
        let scenario = WireScenarioBuilder.rehearsalDay(at: moment, clientId: 0)
        let rig = await MockGatewayRig(scenario, timing: .immediate)
        try await rig.client.connect()
        _ = try await rig.heard()

        let nvda = try #require(scenario.instrument("NVDA"))
        let chain = try #require(scenario.chain(ofUnderlying: nvda.id))
        let expiry = try #require(chain.expirations.dropFirst(2).first)
        let strike = try #require(chain.strikes[expiry]?.first { $0 > nvda.quote.last })
        let callWire = MockGatewayMarketTests.option("NVDA", expiry, strike, "C")
        let callConId = try #require(try await rig.client.fetchContractDetails(callWire).first?.contract.conId)

        let sharesWire = try IBContractMapper.wire(Contract.stock("NVDA"))
        let sharesPreview = try await rig.client.previewOrder(contract: sharesWire, order: MockGatewayOrderTests.limit("BUY", 100, nvda.quote.last))
        let shareMargin = try #require(sharesPreview.orderState.initMarginChange)

        let bag = IBWireContract(symbol: "NVDA", secType: "BAG", comboLegs: [
            IBWireComboLeg(conId: Int32(nvda.id), ratio: 100, action: "BUY"),
            IBWireComboLeg(conId: callConId, ratio: 1, action: "SELL")
        ])
        let bagPreview = try await rig.client.previewOrder(contract: bag, order: MockGatewayOrderTests.limit("BUY", 1, nvda.quote.last - 2))
        let bagMargin = try #require(bagPreview.orderState.initMarginChange)
        #expect(bagMargin > 1_000)
        #expect(abs(bagMargin - shareMargin) < 1)
        await rig.end()
    }
}
