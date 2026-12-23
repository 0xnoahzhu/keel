import Foundation
import Testing
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire

/// Orders of `IBBroker` over the wire: what leaves, what comes back, and what the app is told.
@Suite("T20: orders over IB Gateway", .timeLimit(.minutes(2)))
struct IBBrokerOrderTests {
    private static let apple = BrokerRig.apple
    private static let night = WireScenarioBuilder.recordedNight()

    private static func option(_ symbol: String, _ expiry: String, _ strike: Double, _ right: OptionRight) -> Contract {
        try! Contract.option(underlying: symbol, expiry: expiry, strike: strike, right: right)
    }

    private static func limit(_ side: OrderSide, _ quantity: Int, _ price: Double, of contract: Contract = apple) -> BrokerOrderRequest {
        BrokerOrderRequest(contract: contract, side: side, orderType: "LMT", quantity: quantity, limitPrice: price)
    }

    // MARK: - Every type of the order window

    /// As the order window makes them: a draft with the defaults of its type.
    private static func requests(for contract: Contract, quote: Quote, entries: [OrderMenuEntry]) -> [(OrderMenuEntry, BrokerOrderRequest)] {
        entries.map { entry in
            let draft = OrderDraft.fresh(contract: contract, side: .buy, menuType: entry.id, quote: quote)
            return (entry, BrokerOrderRequest(draft: draft, resolvedQuantity: 1, quote: quote))
        }
    }

    @Test("All 18 order types of stocks and all 10 of options are previewed and placed, and come back as they were sent")
    func everyType() async throws {
        let rig = try await BrokerRig.connected(Self.night)
        let option = Self.option("AAPL", "20270115", 220, .call)
        let stock = Self.requests(for: Self.apple, quote: Quote(symbol: "AAPL", last: 231, bid: 230.99, ask: 231.01), entries: OrderMenu.entries)
        let options = Self.requests(
            for: option, quote: Quote(symbol: "AAPL", last: 15, bid: 14.95, ask: 15.05), entries: OrderMenu.optionSupportedEntries
        )
        #expect(stock.count == 18 && options.count == 10)
        for (entry, request) in stock + options {
            let preview = try await rig.broker.previewOrder(request)
            #expect((preview.initMarginAfter ?? 0) > 0 && preview.rejectReason == nil, "\(entry.id)")
            let sent = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.group("order"))
            let (type, tif) = (entry.id.rawValue.replacing("+OPG", with: ""), entry.id.rawValue.hasSuffix("+OPG") ? "OPG" : request.tif.rawValue)
            #expect(sent.text("orderType") == type && sent.text("tif") == tif && sent.text("action") == "BUY", "\(entry.id)")

            let order = try await rig.broker.placeOrder(request)
            #expect(order.orderType == request.orderType && order.totalQuantity == 1 && order.contract.id == request.contract.id, "\(entry.id)")
            #expect(order.limitPrice == request.limitPrice, "\(entry.id): \(String(describing: order.limitPrice))")
            #expect(order.trailingPercent == request.trailingPercent && order.limitPriceOffset == request.limitPriceOffset, "\(entry.id)")
            #expect(order.tif == request.tif && order.status != .inactive, "\(entry.id)")
        }
        await rig.end()
    }

    @Test("A price field counts only when the type uses it")
    func unusedPrices() async throws {
        let rig = try await BrokerRig.connected()
        let nvda = try #require(await rig.broker.openOrders().first { $0.contract.symbol == "NVDA" })
        #expect(nvda.orderType == "STP" && nvda.auxPrice == 172 && nvda.limitPrice == nil && nvda.orderId == 4_021)
        #expect(nvda.tif == .gtc && nvda.status == .preSubmitted && nvda.whyHeld == "trigger")
        let amd = try #require(await rig.broker.openOrders().first { $0.contract.symbol == "AMD" })
        #expect(amd.orderType == "LMT" && amd.limitPrice == 134 && amd.auxPrice == nil && amd.outsideRth)
        await rig.end()
    }

    // MARK: - Brackets

    @Test("An entry with stop and target: nothing works before the last part, the target's fill ends the stop, in Keel's words")
    func bracket() async throws {
        let rig = try await BrokerRig.connected()
        let request = BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 180,
            bracket: BrokerBracketAttachment(stopPrice: 170, stopOrderType: "STP", targetPrice: 250)
        )
        let entry = try await rig.broker.placeOrder(request)
        let sent = await rig.gateway.requests(named: "PlaceOrderRequest").suffix(3).compactMap { $0.group("order") }
        #expect(sent.map { $0.flag("transmit") } == [false, false, true])
        #expect(sent.dropFirst().allSatisfy { $0.integer("parentId") == entry.orderId && $0.text("action") == "SELL" })
        // The entry counts as placed when IB has answered for it; what IB says about its two parts comes a moment later.
        try await rig.until("IB told of both parts") { await rig.broker.openOrders().count { $0.parentId == entry.orderId && $0.ocaGroup != nil } == 2 }
        let children = await rig.broker.openOrders().filter { $0.parentId == entry.orderId }
        #expect(Set(children.map(\.orderType)) == ["STP", "LMT"] && children.allSatisfy { $0.tif == .gtc })
        let stop = try #require(children.first { $0.orderType == "STP" })
        let target = try #require(children.first { $0.orderType == "LMT" })
        await #expect(throws: BrokerError.self, "Held for its entry.") { try await rig.broker.cancelOrder(id: stop.id) }

        await rig.gateway.fill(orderId: entry.orderId, price: 180)
        try await rig.until("the stop works") { await rig.broker.openOrders().contains { $0.id == stop.id && $0.whyHeld?.contains("child") != true } }
        await rig.gateway.fill(orderId: target.orderId, price: 250)
        try await rig.until("both ended") { await rig.broker.completedOrders().count { $0.order.parentId == entry.orderId || $0.id == entry.id } >= 2 }
        try await rig.until("IB's list explains the stop") {
            await rig.broker.completedOrders().first { $0.order.id == stop.id }?.statusText.contains("other side of the bracket") == true
        }
        let ends = await rig.broker.completedOrders()
        #expect(ends.first { $0.order.id == target.id }?.outcome == .filled && ends.first { $0.order.id == stop.id }?.outcome == .cancelled)
        #expect(ends.first { $0.order.id == stop.id }?.order.totalQuantity == 10)
        await rig.end()
    }

    // MARK: - Combinations

    private static func spread(_ side: OrderSide, _ price: Double) throws -> BrokerOrderRequest {
        // Real sides: the lower call is sold and the upper one bought for a credit, the other way round for a debit.
        let (low, high) = (option("AAPL", "20270115", 220, .call), option("AAPL", "20270115", 230, .call))
        return BrokerOrderRequest(
            contract: apple, comboLegs: [
                try ComboOrderLeg(conId: 0, ratio: 1, side: side == .sell ? .sell : .buy, contract: low),
                try ComboOrderLeg(conId: 0, ratio: 1, side: side == .sell ? .buy : .sell, contract: high)
            ],
            side: side, orderType: "LMT", quantity: 2, limitPrice: price
        )
    }

    @Test("A spread, for a credit and for a debit: the legs on the wire make the fill trade the sides Keel showed", arguments: [OrderSide.sell, .buy])
    func spreads(_ side: OrderSide) async throws {
        let rig = try await BrokerRig.connected()
        let request = try Self.spread(side, 5.20)
        let preview = try await rig.broker.previewOrder(request)
        #expect((preview.initMarginAfter ?? 0) > 0)
        let order = try await rig.broker.placeOrder(request)
        let contract = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.group("contract"))
        #expect(contract.text("secType") == "BAG" && contract.text("symbol") == "AAPL")
        #expect(order.isCombo && order.limitPrice == 5.20 && order.side == side && order.totalQuantity == 2)
        #expect(order.comboLegs.map(\.side) == request.comboLegs.map(\.side), "Read back as it was shown.")
        #expect(order.comboLegs.compactMap(\.contract?.option?.strike) == [220, 230] && order.comboLegs.allSatisfy { $0.conId > 0 })

        let start = await rig.log.count
        await rig.gateway.fill(orderId: order.orderId, price: 5.20, venue: "CBOE")
        let positions: [Position] = try await rig.log.first(from: start) {
            guard case .positionsUpdated(_, let all) = $0 else { return nil }
            let legs = all.filter { $0.contract.kind == .option && $0.contract.symbol == "AAPL" }
            return legs.count == 2 ? legs.sorted { ($0.contract.option?.strike ?? 0) < ($1.contract.option?.strike ?? 0) } : nil
        }
        #expect(positions.map(\.quantity) == (side == .sell ? [-2, 2] : [2, -2]))
        try await rig.until("both legs are told") { await rig.broker.executions().count { $0.orderId == order.orderId } >= 2 }
        let legs = await rig.broker.executions().filter { $0.orderId == order.orderId && $0.contract.kind == .option }
        #expect(legs.count == 2 && legs.first { $0.contract.option?.strike == 220 }?.side == side)
        await rig.end()
    }

    @Test("A Gateway that previews no combinations: 360, for the estimate of Keel. 24/7 refused: 10378, with Extended hours to choose")
    func refusedPreviews() async throws {
        let rig = try await BrokerRig.connected()
        var answers = WireScenario.OrderAnswers()
        answers.refusesEarlyAndDay = true
        answers.refusesPreviewOfCombinations = true
        await rig.gateway.setOrderAnswers(answers)
        let spread = try Self.spread(.sell, 3)
        let combo = await #expect(throws: BrokerError.self) { _ = try await rig.broker.previewOrder(spread) }
        guard case .comboWhatIfUnsupported(360, _)? = combo else { Issue.record("\(String(describing: combo))"); return }
        let early = BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 200, tradingHours: .always
        )
        let refusal = await #expect(throws: BrokerError.self) { _ = try await rig.broker.previewOrder(early) }
        #expect(refusal == .notTradedAroundTheClock())
        #expect(refusal?.description == "IBKR does not trade this stock 24/7 (10378). Choose Extended hours.")
        let order = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.group("order"))
        #expect(order.flag("includeEarly"))
        await rig.end()
    }

    // MARK: - Refusals

    @Test("An order IB rejects: the call fails with the reason, the app is told once, and it is no working order")
    func rejected() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.refuseNextOrder(code: 201, text: "Order rejected - reason:We are unable to accept your order.")
        let start = await rig.log.count
        let error = await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.limit(.buy, 1, 200)) }
        guard case .orderRejected(201, let reason)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(reason == "We are unable to accept your order")
        _ = try await rig.after { await rig.gateway.trade("AAPL", price: 231) } until: { if case .accountPnLUpdated = $0 { true } else { nil } }
        let told = await rig.log.since(start).filter { if case .orderRejected = $0 { true } else { false } }
        #expect(told.count == 1)
        #expect(await rig.broker.openOrders().count == 4)
        #expect(await rig.broker.completedOrders().first?.outcome == .rejected)
        await rig.end()
    }

    @Test("A Read-Only Gateway: 321 for every order, and everything else still works")
    func readOnly() async throws {
        let rig = await BrokerRig()
        await rig.gateway.setReadOnly(true)
        try await rig.broker.connect()
        #expect(await rig.broker.connectionState().isReadOnly)
        #expect(await rig.broker.gatewayInfo().isReadOnlyAPI)
        #expect(await rig.broker.positions().count == 8)
        await #expect(throws: BrokerError.readOnlyAPI()) { _ = try await rig.broker.placeOrder(Self.limit(.buy, 1, 200)) }
        // A preview places nothing: it goes out, and the Gateway refuses it in its own words.
        await #expect(throws: BrokerError.readOnlyAPI(message: "Error validating request.-'bW' : cause - API interface is currently in Read-Only mode.")) {
            _ = try await rig.broker.previewOrder(Self.limit(.buy, 1, 200))
        }
        await #expect(throws: BrokerError.readOnlyAPI()) { try await rig.broker.cancelAllOrders() }
        #expect(await !rig.broker.gatewayInfo().showsOrders)
        #expect(await rig.broker.gatewayInfo().readOnlyReasons == [.gateway])
        await rig.end()
    }

    @Test("An order whose time is over is expired, not cancelled, and Keel says which time that was")
    func expired() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit(.buy, 10, 180))
        let start = await rig.log.count
        await rig.gateway.expire(permId: Int64(try #require(order.permId)))
        let reason: String = try await rig.log.first(from: start) {
            if case .orderCancelled(_, order.id, let reason, _) = $0 { reason } else { nil }
        }
        #expect(reason == "Expired at the end of the day (DAY order)")
        let ended = try #require(await rig.broker.completedOrders().first { $0.id == order.id })
        #expect(ended.outcome == .expired && ended.statusText == reason, "IB writes: Expired (5)")
        await rig.end()
    }

    // MARK: - Orders of other programs

    @Test("An order of another program is found by asking; Keel cannot change it alone; its fill is told")
    func foreignOrder() async throws {
        let rig = try await BrokerRig.connected()
        let start = await rig.log.count
        let added = await rig.gateway.addForeignOrder(orderId: 12, clientId: 7, "TSLA", "SELL", 100, "LMT", limit: 360, tif: "GTC")
        let permId = try #require(added)
        let order: Order = try await rig.log.first(from: start) {
            if case .orderUpdated(let order) = $0, order.permId == Int(permId) { order } else { nil }
        }
        #expect(order.clientId == 7 && order.contract.symbol == "TSLA" && order.limitPrice == 360)
        await #expect(throws: BrokerError.foreignClientOrderCannotModifyOrSingleCancel(orderId: order.id, clientId: 7)) {
            try await rig.broker.cancelOrder(id: order.id)
        }
        await rig.gateway.fill(permId: permId, price: 360)
        let fill: OrderExecution = try await rig.log.first(from: start) { if case .executionRecorded(let fill) = $0 { fill } else { nil } }
        #expect(fill.quantity == 100 && fill.side == .sell && fill.price == 360)
        try await rig.until("it is finished") { await rig.broker.completedOrders().contains { $0.order.permId == Int(permId) && $0.outcome == .filled } }
        #expect(await !rig.broker.openOrders().contains { $0.permId == Int(permId) })
        #expect(await rig.broker.positions().first { $0.contract.symbol == "TSLA" && $0.contract.kind == .stock }?.quantity == -100)
        await rig.end()
    }

    @Test("Cancel all reaches the orders of every program")
    func cancelAll() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.addForeignOrder(orderId: 12, clientId: 7, "TSLA", "SELL", 100, "LMT", limit: 360)
        try await rig.until("the foreign order is seen") { await rig.broker.openOrders().count == 5 }
        let start = await rig.log.count
        try await rig.broker.cancelAllOrders()
        try await rig.until("none is left") { await rig.broker.openOrders().isEmpty }
        func cancelled() async -> [String] {
            await rig.log.since(start).compactMap { if case .orderCancelled(_, let id, _, _) = $0 { id } else { nil } }
        }
        try await rig.until("all are told") { await Set(cancelled()).count == 5 }
        let polls = await rig.gateway.requests(named: "AllOpenOrdersRequest").count
        try await rig.until("the lists were read again") { await rig.gateway.requests(named: "AllOpenOrdersRequest").count > polls + 1 }
        let told = await cancelled()
        #expect(told.count == 5 && Set(told).count == 5, "Each once.")
        await rig.end()
    }

    @Test("A condition Keel does not know stays unknown, and the order says that it waits for one", arguments: [5, 99])
    func unknownCondition(_ kind: Int) async throws {
        let rig = try await BrokerRig.connected()
        let order = try #require(await rig.broker.openOrders().first { $0.contract.symbol == "META" })
        #expect(!order.hasUnshownCondition)
        // 5 is a condition on executions, 99 nothing IB's documents name. Keel shows prices, times, volumes, percentages and the margin.
        let raw = WireMessage("OrderCondition", [
            "type": kind, "isConjunctionConnection": true, "symbol": "TSLA", "secType": "STK", "exchange": "SMART"
        ])
        await rig.gateway.say(WireMessage("OpenOrder", [
            "orderId": order.orderId,
            "contract": WireMessage("Contract", ["conId": 107_113_386, "symbol": "META", "secType": "STK", "exchange": "SMART", "currency": "USD"]),
            "order": WireMessage("Order", [
                "clientId": 0, "orderId": order.orderId, "permId": order.permId, "account": "DU0000000", "action": "BUY", "totalQuantity": 20,
                "orderType": "LMT", "lmtPrice": 596.0, "tif": "DAY", "conditions": [raw]
            ]),
            "orderState": WireMessage("OrderState", ["status": "PreSubmitted"])
        ]))
        try await rig.until("it is known") { await rig.broker.openOrders().first { $0.orderId == order.orderId }?.hasUnshownCondition == true }
        let changed = try #require(await rig.broker.openOrders().first { $0.orderId == order.orderId })
        #expect(changed.conditions.isEmpty)
        await #expect(throws: BrokerError.self, "Changing it would drop the condition.") {
            _ = try await rig.broker.modifyOrder(id: changed.id, patch: BrokerOrderPatch(limitPrice: 590))
        }
        await rig.end()
    }

    // MARK: - Exercise

    @Test("Exercise goes out for a long option; a short one belongs to its holder")
    func exercise() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let call = try #require(scenario.option("NVDA", "20261218", 180, isCall: true))
        scenario.positions.append(WirePosition(conId: call.id, quantity: 3, averageCost: 800))
        let rig = try await BrokerRig.connected(scenario) { $0.orderAnswerSeconds = 5 }
        let positions = await rig.broker.positions()
        let long = try #require(positions.first { $0.contract.kind == .option && $0.quantity == 3 })
        let short = try #require(positions.first { $0.contract.kind == .option && $0.quantity == -2 })
        #expect(long.averagePrice == 8)
        try await rig.broker.exerciseOption(OptionExerciseRequest(contract: long.contract, quantity: 2))
        let sent = await rig.gateway.exercises
        #expect(sent.count == 1 && sent.first?.integer("exerciseQuantity") == 2 && sent.first?.integer("exerciseAction") == 1)
        #expect(sent.first?.flag("override") == true && sent.first?.group("contract")?.integer("conId") == call.id)
        for (contract, size) in [(short.contract, 1), (long.contract, 9)] {
            let error = await #expect(throws: BrokerError.self) {
                try await rig.broker.exerciseOption(OptionExerciseRequest(contract: contract, quantity: size))
            }
            guard case .exerciseNotAllowed? = error else { Issue.record("\(String(describing: error))"); return }
        }
        #expect(await rig.gateway.exercises.count == 1)
        await rig.end()
    }
}
