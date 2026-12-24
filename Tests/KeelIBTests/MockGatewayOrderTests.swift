import Foundation
import Testing
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire

/// Previews, orders, fills and what a restart leaves of them, each through the client's real codec.
@Suite("T12: orders at the mock gateway over the wire", .timeLimit(.minutes(1)))
struct MockGatewayOrderTests {
    static let apple = IBWireContract(conId: 265_598, symbol: "AAPL")
    static let coke = IBWireContract(symbol: "KO")
    static let tesla = IBWireContract(conId: 76_792_991, symbol: "TSLA")
    static let night = WireScenarioBuilder.recordedNight()

    private func connected(
        _ scenario: WireScenario = WireScenarioBuilder.paperDay(), timing: MockGateway.Timing = .immediate
    ) async throws -> MockGatewayRig {
        let rig = await MockGatewayRig(scenario, timing: timing)
        try await rig.client.connect()
        _ = try await rig.heard()
        return rig
    }

    static func limit(_ action: String, _ quantity: Decimal, _ price: Double, tif: String = "DAY", outside: Bool = false) -> IBWireOrder {
        IBWireOrder(action: action, totalQuantity: quantity, orderType: "LMT", lmtPrice: price, tif: tif, outsideRth: outside ? true : nil)
    }

    static func place(_ orderId: Int32, _ contract: IBWireContract, _ order: IBWireOrder) -> IBRequest {
        .placeOrder(IBPlaceOrderRequest(orderId: orderId, contract: contract, order: order))
    }

    // MARK: - Previews

    @Test("A preview while the market is open: one answer with margins, and nothing is booked")
    func openPreview() async throws {
        let rig = try await connected()
        let market = try await rig.client.previewOrder(contract: Self.apple, order: IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "MKT"))
        #expect(!market.receivedTwoStepMarginUpdate && market.warnings.isEmpty && market.trailingRejection201 == nil)
        #expect(market.orderState.status == "PreSubmitted")
        #expect(market.orderState.initMarginBefore == 153_278 && market.orderState.equityWithLoanBefore == 248_840.50)
        // 30 % of ten shares at 221.26.
        #expect(market.orderState.initMarginChange == 663.78 && market.orderState.initMarginAfter == 153_941.78)
        #expect(market.orderState.commissionAndFees == 1.00003)
        #expect(market.orderState.initMarginChangeOutsideRTH == nil, "The nine figures for outside the session stayed empty.")

        // For a limit the commission is a range.
        let limit = try await rig.client.previewOrder(contract: Self.apple, order: Self.limit("BUY", 10, 220))
        #expect(limit.orderState.commissionAndFees == nil)
        #expect(limit.orderState.minCommissionAndFees == 1.00003 && (limit.orderState.maxCommissionAndFees ?? 0) > 1.00003)
        #expect(limit.contract.conId == 265_598 && limit.order.lmtPrice == 220)

        #expect(await rig.gateway.book.working.count == 4)
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").allSatisfy { $0.group("order")?.flag("whatIf") == true })
        await rig.end()
    }

    /// At night the first answer has only the notice; the margins come 0.9 seconds later.
    @Test("A preview in two answers")
    func twoStepPreview() async throws {
        let rig = try await connected(Self.night, timing: .recorded)
        let start = await rig.log.count
        let asking = Task { try await rig.client.previewOrder(contract: Self.apple, order: Self.limit("BUY", 1, 200)) }
        let first = try await rig.log.first(from: start) { if case .wireEvent(.openOrder) = $0 { true } else { false } }
        guard case .wireEvent(.openOrder(let notice)) = first else { return }
        #expect(notice.orderState.warningText?.hasPrefix("If your order is not immediately executable, ") == true)
        #expect(notice.orderState.commissionAndFees == 0 && !notice.orderState.hasMarginFigures)

        rig.clock.advance(seconds: 0.9)
        let result = try await asking.value
        #expect(result.receivedTwoStepMarginUpdate)
        #expect(result.warnings.count == 1)
        #expect(result.orderState.hasMarginFigures && result.orderState.minCommissionAndFees == 1.000003)
        await rig.end()
    }

    @Test("A preview that is too large: margins, the size that would do, and the 201 behind it", arguments: [false, true])
    func largePreview(isRecorded: Bool) async throws {
        let rig = try await connected(timing: isRecorded ? .recorded : .immediate)
        let order = IBWireOrder(action: "BUY", totalQuantity: 5_000, orderType: "MKT")
        let asking = Task { try await rig.client.previewOrder(contract: Self.apple, order: order) }
        if isRecorded {
            // The gateway's hundredth of a second, inside the quarter the client waits. The heartbeat sleeps as well.
            try await rig.sleepers(3)
            rig.clock.advance(seconds: 0.01)
        }
        let result = try await asking.value
        #expect(result.trailingRejection201?.code == 201)
        #expect(result.trailingRejection201?.message.hasPrefix("YOUR ORDER IS NOT ACCEPTED. IN ORDER TO OBTAIN THE DESIRED POSITION") == true)
        #expect(result.orderState.hasMarginFigures)
        let suggested = try #require(result.suggestedSize)
        #expect(suggested > 0 && suggested < 5_000)
        // The suggested size is accepted.
        let smaller = Task {
            try await rig.client.previewOrder(contract: Self.apple, order: IBWireOrder(action: "BUY", totalQuantity: suggested, orderType: "MKT"))
        }
        #expect(try await smaller.value.trailingRejection201 == nil)
        #expect(await rig.gateway.book.working.count == 4)
        await rig.end()
    }

    struct Refusal: Sendable, CustomTestStringConvertible {
        let code: Int
        let what: String
        var venue = "SMART"
        var isOption = false
        let order: IBWireOrder
        var testDescription: String { "\(code) \(what)" }
    }

    static let refusals: [Refusal] = [
        Refusal(code: 387, what: "market order on EARLY", venue: "EARLY", order: IBWireOrder(action: "BUY", totalQuantity: 1, orderType: "MKT")),
        Refusal(code: 201, what: "IOC on EARLY", venue: "EARLY", order: limit("BUY", 1, 200, tif: "IOC")),
        Refusal(code: 10_052, what: "24/7 with IOC", order: IBWireOrder(
            action: "BUY", totalQuantity: 1, orderType: "LMT", lmtPrice: 200, tif: "IOC", includeEarly: true
        )),
        Refusal(code: 201, what: "24/7 with a stop", order: IBWireOrder(
            action: "SELL", totalQuantity: 1, orderType: "STP", auxPrice: 200, tif: "DAY", includeEarly: true
        )),
        Refusal(code: 387, what: "midprice for an option", isOption: true, order: IBWireOrder(action: "BUY", totalQuantity: 1, orderType: "MIDPRICE")),
        Refusal(code: 321, what: "midprice outside the session", order: IBWireOrder(
            action: "BUY", totalQuantity: 1, orderType: "MIDPRICE", outsideRth: true
        )),
        Refusal(code: 201, what: "FOK for a stock", order: limit("BUY", 1, 200, tif: "FOK")),
        Refusal(code: 110, what: "a price between two steps", order: limit("BUY", 1, 200.005)),
        Refusal(code: 434, what: "no size", order: limit("BUY", 0, 200)),
        Refusal(code: 10_243, what: "a part of a share", order: limit("BUY", 0.5, 200)),
        Refusal(code: 10_379, what: "a condition in the Early session", order: IBWireOrder(
            action: "BUY", totalQuantity: 1, orderType: "LMT", lmtPrice: 200,
            conditions: [IBWireOrderCondition(type: .price, isMore: true, conId: 756_733, exchange: "SMART", price: 620)],
            conditionsIncludeEarly: true
        ))
    ]

    @Test("Refused by its form, as a preview and as an order", arguments: refusals)
    func refusedForms(_ refusal: Refusal) async throws {
        let rig = try await connected(Self.night)
        var contract = refusal.isOption
            ? MockGatewayMarketTests.option("AAPL", "20270115", 220, "C") : Self.apple
        contract.exchange = refusal.venue
        let error = await #expect(throws: IBClientError.self) { try await rig.client.previewOrder(contract: contract, order: refusal.order) }
        guard case .classifiedGatewayError(let reason)? = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(reason.code == refusal.code)

        // The refusal of the preview reaches the caller first and the log a little later: wait until it is written down.
        _ = try await rig.heard()
        let heard = try await rig.heard { try await rig.client.send(Self.place(6_000, contract, refusal.order)) }
        #expect(heard.errors.map(\.errorCode) == [Int32(refusal.code)] && heard.openOrders.isEmpty)
        #expect(await rig.gateway.book.working.isEmpty)
        await rig.end()
    }

    /// The forms the real Gateway accepted for AAPL and for an option on it, asked at night.
    @Test("Every order type a real Gateway accepted gets its margins")
    func acceptedForms() async throws {
        let rig = try await connected(Self.night)
        let option = MockGatewayMarketTests.option("AAPL", "20270115", 220, "C")
        var forms: [(String, IBWireOrder)] = []
        func form(_ type: String, _ change: (inout IBWireOrder) -> Void = { _ in }) {
            var order = IBWireOrder(action: "BUY", totalQuantity: 1, orderType: type, tif: "DAY")
            change(&order)
            forms.append((type, order))
        }
        form("MKT")
        form("LMT") { $0.lmtPrice = 5 }
        form("STP") { $0.auxPrice = 230 }
        form("STP LMT") { ($0.auxPrice, $0.lmtPrice) = (230, 231) }
        form("TRAIL") { $0.auxPrice = 2 }
        form("TRAIL") { $0.trailingPercent = 1.5 }
        form("TRAIL LIMIT") { ($0.auxPrice, $0.trailStopPrice, $0.lmtPriceOffset) = (2, 224, 0.1) }
        form("MIT") { $0.auxPrice = 5 }
        form("LIT") { ($0.auxPrice, $0.lmtPrice) = (5, 5.1) }
        form("MTL")
        form("REL") { $0.auxPrice = 0.01 }
        form("SNAP MKT") { $0.auxPrice = 0.01 }
        form("SNAP MID") { $0.auxPrice = 0.01 }
        form("LMT") { ($0.lmtPrice, $0.algoStrategy, $0.algoParams) = (5, "Adaptive", ["adaptivePriority": "Normal"]) }
        let both = forms
        form("TRAIL MIT") { $0.auxPrice = 2 }
        form("TRAIL LIT") { ($0.auxPrice, $0.lmtPriceOffset) = (2, 0.1) }
        form("MOC")
        form("LOC") { $0.lmtPrice = 200 }
        form("MKT") { $0.tif = "OPG" }
        form("LMT") { ($0.tif, $0.lmtPrice) = ("OPG", 200) }
        form("REL") { $0.percentOffset = 0.01 }
        form("MIDPRICE") { $0.lmtPrice = 230 }
        form("MKT") { ($0.algoStrategy, $0.algoParams) = ("Adaptive", ["adaptivePriority": "Urgent"]) }
        form("LMT") { ($0.lmtPrice, $0.includeEarly) = (200, true) }
        form("STP") { ($0.auxPrice, $0.outsideRth) = (230, true) }

        for (contract, orders) in [(Self.apple, forms), (option, both)] {
            for (type, order) in orders {
                let result = try await rig.client.previewOrder(contract: contract, order: order)
                #expect(result.orderState.hasMarginFigures && result.trailingRejection201 == nil, "\(type)")
                #expect(result.order.orderType == type)
                let heard = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.group("order"))
                #expect(heard.text("orderType") == type)
                #expect(heard.real("lmtPrice") == order.lmtPrice && heard.real("auxPrice") == order.auxPrice, "\(type)")
                #expect(heard.real("trailingPercent") == order.trailingPercent && heard.real("percentOffset") == order.percentOffset)
                #expect(heard.text("algoStrategy") == order.algoStrategy ?? "" && heard.pairs("algoParams") == order.algoParams)
            }
        }
        // EARLY takes a limit for the day and until it is cancelled.
        for tif in ["DAY", "GTC"] {
            #expect(try await rig.client.previewOrder(
                contract: MockGatewayMarketTests.at("EARLY"), order: Self.limit("BUY", 1, 200, tif: tif)
            ).orderState.hasMarginFigures)
        }
        await rig.end()
    }

    @Test("24/7 as a real Gateway answered it, for the day and until it is cancelled, and spreads with and without a preview")
    func otherAnswers() async throws {
        let rig = try await connected()
        let early = IBWireOrder(action: "BUY", totalQuantity: 1, orderType: "LMT", lmtPrice: 200, tif: "DAY", includeEarly: true)
        #expect(try await rig.client.previewOrder(contract: Self.apple, order: early).orderState.hasMarginFigures)
        let longer = IBWireOrder(action: "BUY", totalQuantity: 1, orderType: "LMT", lmtPrice: 200, tif: "GTC", includeEarly: true)
        #expect(try await rig.client.previewOrder(contract: Self.apple, order: longer).orderState.hasMarginFigures)

        func leg(_ strike: Double) async throws -> Int32 {
            try #require(try await rig.client.fetchContractDetails(MockGatewayMarketTests.option("AAPL", "20270115", strike, "C")).first?.contract.conId)
        }
        let spread = IBWireContract(symbol: "AAPL", secType: "BAG", comboLegs: [
            IBWireComboLeg(conId: try await leg(220), ratio: 1, action: "BUY"), IBWireComboLeg(conId: try await leg(230), ratio: 1, action: "SELL")
        ])
        let sold = try await rig.client.previewOrder(contract: spread, order: Self.limit("SELL", 2, 3))
        var credit = 0.0
        for (strike, sign) in [(220.0, 1.0), (230, -1)] {
            credit += sign * 200 * (try #require(await rig.gateway.market.instrument(Int(try await leg(strike)), at: rig.clock.now))).quote.mark
        }
        let change = try #require(sold.orderState.initMarginChange)
        #expect(credit > 0 && abs(change - (2_000 - credit)) < 0.01, "Two spreads, ten dollars wide, less what they bring in.")
        #expect(sold.contract.comboLegs.count == 2)

        var answers = WireScenario.OrderAnswers()
        answers.refusesEarlyAndDay = true
        answers.refusesPreviewOfCombinations = true
        await rig.gateway.setOrderAnswers(answers)
        for (contract, order, code) in [(Self.apple, early, 10_378), (spread, Self.limit("SELL", 2, 3), 360)] {
            let error = await #expect(throws: IBClientError.self) { try await rig.client.previewOrder(contract: contract, order: order) }
            guard case .classifiedGatewayError(let reason)? = error else { continue }
            #expect(reason.code == code)
        }
        await rig.end()
    }

    // MARK: - Orders

    @Test("An order that rests, two partial fills, the average, the commissions and the position")
    func partialFills() async throws {
        let rig = try await connected()
        _ = try await rig.heard { try await rig.client.subscribePositions() }
        let placed = try await rig.heard { try await rig.client.send(Self.place(5_000, Self.coke, Self.limit("BUY", 100, 71))) }
        #expect(placed.statuses.map(\.status) == ["Submitted"] && placed.statuses.first?.remaining == 100)
        let permId = try #require(placed.openOrders.first?.order.permId)
        #expect(placed.openOrders.first?.contract.conId == 910_000_001 && placed.openOrders.first?.order.lmtPrice == 71)

        let first = try await rig.heard { await rig.gateway.fill(orderId: 5_000, shares: 40, price: 71, venue: "NYSE", liquidity: 1) }
        // The order in which it is told: the execution, the order, the position, the commission, then the cost with it.
        #expect(first.map(\.messageId) == [.executionData, .openOrder, .orderStatus, .positionData, .commissionAndFeesReport, .positionData])
        #expect(first.statuses.first?.status == "Submitted" && first.statuses.first?.filled == 40 && first.statuses.first?.remaining == 60)
        #expect(first.statuses.first?.permId == permId)
        #expect(first.positions.map(\.position) == [40, 40] && first.positions.map(\.avgCost) == [71, 71.025_003])

        let second = try await rig.heard { await rig.gateway.fill(orderId: 5_000, price: 70.95) }
        let status = try #require(second.statuses.first)
        #expect(status.status == "Filled" && status.filled == 100 && status.remaining == 0 && status.lastFillPrice == 70.95)
        #expect(abs((status.avgFillPrice ?? 0) - 70.97) < 1e-9)
        guard case .executionDetails(let detail)? = second.first else {
            Issue.record("The execution comes first")
            return
        }
        #expect(detail.reqId == -1 && detail.execution.shares == 60 && detail.execution.cumQty == 100 && detail.execution.side == "BOT")
        #expect(detail.execution.orderId == 5_000 && detail.execution.permId == permId && detail.contract.symbol == "KO")
        #expect(second.positions.map(\.position) == [100, 100] && second.positions.last?.avgCost == 70.990_003)
        #expect(await rig.gateway.wireFaults.isEmpty)
        #expect(await rig.gateway.book.order(5_000, of: 0) == nil)

        // The market fills a resting order when it goes through its price.
        let sold = try await rig.heard {
            try await rig.client.send(Self.place(5_001, Self.coke, Self.limit("SELL", 100, 72)))
            await rig.gateway.waitForRequest("PlaceOrderRequest", count: 2)
            await rig.gateway.trade("KO", price: 72)
            await rig.gateway.trade("KO", price: 72.20)
        }
        #expect(sold.statuses.map(\.status) == ["Submitted", "Filled"])
        #expect(sold.statuses.last?.avgFillPrice == 72.19, "At the bid, which followed the trade.")
        #expect(sold.positions.map(\.position) == [0])
        let report = sold.compactMap { if case .commissionAndFeesReport(let event) = $0 { event.report } else { nil } }.first
        #expect(try #require(report?.realizedPNL) > 100)
        await rig.end()
    }

    @Test("REH-O22: an order with a condition that is not met, or with a time still to come, is held and fills only afterwards")
    func heldByConditionOrTime() async throws {
        let rig = try await connected()
        _ = try await rig.heard { try await rig.client.subscribePositions() }
        var conditional = Self.limit("BUY", 100, 90)
        conditional.conditions = [IBWireOrderCondition(type: .price, isConjunctionConnection: true, isMore: true, conId: 910_000_001, exchange: "SMART", price: 72)]
        var later = Self.limit("BUY", 100, 90)
        later.goodAfterTime = "20991231 14:30:00 US/Eastern"
        let placed = try await rig.heard {
            try await rig.client.send(Self.place(5_000, Self.coke, conditional))
            try await rig.client.send(Self.place(5_001, Self.coke, later))
        }
        #expect(placed.statuses.map(\.status) == ["PreSubmitted", "PreSubmitted"])
        let met = try await rig.heard { await rig.gateway.trade("KO", price: 72.50) }
        #expect(met.statuses.filter { $0.status == "Filled" }.map(\.orderId) == [5_000])
        await rig.end()
    }

    /// The owner's sell order of Dec 22 2026: placed at night without a word, filled eleven seconds after the bell.
    @Test("The recorded market order that waited for the open")
    func recordedMarketOrder() async throws {
        let rig = try await connected(Self.night)
        _ = try await rig.heard { try await rig.client.subscribePositions() }
        let order = IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "MKT", tif: "DAY")
        let placed = try await rig.heard { try await rig.client.send(Self.place(5_000, Self.tesla, order)) }
        #expect(placed.statuses.map(\.status) == ["PreSubmitted"])
        #expect((placed.statuses.first?.whyHeld ?? "").isEmpty && placed.errors.isEmpty, "Nothing says that it waits for the bell.")

        rig.clock.advance(seconds: 25_811)
        let heard = try await rig.heard {
            await rig.gateway.quote("TSLA", bid: 384.01, ask: 384.05, bidVenue: "IBKRATS")
        }
        let execution = try #require(heard.compactMap { if case .executionDetails(let detail) = $0 { detail.execution } else { nil } }.first)
        #expect(execution.time == "20261222 09:30:11 US/Eastern" && execution.exchange == "IBKRATS" && execution.side == "SLD")
        #expect(execution.price == 384.01 && execution.shares == 100 && execution.acctNumber == "DU0000000")
        let report = try #require(heard.compactMap { if case .commissionAndFeesReport(let event) = $0 { event.report } else { nil } }.first)
        #expect(report.commissionAndFees == 1.791361 && report.realizedPNL == 1_345.338339 && report.execId == execution.execId)
        #expect(heard.positions.map(\.position) == [0])
        #expect(heard.statuses.last?.status == "Filled")
        await rig.end()
    }

    @Test("The recorded limit order at night, and the one at the bid that did not fill")
    func recordedLimitOrder() async throws {
        let rig = try await connected(Self.night)
        _ = try await rig.heard { try await rig.client.subscribePositions() }
        rig.clock.advance(seconds: 3_588)
        await rig.gateway.quote("ANT", bid: 145.50, ask: 145.58, askVenue: "ARCA")
        await rig.gateway.quote("VST", bid: 146.00, ask: 146.10)
        let heard = try await rig.heard {
            try await rig.client.send(Self.place(5_000, IBWireContract(symbol: "ANT"), Self.limit("BUY", 1, 146, outside: true)))
            try await rig.client.send(Self.place(5_001, IBWireContract(symbol: "VST"), Self.limit("SELL", 1, 146, outside: true)))
        }
        #expect(heard.statuses.map { "\($0.orderId) \($0.status)" } == ["5000 Submitted", "5000 Filled", "5001 Submitted"])
        let execution = try #require(heard.compactMap { if case .executionDetails(let detail) = $0 { detail.execution } else { nil } }.first)
        #expect(execution.time == "20261222 03:19:48 US/Eastern" && execution.exchange == "ARCA" && execution.side == "BOT")
        #expect(execution.price == 145.58 && execution.lastLiquidity == 2)
        let report = try #require(heard.compactMap { if case .commissionAndFeesReport(let event) = $0 { event.report } else { nil } }.first)
        #expect(report.commissionAndFees == 1.000003 && report.realizedPNL == nil)
        #expect(heard.positions.map(\.avgCost) == [145.58, 146.580003])
        await rig.end()
    }

    @Test("A real order that is too large comes back Inactive, then 201; so does one the test wants refused")
    func rejectedOrder() async throws {
        let rig = try await connected(timing: .recorded)
        let placed = try await rig.heard {
            try await rig.client.send(Self.place(5_000, Self.apple, IBWireOrder(action: "BUY", totalQuantity: 9_000, orderType: "MKT")))
        }
        #expect(placed.statuses.map(\.status) == ["Inactive"] && placed.errors.isEmpty)
        let reason = try await rig.heard { rig.clock.advance(seconds: 0.5) }
        #expect(reason.errors.map { [$0.id, $0.errorCode] } == [[5_000, 201]])
        #expect(reason.errors.first?.errorMsg.contains("MUST EXCEED THE INITIAL MARGIN") == true)
        #expect(await rig.gateway.book.order(5_000, of: 0) == nil)

        await rig.gateway.refuseNextOrder(code: 201, text: "Order rejected - reason:The contract is not available for short sale.")
        let short = try await rig.heard {
            try await rig.client.send(Self.place(5_001, Self.coke, Self.limit("SELL", 10, 71.30)))
            await rig.gateway.waitForRequest("PlaceOrderRequest", count: 2)
            rig.clock.advance(seconds: 0.5)
        }
        #expect(short.statuses.map(\.status) == ["Inactive"])
        #expect(short.errors.map(\.errorMsg) == ["Order rejected - reason:The contract is not available for short sale."])
        // The next one is accepted.
        let next = try await rig.heard { try await rig.client.send(Self.place(5_002, Self.coke, Self.limit("SELL", 10, 72))) }
        #expect(next.statuses.map(\.status) == ["Submitted"])
        await rig.end()
    }

    @Test("A changed price keeps the order's numbers: PendingSubmit, a second later Submitted")
    func changes() async throws {
        let rig = try await connected(timing: .recorded)
        let placed = try await rig.heard { try await rig.client.send(Self.place(5_000, Self.coke, Self.limit("BUY", 10, 71))) }
        let permId = placed.openOrders.first?.order.permId
        let pending = try await rig.heard { try await rig.client.send(Self.place(5_000, Self.coke, Self.limit("BUY", 10, 70.90))) }
        #expect(pending.statuses.map(\.status) == ["PendingSubmit"])
        let done = try await rig.heard { rig.clock.advance(seconds: 1) }
        #expect(done.statuses.map(\.status) == ["Submitted"] && done.openOrders.first?.order.lmtPrice == 70.90)
        #expect(done.openOrders.first?.order.permId == permId && done.openOrders.first?.orderId == 5_000)

        // A refused change: the order comes back as it was, then the reason.
        let refused = try await rig.heard {
            try await rig.client.send(Self.place(5_000, Self.coke, Self.limit("BUY", 10, 70.80, tif: "OPG")))
            await rig.gateway.waitForRequest("PlaceOrderRequest", count: 3)
            rig.clock.advance(seconds: 0.5)
        }
        #expect(refused.openOrders.map(\.order.lmtPrice) == [70.90] && refused.errors.map(\.errorCode) == [462])

        // A filled order is not there to be changed.
        await rig.gateway.fill(orderId: 5_000, price: 70.90)
        let late = try await rig.heard { try await rig.client.send(Self.place(5_000, Self.coke, Self.limit("BUY", 10, 70))) }
        #expect(late.errors.map(\.errorCode) == [104])
        await rig.end()
    }

    @Test("Cancelling: PendingCancel, a second later Cancelled with 202; numbers that are gone or unknown are refused")
    func cancels() async throws {
        let rig = try await connected(timing: .recorded)
        func cancel(_ orderId: Int32) -> IBRequest { .cancelOrder(IBCancelOrderRequest(orderId: orderId)) }
        let asked = try await rig.heard { try await rig.client.send(cancel(4_102)) }
        #expect(asked.statuses.map(\.status) == ["PendingCancel"] && asked.errors.isEmpty)
        let done = try await rig.heard { rig.clock.advance(seconds: 1) }
        #expect(done.statuses.map(\.status) == ["Cancelled"] && done.errors.map { [$0.id, $0.errorCode] } == [[4_102, 202]])
        let wrong = try await rig.heard {
            try await rig.client.send(cancel(4_102))
            try await rig.client.send(cancel(77))
        }
        #expect(wrong.errors.map(\.errorCode) == [10_148, 10_147])

        // Everything of the login goes, orders of other programs too.
        await rig.gateway.addForeignOrder(orderId: 3, clientId: 9, "TSLA", "BUY", 5, "LMT", limit: 300, tif: "GTC")
        #expect(await rig.gateway.book.working.count == 4)
        _ = try await rig.heard {
            try await rig.client.send(.reqGlobalCancel(IBGlobalCancelRequest()))
            await rig.gateway.waitForRequest("GlobalCancelRequest")
            rig.clock.advance(seconds: 1)
        }
        #expect(await rig.gateway.book.working.isEmpty)
        await rig.end()
    }

    @Test("Stops wake at their price, trailing ones follow it")
    func stops() async throws {
        let rig = try await connected()
        let stop = IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "STP", auxPrice: 215, tif: "GTC")
        let trail = IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "TRAIL", tif: "GTC", trailingPercent: 2)
        let placed = try await rig.heard {
            try await rig.client.send(Self.place(5_000, Self.apple, stop))
            try await rig.client.send(Self.place(5_001, Self.apple, trail))
        }
        #expect(placed.statuses.map(\.status) == ["PreSubmitted", "PreSubmitted"] && placed.statuses.map(\.whyHeld) == ["trigger", "trigger"])
        // Fields of other types are filled in as well.
        #expect(placed.openOrders.first?.order.lmtPrice == 214.95 && placed.openOrders.first?.order.trailStopPrice == 214)
        #expect(placed.openOrders.last?.order.trailStopPrice == 216.83)

        let up = try await rig.heard { await rig.gateway.trade("AAPL", price: 230) }
        #expect(up.statuses.isEmpty)
        let followed = try await rig.heard { try await rig.client.send(.reqOpenOrders) }
        #expect(followed.openOrders.first { $0.orderId == 5_001 }?.order.trailStopPrice == 225.40)

        let down = try await rig.heard { await rig.gateway.trade("AAPL", price: 225.30) }
        #expect(down.statuses.map { "\($0.orderId) \($0.status)" } == ["5001 Submitted", "5001 Filled"])
        let through = try await rig.heard { await rig.gateway.trade("AAPL", price: 214.90) }
        #expect(through.statuses.map { "\($0.orderId) \($0.status)" } == ["5000 Submitted", "5000 Filled"])
        #expect(await rig.gateway.book.position(265_598)?.quantity == 100)
        await rig.end()
    }

    // MARK: - Families of orders

    private func bracket(_ rig: MockGatewayRig) async throws -> [IBEvent] {
        var entry = Self.limit("BUY", 100, 71)
        entry.transmit = false
        var target = Self.limit("SELL", 100, 74, tif: "GTC")
        (target.parentId, target.transmit) = (5_000, false)
        var stop = IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "STP", auxPrice: 69, tif: "GTC")
        stop.parentId = 5_000
        let silent = try await rig.heard {
            try await rig.client.send(Self.place(5_000, Self.coke, entry))
            try await rig.client.send(Self.place(5_001, Self.coke, target))
        }
        #expect(silent.isEmpty, "Nothing goes out before the last one says so.")
        return try await rig.heard { try await rig.client.send(Self.place(5_002, Self.coke, stop)) }
    }

    @Test("An entry with target and stop in the recorded form; the entry's fill wakes them, the target's fill ends the stop")
    func brackets() async throws {
        let rig = try await connected()
        let placed = try await bracket(rig)
        #expect(placed.statuses.map(\.status) == ["Submitted", "PreSubmitted", "PreSubmitted"])
        #expect(placed.statuses.map { $0.whyHeld ?? "" } == ["", "child", "child,trigger"])
        let permId = try #require(placed.openOrders.first?.order.permId)
        for child in placed.openOrders.dropFirst() {
            #expect(child.order.parentId == 5_000 && child.order.parentPermId == permId)
            #expect(child.order.ocaGroup == String(permId) && child.order.ocaType == 3)
        }

        let entered = try await rig.heard { await rig.gateway.fill(orderId: 5_000, price: 71) }
        #expect(entered.statuses.map { "\($0.orderId) \($0.status) \($0.whyHeld ?? "")" }
            == ["5000 Filled ", "5001 Submitted ", "5002 PreSubmitted trigger"])

        // A part of the target makes the stop smaller; all of it ends the stop.
        let part = try await rig.heard { await rig.gateway.fill(orderId: 5_001, shares: 30, price: 74) }
        #expect(part.statuses.map { "\($0.orderId) \($0.status) \($0.remaining ?? -1)" } == ["5001 Submitted 70", "5002 PreSubmitted 70"])
        let rest = try await rig.heard { await rig.gateway.fill(orderId: 5_001, price: 74) }
        #expect(rest.statuses.map { "\($0.orderId) \($0.status)" } == ["5001 Filled", "5002 Cancelled"])
        #expect(await rig.gateway.book.position(910_000_001) == nil)
        #expect(await rig.gateway.book.working.count == 4)
        await rig.end()
    }

    @Test("Cancelling an entry ends what hangs behind it, and one of a group ends the others")
    func groups() async throws {
        let rig = try await connected()
        _ = try await bracket(rig)
        let gone = try await rig.heard { try await rig.client.send(.cancelOrder(IBCancelOrderRequest(orderId: 5_000))) }
        #expect(gone.statuses.map { "\($0.orderId) \($0.status)" } == ["5000 PendingCancel", "5000 Cancelled", "5001 Cancelled", "5002 Cancelled"])

        var one = Self.limit("BUY", 10, 70)
        (one.ocaGroup, one.ocaType) = ("pair", 1)
        var other = Self.limit("BUY", 10, 210)
        (other.ocaGroup, other.ocaType) = ("pair", 1)
        _ = try await rig.heard {
            try await rig.client.send(Self.place(5_010, Self.coke, one))
            try await rig.client.send(Self.place(5_011, Self.apple, other))
        }
        let filled = try await rig.heard { await rig.gateway.fill(orderId: 5_011, price: 210) }
        #expect(filled.statuses.map { "\($0.orderId) \($0.status)" } == ["5011 Filled", "5010 Cancelled"])
        // A parent that nobody knows.
        var orphan = Self.limit("SELL", 10, 75)
        orphan.parentId = 4_999
        #expect(try await rig.heard { try await rig.client.send(Self.place(5_012, Self.coke, orphan)) }.errors.map(\.errorCode) == [135])
        await rig.end()
    }

    /// Not recorded: spreads were never placed on the real Gateway. The form is the one IB describes, a fill for the whole and one per leg.
    @Test("A spread that is sold: its legs trade the other way round, and their prices add up to the credit")
    func spread() async throws {
        let rig = try await connected()
        _ = try await rig.heard { try await rig.client.subscribePositions() }
        func leg(_ strike: Double) async throws -> Int32 {
            try #require(try await rig.client.fetchContractDetails(MockGatewayMarketTests.option("AAPL", "20270115", strike, "C")).first?.contract.conId)
        }
        let (low, high) = (try await leg(220), try await leg(230))
        let contract = IBWireContract(symbol: "AAPL", secType: "BAG", comboLegs: [
            IBWireComboLeg(conId: low, ratio: 1, action: "BUY"), IBWireComboLeg(conId: high, ratio: 1, action: "SELL")
        ])
        let placed = try await rig.heard { try await rig.client.send(Self.place(5_000, contract, Self.limit("SELL", 2, 5.20))) }
        #expect(placed.statuses.map(\.status) == ["Submitted"] && placed.openOrders.first?.contract.comboLegs.map(\.conId) == [low, high])

        let cash = await rig.gateway.figures.cash
        let filled = try await rig.heard { await rig.gateway.fill(orderId: 5_000, price: 5.20, venue: "CBOE") }
        let details = filled.compactMap { if case .executionDetails(let detail) = $0 { detail } else { nil } }
        #expect(details.map(\.contract.secType) == ["BAG", "OPT", "OPT"] && details.map(\.execution.side) == ["SLD", "SLD", "BOT"])
        #expect(Set(details.map(\.execution.permId)).count == 1 && Set(details.map(\.execution.execId)).count == 3)
        #expect(details.map { $0.contract.conId ?? 0 } == [0, low, high] && details.allSatisfy { $0.execution.shares == 2 })
        #expect(abs(details[1].execution.price - details[2].execution.price - 5.20) < 1e-9)
        let costs = filled.compactMap { if case .commissionAndFeesReport(let event) = $0 { event.report } else { nil } }
        #expect(costs.map(\.execId) == details.dropFirst().map(\.execution.execId))
        #expect(filled.statuses.last?.status == "Filled" && filled.statuses.last?.avgFillPrice == 5.20)
        let sizes = filled.positions.map { "\($0.contract.conId ?? 0) \($0.position ?? 0)" }
        #expect(Set(sizes) == ["\(low) -2", "\(high) 2"])
        // Two spreads at 5.20 for 100 shares each, less both commissions.
        let after = await rig.gateway.figures.cash
        #expect(abs(after - cash - 1_040 + costs.reduce(0) { $0 + $1.commissionAndFees }) < 0.006)

        let today = try await rig.heard { try await rig.client.send(.reqExecutions(IBExecutionRequest(reqId: 8))) }
        #expect(today.count { if case .commissionAndFeesReport = $0 { true } else { false } }
            == today.count { if case .executionDetails(let detail) = $0 { detail.contract.secType != "BAG" } else { false } })
        await rig.end()
    }

    // MARK: - Other programs, finished orders, restart

    @Test("Orders of other programs are told only when asked for; their fills move the position")
    func otherPrograms() async throws {
        let rig = try await connected()
        _ = try await rig.heard { try await rig.client.subscribePositions() }
        let other = IBClient(transportFactory: rig.gateway.transportFactory, configuration: MockGatewayRig.wideOpen(clientId: 7), clock: rig.clock)
        _ = try await other.connect()
        let added = await rig.gateway.addForeignOrder(orderId: 12, clientId: 7, "TSLA", "SELL", 100, "LMT", limit: 360, tif: "GTC", outside: true)
        let permId = try #require(added)
        #expect(try await rig.heard().isEmpty)
        #expect(try await rig.heard { try await rig.client.send(.reqOpenOrders) }.openOrders.count == 4, "Only its own.")

        let all = try await rig.heard { try await rig.client.send(.reqAllOpenOrders) }
        let foreign = try #require(all.openOrders.first { $0.order.permId == permId })
        #expect(all.openOrders.count == 5 && foreign.order.clientId == 7 && foreign.orderId == 12 && foreign.order.outsideRth == true)

        let filled = try await rig.heard { await rig.gateway.fill(permId: permId, price: 360) }
        #expect(filled.map(\.messageId) == [.positionData, .positionData], "The position, and no word about the order.")
        #expect(filled.positions.first?.position == -100)

        let fills = try await rig.heard { try await rig.client.send(.reqExecutions(IBExecutionRequest(reqId: 3))) }
        let details = fills.compactMap { if case .executionDetails(let detail) = $0 { detail } else { nil } }
        #expect(details.map(\.execution.clientId) == [0, 0, 0, 7] && details.allSatisfy { $0.reqId == 3 })
        #expect(fills.count { if case .commissionAndFeesReport = $0 { true } else { false } } == 4)
        let one = try await rig.heard {
            try await rig.client.send(.reqExecutions(IBExecutionRequest(reqId: 4, filter: IBWireExecutionFilter(symbol: "NVDA", side: "BUY"))))
        }
        #expect(one.count { if case .executionDetails = $0 { true } else { false } } == 1)
        await other.disconnect()
        await rig.end()
    }

    @Test("Finished orders: what a filled one leaves out, what a cancelled one leaves out")
    func finishedOrders() async throws {
        let rig = try await connected()
        let heard = try await rig.heard { try await rig.client.send(.reqCompletedOrders(IBCompletedOrdersRequest(apiOnly: false))) }
        let orders = heard.compactMap { if case .completedOrder(let order) = $0 { order } else { nil } }
        #expect(orders.count == 5 && heard.last == .completedOrdersEnd)
        let filled = try #require(orders.first { $0.order.orderId == 3_901 })
        #expect(filled.orderState.status == "Filled" && filled.orderState.completedStatus == "Filled Size: 50")
        #expect(filled.order.filledQuantity == 50 && filled.order.totalQuantity == nil)
        #expect(filled.orderState.completedTime == "20261204 12:48:00 US/Eastern" && filled.orderState.commissionAndFees == 2.40)
        let cancelled = try #require(orders.first { $0.order.orderId == 4_151 })
        #expect(cancelled.orderState.status == "Cancelled" && cancelled.orderState.completedStatus == "Cancelled by Trader")
        #expect(cancelled.order.totalQuantity == 100 && cancelled.order.filledQuantity == nil)
        #expect(cancelled.orderState.commissionAndFees == nil)
        await rig.end()
    }

    /// As at 9:00 AM on Dec 22 2026: every connection closes, the Gateway is back twenty seconds later.
    @Test("A restart in the middle of a session")
    func restart() async throws {
        let rig = try await connected(timing: .recorded)
        let target = IBSubscriptionTarget(wireContract: Self.apple, contractId: "stock:AAPL")
        _ = try await rig.heard {
            try await rig.client.subscribeMarketData(target: target)
            try await rig.client.subscribePositions()
            try await rig.client.send(Self.place(5_000, Self.coke, Self.limit("BUY", 10, 71)))
            try await rig.client.send(Self.place(5_001, Self.coke, Self.limit("BUY", 10, 70, tif: "GTC")))
        }
        let before = try await rig.heard { await rig.gateway.fill(orderId: 5_000, price: 71) }
        #expect(before.statuses.map(\.status) == ["Filled"])

        let start = await rig.log.count
        await rig.gateway.restart()
        _ = try await rig.log.first(from: start) { $0 == .sessionStateChanged(.disconnected(reason: .transportClosed)) }
        await #expect(throws: IBClientError.transportError(.connectionRefused("The mock gateway is restarting."))) {
            try await rig.client.reconnect()
        }
        rig.clock.advance(seconds: 19)
        await #expect(throws: IBClientError.self) { try await rig.client.reconnect() }
        rig.clock.advance(seconds: 1)
        let again = await rig.log.count
        let session = try await rig.client.reconnect()
        #expect(session.nextValidOrderId == 5_002, "The number goes on after the highest one used.")
        _ = try await rig.heard()
        let welcome = try await rig.log.events(from: again) { if case .currentTimeInMillis = $0 { true } else { false } }
        // Working orders are still there with their numbers.
        #expect(welcome.openOrders.map(\.orderId) == [4_021, 4_188, 4_102, 4_191, 5_001])
        // The client asked for its lines again.
        #expect(await rig.gateway.requests(named: "MarketDataRequest").count == 2)
        #expect(await rig.gateway.requests(named: "PositionsRequest").count == 2)

        let after = try await rig.heard {
            try await rig.client.send(.reqCompletedOrders(IBCompletedOrdersRequest()))
            try await rig.client.send(.reqExecutions(IBExecutionRequest(reqId: 1)))
        }
        let finished = after.compactMap { if case .completedOrder(let order) = $0 { order } else { nil } }
        #expect(finished.count == 6)
        for order in finished {
            #expect(order.order.orderId == nil && order.order.clientId == nil && order.order.permId != nil)
            #expect(order.orderState.commissionAndFees == nil)
        }
        #expect(after.count { if case .executionDetails = $0 { true } else { false } } == 4, "Today's fills are still given.")

        // One that finishes after the restart has everything.
        await rig.gateway.fill(orderId: 5_001, price: 70)
        let late = try await rig.heard { try await rig.client.send(.reqCompletedOrders(IBCompletedOrdersRequest())) }
        let newest = late.compactMap { if case .completedOrder(let order) = $0 { order } else { nil } }.last
        #expect(newest?.order.orderId == 5_001 && newest?.order.clientId == 0 && newest?.orderState.commissionAndFees != nil)
        await rig.end()
    }

    @Test("Exercise and lapse are kept for the test to look at; a short option cannot be exercised")
    func exercise() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let call = try #require(scenario.option("NVDA", "20261218", 180, isCall: true))
        scenario.positions.append(WirePosition(conId: call.id, quantity: 3, averageCost: 800))
        let rig = try await connected(scenario)
        func request(_ orderId: Int32, _ conId: Int) -> IBRequest {
            .exerciseOptions(IBExerciseOptionsRequest(
                orderId: orderId, contract: IBWireContract(conId: Int32(conId), symbol: ""), exerciseAction: 1, exerciseQuantity: 2, account: "DU0000000"
            ))
        }
        let heard = try await rig.heard {
            try await rig.client.send(request(5_000, call.id))
            try await rig.client.send(request(5_001, 767_929_910))
        }
        #expect(heard.errors.map { [$0.id, $0.errorCode] } == [[5_001, 322]])
        let kept = await rig.gateway.exercises
        #expect(kept.count == 1 && kept.first?.integer("exerciseQuantity") == 2 && kept.first?.integer("exerciseAction") == 1)
        await rig.end()
    }
}
