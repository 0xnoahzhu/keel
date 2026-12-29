import Foundation
@testable import KeelCore
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage
import KeelWire
import Testing

/// Step A230: Cancel All names every open order IB Gateway reports that Keel does not show.
@Suite("A230: Cancel All names every order it cancels", .timeLimit(.minutes(2)))
@MainActor
struct CancelAllUnshownOrdersA230Tests {
    @Test("IBWireOrder cashQty round-trips in Protobuf and Classic without leaking when unset")
    func cashQtyWireRoundTrip() throws {
        let contract = IBWireContract(conId: 265_598, symbol: "AAPL", secType: "STK", exchange: "SMART", currency: "USD")
        let order = IBWireOrder(
            clientId: 0, orderId: 0, permId: 901_001, action: "BUY", totalQuantity: Decimal(0),
            orderType: "MKT", tif: "DAY", account: "DU0000000", cashQty: 5_000.50
        )
        let state = IBWireOrderState(status: "Submitted")
        let openEvent = IBEvent.openOrder(IBOpenOrderEvent(orderId: 0, contract: contract, order: order, orderState: state))
        let completedEvent = IBEvent.completedOrder(IBCompletedOrderEvent(contract: contract, order: order, orderState: state))

        // Protobuf (sv 228)
        let protoOpenBytes = try IBMessageCodec.encodeEventPayload(openEvent, serverVersion: .earlySession)
        let decodedProtoOpen = try IBMessageCodec.decodeEvent(fromFramePayload: protoOpenBytes, serverVersion: .earlySession)
        guard case .openOrder(let protoOpen) = decodedProtoOpen else {
            Issue.record("Expected openOrder event, got \(decodedProtoOpen)")
            return
        }
        #expect(protoOpen.order.cashQty == 5_000.50)

        let protoCompletedBytes = try IBMessageCodec.encodeEventPayload(completedEvent, serverVersion: .earlySession)
        let decodedProtoCompleted = try IBMessageCodec.decodeEvent(fromFramePayload: protoCompletedBytes, serverVersion: .earlySession)
        guard case .completedOrder(let protoComp) = decodedProtoCompleted else {
            Issue.record("Expected completedOrder event, got \(decodedProtoCompleted)")
            return
        }
        #expect(protoComp.order.cashQty == 5_000.50)

        // Classic NUL (sv 200, below Protobuf openOrder threshold 203)
        let classicVersion = IBServerVersion(rawValue: 200)
        let classicOpenBytes = try IBMessageCodec.encodeEventPayload(openEvent, serverVersion: classicVersion)
        let decodedClassicOpen = try IBMessageCodec.decodeEvent(fromFramePayload: classicOpenBytes, serverVersion: classicVersion)
        guard case .openOrder(let classicOpen) = decodedClassicOpen else {
            Issue.record("Expected classic openOrder, got \(decodedClassicOpen)")
            return
        }
        #expect(classicOpen.order.cashQty == 5_000.50)

        let classicCompletedBytes = try IBMessageCodec.encodeEventPayload(completedEvent, serverVersion: classicVersion)
        let decodedClassicCompleted = try IBMessageCodec.decodeEvent(fromFramePayload: classicCompletedBytes, serverVersion: classicVersion)
        guard case .completedOrder(let classicComp) = decodedClassicCompleted else {
            Issue.record("Expected classic completedOrder, got \(decodedClassicCompleted)")
            return
        }
        #expect(classicComp.order.cashQty == 5_000.50)

        // Sentinel DBL_MAX normalizes to nil; unset cashQty emits no tag 106.
        let unset = IBWireOrder(action: "BUY", totalQuantity: Decimal(10), orderType: "MKT", cashQty: Double.greatestFiniteMagnitude)
        #expect(unset.cashQty == nil)
        var writer = ProtoWriter()
        unset.encodeProto(into: &writer)
        var reader = ProtoReader(data: writer.data)
        let decodedUnset = try IBWireOrder.decodeProto(from: &reader)
        #expect(decodedUnset.cashQty == nil)
    }

    @Test("Out-of-scope and cash-quantity orders stay out of Orders, are named in Cancel All (EN & ZH), and leave after reqGlobalCancel")
    func outOfScopeAndCashQtyNamedAndCancelled() async throws {
        let rig = await BrokerRig(WireScenarioBuilder.paperDay())
        let esPerm = try #require(await rig.gateway.addUnshownOrder(
            orderId: 0, clientId: 0, conId: 551_601_561, symbol: "ES", localSymbol: "ESH7",
            secType: "FUT", currency: "USD", exchange: "CME", action: "BUY", totalQuantity: 1, limit: 6_050
        ))
        let fxPerm = try #require(await rig.gateway.addUnshownOrder(
            orderId: 12, clientId: 7, conId: 12_087_792, symbol: "EUR", localSymbol: "EUR.USD",
            secType: "CASH", currency: "USD", exchange: "IDEALPRO", action: "SELL", totalQuantity: 20_000, limit: 1.12
        ))
        let cashPerm = try #require(await rig.gateway.addUnshownOrder(
            orderId: 0, clientId: 0, conId: 265_598, symbol: "AAPL",
            secType: "STK", currency: "USD", exchange: "SMART", action: "BUY", totalQuantity: 0, cashQty: 5_000, orderType: "MKT"
        ))

        let (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        try await rig.until("shown and unshown orders loaded") {
            !store.liveOpenOrders.isEmpty && store.liveUnshownOpenOrders.count == 3
        }

        // Recorded by permId with symbol, kind, side, quantity/amount, and who placed it.
        let unshown = store.liveUnshownOpenOrders
        let es = try #require(unshown.first { $0.permId == Int(esPerm) })
        #expect(es.symbol == "ES" && es.contractKind == .future && es.side == .buy && es.totalQuantity == 1 && es.placedBy == .ibkrApp)
        let fx = try #require(unshown.first { $0.permId == Int(fxPerm) })
        #expect(fx.symbol == "EUR" && fx.currency == "USD" && fx.contractKind == .forex && fx.side == .sell && fx.totalQuantity == 20_000 && fx.placedBy == .apiClient(7))
        let cash = try #require(unshown.first { $0.permId == Int(cashPerm) })
        #expect(cash.symbol == "AAPL" && cash.contractKind == .stock && cash.side == .buy && cash.totalQuantity == nil && cash.cashQuantity == 5_000 && cash.placedBy == .ibkrApp)

        // Never shown as normal rows in Orders, and never acted on one by one.
        #expect(!store.liveOpenOrders.contains { $0.permId == Int(esPerm) || $0.permId == Int(fxPerm) || $0.permId == Int(cashPerm) })
        let ordersTab = await store.portfolioViewModel().ordersTab
        #expect(!ordersTab.workingRows.contains { $0.underlyingSymbol == "ES" || $0.underlyingSymbol == "EUR" || $0.underlyingSymbol == "EUR.USD" })
        #expect(!ordersTab.workingRows.contains { $0.orderId == "perm-\(cashPerm)" || $0.orderId == "perm-\(esPerm)" || $0.orderId == "perm-\(fxPerm)" })
        let acct = try #require(store.shownAccount)
        await #expect(throws: BrokerError.self) { try await rig.broker.cancelOrder(id: "perm-\(esPerm)", in: acct) }
        await #expect(throws: BrokerError.self) { _ = try await rig.broker.modifyOrder(id: "perm-\(cashPerm)", patch: BrokerOrderPatch(quantity: 1), in: acct) }

        // English confirmation names all three on a line of its own.
        #expect(store.askCancelAllOrders())
        let enAlert = try #require(store.overlays.confirmationAlert)
        #expect(enAlert.message.contains(
            "Also cancels 3 orders that Keel does not show: ES futures buy 1, EUR.USD sell 20,000, AAPL buy $5,000."
        ), "\(enAlert.message)")
        await store.answerConfirmationAlert(id: enAlert.id, buttonIndex: 0)

        // Simplified Chinese confirmation names all three in Chinese.
        try await store.setLanguage(.simplifiedChinese)
        #expect(store.askCancelAllOrders())
        let zhAlert = try #require(store.overlays.confirmationAlert)
        // "Also cancels 3 orders that Keel does not show: ES futures buy 1, EUR.USD sell 20,000, AAPL buy $5,000."
        let expectedZh = "\u{540C}\u{65F6}\u{4F1A}\u{64A4}\u{9500} 3 \u{7B14} Keel \u{672A}\u{663E}\u{793A}\u{7684}\u{8BA2}\u{5355}\u{FF1A}ES \u{671F}\u{8D27} \u{4E70}\u{5165} 1\u{3001}EUR.USD \u{5356}\u{51FA} 20,000\u{3001}AAPL \u{4E70}\u{5165} $5,000\u{3002}"
        #expect(zhAlert.message.contains(expectedZh), "\(zhAlert.message)")

        // Confirming Cancel All sends reqGlobalCancel, cancels them, and clears the unshown record.
        await store.answerConfirmationAlert(id: zhAlert.id, buttonIndex: 1)
        try await rig.until("reqGlobalCancel sent and all orders cleared") {
            let sentGlobal = await !rig.gateway.requests(named: "GlobalCancelRequest").isEmpty
            return sentGlobal && store.liveOpenOrders.isEmpty && store.liveUnshownOpenOrders.isEmpty
        }
        #expect(await rig.broker.unshownOpenOrders(of: acct).isEmpty)
        #expect(!store.liveCompletedOrders.contains { $0.order.permId == Int(esPerm) || $0.order.permId == Int(fxPerm) || $0.order.permId == Int(cashPerm) })

        await store.shutdown()
        await rig.end()
    }

    @Test("Without unshown orders the Cancel All alert stays unchanged; arriving or disappearing unshown orders make it ask again")
    func alertAsksAgainOnUnshownAppearAndDisappear() async throws {
        let rig = await BrokerRig(WireScenarioBuilder.paperDay())
        let (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        try await rig.until("shown orders loaded") { !store.liveOpenOrders.isEmpty }
        #expect(store.liveUnshownOpenOrders.isEmpty)

        // When there are no unshown orders, the alert stays exactly as before.
        #expect(store.askCancelAllOrders())
        let first = try #require(store.overlays.confirmationAlert)
        let baseline = CancelOrderAlerts.all(
            count: store.ordersOfCancelAll.count,
            orders: store.namesOfOrders(store.ordersOfCancelAll),
            localizer: store.localizer
        )
        #expect(first.title == baseline.title && first.message == baseline.message)

        // While the alert is open, an out-of-scope order arrives on the gateway.
        let esPerm = try #require(await rig.gateway.addUnshownOrder(
            orderId: 0, clientId: 0, conId: 551_601_561, symbol: "ES",
            secType: "FUT", currency: "USD", exchange: "CME", action: "BUY", totalQuantity: 1, limit: 6_050
        ))
        try await rig.until("ES unshown order reached store") { store.liveUnshownOpenOrders.count == 1 }

        // First confirm cancels nothing and re-opens the alert naming the newly arrived unshown order.
        await store.answerConfirmationAlert(id: first.id, buttonIndex: 1)
        #expect(await rig.gateway.requests(named: "GlobalCancelRequest").isEmpty)
        let second = try #require(store.overlays.confirmationAlert)
        #expect(second.id != first.id && second.kind == .cancelAllOrders)
        #expect(second.message.contains("Since you opened this question, one order has been added: ES futures buy 1."), "\(second.message)")
        #expect(second.message.contains("Also cancels 1 order that Keel does not show: ES futures buy 1."), "\(second.message)")

        // While the second alert is open, a cash-quantity order also arrives.
        _ = try #require(await rig.gateway.addUnshownOrder(
            orderId: 0, clientId: 0, conId: 265_598, symbol: "AAPL",
            secType: "STK", currency: "USD", exchange: "SMART", action: "BUY", totalQuantity: 0, cashQty: 2_500, orderType: "MKT"
        ))
        try await rig.until("second unshown order reached store") { store.liveUnshownOpenOrders.count == 2 }

        await store.answerConfirmationAlert(id: second.id, buttonIndex: 1)
        #expect(await rig.gateway.requests(named: "GlobalCancelRequest").isEmpty)
        let third = try #require(store.overlays.confirmationAlert)
        #expect(third.id != second.id)
        #expect(third.message.contains("Also cancels 2 orders that Keel does not show: ES futures buy 1, AAPL buy $2,500."), "\(third.message)")

        // Now ES disappears (cancelled outside Keel) while the alert is open -> asks again!
        await rig.gateway.cancelFromOutside(permId: esPerm)
        try await rig.until("ES unshown order left store") { store.liveUnshownOpenOrders.count == 1 }

        await store.answerConfirmationAlert(id: third.id, buttonIndex: 1)
        #expect(await rig.gateway.requests(named: "GlobalCancelRequest").isEmpty)
        let fourth = try #require(store.overlays.confirmationAlert)
        #expect(fourth.id != third.id)
        #expect(fourth.message.contains("Since you opened this question, the orders that Keel does not show have changed."), "\(fourth.message)")
        #expect(fourth.message.contains("Also cancels 1 order that Keel does not show: AAPL buy $2,500."), "\(fourth.message)")
        #expect(!fourth.message.contains("ES futures"))

        // Confirming with no further changes sends reqGlobalCancel and clears everything.
        await store.answerConfirmationAlert(id: fourth.id, buttonIndex: 1)
        try await rig.until("global cancel completed") {
            let sentGlobal = await !rig.gateway.requests(named: "GlobalCancelRequest").isEmpty
            return sentGlobal && store.liveOpenOrders.isEmpty && store.liveUnshownOpenOrders.isEmpty
        }

        await store.shutdown()
        await rig.end()
    }

    @Test("Unshown open orders are separated by account across multi-account logins and account switches")
    func accountSeparation() async throws {
        let first: AccountNumber = "DU0000000"
        let second: AccountNumber = "DU7654321"
        var scenario = WireScenarioBuilder.paperDay()
        scenario.cashAccounts = [(second.text, 25_000)]

        let rig = await BrokerRig(scenario)
        _ = try #require(await rig.gateway.addUnshownOrder(
            account: first.text, conId: 551_601_561, symbol: "ES", secType: "FUT", currency: "USD",
            exchange: "CME", action: "BUY", totalQuantity: 1, limit: 6_050
        ))
        _ = try #require(await rig.gateway.addUnshownOrder(
            account: second.text, conId: 12_087_792, symbol: "EUR", localSymbol: "EUR.USD", secType: "CASH", currency: "USD",
            exchange: "IDEALPRO", action: "SELL", totalQuantity: 20_000, limit: 1.12
        ))
        _ = try #require(await rig.gateway.addUnshownOrder(
            account: second.text, conId: 479_624_278, symbol: "BTC", secType: "CRYPTO", currency: "USD",
            exchange: "PAXOS", action: "BUY", totalQuantity: 0, cashQty: 1_000, orderType: "MKT"
        ))

        let (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        try await rig.until("first account loaded with its own unshown order only") {
            store.shownAccount == first && store.liveUnshownOpenOrders.count == 1
        }

        // First account sees ONLY ES, never second account's EUR.USD or BTC.
        #expect(store.liveUnshownOpenOrders.map(\.symbol) == ["ES"])
        #expect(await rig.broker.unshownOpenOrders(of: first).map(\.symbol) == ["ES"])
        #expect(await rig.broker.unshownOpenOrders(of: second).isEmpty)

        // Multi-account login cancels only Keel's own shown orders (never reqGlobalCancel), so Cancel All does not claim to cancel ES.
        #expect(store.accountDesk.login.count == 2)
        #expect(store.askCancelAllOrders())
        let multiAlert = try #require(store.overlays.confirmationAlert)
        #expect(!multiAlert.message.contains("ES futures"), "\(multiAlert.message)")
        await store.answerConfirmationAlert(id: multiAlert.id, buttonIndex: 0)

        // Switch to second account: first account's unshown order leaves; only second account's orders appear.
        await store.changeAccount(to: second)
        try await rig.until("second account loaded with its own unshown orders only") {
            store.shownAccount == second && store.liveUnshownOpenOrders.count == 2
        }
        #expect(Set(store.liveUnshownOpenOrders.map(\.symbol)) == ["EUR", "BTC"])
        #expect(store.liveUnshownOpenOrders.allSatisfy { $0.accountId == second })
        #expect(await rig.broker.unshownOpenOrders(of: first).isEmpty)

        await store.shutdown()
        await rig.end()
    }

    @Test("IBOrderRegistry keeps unshown orders current across openOrder, orderStatus, openOrdersEnd sweep, and completedOrder")
    func registryLifecycle() throws {
        var registry = IBOrderRegistry(accountId: "DU0000000")
        let book = IBContractBook()
        let now = Date(timeIntervalSince1970: 1_797_600_000)

        let bondContract = IBWireContract(conId: 111, symbol: "US-T", secType: "BOND", exchange: "SMART", currency: "USD")
        let bondOrder = IBWireOrder(clientId: 0, orderId: 0, permId: 7_001, action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: 99.5, account: "DU0000000")
        let foreignStkContract = IBWireContract(conId: 222, symbol: "SAP", secType: "STK", exchange: "IBIS", currency: "EUR")
        let foreignStkOrder = IBWireOrder(clientId: 5, orderId: 44, permId: 7_002, action: "SELL", totalQuantity: 15, orderType: "LMT", lmtPrice: 240, account: "DU0000000")
        let otherAccountOrder = IBWireOrder(clientId: 0, orderId: 0, permId: 7_003, action: "BUY", totalQuantity: 1, orderType: "MKT", account: "DU7654321")

        let evBond = IBOpenOrderEvent(orderId: 0, contract: bondContract, order: bondOrder, orderState: IBWireOrderState(status: "PreSubmitted"))
        let evForeign = IBOpenOrderEvent(orderId: 44, contract: foreignStkContract, order: foreignStkOrder, orderState: IBWireOrderState(status: "Submitted"))
        let evOtherAcct = IBOpenOrderEvent(orderId: 0, contract: bondContract, order: otherAccountOrder, orderState: IBWireOrderState(status: "Submitted"))

        _ = registry.apply(evBond, ownClientId: 0, at: now, book: book)
        _ = registry.apply(evForeign, ownClientId: 0, at: now, book: book)
        _ = registry.apply(evOtherAcct, ownClientId: 0, at: now, book: book)

        #expect(registry.open.isEmpty && registry.finished.isEmpty && registry.contracts.isEmpty)
        #expect(registry.unshownOpen.map(\.permId) == [7_001, 7_002])
        #expect(CancelOrderAlerts.unshownLabel(for: registry.unshownOpen[0], localizer: .english) == "US-T bond buy 10")
        #expect(CancelOrderAlerts.unshownLabel(for: registry.unshownOpen[1], localizer: .english) == "SAP EUR sell 15")

        // orderStatus updates status and removes on terminal Cancelled (including lookup by clientId+orderId when permId is nil).
        _ = registry.apply(
            IBOrderStatusEvent(orderId: 0, status: "PendingCancel", filled: 0, remaining: 10, permId: 7_001, clientId: 0),
            ownClientId: 0, at: now, book: book
        )
        #expect(registry.unshownOpen.first { $0.permId == 7_001 }?.status == .pendingCancel)

        _ = registry.apply(
            IBOrderStatusEvent(orderId: 44, status: "Cancelled", filled: 0, remaining: 0, permId: nil, clientId: 5),
            ownClientId: 0, at: now, book: book
        )
        #expect(registry.unshownOpen.map(\.permId) == [7_001])

        // openOrdersEnd sweep: missing once flags isMissing and keeps it; missing twice removes it cleanly.
        let firstSweep = registry.sweep(listed: [], ownClientId: 0, at: now, book: book)
        #expect(firstSweep.isMissing && firstSweep.gone.isEmpty)
        #expect(registry.unshownOpen.map(\.permId) == [7_001])

        let secondSweep = registry.sweep(listed: [], ownClientId: 0, at: now, book: book)
        #expect(secondSweep.isMissing && secondSweep.gone.isEmpty)
        #expect(registry.unshownOpen.isEmpty)

        // completedOrder removes an unshown order immediately without adding it to finished.
        _ = registry.apply(evBond, ownClientId: 0, at: now, book: book)
        #expect(registry.unshownOpen.map(\.permId) == [7_001])
        _ = registry.apply(
            IBCompletedOrderEvent(contract: bondContract, order: bondOrder, orderState: IBWireOrderState(status: "Cancelled")),
            at: now, book: book
        )
        #expect(registry.unshownOpen.isEmpty && registry.finished.isEmpty)
    }
}
