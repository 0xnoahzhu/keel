import Foundation
import Testing
import KeelDomain
@testable import KeelIB
import KeelTestSupport
import KeelWire

/// The translation between Keel's orders and accounts and IB's, without a connection.
@Suite("T20: Keel's words and IB's")
struct IBMapperTests {
    private static let now = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 700)
    private static let apple = try! Contract.stock("AAPL", conId: 265_598)

    private static func wire(_ request: BrokerOrderRequest) throws -> IBWireOrder {
        try IBOrderMapper.wireOrder(for: request, account: "DU0000000", now: now)
    }

    private static func read(_ order: IBWireOrder, _ contract: IBWireContract = IBContractMapper.wire(apple)) throws -> Order {
        try IBOrderMapper.order(
            from: order, contract: contract,
            context: IBOrderMapper.Context(id: "order-1", accountId: "DU0000000", orderId: 1, clientId: 0, status: .submitted), book: IBContractBook()
        )
    }

    // MARK: - Times

    @Test("IB's times: with a zone, in UTC, as a date, and in Eastern summer and winter")
    func times() throws {
        let noon = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 720)
        #expect(IBTimeText.moment("20261222 12:00:00 US/Eastern") == noon)
        #expect(IBTimeText.moment("20261222 12:00:00 America/New_York") == noon)
        #expect(IBTimeText.moment("20261222-17:00:00") == noon)
        #expect(IBTimeText.moment("nonsense") == nil && IBTimeText.moment("") == nil)
        #expect(IBTimeText.eastern(noon) == "20261222 12:00:00 US/Eastern")
        let summer = TradeDate(year: 2026, month: 7, day: 1).easternDate(minuteOfDay: 600)
        #expect(IBTimeText.moment(IBTimeText.eastern(summer)) == summer)
        #expect(IBTimeText.minuteOfDay(typed: "11:45 PM") == 1_425 && IBTimeText.minuteOfDay(typed: "12:05 AM") == 5)
        #expect(IBBroker.newsMoment("2026-12-22 08:20:41.0") == IBTimeText.moment("20261222-08:20:41"))
    }

    @Test("A75: an evening time typed by day goes out as tonight, as the order window says it")
    func typedEvening() throws {
        let wednesday = TradeDate(year: 2026, month: 12, day: 9)
        let now = wednesday.easternDate(minuteOfDay: 840)
        for (typed, minute) in [("9:30 PM", 1_290), ("8:30 PM", 1_230), ("3:00 PM", 900)] {
            let request = BrokerOrderRequest(
                contract: Self.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 200, tif: .gtc, goodAfterTime: typed
            )
            let order = try IBOrderMapper.wireOrder(for: request, account: "DU0000000", now: now)
            #expect(order.goodAfterTime == IBTimeText.eastern(wednesday.easternDate(minuteOfDay: minute)))
            #expect(IBTimeText.moment(typed: typed, now: now) == TypedTime.moment(of: typed, now: now))
        }
        #expect(IBTimeText.moment(typed: "20261222 12:00:00 US/Eastern", now: now) == IBTimeText.moment("20261222 12:00:00 US/Eastern"))
    }

    // MARK: - Hours

    @Test("A75: an index with hours in Central time is open from 9:30 to 16:00 in New York")
    func hoursOfAnotherZone() throws {
        var wire = IBWireContract()
        wire.conId = 416_904
        wire.symbol = "SPX"
        wire.secType = "IND"
        wire.exchange = "CBOE"
        wire.currency = "USD"
        var details = IBWireContractDetails()
        details.timeZoneId = "US/Central"
        details.tradingHours = "20261222:0830-20261222:1500"
        details.liquidHours = "20261222:0830-20261222:1500"
        let index = try IBContractMapper.contract(from: wire, details: details)
        #expect(index.liquidHours == "20261222:0930-20261222:1600")
        let day = TradeDate(year: 2026, month: 12, day: 22)
        let hours = index.sessionSchedule()
        #expect(hours.session(at: day.easternDate(minuteOfDay: 569)) == .closed)
        #expect(hours.session(at: day.easternDate(minuteOfDay: 570)) == .regular)
        #expect(hours.session(at: day.easternDate(minuteOfDay: 959)) == .regular)
        #expect(hours.session(at: day.easternDate(minuteOfDay: 961)) == .closed)
    }

    @Test("Hours: a flag for the hours before and after the day, one for 24/7, and the exchange EARLY for the hours another program chose")
    func hours() throws {
        for (hours, outside, early, exchange) in [
            (TradingHoursChoice.regular, false, false, "SMART"), (.extended, true, false, "SMART"), (.always, false, true, "SMART"), (.earlyVenueOnly, false, false, "EARLY")
        ] as [(TradingHoursChoice, Bool, Bool, String)] {
            let request = BrokerOrderRequest(
                contract: Self.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 200, tradingHours: hours
            )
            #expect(try IBOrderMapper.wireContract(for: request).exchange == exchange, "\(hours)")
            let order = try Self.wire(request)
            #expect((order.outsideRth ?? false) == outside && (order.includeEarly ?? false) == early, "\(hours)")
        }
    }

    @Test("Good till date: the close of the day with its hours, a half day's own close; a date that is over is none")
    func goodTillDate() {
        func stamp(_ day: String, _ hours: TradingHoursChoice) -> String? {
            IBOrderMapper.goodTillStamp(day, hours: hours, contract: Self.apple, now: Self.now)
        }
        #expect(stamp("20261230", .regular) == "20261230 16:00:00 US/Eastern")
        #expect(stamp("20261230", .extended) == "20261230 20:00:00 US/Eastern")
        #expect(stamp("20261224", .regular) == "20261224 13:00:00 US/Eastern")
        #expect(stamp("20261201", .regular) == nil && stamp("soon", .regular) == nil)
    }

    // MARK: - Orders

    @Test("IB fills in prices a type does not use: they are not read, and not sent back with a change")
    func pricesOfTheType() throws {
        var order = IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: 200, tif: "GTC")
        (order.auxPrice, order.trailStopPrice) = (0, 201)
        let read = try Self.read(order)
        #expect(read.limitPrice == 200 && read.auxPrice == nil && read.trailStopPrice == nil && read.tif == .gtc)
        let changed = try IBOrderMapper.applying(BrokerOrderPatch(limitPrice: 199), to: order, of: read, contract: Self.apple, now: Self.now)
        #expect(changed.lmtPrice == 199 && changed.trailStopPrice == nil && changed.totalQuantity == 10)
        #expect(throws: BrokerError.self, "Nothing to change.") {
            _ = try IBOrderMapper.applying(BrokerOrderPatch(), to: order, of: read, contract: Self.apple, now: Self.now)
        }
    }

    @Test("Conditions go there and come back; a kind without a name is left out and counted as one Keel does not show")
    func conditions() throws {
        let specs = [
            OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", conId: 756_733, exchange: "SMART", threshold: 600),
            OrderConditionSpec(kind: .percent, operator: .below, symbol: "QQQ", conId: 320_227_571, exchange: "SMART", threshold: -2, conjunctionIsAnd: false),
            OrderConditionSpec(kind: .volume, operator: .above, symbol: "AAPL", conId: 265_598, exchange: "SMART", threshold: 1_000_000),
            OrderConditionSpec(kind: .margin, operator: .below, threshold: 30),
            OrderConditionSpec(kind: .time, operator: .above, timeString: "3:30 PM")
        ]
        let request = BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 200, conditions: specs)
        var order = try Self.wire(request)
        #expect(order.conditions.map(\.type) == [.price, .percentChange, .volume, .margin, .time])
        #expect(order.conditions[4].time == "20261222 15:30:00 US/Eastern")
        let read = try Self.read(order)
        #expect(read.conditions.map(\.kind) == specs.map(\.kind) && !read.hasUnshownCondition)
        #expect(read.conditions.dropLast().map(\.threshold) == specs.dropLast().map(\.threshold) && read.conditions[1].conjunctionIsAnd == false)

        order.conditions.append(IBWireOrderCondition(type: .unknown(99), isConjunctionConnection: true))
        let strange = try Self.read(order)
        #expect(strange.conditions.count == 5 && strange.hasUnshownCondition)
    }

    @Test("A condition whose number or time did not come is counted as one Keel does not show, not told as zero")
    func conditionsWithoutANumber() throws {
        let request = BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 200)
        for condition in [
            IBWireOrderCondition(type: .volume, isConjunctionConnection: true, isMore: true),
            IBWireOrderCondition(type: .time, isConjunctionConnection: true, isMore: true)
        ] {
            var order = try Self.wire(request)
            order.conditions = [condition]
            let read = try Self.read(order)
            #expect(read.conditions.isEmpty && read.hasUnshownCondition, "\(condition)")
        }
    }

    @Test("A combination sold for a credit goes out with its legs turned round, one bought goes out as it is, and both come back", arguments: [OrderSide.sell, .buy])
    func combinations(_ side: OrderSide) throws {
        let legs = [
            try ComboOrderLeg(conId: 11, ratio: 1, side: side), try ComboOrderLeg(conId: 12, ratio: 1, side: side.opposite)
        ]
        let request = BrokerOrderRequest(contract: Self.apple, comboLegs: legs, side: side, orderType: "LMT", quantity: 1, limitPrice: 2.5)
        let contract = try IBOrderMapper.wireContract(for: request)
        // A sold combination trades its legs the other way round: IB buys "the combination" with the legs as they stand.
        #expect(contract.secType == "BAG" && contract.comboLegs.map(\.action) == ["BUY", "SELL"])
        #expect(try Self.wire(request).lmtPrice == 2.5 && Self.wire(request).action == side.rawValue)
        #expect(IBOrderMapper.legs(of: contract, side: side, book: IBContractBook()).map(\.side) == legs.map(\.side))
        #expect(throws: (any Error).self, "A leg without IB's number would be sent as 0.") {
            let unknown = [try ComboOrderLeg(conId: 0, ratio: 1, side: .buy), legs[1]]
            _ = try IBOrderMapper.wireContract(for: BrokerOrderRequest(
                contract: Self.apple, comboLegs: unknown, side: side, orderType: "LMT", quantity: 1, limitPrice: 2.5
            ))
        }
    }

    @Test("Stop and target take the hours of the entry, hang in one group and trade the other way")
    func children() {
        let request = BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 3, limitPrice: 200, tradingHours: .extended,
            bracket: BrokerBracketAttachment(stopPrice: 190, stopLimitPrice: 189, targetPrice: 220)
        )
        let children = IBOrderMapper.wireChildren(of: request, account: "DU0000000", parentId: 7)
        #expect(children.map(\.orderType) == ["STP LMT", "LMT"] && children.allSatisfy { $0.action == "SELL" && $0.parentId == 7 && $0.ocaType == 3 })
        #expect(children.allSatisfy { $0.outsideRth == true && $0.totalQuantity == 3 && $0.tif == "GTC" })
        #expect(children[0].auxPrice == 190 && children[0].lmtPrice == 189 && children[1].lmtPrice == 220)
    }

    // MARK: - The registry

    private static func event(
        _ permId: Int64, orderId: Int32 = 5, clientId: Int32 = 0, status: String = "Submitted", limit: Double = 200, group: String? = nil
    ) -> IBOpenOrderEvent {
        var order = IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: limit, tif: "DAY")
        (order.permId, order.orderId, order.clientId, order.ocaGroup) = (permId, orderId, clientId, group)
        var state = IBWireOrderState()
        state.status = status
        return IBOpenOrderEvent(orderId: orderId, contract: IBContractMapper.wire(apple), order: order, orderState: state)
    }

    @Test("An order keeps its name from the moment it was sent; the same numbers with another permId are another order")
    func names() throws {
        var registry = IBOrderRegistry(accountId: "DU0000000")
        let book = IBContractBook()
        let sent = try registry.register(
            orderId: 5, clientId: 0, contract: IBContractMapper.wire(Self.apple),
            wire: IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: 200, tif: "DAY"), book: book
        )
        guard case .updated(let answered) = registry.apply(Self.event(900), ownClientId: 0, at: Self.now, book: book) else {
            Issue.record("No change"); return
        }
        #expect(answered.id == sent.id && answered.permId == 900 && registry.open.count == 1)
        // After its nightly restart a Gateway can give the number out again.
        _ = registry.apply(Self.event(901), ownClientId: 0, at: Self.now, book: book)
        #expect(registry.open.count == 2 && Set(registry.open.map(\.id)).count == 2)
        // An order of the phone has the number 0, and there can be many.
        _ = registry.apply(Self.event(902, orderId: 0), ownClientId: 0, at: Self.now, book: book)
        _ = registry.apply(Self.event(903, orderId: 0), ownClientId: 0, at: Self.now, book: book)
        #expect(registry.open.count == 4)
    }

    @Test("An order that is missing from the lists is gone after the second time, not the first; one not answered yet is waited for")
    func sweeps() throws {
        var registry = IBOrderRegistry(accountId: "DU0000000")
        let book = IBContractBook()
        _ = registry.apply(Self.event(900), ownClientId: 0, at: Self.now, book: book)
        _ = try registry.register(
            orderId: 6, clientId: 0, contract: IBContractMapper.wire(Self.apple),
            wire: IBWireOrder(action: "BUY", totalQuantity: 1, orderType: "MKT", tif: "DAY"), book: book
        )
        #expect(registry.sweep(listed: [Self.event(900)], ownClientId: 0, at: Self.now, book: book).isMissing == false)
        let first = registry.sweep(listed: [], ownClientId: 0, at: Self.now, book: book)
        #expect(first.isMissing && first.gone.isEmpty && registry.open.count == 2)
        let second = registry.sweep(listed: [], ownClientId: 0, at: Self.now, book: book)
        #expect(second.gone.map(\.outcome) == [.cancelled] && registry.open.count == 1)
        #expect(second.gone.first?.isEndedUnseen == true && second.gone.first?.statusText == CompletedOrder.endedUnseenText)
        #expect(second.gone.first?.displayStatusText == "Cancelled")
        registry.doubtUnanswered(book: book)
        _ = registry.sweep(listed: [], ownClientId: 0, at: Self.now, book: book)
        #expect(registry.sweep(listed: [], ownClientId: 0, at: Self.now, book: book).gone.first?.statusText.contains("does not know") == true)
    }

    @Test("A220 5a: an order missing from both lists twice is marked endedUnseen, distinct from an explicit cancel by IBKR")
    func endedUnseenDistinctFromExplicitCancel() throws {
        var registry = IBOrderRegistry(accountId: "DU0000000")
        let book = IBContractBook()
        _ = registry.apply(Self.event(900, orderId: 5), ownClientId: 0, at: Self.now, book: book)
        _ = registry.apply(Self.event(901, orderId: 6), ownClientId: 0, at: Self.now, book: book)

        // Explicit cancel via orderStatus keeps "Cancelled" (not endedUnseen).
        let explicitStatus = IBOrderStatusEvent(
            orderId: 6, status: "Cancelled", filled: 0, remaining: 10, avgFillPrice: 0,
            permId: 901, parentId: 0, lastFillPrice: 0, clientId: 0, whyHeld: nil, mktCapPrice: nil
        )
        guard case .finished(let explicit) = registry.apply(explicitStatus, ownClientId: 0, at: Self.now, book: book) else {
            Issue.record("Expected explicit cancel to finish order 901"); return
        }
        #expect(!explicit.isEndedUnseen && explicit.statusText == "Cancelled" && explicit.displayStatusText == "Cancelled")

        // Missing from open orders twice without any completedOrder entry marks endedUnseen.
        let first = registry.sweep(listed: [], ownClientId: 0, at: Self.now, book: book)
        #expect(first.isMissing && first.gone.isEmpty)
        let second = registry.sweep(listed: [], ownClientId: 0, at: Self.now, book: book)
        let unseen = try #require(second.gone.first)
        #expect(unseen.outcome == .cancelled && unseen.isEndedUnseen && unseen.statusText == CompletedOrder.endedUnseenText)
        #expect(unseen.displayStatusText == "Cancelled")
    }

    @Test("A240 P1/P2/P3: sweep and finalizeMissing settle full fills as filled, partial fills as unseen with true quantity, and reconcile late fills")
    func sweepAndReconcileWithFillsA240() throws {
        var registry = IBOrderRegistry(accountId: "DU0000000")
        let book = IBContractBook()
        _ = registry.apply(Self.event(910, orderId: 10), ownClientId: 7, at: Self.now, book: book)
        _ = registry.apply(Self.event(911, orderId: 11), ownClientId: 7, at: Self.now, book: book)
        _ = registry.apply(Self.event(912, orderId: 0), ownClientId: 0, at: Self.now, book: book)

        // Deferred sweep (`endMissing: false`): missing twice records `missingTwiceAt` without finishing until `finalizeMissing`.
        _ = registry.sweep(listed: [], ownClientId: 7, at: Self.now, book: book, endMissing: false)
        let secondAt = Self.now.addingTimeInterval(2.5)
        _ = registry.sweep(listed: [], ownClientId: 7, at: secondAt, book: book, endMissing: false)
        #expect(registry.open.count == 3)
        #expect(registry.earliestMissingTwice(excluding: [], keepUnansweredInDoubt: true) == secondAt)

        // Before 10 s cutoff: nothing finalized yet.
        let early = registry.finalizeMissing(
            dueBefore: secondAt.addingTimeInterval(-1), excluding: [], keepUnansweredInDoubt: true, at: secondAt.addingTimeInterval(5), book: book
        ) { _ in nil }
        #expect(early.isEmpty && registry.open.count == 3)

        // At cutoff: 910 has full fill (10 @ 220.5), 911 has partial fill (4 @ 219.0), 912 has none.
        let doneAt = secondAt.addingTimeInterval(10)
        let gone = registry.finalizeMissing(
            dueBefore: secondAt, excluding: [], keepUnansweredInDoubt: true, at: doneAt, book: book
        ) { entry in
            switch entry.permId {
            case 910: IBOrderRegistry.FillSummary(filled: 10, averagePrice: 220.5, latestAt: secondAt)
            case 911: IBOrderRegistry.FillSummary(filled: 4, averagePrice: 219.0, latestAt: secondAt)
            default: nil
            }
        }
        #expect(gone.count == 3 && registry.open.isEmpty)
        let filled = try #require(registry["perm-910"]?.finished)
        #expect(filled.outcome == .filled && !filled.isEndedUnseen && filled.order.filledQuantity == 10 && filled.order.averageFillPrice == 220.5)
        #expect(filled.statusText == "Filled Size: 10")
        let partial = try #require(registry["perm-911"]?.finished)
        #expect(partial.outcome == .cancelled && partial.isEndedUnseen && partial.order.filledQuantity == 4 && partial.order.averageFillPrice == 219.0)
        let none = try #require(registry["perm-912"]?.finished)
        #expect(none.outcome == .cancelled && none.isEndedUnseen && none.order.filledQuantity == 0)

        // Late fill arrives for 912 (by permId, since orderId == 0): upgrades cleanly to `.filled`.
        let upgraded = registry.reconcileFills(
            permId: 912, clientId: 0, orderId: 0,
            summary: IBOrderRegistry.FillSummary(filled: 10, averagePrice: 221.25, latestAt: doneAt.addingTimeInterval(5)),
            at: doneAt.addingTimeInterval(5), book: book
        )
        #expect(upgraded)
        let upgradedFinished = try #require(registry["perm-912"]?.finished)
        #expect(upgradedFinished.outcome == .filled && !upgradedFinished.isEndedUnseen)
        #expect(upgradedFinished.order.filledQuantity == 10 && upgradedFinished.order.averageFillPrice == 221.25)
        #expect(upgradedFinished.statusText == "Filled Size: 10")

        // Fallback matching by `(clientId, orderId)` when `permId` is nil (e.g. unacknowledged order that only received fills).
        _ = try registry.register(
            orderId: 55, clientId: 7, contract: IBContractMapper.wire(Self.apple),
            wire: IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: 200, tif: "DAY"), book: book
        )
        registry.doubtUnanswered([55], book: book)
        let byClientOrder = registry.entry(permId: nil, clientId: 7, orderId: 55)
        #expect(byClientOrder?.id == "order-55")
    }

    @Test("A242 P1/P2: sweep ends wholly filled orders on first missing list while partial fills wait, and knownEndAt tracks IBKR terminal messages")
    func firstSweepFilledAndKnownEndAtA242() throws {
        var registry = IBOrderRegistry(accountId: "DU0000000")
        let book = IBContractBook()
        _ = registry.apply(Self.event(920, orderId: 815), ownClientId: 1, at: Self.now, book: book)
        _ = registry.apply(Self.event(921, orderId: 816), ownClientId: 1, at: Self.now, book: book)
        _ = registry.apply(Self.event(922, orderId: 817), ownClientId: 1, at: Self.now, book: book)

        // First missing sweep: 920 is wholly covered by fills (10/10), 921 is partly filled (4/10), 922 is excluded (in doubt).
        let first = registry.sweep(
            listed: [], ownClientId: 1, at: Self.now, book: book,
            fills: { entry in
                switch entry.permId {
                case 920: IBOrderRegistry.FillSummary(filled: 10, averagePrice: 210.0, latestAt: Self.now)
                case 921: IBOrderRegistry.FillSummary(filled: 4, averagePrice: 209.0, latestAt: Self.now)
                case 922: IBOrderRegistry.FillSummary(filled: 10, averagePrice: 208.0, latestAt: Self.now)
                default: nil
                }
            },
            excluding: ["perm-922"],
            endMissing: false
        )
        #expect(first.isMissing)
        #expect(first.gone.map(\.id) == ["perm-920"])
        #expect(first.gone.first?.outcome == .filled && first.gone.first?.isEndedUnseen == false)
        #expect(registry["perm-920"]?.knownEndAt == nil)
        #expect(registry.open.map(\.id) == ["perm-921", "perm-922"])

        // When 921 receives its remaining fills after already missing once, finalizeFilledMissing settles it without a second sweep.
        let laterFilled = registry.finalizeFilledMissing(excluding: ["perm-922"], at: Self.now.addingTimeInterval(1), book: book) { entry in
            entry.permId == 921 ? IBOrderRegistry.FillSummary(filled: 10, averagePrice: 209.5, latestAt: Self.now.addingTimeInterval(1)) : nil
        }
        #expect(laterFilled.map(\.id) == ["perm-921"] && laterFilled.first?.outcome == .filled)
        #expect(registry.open.map(\.id) == ["perm-922"])

        // Explicit orderStatus Cancelled sets knownEndAt; 202 note updates statusText before publish; clearKnownEnd clears up to startedAt.
        let cancelTime = Self.now.addingTimeInterval(2)
        let cancelStatus = IBOrderStatusEvent(
            orderId: 817, status: "Cancelled", filled: 0, remaining: 10, avgFillPrice: 0,
            permId: 922, parentId: 0, lastFillPrice: 0, clientId: 1, whyHeld: nil, mktCapPrice: nil
        )
        guard case .finished = registry.apply(cancelStatus, ownClientId: 1, at: cancelTime, book: book) else {
            Issue.record("Expected explicit cancel to finish perm-922"); return
        }
        #expect(registry["perm-922"]?.knownEndAt == cancelTime)
        registry.note(cancellation: "Canceled by system", on: "perm-922")
        #expect(registry["perm-922"]?.finished?.statusText == "Canceled by system")
        registry.clearKnownEnd(atOrBefore: cancelTime.addingTimeInterval(-0.5))
        #expect(registry["perm-922"]?.knownEndAt == cancelTime)
        registry.clearKnownEnd(atOrBefore: cancelTime)
        #expect(registry["perm-922"]?.knownEndAt == nil)
    }

    @Test("A preview answers like an order and is none")
    func previewsAreNoOrders() {
        var registry = IBOrderRegistry(accountId: "DU0000000")
        let preview = Self.event(900)
        var order = preview.order
        order.whatIf = true
        _ = registry.apply(
            IBOpenOrderEvent(orderId: 5, contract: preview.contract, order: order, orderState: preview.orderState), ownClientId: 0, at: Self.now,
            book: IBContractBook()
        )
        #expect(registry.open.isEmpty)
    }

    // MARK: - Ids of fills

    @Test("A corrected fill has the same name and a higher last part")
    func fillNames() {
        #expect(IBBroker.fillKey("0000e0d5.67a1b2c3.01.01") == ("0000e0d5.67a1b2c3.01", 1))
        #expect(IBBroker.fillKey("0000e0d5.67a1b2c3.01.02") == ("0000e0d5.67a1b2c3.01", 2))
    }

    @Test("An article without its HTML")
    func paragraphs() {
        let raw = "<html><style>p { color: red }</style><p>Apple &amp; others<br>rose.</p><p> </p><div>Last <b>line</b></div></html>"
        #expect(IBBroker.paragraphs(raw) == ["Apple & others", "rose.", "Last line"])
    }

    // MARK: - Histories

    @Test("The duration of a history request holds what the query wants, and the shortest bars stay inside IB's limit")
    func durations() {
        let schedule = SessionSchedule.usEquities
        func plan(_ query: BarQuery, _ interval: BarInterval, _ extended: Bool = false) -> IBBroker.HistoryPlan {
            IBBroker.plan(query, interval: interval, extendedHours: extended, schedule: schedule, now: Self.now)
        }
        let today = TradeDate(year: 2026, month: 12, day: 22)
        #expect(plan(.latest(), .minute5) == .init(end: nil, duration: "1 D", tradeDate: today, count: nil))
        #expect(plan(.latest(count: 100), .minute5).duration == "3 D" && plan(.latest(count: 100), .minute5).count == 100)
        #expect(plan(.latest(count: 250), .day1).duration == "250 D" && plan(.latest(count: 504), .day1).duration == "2 Y")
        #expect(plan(.latest(count: 104), .week1).duration == "2 Y" && plan(.latest(count: 6), .month1).duration == "6 M")
        #expect(plan(BarQuery(durationTradingDays: 5), .minute30).duration == "5 D")
        #expect(plan(.latest(), .second1).duration == "2000 S")
        let past = plan(.tradeDay(TradeDate(year: 2026, month: 12, day: 18)), .minute5, true)
        #expect(past.end == TradeDate(year: 2026, month: 12, day: 18).easternDate(minuteOfDay: 1_200) && past.duration == "1 D")
        #expect(plan(.tradeDay(today), .minute5, true).end == nil, "The day is not over: up to now.")
    }
}
