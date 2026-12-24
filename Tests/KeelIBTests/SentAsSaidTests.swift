import Foundation
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire
import Testing

/// A72: what the window and the review say is what goes to IBKR, and what IBKR answers is what Keel says.
@Suite("A72: an order is sent as it was said", .timeLimit(.minutes(2)))
struct SentAsSaidTests {
    private static let apple = BrokerRig.apple
    private static let limit = BrokerOrderRequest(contract: apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)
    private static let bracket = BrokerOrderRequest(
        contract: apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 180,
        bracket: BrokerBracketAttachment(stopPrice: 170, stopOrderType: "STP", targetPrice: 250)
    )

    private static func rejection(_ event: BrokerEvent) -> (id: String, code: Int?, reason: String)? {
        if case .orderRejected(_, let id, let code, let reason) = event { (id, code, reason) } else { nil }
    }

    // MARK: - The fields of every kind of order (ORD-1)

    /// The fields that every order carries in the same way.
    private static let common: Set<String> = [
        "account", "action", "clientId", "orderId", "orderRef", "totalQuantity", "transmit"
    ]

    private static func words(_ value: WireValue) -> String {
        switch value {
        case .integer(let number): "\(number)"
        case .flag(let flag): "\(flag)"
        case .real(let number): "\(number)"
        case .text(let text): text
        case .group(let message): message.name
        case .many(let values): "[\(values.map(words).joined(separator: ","))]"
        case .pairs(let pairs): pairs.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
        }
    }

    @Test("Every kind of order carries the fields of the table and no other: a trigger goes by the default of IBKR, as the review says")
    func table() async throws {
        let rig = try await BrokerRig.connected(WireScenarioBuilder.recordedNight())
        let option = try Contract.option(underlying: "AAPL", expiry: "20270115", strike: 220, right: .call)
        var lines: [String] = []
        for (contract, quote, entries) in [
            (Self.apple, Quote(symbol: "AAPL", last: 231, bid: 230.99, ask: 231.01), OrderMenu.entries),
            (option, Quote(symbol: "AAPL", last: 15, bid: 14.95, ask: 15.05), OrderMenu.optionSupportedEntries)
        ] {
            for entry in entries {
                let draft = OrderDraft.fresh(contract: contract, side: .buy, menuType: entry.id, quote: quote)
                _ = try await rig.broker.placeOrder(BrokerOrderRequest(draft: draft, resolvedQuantity: 1, quote: quote))
                let sent = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.group("order"))
                #expect((sent.integer("triggerMethod") ?? 0) == 0, "\(entry.id)")
                let fields = sent.fields.filter { !Self.common.contains($0.key) }.map { "\($0.key)=\(Self.words($0.value))" }.sorted()
                lines.append("\(contract.kind == .option ? "option" : "stock") \(entry.id.rawValue): \(fields.joined(separator: " "))")
            }
        }
        #expect(lines.count == 28)
        #expect(lines == Self.fields)
        await rig.end()
    }

    /// Read beside IB's pages about the types. `triggerMethod` is in none of them: 0, the default, is what the review describes.
    private static let fields = [
        "stock LMT: lmtPrice=231.01 orderType=LMT outsideRth=false tif=DAY",
        "stock MKT: orderType=MKT outsideRth=false tif=DAY",
        "stock MTL: orderType=MTL outsideRth=false tif=DAY",
        "stock MIDPRICE: orderType=MIDPRICE outsideRth=false tif=DAY",
        "stock STP: auxPrice=233.31 orderType=STP outsideRth=false tif=DAY",
        "stock STP LMT: auxPrice=233.31 lmtPrice=233.31 orderType=STP LMT outsideRth=false tif=DAY",
        "stock TRAIL: auxPrice=2.31 orderType=TRAIL outsideRth=false tif=DAY",
        "stock TRAIL LIMIT: auxPrice=2.31 lmtPriceOffset=0.23 orderType=TRAIL LIMIT outsideRth=false tif=DAY",
        "stock TRAIL MIT: auxPrice=2.31 orderType=TRAIL MIT outsideRth=false tif=DAY",
        "stock MIT: auxPrice=228.69 orderType=MIT outsideRth=false tif=DAY",
        "stock LIT: auxPrice=228.69 lmtPrice=231.01 orderType=LIT outsideRth=false tif=DAY",
        "stock MKT+OPG: orderType=MKT outsideRth=false tif=OPG",
        "stock LMT+OPG: lmtPrice=231.01 orderType=LMT outsideRth=false tif=OPG",
        "stock MOC: orderType=MOC outsideRth=false tif=DAY",
        "stock LOC: lmtPrice=231.01 orderType=LOC outsideRth=false tif=DAY",
        "stock REL: auxPrice=0.01 orderType=REL outsideRth=false tif=DAY",
        "stock SNAP MID: auxPrice=0.0 orderType=SNAP MID outsideRth=false tif=DAY",
        "stock SNAP MKT: auxPrice=0.0 orderType=SNAP MKT outsideRth=false tif=DAY",
        "option LMT: lmtPrice=15.05 orderType=LMT outsideRth=false tif=DAY",
        "option MKT: orderType=MKT outsideRth=false tif=DAY",
        "option MTL: orderType=MTL outsideRth=false tif=DAY",
        "option STP: auxPrice=16.5 orderType=STP outsideRth=false tif=DAY",
        "option STP LMT: auxPrice=16.5 lmtPrice=16.5 orderType=STP LMT outsideRth=false tif=DAY",
        "option TRAIL: auxPrice=1.5 orderType=TRAIL outsideRth=false tif=DAY",
        "option TRAIL LIMIT: auxPrice=1.5 lmtPriceOffset=0.05 orderType=TRAIL LIMIT outsideRth=false tif=DAY",
        "option MIT: auxPrice=13.5 orderType=MIT outsideRth=false tif=DAY",
        "option LIT: auxPrice=13.5 lmtPrice=15.05 orderType=LIT outsideRth=false tif=DAY",
        "option REL: auxPrice=0.05 orderType=REL outsideRth=false tif=DAY"
    ]

    // MARK: - Conditions (ORD-X1)

    @Test("A condition on an index names the exchange of the index, one on a stock goes to SMART")
    func conditionOnAnIndex() async throws {
        let rig = try await BrokerRig.connected()
        for (symbol, exchange) in [("SPX", "CBOE"), ("NVDA", "SMART")] {
            _ = try await rig.broker.placeOrder(BrokerOrderRequest(
                contract: Self.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 200,
                conditions: [OrderConditionSpec(kind: .price, operator: .above, symbol: symbol, threshold: 9_000)]
            ))
            let sent = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.group("order"))
            #expect(sent.groups("conditions").map { $0.text("exchange") } == [exchange])
        }
        await rig.end()
    }

    // MARK: - The parts of a bracket (ORD-2, OUT-4)

    @Test("The parts of a bracket are held from the first moment, before IBKR has said a word about them")
    func heldFromTheStart() async throws {
        let rig = try await BrokerRig.connected()
        for _ in 0..<3 { await rig.gateway.interruptNext("PlaceOrderRequest", .silence) }
        let placing = Task { try? await rig.broker.placeOrder(Self.bracket) }
        try await rig.until("all of it left") { await rig.gateway.requests(named: "PlaceOrderRequest").count == 3 }
        let open = await rig.broker.openOrders()
        let entry = try #require(open.first { $0.parentId ?? 0 == 0 && $0.limitPrice == 180 })
        let parts = open.filter { $0.parentId == entry.orderId }
        #expect(parts.count == 2 && parts.allSatisfy { OrderWaitingReason.hasChildHold($0.whyHeld) })
        #expect(!OrderWaitingReason.hasChildHold(entry.whyHeld))
        await rig.end()
        _ = await placing.value
    }

    /// The Gateway takes the entry and the target, and answers the stop with an error.
    @Test("A stop that IBKR refuses is told as a rejected order that names its entry, and the entry works on", arguments: [201, 135, 321, 110, 9_999])
    func refusedStop(_ code: Int) async throws {
        let holder = Holder()
        let rig = await BrokerRig(wrap: { inner in
            MeddlingTransport(inner: inner, passes: { data in
                guard data.isMessage(203), await holder.next() == 2, let gateway = await holder.gateway else { return true }
                let entry = await gateway.waitForRequest("PlaceOrderRequest")?.integer("orderId") ?? 0
                await gateway.notify(code, "Order rejected - reason:No stop today", id: entry + 1)
                return false
            })
        })
        await holder.set(rig.gateway)
        try await rig.broker.connect()
        let start = await rig.log.count
        let entry = try await rig.broker.placeOrder(Self.bracket)
        let told = try await rig.log.first(from: start, Self.rejection)
        #expect(told.id == "order-\(entry.orderId + 1)" && told.code == code)
        #expect(told.reason.contains("No stop today"))
        let ended = await rig.broker.completedOrders().first { $0.order.id == told.id }
        #expect(ended?.outcome == .rejected && ended?.order.parentId == entry.orderId && ended?.order.orderType == "STP")
        #expect(await rig.broker.openOrders().filter { $0.id == entry.id || $0.parentId == entry.orderId }.count == 2)
        #expect(await rig.gateway.requests(named: "CancelOrderRequest").isEmpty, "Keel cancels nothing by itself.")
        #expect(await rig.log.since(start).filter { Self.rejection($0) != nil }.count == 1)
        #expect(await !rig.log.since(start).contains { if case .orderCancelled = $0 { true } else { false } })
        await rig.end()
    }

    @Test("IBKR refuses an entry and its parts in one breath: that is one refusal", arguments: [201, 9_999])
    func refusedWithItsParts(_ code: Int) async throws {
        let holder = Holder()
        let rig = await BrokerRig(configure: { $0.orderAnswerSeconds = 3 }, wrap: { inner in
            MeddlingTransport(inner: inner, passes: { data in
                guard data.isMessage(203), await holder.next() == 3, let gateway = await holder.gateway,
                      let next = await holder.broker?.client.nextValidOrderId else { return true }
                for part in 1...3 { await gateway.notify(code, "Order rejected - reason:Not today", id: Int(next) - 4 + part) }
                return false
            })
        })
        await holder.set(rig.gateway, rig.broker)
        try await rig.broker.connect()
        let start = await rig.log.count
        await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.bracket) }
        let time = rig.clock.now
        try await rig.until("two more lists were read") { rig.clock.now.timeIntervalSince(time) > 10 }
        let number = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").first?.integer("orderId"))
        #expect(await rig.log.since(start).compactMap { Self.rejection($0)?.id } == ["order-\(number)"])
        await rig.end()
    }

    @Test("Only the entry of a bracket reached IBKR: its missing parts are told, and it cannot be changed into an order that works alone")
    func partOfABracket() async throws {
        let rig = try await BrokerRig.connected { $0.autoReconnect = false }
        await rig.gateway.interruptNext("PlaceOrderRequest", .hangUp)
        await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.bracket) }
        let number = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.integer("orderId"))
        await rig.gateway.keepUntransmitted(orderId: number, clientId: rig.broker.gatewayInfo().clientId)
        // The order hears of the end before the broker does: who connects in between is still connected, and nothing happens.
        try await rig.until("the outage is noticed") { await !rig.broker.connectionState().isConnected }
        let start = await rig.log.count
        try await rig.broker.connect()
        let entry: Order? = try await rig.log.first(from: start) {
            if case .sentOrderResolved(_, _, false, true, let order) = $0 { order } else { nil }
        }
        try await rig.until("both parts are told") { await rig.log.since(start).filter { Self.rejection($0) != nil }.count == 2 }
        let told = await rig.log.since(start).compactMap(Self.rejection)
        #expect(told.map(\.id) == ["order-\(number + 1)", "order-\(number + 2)"] && told.allSatisfy { $0.reason == BrokerError.partNeverArrived })
        let id = try #require(entry?.id)
        let error = await #expect(throws: BrokerError.self) {
            _ = try await rig.broker.modifyOrder(id: id, patch: BrokerOrderPatch(limitPrice: 181), in: entry?.accountId ?? "")
        }
        guard case .orderNotModifiable(_, let reason)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(reason.contains("Only a part of this order reached IBKR"))
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == 1, "Nothing of it left.")
        await rig.end()
    }

    @Test("A change of the size of an entry is one message, and IBKR's list shows its parts as they are (ORD-6)")
    func sizeOfTheParts() async throws {
        let rig = try await BrokerRig.connected()
        let entry = try await rig.broker.placeOrder(Self.bracket)
        let sent = await rig.gateway.requests(named: "PlaceOrderRequest").count
        let changed = try await rig.broker.modifyOrder(id: entry.id, patch: BrokerOrderPatch(quantity: 20), in: entry.accountId)
        #expect(changed.totalQuantity == 20)
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == sent + 1)
        #expect(await rig.broker.openOrders().filter { $0.parentId == entry.orderId }.map(\.totalQuantity) == [10, 10])
        await rig.end()
    }

    // MARK: - Codes that Keel does not know (OUT-1, ORD-7)

    @Test("A code without a meaning, and then the order: it was a warning, and the order is not refused")
    func unknownWarning() async throws {
        let rig = try await BrokerRig.connected()
        let start = await rig.log.count
        let before = await rig.gateway.requests(named: "PlaceOrderRequest").count
        await rig.gateway.interruptNext("PlaceOrderRequest", .silence)
        let placing = Task { try await rig.broker.placeOrder(Self.limit) }
        try await rig.until("it left") { await rig.gateway.requests(named: "PlaceOrderRequest").count > before }
        let number = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.integer("orderId"))
        await rig.gateway.notify(9_999, "Something to know about this order.", id: number)
        let clientId = await rig.broker.gatewayInfo().clientId
        _ = await rig.gateway.addForeignOrder(orderId: number, clientId: clientId, "AAPL", "BUY", 5, "LMT", limit: 200)
        let order = try await placing.value
        #expect(order.orderId == number && order.status.isWorking)
        let told: (String, Int) = try await rig.log.first(from: start) {
            if case .orderNotice(_, let id, let code, _, _) = $0 { (id, code) } else { nil }
        }
        #expect(told.0 == order.id && told.1 == 9_999)
        #expect(await !rig.log.since(start).contains { Self.rejection($0) != nil })
        await rig.end()
    }

    @Test("The same code, and the order is in no list: it was refused, with IBKR's words")
    func unknownRefusal() async throws {
        let rig = try await BrokerRig.connected { $0.orderAnswerSeconds = 3 }
        await rig.gateway.refuseNext("PlaceOrderRequest", code: 9_999, text: "This cannot be done.")
        let start = await rig.log.count
        let error = await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.limit) }
        guard case .orderRejected(_, let reason)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(reason.contains("This cannot be done"))
        // The event and the error reach the test on two ways: the error can be here first.
        _ = try await rig.log.first(from: start) { Self.rejection($0)?.code }
        #expect(await rig.log.since(start).compactMap { Self.rejection($0)?.code } == [9_999], "Told once.")
        await rig.end()
    }

    /// The Gateway says something about the preview before it answers it, or never answers it.
    @Test("A preview with such a code goes on to its figures, and is refused with IBKR's words when none come", arguments: [true, false])
    func previewWithAWarning(_ isAnswered: Bool) async throws {
        let holder = Holder()
        let rig = await BrokerRig(configureClient: { $0.previewMarginWaitTimeoutSeconds = 3 }, wrap: { inner in
            MeddlingTransport(inner: inner, passes: { data in
                guard data.isMessage(203), let gateway = await holder.gateway, let next = await holder.broker?.client.nextValidOrderId else { return true }
                await gateway.notify(9_999, "Something to know about this order.", id: Int(next) - 1)
                return isAnswered
            })
        })
        await holder.set(rig.gateway, rig.broker)
        try await rig.broker.connect()
        if isAnswered {
            let preview = try await rig.broker.previewOrder(Self.limit)
            #expect((preview.initMarginAfter ?? 0) > 0 && preview.warningText?.contains("Something to know") == true)
        } else {
            let error = await #expect(throws: BrokerError.self) { _ = try await rig.broker.previewOrder(Self.limit) }
            #expect(error?.description.contains("Something to know about this order") == true)
        }
        await rig.end()
    }

    // MARK: - A closing order that does not leave (OUT-2)

    @Test("The connection breaks after the stop is cancelled and before the closing order leaves: the error names the stop that is gone")
    func closeLost() async throws {
        let rig = try await BrokerRig.connected { $0.autoReconnect = false }
        let stop = try await rig.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .sell, orderType: "STP", quantity: 300, auxPrice: 190))
        await rig.gateway.interruptNext("PlaceOrderRequest", .hangUp)
        let error = await #expect(throws: BrokerError.self) {
            _ = try await rig.broker.placeOrder(BrokerOrderRequest(
                contract: Self.apple, side: .sell, orderType: "LMT", quantity: 300, limitPrice: 230, closesPosition: true,
                cancelsWorkingOrderIds: [stop.id]
            ))
        }
        guard case .answerUnknown(_, isChange: false, let cancelled)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(cancelled.map(\.id) == [stop.id])
        await rig.end()
    }

    @Test("The connection breaks with the word that the stop is cancelled: it is named as cancelled, never as one that could not be")
    func closeLostWithTheLastWord() async throws {
        let holder = Holder()
        let rig = await BrokerRig(configure: { $0.autoReconnect = false }, wrap: { inner in
            MeddlingTransport(inner: inner, endsAfter: { data in
                guard await holder.isArmed, data.range(of: Data("Cancelled".utf8)) != nil else { return false }
                return true
            })
        })
        try await rig.broker.connect()
        let stop = try await rig.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .sell, orderType: "STP", quantity: 300, auxPrice: 190))
        await holder.arm()
        let error = await #expect(throws: BrokerError.self) {
            _ = try await rig.broker.placeOrder(BrokerOrderRequest(
                contract: Self.apple, side: .sell, orderType: "LMT", quantity: 300, limitPrice: 230, closesPosition: true,
                cancelsWorkingOrderIds: [stop.id]
            ))
        }
        switch error {
        case .closeNotSent(_, let cancelled), .answerUnknown(_, _, let cancelled): #expect(cancelled.map(\.id) == [stop.id])
        default: Issue.record("\(String(describing: error))")
        }
        await rig.end()
    }

    // MARK: - Numbers and lists (OUT-5, OUT-6)

    @Test("Another client number during an outage: no number and no name is used for two orders")
    func anotherClientNumber() async throws {
        let rig = try await BrokerRig.connected { $0.autoReconnect = false }
        let first = try await rig.broker.placeOrder(Self.limit)
        await rig.gateway.dropConnections()
        try await rig.until("the outage is noticed") { await !rig.broker.connectionState().isConnected }
        try await rig.broker.use(GatewayPlace(host: "gateway.test", port: 9, clientId: 43))
        try await rig.broker.connect()
        let second = try await rig.broker.placeOrder(Self.limit)
        #expect(second.id != first.id && second.orderId > first.orderId)
        let open = await rig.broker.openOrders()
        #expect(Set(open.map(\.id)).count == open.count && open.contains { $0.id == first.id && $0.clientId == first.clientId })
        await rig.end()
    }

    @Test("Who asks for the open orders while a list runs in waits for the next one: one list is on its way at a time")
    func oneListAtATime() async throws {
        let rig = try await BrokerRig.connected { $0.openOrdersInterval = 1_000_000 }
        let order = try await rig.broker.placeOrder(Self.limit)
        try await rig.until("nothing else is asked") { await rig.broker.lastSweep == nil }
        let before = await rig.gateway.requests(named: "AllOpenOrdersRequest").count
        #expect(before > 0)
        await rig.gateway.hang()
        let first = Task { await rig.broker.sweepOpenOrders() }
        try await rig.until("the first list is asked for") { await rig.gateway.requests(named: "AllOpenOrdersRequest").count == before + 1 }
        let others = (0..<3).map { _ in Task { await rig.broker.sweepOpenOrders() } }
        let start = rig.clock.now
        try await rig.until("time goes by") { rig.clock.now.timeIntervalSince(start) > 5 }
        #expect(await rig.gateway.requests(named: "AllOpenOrdersRequest").count == before + 1)
        await rig.gateway.resume()
        #expect(await first.value)
        for other in others { #expect(await other.value) }
        #expect(await rig.gateway.requests(named: "AllOpenOrdersRequest").count == before + 2, "One new list answers all three.")
        #expect(await rig.broker.openOrders().contains { $0.id == order.id })
        await rig.end()
    }

    @Test("An order that was lost on the way keeps its number: the next one after the reconnection has another")
    func numbersAreUsedOnce() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.interruptNext("PlaceOrderRequest", .hangUp)
        await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.limit) }
        let lost = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.integer("orderId"))
        try await rig.until("it is connected again") { await rig.broker.connectionState().isConnected }
        let next = try await rig.broker.placeOrder(Self.limit)
        #expect(next.orderId > lost)
        await rig.end()
    }

    @Test("The wait for IBKR's first word begins when the order has left Keel, not while it still waits for its turn (OUT-7)")
    func waitsFromTheStart() async throws {
        let gate = SendingGate()
        let rig = await BrokerRig(configure: { $0.orderAnswerSeconds = 3 }, wrap: { HeldTransport(inner: $0, gate: gate) })
        try await rig.broker.connect()
        await gate.close()
        let start = rig.clock.now
        let hasEnded = Flag()
        let placing = Task {
            let order = try await rig.broker.placeOrder(Self.limit)
            await hasEnded.raise()
            return order
        }
        try await rig.until("ten times the wait is over") { rig.clock.now.timeIntervalSince(start) > 30 }
        #expect(await !hasEnded.isUp, "Nothing has left, so nobody can have answered.")
        await gate.open()
        let order = try await placing.value
        #expect(order.status.isWorking && order.permId != nil)
        await rig.end()
    }

    // MARK: - Exercise (OUT-X1, OUT-X2)

    @Test("What IBKR says about an exercise after it was sent is told, as a refusal or as a word", arguments: [(201, true), (9_999, false)])
    func exerciseRefusedLater(_ code: Int, _ isRefusal: Bool) async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let call = try #require(scenario.option("NVDA", "20261218", 180, isCall: true))
        scenario.positions.append(WirePosition(conId: call.id, quantity: 3, averageCost: 800))
        let rig = try await BrokerRig.connected(scenario) { $0.orderAnswerSeconds = 2 }
        let long = try #require(await rig.broker.positions().first { $0.contract.kind == .option && $0.quantity == 3 })
        let request = OptionExerciseRequest(contract: long.contract, quantity: 2)
        try await rig.broker.exerciseOption(request)
        let number = try #require(await rig.gateway.exercises.last?.integer("orderId"))
        let start = await rig.log.count
        await rig.gateway.notify(code, "Not today.", id: number)
        let told: (OptionExerciseRequest, Int, String, Bool) = try await rig.log.first(from: start) {
            if case .exerciseAnswered(_, let exercise, let code, let words, let isRefused) = $0 { (exercise, code, words, isRefused) } else { nil }
        }
        #expect(told.0 == request && told.1 == code && told.2.contains("Not today") && told.3 == isRefusal)
        await rig.end()
    }

    @Test("A refusal that comes after the trade date of the exercise is told; a mere word about it is not (JOIN2-7)", arguments: [(201, true), (9_999, false)])
    func exerciseRefusedInTheEvening(_ code: Int, _ isTold: Bool) async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let call = try #require(scenario.option("NVDA", "20261218", 180, isCall: true))
        scenario.positions.append(WirePosition(conId: call.id, quantity: 3, averageCost: 800))
        let rig = try await BrokerRig.connected(scenario) { $0.orderAnswerSeconds = 2 }
        let long = try #require(await rig.broker.positions().first { $0.contract.kind == .option && $0.quantity == 3 })
        let day = SessionSchedule.usEquities.tradeDate(at: rig.clock.now)
        try await rig.broker.exerciseOption(OptionExerciseRequest(accountId: long.accountId, contract: long.contract, quantity: 2))
        let number = try #require(await rig.gateway.exercises.last?.integer("orderId"))
        rig.clock.advance(by: .seconds(86_400))
        #expect(SessionSchedule.usEquities.tradeDate(at: rig.clock.now) != day)
        try await rig.until("Keel is connected") { await rig.broker.connectionState().isConnected }
        let start = await rig.log.count
        await rig.gateway.notify(code, "Not today.", id: number)
        await rig.gateway.notify(2_148, "A mark for the test.")
        _ = try await rig.log.first(from: start) { if case .marginWarning = $0 { true } else { nil } }
        #expect(await rig.log.since(start).contains { if case .exerciseAnswered = $0 { true } else { false } } == isTold)
        await rig.end()
    }

    @Test("An exercise that IBKR shows as an order is no order of Keel, neither while it is listed nor when it is gone (OUT-X2)")
    func exerciseIsNoOrder() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let call = try #require(scenario.option("NVDA", "20261218", 180, isCall: true))
        scenario.positions.append(WirePosition(conId: call.id, quantity: 3, averageCost: 800))
        let rig = try await BrokerRig.connected(scenario) { $0.orderAnswerSeconds = 2 }
        let long = try #require(await rig.broker.positions().first { $0.contract.kind == .option && $0.quantity == 3 })
        try await rig.broker.exerciseOption(OptionExerciseRequest(contract: long.contract, quantity: 2))
        let number = try #require(await rig.gateway.exercises.last?.integer("orderId"))
        let start = await rig.log.count
        await rig.gateway.showExercise(orderId: number, clientId: rig.broker.gatewayInfo().clientId, call)
        await rig.gateway.notify(2_148, "A mark for the test.")
        _ = try await rig.log.first(from: start) { if case .marginWarning = $0 { true } else { nil } }
        let time = rig.clock.now
        try await rig.until("two more lists were read") { rig.clock.now.timeIntervalSince(time) > 10 }
        #expect(await !rig.broker.openOrders().contains { $0.orderId == number })
        #expect(await !rig.broker.completedOrders().contains { $0.order.permId == 777_000_777 })
        #expect(await !rig.log.since(start).contains {
            switch $0 {
            case .orderUpdated(let order): order.orderId == number || order.permId == 777_000_777
            case .orderCancelled: true
            default: false
            }
        })
        await rig.end()
    }

    // MARK: - Cancel All with several accounts (OUT-X3)

    @Test("With two accounts an order that ends with another one does not keep the rest from being cancelled")
    func cancelAllGoesOn() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.cashAccounts = [("DU7654321", 10_000)]
        let holder = Holder()
        // Both parts end as soon as the first cancel has left, the way a fill or the group ends an order that was to be cancelled next.
        let rig = await BrokerRig(scenario, wrap: { inner in
            MeddlingTransport(inner: inner, afterSending: { data in
                guard data.isMessage(204), await holder.next() == 1, let gateway = await holder.gateway, let broker = await holder.broker else { return }
                let parts = await broker.openOrders().filter { ($0.parentId ?? 0) != 0 }
                for part in parts { await gateway.cancelFromOutside(permId: Int64(part.permId ?? 0)) }
                while await broker.openOrders().contains(where: { order in parts.contains { $0.id == order.id } }) {
                    guard (try? await Task.sleep(for: .milliseconds(2))) != nil else { return }
                }
            })
        })
        await holder.set(rig.gateway, rig.broker)
        try await rig.broker.connect()
        let entry = try await rig.broker.placeOrder(Self.bracket)
        await rig.gateway.fill(orderId: entry.orderId, price: 180)
        try await rig.until("the stop works") {
            await rig.broker.openOrders().contains { $0.parentId == entry.orderId && $0.orderType == "STP" && $0.whyHeld?.contains("child") != true }
        }
        let last = try await rig.broker.placeOrder(Self.limit)
        try await rig.broker.cancelAllOrders()
        try await rig.until("all of Keel's are gone") {
            await !rig.broker.openOrders().contains { $0.id == last.id || $0.parentId == entry.orderId }
        }
        #expect(await rig.gateway.requests(named: "CancelOrderRequest").compactMap { $0.integer("orderId") }.last == last.orderId)
        await rig.end()
    }
}

private actor Flag {
    private(set) var isUp = false
    func raise() { isUp = true }
}

/// Keeps back what Keel sends, as a connection that is used up does.
private actor SendingGate {
    private var isClosed = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func close() { isClosed = true }

    func open() {
        isClosed = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func pass() async {
        if isClosed { await withCheckedContinuation { waiting.append($0) } }
    }
}

private struct HeldTransport: IBTransport {
    let inner: any IBTransport
    let gate: SendingGate

    var isConnected: Bool { get async { await inner.isConnected } }
    func connect() async throws { try await inner.connect() }
    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }

    func send(_ data: Data) async throws {
        await gate.pass()
        try await inner.send(data)
    }
}

/// What a transport of a test has to know, and what it has counted.
private actor Holder {
    private(set) var gateway: MockGateway?
    private(set) var broker: IBBroker?
    private(set) var isArmed = false
    private var count = 0

    func set(_ gateway: MockGateway, _ broker: IBBroker? = nil) { (self.gateway, self.broker) = (gateway, broker) }
    func arm() { isArmed = true }
    func next() -> Int {
        count += 1
        return count
    }
}

/// Loses a message, or ends after one that came in.
private struct MeddlingTransport: IBTransport {
    let inner: any IBTransport
    var passes: @Sendable (Data) async -> Bool = { _ in true }
    var afterSending: @Sendable (Data) async -> Void = { _ in }
    var endsAfter: @Sendable (Data) async -> Bool = { _ in false }

    var isConnected: Bool { get async { await inner.isConnected } }
    func connect() async throws { try await inner.connect() }
    func close() async { await inner.close() }

    func receive() async throws -> Data? {
        let data = try await inner.receive()
        if let data, await endsAfter(data) { await inner.close() }
        return data
    }

    func send(_ data: Data) async throws {
        guard await passes(data) else { return }
        try await inner.send(data)
        await afterSending(data)
    }
}

extension Data {
    /// Whether this is one message with that number: length, number, fields.
    fileprivate func isMessage(_ number: UInt8) -> Bool {
        count > 8 && Array(self[startIndex + 4..<startIndex + 8]) == [0, 0, 0, number]
    }
}

extension MockGateway {
    /// The first part of a family that was cut off: it waits here and is not transmitted.
    fileprivate func keepUntransmitted(orderId: Int, clientId: Int) {
        guard let apple = market.instrument("AAPL") else { return }
        book.add(WireBookedOrder(
            permId: 0, clientId: clientId, orderId: orderId, conId: apple.id, contract: apple.contract(exchange: "SMART"),
            order: WireMessage("Order", [
                "clientId": clientId, "orderId": orderId, "account": market.accountId, "action": "BUY", "totalQuantity": Decimal(10),
                "orderType": "LMT", "lmtPrice": 180.0, "tif": "DAY", "transmit": false
            ]),
            status: "PreSubmitted"
        ))
    }

    /// An exercise as IB's page describes it: an order to buy at the price 0, at the time of the request and in no list later; then
    /// among the finished ones, which have lost the number of the client.
    fileprivate func showExercise(orderId: Int, clientId: Int, _ option: WireInstrument) {
        let order = WireMessage("Order", [
            "clientId": clientId, "permId": 777_000_777, "account": market.accountId, "action": "BUY", "totalQuantity": Decimal(2),
            "orderType": "LMT", "lmtPrice": 0.0, "tif": "DAY"
        ])
        var numbered = order
        numbered.set("orderId", orderId)
        let contract = option.contract(exchange: "SMART")
        say(WireMessage("OpenOrder", [
            "orderId": orderId, "contract": contract, "order": numbered,
            "orderState": WireMessage("OrderState", ["status": "PreSubmitted"])
        ]))
        say(WireMessage("CompletedOrder", [
            "contract": contract, "order": order,
            "orderState": WireMessage("OrderState", ["status": "Cancelled", "completedStatus": "Cancelled"])
        ]))
    }
}
