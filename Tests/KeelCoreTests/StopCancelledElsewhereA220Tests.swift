import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A220: a stop is cancelled at TWS or by IBKR. Nobody has asked Keel for it: whoever counts on it hears that the position has no stop.
@Suite("A220: a stop that is cancelled outside Keel", .timeLimit(.minutes(3)))
@MainActor
struct StopCancelledElsewhereA220Tests {
    private struct Day {
        let clock = TestClock()
        let broker: SimulatedBroker
        init() { broker = SimulatedBroker(clock: clock) }
    }

    private func run(_ settings: KeelSettings? = nil, effects: SystemEffects = .silent(), _ body: (KeelStore, Day) async throws -> Void) async throws {
        let day = Day(), root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a220")
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, _) = try await KeelStore.makeInMemoryTestStore(
            clock: day.clock, broker: day.broker, rootDirectory: root, initialSettings: settings, effects: effects
        )
        await store.open()
        await store.connect()
        await store.flushBrokerEvents()
        try await body(store, day)
        await store.shutdown()
    }

    private func stop(_ store: KeelStore) throws -> Order {
        try #require(store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder && $0.side == .sell && $0.status.isWorking })
    }

    private func warnings(_ store: KeelStore) -> [StoredNotificationEntry] { store.notificationEntries.filter { $0.item.title == "NVDA has no stop" } }

    private func passes(_ seconds: Double, _ store: KeelStore, _ day: Day) async {
        for _ in 0..<50 { await Task.yield() }
        day.clock.advance(seconds: seconds)
        for _ in 0..<200 { await Task.yield() }
        await store.flushBrokerEvents()
    }

    /// Past the store: as somebody at TWS does it.
    private func goesElsewhere(_ order: Order, _ store: KeelStore, _ day: Day) async throws {
        try await day.broker.cancelOrder(id: order.id, in: order.accountId)
        for _ in 0..<3 { await day.broker.stepTick() }
        await store.flushBrokerEvents()
    }

    private func end(of stop: Order, _ outcome: CompletedOrderOutcome, words: String = "Cancelled by Trader", group: String? = nil, tif: TimeInForce = .gtc, on day: Day) throws -> CompletedOrder {
        CompletedOrder(
            order: try Order(
                id: stop.id, orderId: stop.orderId, permId: stop.permId, accountId: stop.accountId, contract: stop.contract, side: stop.side,
                orderType: stop.orderType, totalQuantity: stop.totalQuantity, auxPrice: stop.auxPrice, tif: tif, ocaGroup: group,
                status: outcome == .filled ? .filled : .cancelled
            ),
            completedAt: day.clock.now, outcome: outcome, statusText: words
        )
    }

    /// The end of a stop as IBKR tells it, with whatever else has ended.
    private func ends(_ stop: CompletedOrder, with others: [CompletedOrder] = [], beside open: [Order] = [], _ store: KeelStore, _ day: Day) async {
        await day.broker.say([.ordersSnapshot(
            accountId: stop.order.accountId, open: store.liveOpenOrders.filter { $0.id != stop.id } + open,
            completed: [stop] + others + store.liveCompletedOrders
        )])
        await store.flushBrokerEvents()
        await store.notifyEndOfOrder(id: stop.id)
    }

    private func isPlainlyTold(_ stop: Order, _ store: KeelStore) -> Bool {
        store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(stop.id)-") && $0.item.order?.news == .cancelled }
    }

    @Test("Told once, red and unread, with what became of it, and also on the page")
    func told() async throws {
        try await run { store, day in
            let stop = try stop(store)
            try await goesElsewhere(stop, store, day)
            #expect(warnings(store).isEmpty, "The position may just be going.")
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            let told = warnings(store)
            #expect(told.count == 1, "\(store.notificationEntries.prefix(4).map(\.item.title))")
            #expect(told.first?.item.isUnread == true && told.first?.activeNeedsAction == true && told.first?.item.sign == .reject)
            #expect(told.first?.item.body.hasSuffix("Cancelled outside Keel. The position has no stop.") == true, "\(told.first?.item.body ?? "")")
            #expect(!isPlainlyTold(stop, store), "One entry, not two.")
            let note = store.undoSnapshot.note(for: KeelStore.orderNotes)
            #expect(note?.kind == .warning && note?.text.hasSuffix("NVDA has no stop.") == true, "\(note?.text ?? "no note")")
            #expect(store.trading.stopsOfFailedClose.isEmpty)
        }
    }

    @Test("In Chinese as well")
    func inChinese() async throws {
        try await run { store, day in
            try await goesElsewhere(try stop(store), store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            let notice = try #require(warnings(store).first?.item.order)
            let body = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: day.clock.now).body(of: notice, at: day.clock.now)
            #expect(body.hasSuffix("\u{4E0D}\u{662F}\u{5728} Keel \u{91CC}\u{64A4}\u{7684}\u{5355}\u{3002}\u{6301}\u{4ED3}\u{6CA1}\u{6709}\u{6B62}\u{635F}\u{3002}"), "\(body)")
        }
    }

    @Test("Heard and seen also with every switch for orders and refusals off")
    func switchesOff() async throws {
        let (sound, notifier) = (SilentSoundOutput(), SilentUserNotifier())
        var settings = KeelSettings()
        settings.enableMacOSNotifications = true
        for kind in [NotificationPreferenceKind.reject, .order] {
            settings.notificationChannels[kind] = NotificationChannelFlags(inKeel: false, macOS: false, sound: false)
        }
        try await run(settings, effects: .silent(sound: sound, notifier: notifier)) { store, day in
            store.isAppInForeground = false
            try await goesElsewhere(try stop(store), store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            for _ in 0..<400 where !sound.playedCues.contains(.reject) || notifier.postedRequests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            #expect(warnings(store).count == 1 && sound.playedCues.contains(.reject))
            #expect(notifier.postedRequests.contains { $0.title.contains("NVDA has no stop") })
        }
    }

    @Test("IBKR's own reason stands in the notice")
    func reason() async throws {
        try await run { store, day in
            await ends(try end(of: try stop(store), .cancelled, words: "Order cancelled for a corporate action", on: day), store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).first?.item.body.contains("Order cancelled for a corporate action.") == true, "\(warnings(store).first?.item.body ?? "")")
        }
    }

    @Test("Over as soon as the position has a stop again")
    func overWithAnother() async throws {
        try await run { store, day in
            let stop = try stop(store)
            try await goesElsewhere(stop, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).first?.isOver == false)
            _ = try await store.placeOrder(BrokerOrderRequest(
                accountId: stop.accountId, contract: stop.contract, side: .sell, orderType: "STP", quantity: stop.totalQuantity.wholeShares, auxPrice: 150
            ))
            await store.flushBrokerEvents()
            #expect(warnings(store).first?.isOver == true)
        }
    }

    // MARK: - What Keel Did Itself

    @Test("Cancelled in Keel, alone or with all others: the question before it has named it, and there is no alarm", arguments: [false, true])
    func cancelledHere(_ isAll: Bool) async throws {
        try await run { store, day in
            let stop = try stop(store)
            if isAll { await store.cancelAllAndTell() } else { await store.cancelAndTell(id: stop.id) }
            for _ in 0..<3 { await day.broker.stepTick() }
            await store.flushBrokerEvents()
            await passes(6, store, day)
            #expect(!store.liveOpenOrders.contains { $0.id == stop.id && $0.status.isWorking })
            #expect(warnings(store).isEmpty)
        }
    }

    @Test("It went for a closing order that Keel has sent: no alarm")
    func forAClosingOrder() async throws {
        try await run { store, day in
            let stop = try stop(store)
            _ = try await store.placeOrder(BrokerOrderRequest(
                accountId: stop.accountId, contract: stop.contract, side: .sell, orderType: "LMT", quantity: stop.totalQuantity.wholeShares,
                limitPrice: 9_000, closesPosition: true, cancelsWorkingOrderIds: [stop.id]
            ))
            await store.flushBrokerEvents()
            await passes(6, store, day)
            #expect(!store.liveOpenOrders.contains { $0.id == stop.id && $0.status.isWorking })
            #expect(warnings(store).isEmpty)
        }
    }

    @Test("The trade gate held the cancel back: it was never sent, and the stop that goes later at TWS is told")
    func heldBack() async throws {
        try await run { store, day in
            let stop = try stop(store)
            #expect(store.trading.cancelsSent.isEmpty)
            store.trading.cancelsSent = [stop.id]
            store.trading.answers.questions = [OrderAnswers.Question(number: 77, orders: [stop], isAll: false, isDue: true)]
            await day.broker.say([.orderUpdated(stop)])
            await store.flushBrokerEvents()
            #expect(store.trading.cancelsSent.isEmpty, "Keel has said that it works on: from here on nobody has asked for its end.")
            try await goesElsewhere(stop, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).count == 1)
        }
    }

    // MARK: - No False Alarm

    enum NoAlarm: CaseIterable {
        case anotherStop, positionSold, targetFilled, targetFilledForAPart, ranOut, gtdRanOut
        case entryWithoutFill, entryNotFilledYet, changedInPlace, changedToNewIdFull, changedToNewIdLater
        case openingStopFlat, openingStopSameSide, itFilled, itWasRefused, closingOrderNextRun
    }

    @Test("Another stop works, the position goes with it, its target filled, its day was over, it was changed, it opens, it filled, it was refused, or it went for a closing order of an earlier run: no alarm", arguments: NoAlarm.allCases)
    func noFalseAlarm(_ why: NoAlarm) async throws {
        try await run { store, day in
            let stop = try stop(store)
            func goesThePosition() async {
                await day.broker.say([.positionsUpdated(
                    accountId: stop.accountId, positions: store.livePositions.filter { $0.contract.holdingKey != stop.contract.holdingKey }
                )])
                await store.flushBrokerEvents()
            }
            func other(_ type: String, _ side: OrderSide, filled: Decimal, status: IBOrderStatus, group: String? = nil) throws -> Order {
                try Order(
                    id: "a220-other", orderId: 990_001, permId: 990_001, accountId: stop.accountId, contract: stop.contract, side: side, orderType: type,
                    totalQuantity: stop.totalQuantity, filledQuantity: filled, limitPrice: 200, ocaGroup: group, status: status
                )
            }
            func child() throws -> CompletedOrder {
                CompletedOrder(
                    order: try Order(
                        id: stop.id, orderId: stop.orderId, permId: stop.permId, parentPermId: 990_001, accountId: stop.accountId, contract: stop.contract,
                        side: stop.side, orderType: stop.orderType, totalQuantity: stop.totalQuantity, auxPrice: stop.auxPrice, status: .cancelled
                    ),
                    completedAt: day.clock.now, outcome: .cancelled, statusText: "Cancelled by Trader"
                )
            }
            func replacement() throws -> Order {
                try Order(
                    id: "a220-relisted", orderId: 990_777, permId: 990_777, accountId: stop.accountId, contract: stop.contract, side: stop.side,
                    orderType: stop.orderType, totalQuantity: stop.totalQuantity, auxPrice: (stop.auxPrice ?? 172) + 1, status: .preSubmitted
                )
            }
            switch why {
            case .anotherStop:
                _ = try await store.placeOrder(BrokerOrderRequest(
                    accountId: stop.accountId, contract: stop.contract, side: .sell, orderType: "STP", quantity: stop.totalQuantity.wholeShares, auxPrice: 150
                ))
                await store.flushBrokerEvents()
                try await goesElsewhere(stop, store, day)
            case .positionSold:
                await ends(try end(of: stop, .cancelled, on: day), store, day)
                await passes(1, store, day)
                await goesThePosition()
            case .targetFilled:
                let target = CompletedOrder(order: try other("LMT", .sell, filled: stop.totalQuantity, status: .filled, group: "77"), completedAt: day.clock.now, outcome: .filled)
                await ends(try end(of: stop, .cancelled, group: "77", on: day), with: [target], store, day)
                await goesThePosition()
            case .targetFilledForAPart:
                // More is held than the bracket was for: the rest never had this stop.
                let target = CompletedOrder(order: try other("LMT", .sell, filled: stop.totalQuantity, status: .filled, group: "77"), completedAt: day.clock.now, outcome: .filled)
                await ends(try end(of: stop, .cancelled, group: "77", on: day), with: [target], store, day)
            case .ranOut:
                await ends(try end(of: stop, .expired, words: CompletedOrder.expiredWithItsDay, on: day), store, day)
            case .gtdRanOut:
                await ends(try end(of: stop, .expired, words: CompletedOrder.expiredOnItsDate, on: day), store, day)
            case .entryWithoutFill:
                let entry = CompletedOrder(order: try other("LMT", .buy, filled: 0, status: .cancelled), completedAt: day.clock.now, outcome: .cancelled)
                await ends(try child(), with: [entry], store, day)
            case .entryNotFilledYet:
                await ends(try child(), beside: [try other("LMT", .buy, filled: 0, status: .submitted)], store, day)
            case .changedInPlace:
                _ = try await store.modifyOrder(id: stop.id, patch: BrokerOrderPatch(stopPrice: 173), in: stop.accountId)
                await store.flushBrokerEvents()
            case .changedToNewIdFull:
                await ends(try end(of: stop, .cancelled, on: day), beside: [try replacement()], store, day)
            case .changedToNewIdLater:
                await ends(try end(of: stop, .cancelled, on: day), store, day)
                await passes(1, store, day)
                let relisted = try replacement()
                await day.broker.say([.ordersSnapshot(
                    accountId: stop.accountId, open: store.liveOpenOrders + [relisted], completed: store.liveCompletedOrders
                )])
                await store.flushBrokerEvents()
            case .openingStopFlat:
                let msft = try #require(store.equityOrIndexContract(forSymbol: "MSFT"))
                await day.broker.say([.positionsUpdated(
                    accountId: stop.accountId, positions: store.livePositions.filter { $0.contract.holdingKey != msft.holdingKey }
                )])
                await store.flushBrokerEvents()
                let openStop = try await store.placeOrder(BrokerOrderRequest(
                    accountId: stop.accountId, contract: msft, side: .buy, orderType: "STP", quantity: 10, auxPrice: 500
                ))
                await store.flushBrokerEvents()
                try await goesElsewhere(openStop, store, day)
            case .openingStopSameSide:
                let addStop = try await store.placeOrder(BrokerOrderRequest(
                    accountId: stop.accountId, contract: stop.contract, side: .buy, orderType: "STP", quantity: 10, auxPrice: 220
                ))
                await store.flushBrokerEvents()
                try await goesElsewhere(addStop, store, day)
            case .itFilled:
                await ends(try end(of: stop, .filled, words: "Filled", on: day), store, day)
            case .itWasRefused:
                let refused = CompletedOrder(
                    order: try Order(
                        id: stop.id, orderId: stop.orderId, permId: stop.permId, accountId: stop.accountId, contract: stop.contract,
                        side: stop.side, orderType: stop.orderType, totalQuantity: stop.totalQuantity, auxPrice: stop.auxPrice, status: .inactive,
                        rejectReason: "Stop price invalid"
                    ),
                    completedAt: day.clock.now, outcome: .rejected, statusText: "Stop price invalid"
                )
                await day.broker.say([
                    .ordersSnapshot(accountId: stop.accountId, open: store.liveOpenOrders.filter { $0.id != stop.id }, completed: [refused] + store.liveCompletedOrders),
                    .orderRejected(accountId: stop.accountId, orderId: stop.id, code: 201, reason: "Stop price invalid")
                ])
                await store.flushBrokerEvents()
            case .closingOrderNextRun:
                // After a restart `cancelsSent` is empty, and `replacedOrders` carries what went for the closing order.
                store.trading.replacedOrders["closing-order-next"] = [stop]
                try await goesElsewhere(stop, store, day)
            }
            await passes(3, store, day)
            #expect(warnings(store).isEmpty, "\(why)")
            #expect(!store.notificationEntries.contains { $0.item.title.contains("stops cover") }, "\(why)")
            #expect(store.trading.stopsOfFailedClose.isEmpty, "\(why)")
            let expectsPlainCancel = ![NoAlarm.ranOut, .gtdRanOut, .changedInPlace, .openingStopFlat, .openingStopSameSide, .itFilled, .itWasRefused].contains(why)
            if expectsPlainCancel {
                #expect(isPlainlyTold(stop, store), "\(why): \(store.notificationEntries.prefix(3).map(\.item.title))")
            }
        }
    }

    @Test("Account changed while waiting for the position: no alarm on either account")
    func accountChangedMeanwhile() async throws {
        try await run { store, day in
            let stop = try stop(store)
            try await goesElsewhere(stop, store, day)
            await passes(1, store, day)
            #expect(warnings(store).isEmpty)
            await day.broker.signIn(to: [CanonicalMarket.liveAccountId])
            await store.flushBrokerEvents()
            await passes(3, store, day)
            #expect(warnings(store).isEmpty)
            #expect(store.trading.stopsOfFailedClose.isEmpty)
        }
    }

    @Test("Positions or orders not known yet: waits until both arrive, then tells once", arguments: [true, false])
    func waitsUntilListsAreKnown(_ positionsMissing: Bool) async throws {
        try await run { store, day in
            let stop = try stop(store)
            let before = try #require(store.gatewayInfo)
            let incomplete = GatewayInfoSnapshot(
                host: before.host, port: before.port, clientId: before.clientId, accountId: before.accountId,
                showsOrders: before.showsOrders, knowsPositions: !positionsMissing, knowsOrders: positionsMissing
            )
            await day.broker.say([.gatewayInfoUpdated(incomplete)])
            await store.flushBrokerEvents()
            await ends(try end(of: stop, .cancelled, on: day), store, day)
            await passes(4, store, day)
            #expect(warnings(store).isEmpty, "Lists are not known yet.")
            await day.broker.say([.gatewayInfoUpdated(before)])
            await store.flushBrokerEvents()
            #expect(warnings(store).count == 1)
        }
    }

    @Test("Cancel All on a multi-account login leaves foreign orders working: if TWS cancels a foreign stop later, it is told")
    func multiAccountCancelAllLeavesForeignStopWatched() async throws {
        try await run { store, day in
            let own = try stop(store)
            let second = AccountNumber(written: "DU0000100")
            await day.broker.signIn(to: [own.accountId, second])
            await store.flushBrokerEvents()
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let foreign = try Order(
                id: "tws-nvda-stop", orderId: 0, permId: 880_001, clientId: 0, accountId: own.accountId, contract: nvda,
                side: .sell, orderType: "STP", totalQuantity: own.totalQuantity, auxPrice: 170, status: .preSubmitted
            )
            await day.broker.addOrder(ofOtherProgram: foreign)
            await store.flushBrokerEvents()
            // On a multi-account login Cancel All cancels only Keel's own order, not the foreign stop.
            await store.cancelAllAndTell()
            #expect(!store.trading.cancelsSent.contains(foreign.id))
            for _ in 0..<3 { await day.broker.stepTick() }
            await store.flushBrokerEvents()
            await passes(3, store, day)
            #expect(warnings(store).isEmpty, "The foreign stop still covers the position.")
            // Later TWS cancels the foreign stop itself.
            await ends(try end(of: foreign, .cancelled, on: day), store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).count == 1, "Keel never asked to cancel the foreign stop.")
        }
    }

    @Test("A direct cancel that IBKR refuses on the spot does not silence a later cancel outside Keel")
    func refusedDirectCancelStillAlertsLater() async throws {
        try await run { store, day in
            let stop = try stop(store)
            await day.broker.meetCancel(ofOrder: stop.id, with: .refused(code: 161, reason: "Order not cancellable"))
            await #expect(throws: (any Error).self) { try await store.cancelOrder(id: stop.id, in: stop.accountId) }
            #expect(!store.trading.cancelsSent.contains(stop.id))
            await day.broker.meetCancel(ofOrder: stop.id, with: nil)
            try await goesElsewhere(stop, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).count == 1)
        }
    }

    @Test("Stop cancelled during an outage in the simulated broker: told once when back")
    func cancelledDuringOutage() async throws {
        try await run { store, day in
            let stop = try stop(store)
            await store.setSimulatedConnection(up: false)
            await store.flushBrokerEvents()
            await day.broker.goesUnseen(stop.id, isListed: true)
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).count == 1, "\(store.notificationEntries.prefix(4).map(\.item.title))")
            #expect(warnings(store).first?.item.body.hasSuffix("Cancelled outside Keel. The position has no stop.") == true)
        }
    }

    @Test("Short position protected by a buy stop: cancelled outside Keel alerts")
    func shortPositionBuyStop() async throws {
        try await run { store, day in
            let msft = try #require(store.equityOrIndexContract(forSymbol: "MSFT"))
            let account = try #require(store.shownAccount)
            let shortPos = try Position(
                id: "short-msft", accountId: account, contract: msft, quantity: -120, averagePrice: 450, marketPrice: 451,
                previousClose: 450, dayPnL: -120, unrealizedPnL: -120, realizedPnL: 0
            )
            await day.broker.say([.positionsUpdated(
                accountId: account, positions: store.livePositions.filter { $0.contract.holdingKey != msft.holdingKey } + [shortPos]
            )])
            await store.flushBrokerEvents()
            let buyStop = try await store.placeOrder(BrokerOrderRequest(
                accountId: account, contract: msft, side: .buy, orderType: "STP", quantity: 120, auxPrice: 470
            ))
            await store.flushBrokerEvents()
            try await goesElsewhere(buyStop, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            let told = store.notificationEntries.filter { $0.item.title == "MSFT has no stop" }
            #expect(told.count == 1 && told.first?.item.sign == .reject)
        }
    }

    // MARK: - Part 2: Several Stops, Only What They Still Cover Counts

    private func setNVDAHolding(_ shares: Decimal, _ store: KeelStore, _ day: Day) async throws {
        let pos = try #require(store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
        let updated = try Position(
            id: pos.id, accountId: pos.accountId, contract: pos.contract, quantity: shares, averagePrice: pos.averagePrice,
            marketPrice: pos.marketPrice, previousClose: pos.previousClose, dayPnL: pos.dayPnL, unrealizedPnL: pos.unrealizedPnL, realizedPnL: pos.realizedPnL
        )
        await day.broker.say([.positionsUpdated(
            accountId: pos.accountId, positions: store.livePositions.filter { $0.id != pos.id } + [updated]
        )])
        await store.flushBrokerEvents()
    }

    private func partialWarnings(_ store: KeelStore) -> [StoredNotificationEntry] {
        store.notificationEntries.filter { $0.item.title.hasPrefix("NVDA: stops cover ") }
    }

    @Test("Several stops: remaining cover a part -> red notice with exact English and Chinese titles, exact body, bell capsule, and switches off")
    func severalStopsPartialCoverage() async throws {
        let (sound, notifier) = (SilentSoundOutput(), SilentUserNotifier())
        var settings = KeelSettings()
        settings.enableMacOSNotifications = true
        for kind in [NotificationPreferenceKind.reject, .order] {
            settings.notificationChannels[kind] = NotificationChannelFlags(inKeel: false, macOS: false, sound: false)
        }
        try await run(settings, effects: .silent(sound: sound, notifier: notifier)) { store, day in
            store.isAppInForeground = false
            let original = try stop(store)
            try await setNVDAHolding(120, store, day)
            let stop50 = try await store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 50, auxPrice: 165
            ))
            let stop70 = try await store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 70, auxPrice: 170
            ))
            await store.cancelAndTell(id: original.id)
            for _ in 0..<3 { await day.broker.stepTick() }
            await store.flushBrokerEvents()
            #expect(store.liveOpenOrders.contains { $0.id == stop50.id && $0.status.isWorking })

            try await goesElsewhere(stop70, store, day)
            #expect(partialWarnings(store).isEmpty, "Waits two seconds for the position.")
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)

            let told = partialWarnings(store)
            #expect(told.count == 1, "\(store.notificationEntries.prefix(4).map(\.item.title))")
            let entry = try #require(told.first)
            #expect(entry.item.title == "NVDA: stops cover 50 of 120", "\(entry.item.title)")
            #expect(entry.item.isUnread == true && entry.activeNeedsAction == true && entry.item.kind == .order && entry.item.sign == .reject)
            #expect(entry.item.body.hasSuffix("Cancelled outside Keel."), "\(entry.item.body)")
            #expect(!entry.item.body.contains("The position has no stop."), "\(entry.item.body)")
            #expect(warnings(store).isEmpty && !isPlainlyTold(stop70, store), "One entry, not two.")

            // Chinese title and body
            let notice = try #require(entry.item.order)
            let zhPhrases = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: day.clock.now)
            // Chinese equivalent of "NVDA: stops cover 50 of 120"
            #expect(zhPhrases.title(of: notice) == "NVDA \u{7684}\u{6B62}\u{635F}\u{53EA}\u{76D6}\u{4F4F} 50 / 120", "\(zhPhrases.title(of: notice))")
            let zhBody = zhPhrases.body(of: notice, at: day.clock.now)
            // Chinese equivalent of "Cancelled outside Keel." without "The position has no stop."
            #expect(zhBody.hasSuffix("\u{4E0D}\u{662F}\u{5728} Keel \u{91CC}\u{64A4}\u{7684}\u{5355}\u{3002}"), "\(zhBody)")
            #expect(!zhBody.contains("\u{6301}\u{4ED3}\u{6CA1}\u{6709}\u{6B62}\u{635F}"), "\(zhBody)")

            // Bell capsule, sound and macOS notification even with switches off
            #expect(store.toldNotices.last?.tone == .error && store.toldNotices.last?.title == "NVDA: stops cover 50 of 120")
            for _ in 0..<400 where !sound.playedCues.contains(.reject) || notifier.postedRequests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            #expect(sound.playedCues.contains(.reject))
            #expect(notifier.postedRequests.contains { $0.title == "NVDA: stops cover 50 of 120" })
        }
    }

    @Test("The last stop goes after a part had gone: the notice about the part is over, only the one that says there is none is left to act on")
    func theLaterNoticeCounts() async throws {
        try await run { store, day in
            let original = try stop(store)
            try await setNVDAHolding(120, store, day)
            func placed(_ quantity: Int, _ price: Double) async throws -> Order {
                try await store.placeOrder(BrokerOrderRequest(
                    accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: quantity, auxPrice: price
                ))
            }
            let stop50 = try await placed(50, 165), stop70 = try await placed(70, 170)
            await store.cancelAndTell(id: original.id)
            for _ in 0..<3 { await day.broker.stepTick() }
            await store.flushBrokerEvents()
            try await goesElsewhere(stop70, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(partialWarnings(store).map(\.isOver) == [false])
            try await goesElsewhere(stop50, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).map(\.isOver) == [false])
            #expect(partialWarnings(store).map(\.isOver) == [true])
        }
    }

    @Test("The orders still name the stop as working when its end is told: the new red notice stays to be acted on")
    func theNewNoticeIsNotOverAtOnce() async throws {
        try await run { store, day in
            let stop = try stop(store)
            #expect(store.liveOpenOrders.contains { $0.id == stop.id && $0.status.isWorking })
            await store.deliverStopWarning(
                order: stop, coverage: .none(position: 600), id: "ord-end-early", isOfClosing: false, isFromElsewhere: true,
                isKnownCancelled: true, isUnseenAfterOutage: false, brokerWords: nil
            )
            #expect(warnings(store).map(\.isOver) == [false])
            #expect(warnings(store).first?.activeNeedsAction == true)
        }
    }

    @Test("Several stops: OCA group counts once with its largest, child-held stops count nothing, full cover is plain cancel")
    func severalStopsOcaAndChildAndFull() async throws {
        try await run { store, day in
            let original = try stop(store)
            await store.cancelAndTell(id: original.id)
            for _ in 0..<3 { await day.broker.stepTick() }
            await store.flushBrokerEvents()
            try await setNVDAHolding(120, store, day)
            // OCA group with 50 and 70 -> counts as max(50, 70) = 70, NOT 120; child-held 120 counts as 0.
            let oca50 = try Order(
                id: "oca-50", orderId: 0, permId: 910_001, clientId: 0, accountId: original.accountId, contract: original.contract, side: .sell,
                orderType: "STP", totalQuantity: 50, auxPrice: 165, ocaGroup: "G1", status: .preSubmitted
            )
            let oca70 = try Order(
                id: "oca-70", orderId: 0, permId: 910_002, clientId: 0, accountId: original.accountId, contract: original.contract, side: .sell,
                orderType: "STP", totalQuantity: 70, auxPrice: 168, ocaGroup: "G1", status: .preSubmitted
            )
            let childHeld = try Order(
                id: "child-120", orderId: 0, permId: 910_003, clientId: 0, accountId: original.accountId, contract: original.contract, side: .sell,
                orderType: "STP", totalQuantity: 120, auxPrice: 160, status: .preSubmitted, whyHeld: "child,trigger"
            )
            let gone = try Order(
                id: "standalone-50", orderId: 0, permId: 910_004, clientId: 0, accountId: original.accountId, contract: original.contract, side: .sell,
                orderType: "STP", totalQuantity: 50, auxPrice: 171, status: .preSubmitted
            )
            for order in [oca50, oca70, childHeld, gone] { await day.broker.addOrder(ofOtherProgram: order) }
            await store.flushBrokerEvents()
            // `isHeldWithoutStop` must stay false when any stop works (A105/A106/A216 unchanged).
            #expect(store.isHeldWithoutStop(original.contract, exit: .sell, besides: [gone.id]) == false)

            await day.broker.goesUnseen(gone.id, isListed: true)
            await ends(try end(of: gone, .cancelled, on: day), store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            let told = partialWarnings(store)
            #expect(told.count == 1 && told.first?.item.title == "NVDA: stops cover 70 of 120", "\(told.map(\.item.title))")

            // Adding a 30-share stop reaches 100 of 120 -> still NOT over; adding 20 more reaches 120 -> over!
            _ = try await store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 30, auxPrice: 162
            ))
            await store.flushBrokerEvents()
            #expect(partialWarnings(store).first?.isOver == false)
            _ = try await store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 20, auxPrice: 161
            ))
            await store.flushBrokerEvents()
            #expect(partialWarnings(store).first?.isOver == true)

            // Now stops cover 120 (70 + 30 + 20) plus another 50 -> cancelling the 50 leaves 120 -> plain cancel, no alarm.
            let extra = try await store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 50, auxPrice: 159
            ))
            await store.flushBrokerEvents()
            try await goesElsewhere(extra, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(partialWarnings(store).count == 1 && warnings(store).isEmpty && isPlainlyTold(extra, store))
        }
    }

    @Test("Partial stop notice is over when the position is gone")
    func partialNoticeOverWhenPositionGone() async throws {
        try await run { store, day in
            let original = try stop(store)
            try await setNVDAHolding(120, store, day)
            let stop50 = try await store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 50, auxPrice: 165
            ))
            let stop70 = try await store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 70, auxPrice: 170
            ))
            await store.cancelAndTell(id: original.id)
            for _ in 0..<3 { await day.broker.stepTick() }
            await store.flushBrokerEvents()
            _ = stop50
            try await goesElsewhere(stop70, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(partialWarnings(store).first?.isOver == false)

            await day.broker.say([.positionsUpdated(
                accountId: original.accountId, positions: store.livePositions.filter { $0.contract.holdingKey != original.contract.holdingKey }
            )])
            await store.flushBrokerEvents()
            #expect(partialWarnings(store).first?.isOver == true)
        }
    }

    @Test("A partial stop changed and listed by IBKR under another id and permId is no false alarm")
    func partialStopChangedToNewId() async throws {
        try await run { store, day in
            let original = try stop(store)
            try await setNVDAHolding(120, store, day)
            let stop50 = try Order(
                id: "part-1", orderId: 920_001, permId: 920_001, accountId: original.accountId, contract: original.contract, side: .sell,
                orderType: "STP", totalQuantity: 50, auxPrice: 165, status: .preSubmitted
            )
            await day.broker.say([.ordersSnapshot(
                accountId: original.accountId, open: [stop50], completed: store.liveCompletedOrders
            )])
            await store.flushBrokerEvents()
            let relisted = try Order(
                id: "part-2", orderId: 920_002, permId: 920_002, accountId: original.accountId, contract: original.contract, side: .sell,
                orderType: "STP", totalQuantity: 50, auxPrice: 168, status: .preSubmitted
            )
            await ends(try end(of: stop50, .cancelled, on: day), beside: [relisted], store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).isEmpty && partialWarnings(store).isEmpty)
        }
    }

    // MARK: - Part 3: Cancelled by Hand in Keel, Quit Before IBKR Answers or After Still-Working

    private struct MultiRun {
        let clock = TestClock()
        let broker: SimulatedBroker
        let root: URL

        init() throws {
            broker = SimulatedBroker(clock: clock)
            root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a220-part3")
        }

        @MainActor func start() async throws -> KeelStore {
            let (store, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, rootDirectory: root)
            await store.open()
            await store.connect()
            await store.flushBrokerEvents()
            return store
        }

        var disk: DiskStore { get throws { try DiskStore(rootDirectory: root) } }
        var watchedStopsFile: URL { root.appendingPathComponent("config/watched-stops.json") }
        func watchedStops(of account: AccountNumber = CanonicalMarket.accountId) async throws -> [WatchedStop] {
            try await disk.watchedStops(of: account)
        }
    }

    private func comes(_ what: String, _ isSo: () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<1000 {
            if try await isSo() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
    }

    @Test("A hand-cancelled stop is marked on disk when its cancel leaves, and leaves no cancel record once confirmed")
    func handCancelDiskLifecycleConfirmed() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let store = try await runs.start()
        let stop = try stop(store)
        await store.cancelAndTell(id: stop.id)
        try await comes("marked as cancelAsked on disk") {
            try await runs.watchedStops().contains { $0.order.id == stop.id && $0.cancelAsked }
        }
        for _ in 0..<3 { await runs.broker.stepTick() }
        await store.flushBrokerEvents()
        try await comes("gone from disk once confirmed") {
            try await runs.watchedStops().allSatisfy { $0.order.id != stop.id }
        }
        #expect(warnings(store).isEmpty)
        await store.shutdown()
    }

    enum RestartQuitCase: CaseIterable { case quitBeforeAnswer, quitAfterStillWorking, quitWithNewIdOnRestart, quitCancelAll }

    @Test("Cancelled by hand, quit before answer or after 'still works', ended while closed: red notice once without 'Cancelled outside Keel.'", arguments: RestartQuitCase.allCases)
    func handCancelQuitAndEndedUncovered(_ kind: RestartQuitCase) async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let stop = try stop(first)
        if kind == .quitAfterStillWorking {
            await runs.broker.meetCancel(ofOrder: stop.id, with: .refusedLater(code: 161, reason: "Order not cancellable"))
            await first.cancelAndTell(id: stop.id)
            for _ in 0..<3 { await runs.broker.stepTick() }
            await first.flushBrokerEvents()
            #expect(first.notificationEntries.contains { $0.item.order?.news == .cancelRefused && $0.item.symbol == "NVDA" })
            await runs.broker.meetCancel(ofOrder: stop.id, with: nil)
        } else if kind == .quitCancelAll {
            await runs.broker.meetCancel(ofOrder: stop.id, with: .ignored)
            await first.cancelAllAndTell()
        } else {
            await runs.broker.meetCancel(ofOrder: stop.id, with: .ignored)
            await first.cancelAndTell(id: stop.id)
        }
        #expect(try await runs.watchedStops().contains { $0.order.id == stop.id && $0.cancelAsked }, "\(kind): must stay on disk.")
        await runs.broker.meetCancel(ofOrder: stop.id, with: nil)
        await first.shutdown()

        // The stop ends while Keel is closed.
        await runs.broker.goesUnseen(stop.id, isListed: true)

        let next = try await runs.start()
        if kind == .quitWithNewIdOnRestart {
            let perm = try #require(stop.permId)
            let renamed = CompletedOrder(
                order: try Order(
                    id: "perm-\(perm)", orderId: 0, permId: perm, accountId: stop.accountId, contract: stop.contract, side: stop.side,
                    orderType: stop.orderType, totalQuantity: stop.totalQuantity, auxPrice: stop.auxPrice, status: .cancelled
                ),
                completedAt: runs.clock.now, outcome: .cancelled, statusText: "Cancelled by Trader"
            )
            await runs.broker.say([.ordersSnapshot(accountId: stop.accountId, open: next.liveOpenOrders, completed: [renamed])])
            await next.flushBrokerEvents()
        }
        let ticking = Task { while !Task.isCancelled { runs.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
        defer { ticking.cancel() }
        try await comes("red notice told once") { self.warnings(next).count == 1 }
        try await comes("record gone from disk") { try await runs.watchedStops().allSatisfy { $0.order.id != stop.id } }
        let entry = try #require(warnings(next).first)
        #expect(entry.item.isUnread == true && entry.activeNeedsAction == true && entry.item.sign == .reject)
        #expect(!entry.item.body.contains("Cancelled outside Keel."), "\(entry.item.body)")
        #expect(entry.item.body.contains("The position has no stop."), "\(entry.item.body)")
        await next.shutdown()
    }

    @Test("Cancelled by hand, quit before answer, still works in next run (under another id, same permId): followed like A216, nothing told until it goes")
    func handCancelQuitStillWorksThenGoes() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let stop = try stop(first)
        let perm = try #require(stop.permId)
        await runs.broker.meetCancel(ofOrder: stop.id, with: .ignored)
        await first.cancelAndTell(id: stop.id)
        #expect(try await runs.watchedStops().contains { $0.order.id == stop.id && $0.cancelAsked })
        await first.shutdown()

        // Next run sees the same stop still working under a new id (same permId).
        let relisted = try Order(
            id: "perm-\(perm)", orderId: 0, permId: perm, clientId: 0, accountId: stop.accountId, contract: stop.contract, side: stop.side,
            orderType: stop.orderType, totalQuantity: stop.totalQuantity, auxPrice: stop.auxPrice, status: .preSubmitted
        )
        await runs.broker.goesUnseen(stop.id, isListed: false)
        await runs.broker.addOrder(ofOtherProgram: relisted)

        let next = try await runs.start()

        let ticking = Task { while !Task.isCancelled { runs.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
        defer { ticking.cancel() }
        try await comes("followed like A216") { next.trading.stopsOfFailedClose.values.contains { $0.order.permId == perm } }
        #expect(warnings(next).isEmpty, "Nothing is told while it still works.")
        #expect(try await runs.watchedStops().contains { $0.order.permId == perm && $0.cancelAsked }, "Record stays on disk while it works.")

        // Later it goes.
        let tracked = try #require(next.trading.stopsOfFailedClose.values.first { $0.order.permId == perm }?.order)
        let gone = CompletedOrder(
            order: try Order(
                id: tracked.id, orderId: tracked.orderId, permId: tracked.permId, accountId: tracked.accountId, contract: tracked.contract,
                side: tracked.side, orderType: tracked.orderType, totalQuantity: tracked.totalQuantity, auxPrice: tracked.auxPrice, status: .cancelled
            ),
            completedAt: runs.clock.now, outcome: .cancelled, statusText: "Cancelled by Trader"
        )
        await runs.broker.goesUnseen(tracked.id, isListed: true)
        await runs.broker.say([.ordersSnapshot(
            accountId: stop.accountId, open: next.liveOpenOrders.filter { $0.id != tracked.id }, completed: [gone] + next.liveCompletedOrders
        )])
        await next.flushBrokerEvents()
        try await comes("told once when it goes") { self.warnings(next).count == 1 }
        try await comes("disk cleared") { try await runs.watchedStops().allSatisfy { $0.order.permId != perm } }
        #expect(warnings(next).first?.item.body.contains("Cancelled outside Keel.") == false, "\(warnings(next).first?.item.body ?? "")")
        await next.shutdown()
    }

    @Test("Cancelled by hand, quit before answer, position is gone in next run: nothing told and record goes")
    func handCancelQuitPositionGone() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let stop = try stop(first)
        await runs.broker.meetCancel(ofOrder: stop.id, with: .ignored)
        await first.cancelAndTell(id: stop.id)
        #expect(try await runs.watchedStops().contains { $0.order.id == stop.id && $0.cancelAsked })
        await first.shutdown()

        let next = try await runs.start()
        await runs.broker.say([.positionsUpdated(
            accountId: stop.accountId, positions: next.livePositions.filter { $0.contract.holdingKey != stop.contract.holdingKey }
        )])
        await next.flushBrokerEvents()
        let ticking = Task { while !Task.isCancelled { runs.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
        defer { ticking.cancel() }
        try await comes("record goes when position is gone") { try await runs.watchedStops().allSatisfy { $0.order.id != stop.id } }
        #expect(warnings(next).isEmpty)
        await next.shutdown()
    }

    // MARK: - Part 4: The Stop Goes While Keel Is Closed

    @Test("Stop cancelled at TWS while Keel is closed: Run 2 tells once with 'Cancelled outside Keel.', Run 3 tells nothing even after dismissing")
    func stopCancelledWhileClosedThenThirdRunSilent() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let stop = try stop(first)
        #expect(warnings(first).isEmpty, "First run has no record: no alarm.")
        await first.shutdown()

        // Cancelled while Keel is closed (listed in today's completed orders).
        await runs.broker.goesUnseen(stop.id, isListed: true)

        let second = try await runs.start()
        let ticking2 = Task { while !Task.isCancelled { runs.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
        defer { ticking2.cancel() }
        try await comes("Run 2 tells once") { self.warnings(second).count == 1 }
        ticking2.cancel()
        let entry = try #require(warnings(second).first)
        #expect(entry.item.isUnread == true && entry.activeNeedsAction == true && entry.item.sign == .reject)
        #expect(entry.item.body.hasSuffix("Cancelled outside Keel. The position has no stop."), "\(entry.item.body)")
        // Dismiss the notice before quitting; Run 3 must still tell nothing.
        await second.deleteNotification(id: entry.id)
        await second.shutdown()

        let third = try await runs.start()
        for _ in 0..<5 {
            runs.clock.advance(seconds: 1)
            for _ in 0..<50 { await Task.yield() }
            await third.flushBrokerEvents()
        }
        #expect(warnings(third).isEmpty, "Third run tells nothing even after notice was dismissed.")
        await third.shutdown()
    }

    @Test("Stop gone while Keel was closed and IBKR finished orders do not name it (later day): tells only the fact, no 'cancelled' and no 'expired'")
    func stopGoneUnseenWhileClosedNeverGuessesReason() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let stop = try stop(first)
        await first.shutdown()

        // Stop is gone and IBKR completed orders no longer name it (next trading day, GTC stop).
        await runs.broker.goesUnseen(stop.id, isListed: false)
        await runs.broker.forgetCompletedOrders()
        runs.clock.advance(seconds: 3 * 86_400)

        let second = try await runs.start()
        let ticking = Task { while !Task.isCancelled { runs.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
        defer { ticking.cancel() }
        try await comes("Run 2 tells once") { self.warnings(second).count == 1 }
        ticking.cancel()
        let entry = try #require(warnings(second).first)
        #expect(entry.item.isUnread == true && entry.activeNeedsAction == true && entry.item.sign == .reject)
        // Detail states only the fact (no "cancelled", no "expired", no "Cancelled outside Keel."); order's own TIF is "good till cancelled".
        #expect(entry.item.order?.detail == "The position has no stop.", "\(entry.item.order?.detail ?? "")")
        #expect(!entry.item.body.contains("Cancelled") && !entry.item.body.lowercased().contains("expired"), "Never guess the reason: \(entry.item.body)")
        #expect(entry.item.body.hasSuffix("The position has no stop."), "\(entry.item.body)")
        await second.shutdown()
    }

    @Test("One of two stops cancelled while Keel is closed: Run 2 tells partial coverage, over once covered again")
    func partialStopGoneWhileClosed() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let original = try stop(first)
        let pos = try #require(first.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
        let updated = try Position(
            id: pos.id, accountId: pos.accountId, contract: pos.contract, quantity: 120, averagePrice: pos.averagePrice,
            marketPrice: pos.marketPrice, previousClose: pos.previousClose, dayPnL: pos.dayPnL, unrealizedPnL: pos.unrealizedPnL, realizedPnL: pos.realizedPnL
        )
        await runs.broker.say([.positionsUpdated(accountId: pos.accountId, positions: first.livePositions.filter { $0.id != pos.id } + [updated])])
        let stop50 = try await first.placeOrder(BrokerOrderRequest(
            accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 50, auxPrice: 165
        ))
        let stop70 = try await first.placeOrder(BrokerOrderRequest(
            accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 70, auxPrice: 170
        ))
        await first.cancelAndTell(id: original.id)
        for _ in 0..<3 { await runs.broker.stepTick() }
        await first.flushBrokerEvents()
        _ = stop50
        await first.shutdown()

        await runs.broker.goesUnseen(stop70.id, isListed: true)

        let second = try await runs.start()
        // Keep the 120-share position on the broker in run 2.
        await runs.broker.say([.positionsUpdated(accountId: pos.accountId, positions: second.livePositions.filter { $0.id != pos.id } + [updated])])
        await second.flushBrokerEvents()
        let ticking = Task { while !Task.isCancelled { runs.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
        defer { ticking.cancel() }
        try await comes("Run 2 tells partial coverage") { self.partialWarnings(second).count == 1 }
        ticking.cancel()
        let entry = try #require(partialWarnings(second).first)
        #expect(entry.item.title == "NVDA: stops cover 50 of 120")
        #expect(entry.item.body.hasSuffix("Cancelled outside Keel.") && !entry.item.body.contains("The position has no stop."))
        #expect(entry.isOver == false)
        _ = try await second.placeOrder(BrokerOrderRequest(
            accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 70, auxPrice: 168
        ))
        await second.flushBrokerEvents()
        #expect(partialWarnings(second).first?.isOver == true)
        await second.shutdown()
    }

    enum ClosedNoAlarm: CaseIterable { case filled, positionGone, positionShrunkToCovered, dayOrderRanOut, gtdOrderRanOut, changedToNewNumber, openingStop }

    @Test("While Keel is closed, no false alarm when filled, position gone or shrunk, DAY/GTD ran out, relisted under another number, or opening stop", arguments: ClosedNoAlarm.allCases)
    func whileClosedNoFalseAlarm(_ why: ClosedNoAlarm) async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let original = try stop(first)
        let nvda = original.contract
        var targetId = original.id
        switch why {
        case .positionShrunkToCovered:
            let stop50 = try await first.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: nvda, side: .sell, orderType: "STP", quantity: 50, auxPrice: 165
            ))
            let stop70 = try await first.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: nvda, side: .sell, orderType: "STP", quantity: 70, auxPrice: 170
            ))
            await first.cancelAndTell(id: original.id)
            for _ in 0..<3 { await runs.broker.stepTick() }
            await first.flushBrokerEvents()
            _ = stop50
            targetId = stop70.id
        case .dayOrderRanOut:
            await first.cancelAndTell(id: original.id)
            for _ in 0..<3 { await runs.broker.stepTick() }
            let dayStop = try await first.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: nvda, side: .sell, orderType: "STP", quantity: original.totalQuantity.wholeShares, auxPrice: 170, tif: .day
            ))
            targetId = dayStop.id
            await first.flushBrokerEvents()
        case .gtdOrderRanOut:
            await first.cancelAndTell(id: original.id)
            for _ in 0..<3 { await runs.broker.stepTick() }
            let gtdStop = try await first.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: nvda, side: .sell, orderType: "STP", quantity: original.totalQuantity.wholeShares, auxPrice: 170, tif: .gtd, goodTillDate: "20261204"
            ))
            targetId = gtdStop.id
            await first.flushBrokerEvents()
        case .openingStop:
            // Buy stop while long NVDA: does not protect the position.
            let buyStop = try await first.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: nvda, side: .buy, orderType: "STP", quantity: 50, auxPrice: 220
            ))
            targetId = buyStop.id
            await first.flushBrokerEvents()
        default: break
        }
        await first.shutdown()

        switch why {
        case .filled:
            let filled = CompletedOrder(
                order: try Order(
                    id: targetId, orderId: original.orderId, permId: original.permId, accountId: original.accountId, contract: nvda, side: .sell,
                    orderType: "STP", totalQuantity: original.totalQuantity, filledQuantity: original.totalQuantity, auxPrice: original.auxPrice, status: .filled
                ),
                completedAt: runs.clock.now, outcome: .filled, statusText: "Filled"
            )
            await runs.broker.goesUnseen(targetId, isListed: false)
            let second = try await runs.start()
            await runs.broker.say([.ordersSnapshot(accountId: original.accountId, open: second.liveOpenOrders, completed: [filled] + second.liveCompletedOrders)])
            await second.flushBrokerEvents()
            for _ in 0..<5 { runs.clock.advance(seconds: 1); for _ in 0..<50 { await Task.yield() }; await second.flushBrokerEvents() }
            #expect(warnings(second).isEmpty && partialWarnings(second).isEmpty, "\(why)")
            await second.shutdown()
            return
        case .positionGone:
            await runs.broker.goesUnseen(targetId, isListed: true)
            let second = try await runs.start()
            await runs.broker.say([.positionsUpdated(
                accountId: original.accountId, positions: second.livePositions.filter { $0.contract.holdingKey != nvda.holdingKey }
            )])
            await second.flushBrokerEvents()
            for _ in 0..<5 { runs.clock.advance(seconds: 1); for _ in 0..<50 { await Task.yield() }; await second.flushBrokerEvents() }
            #expect(warnings(second).isEmpty && partialWarnings(second).isEmpty, "\(why)")
            await second.shutdown()
            return
        case .positionShrunkToCovered:
            await runs.broker.goesUnseen(targetId, isListed: true)
            let second = try await runs.start()
            let pos = try #require(second.livePositions.first { $0.contract.holdingKey == nvda.holdingKey })
            let shrunk = try Position(
                id: pos.id, accountId: pos.accountId, contract: pos.contract, quantity: 40, averagePrice: pos.averagePrice,
                marketPrice: pos.marketPrice, previousClose: pos.previousClose, dayPnL: pos.dayPnL, unrealizedPnL: pos.unrealizedPnL, realizedPnL: pos.realizedPnL
            )
            await runs.broker.say([.positionsUpdated(
                accountId: original.accountId, positions: second.livePositions.filter { $0.id != pos.id } + [shrunk]
            )])
            await second.flushBrokerEvents()
            for _ in 0..<5 { runs.clock.advance(seconds: 1); for _ in 0..<50 { await Task.yield() }; await second.flushBrokerEvents() }
            #expect(warnings(second).isEmpty && partialWarnings(second).isEmpty, "\(why)")
            await second.shutdown()
            return
        case .dayOrderRanOut, .gtdOrderRanOut:
            await runs.broker.goesUnseen(targetId, isListed: false)
            await runs.broker.forgetCompletedOrders()
            runs.clock.advance(seconds: 3 * 86_400)
        case .changedToNewNumber:
            await runs.broker.goesUnseen(targetId, isListed: true)
            let relisted = try Order(
                id: "relisted-while-closed", orderId: 991_111, permId: 991_111, accountId: original.accountId, contract: nvda,
                side: .sell, orderType: "STP", totalQuantity: original.totalQuantity, auxPrice: 173, status: .preSubmitted
            )
            await runs.broker.addOrder(ofOtherProgram: relisted)
        case .openingStop:
            await runs.broker.goesUnseen(targetId, isListed: true)
        }

        let second = try await runs.start()
        for _ in 0..<5 { runs.clock.advance(seconds: 1); for _ in 0..<50 { await Task.yield() }; await second.flushBrokerEvents() }
        #expect(warnings(second).isEmpty && partialWarnings(second).isEmpty, "\(why)")
        await second.shutdown()
    }

    @Test("Another account signed in: first account's watched stops stay untouched until first account returns")
    func anotherAccountKeepsFirstAccountRecord() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let stop = try stop(first)
        await first.shutdown()

        // Cancel first account's stop while closed, then sign in to another account first.
        await runs.broker.goesUnseen(stop.id, isListed: true)
        await runs.broker.signIn(to: [CanonicalMarket.liveAccountId])

        let other = try await runs.start()
        for _ in 0..<5 { runs.clock.advance(seconds: 1); for _ in 0..<50 { await Task.yield() }; await other.flushBrokerEvents() }
        #expect(warnings(other).isEmpty, "Different account must not trigger first account's stop notice.")
        #expect(try await runs.watchedStops(of: CanonicalMarket.accountId).contains { $0.order.id == stop.id })
        await other.shutdown()

        // Now sign back into the first account: its record is still there and triggers once!
        await runs.broker.signIn(to: [CanonicalMarket.accountId])
        let back = try await runs.start()
        let ticking = Task { while !Task.isCancelled { runs.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
        defer { ticking.cancel() }
        try await comes("first account still hears it") { self.warnings(back).count == 1 }
        await back.shutdown()
    }

    @Test("Watched stops wait for finished orders, are written only on change, and are not wiped during an outage")
    func watchedStopsWriteDisciplineAndWaitsForFinishedOrders() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let stop = try stop(first)
        let saved = try await runs.watchedStops()
        #expect(saved.count == 1 && saved[0].order.id == stop.id)

        // Identical ticks / snapshots must not rewrite the file.
        let mtimeBefore = try FileManager.default.attributesOfItem(atPath: runs.watchedStopsFile.path)[.modificationDate] as? Date
        try await Task.sleep(for: .milliseconds(25))
        for _ in 0..<5 { await runs.broker.stepTick() }
        await first.flushBrokerEvents()
        let mtimeAfter = try FileManager.default.attributesOfItem(atPath: runs.watchedStopsFile.path)[.modificationDate] as? Date
        #expect(mtimeAfter == mtimeBefore, "File is written only when the set changes.")

        // During an outage, the record on disk stays intact (never wiped to empty).
        await first.setSimulatedConnection(up: false)
        await first.flushBrokerEvents()
        #expect(try await runs.watchedStops().count == 1)
        await first.shutdown()

        // Stop goes unseen while closed; Run 2 has finished orders still unknown -> must NOT judge until finished orders arrive.
        await runs.broker.goesUnseen(stop.id, isListed: true)
        let second = try await runs.start()
        let fullInfo = try #require(second.gatewayInfo)
        let withoutFinished = GatewayInfoSnapshot(
            host: fullInfo.host, port: fullInfo.port, clientId: fullInfo.clientId, accountId: fullInfo.accountId,
            showsOrders: true, knowsPositions: true, knowsOrders: true, knowsFinishedOrders: false
        )
        await runs.broker.say([.gatewayInfoUpdated(withoutFinished)])
        await second.flushBrokerEvents()
        for _ in 0..<5 { runs.clock.advance(seconds: 1); for _ in 0..<50 { await Task.yield() }; await second.flushBrokerEvents() }
        #expect(warnings(second).isEmpty, "Must wait for finished orders to be complete.")
        await runs.broker.say([.gatewayInfoUpdated(fullInfo)])
        await second.flushBrokerEvents()
        let ticking = Task { while !Task.isCancelled { runs.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
        defer { ticking.cancel() }
        try await comes("judged once finished orders arrive") { self.warnings(second).count == 1 }
        await second.shutdown()
    }

    @Test("Partial stop gone unseen while closed (later day): tells partial coverage without guessing reason")
    func partialStopGoneUnseenWhileClosedNeverGuessesReason() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let original = try stop(first)
        let pos = try #require(first.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
        let updated = try Position(
            id: pos.id, accountId: pos.accountId, contract: pos.contract, quantity: 120, averagePrice: pos.averagePrice,
            marketPrice: pos.marketPrice, previousClose: pos.previousClose, dayPnL: pos.dayPnL, unrealizedPnL: pos.unrealizedPnL, realizedPnL: pos.realizedPnL
        )
        await runs.broker.say([.positionsUpdated(accountId: pos.accountId, positions: first.livePositions.filter { $0.id != pos.id } + [updated])])
        _ = try await first.placeOrder(BrokerOrderRequest(
            accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 50, auxPrice: 165, tif: .gtc
        ))
        let stop70 = try await first.placeOrder(BrokerOrderRequest(
            accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 70, auxPrice: 170, tif: .gtc
        ))
        await first.cancelAndTell(id: original.id)
        for _ in 0..<3 { await runs.broker.stepTick() }
        await first.flushBrokerEvents()
        await first.shutdown()

        await runs.broker.goesUnseen(stop70.id, isListed: false)
        await runs.broker.forgetCompletedOrders()
        runs.clock.advance(seconds: 3 * 86_400)

        let second = try await runs.start()
        await runs.broker.say([.positionsUpdated(accountId: pos.accountId, positions: second.livePositions.filter { $0.id != pos.id } + [updated])])
        await second.flushBrokerEvents()
        let ticking = Task { while !Task.isCancelled { runs.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
        defer { ticking.cancel() }
        try await comes("partial warning without guessing reason") { self.partialWarnings(second).count == 1 }
        let entry = try #require(partialWarnings(second).first)
        #expect(entry.item.title == "NVDA: stops cover 50 of 120")
        #expect(entry.item.order?.detail == "", "\(entry.item.order?.detail ?? "")")
        #expect(!entry.item.body.contains("Cancelled") && !entry.item.body.lowercased().contains("expired") && !entry.item.body.contains("The position has no stop."), "\(entry.item.body)")
        await second.shutdown()
    }

    // MARK: - Part 5: Nightly Sleep, Interrupted Judgement, Partial Fill While Closed

    @Test("The Mac slept over the close: a day stop that neither list names in the morning is no alarm")
    func dayStopMissingAfterSleepNoAlarm() async throws {
        try await run { store, day in
            let original = try stop(store)
            await store.cancelAndTell(id: original.id)
            for _ in 0..<3 { await day.broker.stepTick() }
            await store.flushBrokerEvents()
            let own = try await store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP",
                quantity: original.totalQuantity.wholeShares, auxPrice: 170, tif: .day
            ))
            await store.flushBrokerEvents()
            await store.setSimulatedConnection(up: false)
            await store.flushBrokerEvents()
            day.clock.advance(seconds: 20 * 3_600)
            await day.broker.goesUnseen(own.id, isListed: false)
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            let gone = CompletedOrder(
                order: try Order(
                    id: own.id, orderId: own.orderId, permId: own.permId, accountId: own.accountId, contract: own.contract, side: .sell,
                    orderType: "STP", totalQuantity: own.totalQuantity, auxPrice: own.auxPrice, tif: .day, status: .cancelled
                ),
                completedAt: day.clock.now, outcome: .cancelled, statusText: "Cancelled"
            )
            await ends(gone, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).isEmpty, "\(warnings(store).map(\.item.body))")
        }
    }

    @Test("The first list after the night still names the day stop, as Keel's own book does until it was missing twice: no alarm all the same")
    func dayStopStillNamedInTheMorning() async throws {
        try await run { store, day in
            let original = try stop(store)
            await store.cancelAndTell(id: original.id)
            for _ in 0..<3 { await day.broker.stepTick() }
            await store.flushBrokerEvents()
            let own = try await store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP",
                quantity: original.totalQuantity.wholeShares, auxPrice: 170, tif: .day
            ))
            await store.flushBrokerEvents()
            await store.setSimulatedConnection(up: false)
            await store.flushBrokerEvents()
            let known = store.liveOpenOrders.first { $0.id == own.id }
            let named = try #require(known)
            await day.broker.goesUnseen(own.id, isListed: false)
            day.clock.advance(seconds: 20 * 3_600)
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            await day.broker.say([.ordersSnapshot(
                accountId: own.accountId, open: store.liveOpenOrders.filter { $0.id != own.id } + [named], completed: store.liveCompletedOrders
            )])
            await store.flushBrokerEvents()
            await ends(try end(of: named, .cancelled, words: CompletedOrder.endedUnseenText, tif: .day, on: day), store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).isEmpty, "\(warnings(store).map(\.item.body))")
        }
    }

    @Test("Good till cancelled for days and a day order since this morning: cancelled at TWS before the close, it is told")
    func changedToADayOrder() async throws {
        try await run { store, day in
            let original = try stop(store)
            #expect(original.tif == .gtc)
            day.clock.advance(seconds: 24 * 3_600)
            let today = try Order(
                id: original.id, orderId: original.orderId, permId: original.permId, accountId: original.accountId, contract: original.contract,
                side: .sell, orderType: "STP", totalQuantity: original.totalQuantity, auxPrice: original.auxPrice, tif: .day, status: .preSubmitted
            )
            await day.broker.say([.orderUpdated(today)])
            await store.flushBrokerEvents()
            await ends(try end(of: today, .cancelled, words: "Cancelled", tif: .day, on: day), store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            #expect(warnings(store).count == 1, "\(store.notificationEntries.prefix(4).map(\.item.title))")
        }
    }

    @Test("A GTC stop missing from both lists after sleep still alerts once without guessing the reason, and UI never shows the internal marker")
    func gtcStopEndedUnseenStillTellsFactWithoutReason() async throws {
        try await run { store, day in
            let original = try stop(store)
            await store.setSimulatedConnection(up: false)
            await store.flushBrokerEvents()
            day.clock.advance(seconds: 20 * 3_600)
            await day.broker.goesUnseen(original.id, isListed: false)
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            let gone = CompletedOrder(
                order: try Order(
                    id: original.id, orderId: original.orderId, permId: original.permId, accountId: original.accountId, contract: original.contract, side: .sell,
                    orderType: "STP", totalQuantity: original.totalQuantity, auxPrice: original.auxPrice, tif: .gtc, status: .cancelled
                ),
                completedAt: day.clock.now, outcome: .cancelled, statusText: CompletedOrder.endedUnseenText
            )
            await ends(gone, store, day)
            await passes(StopOfAFailedClose.secondsForThePosition, store, day)
            let told = warnings(store)
            #expect(told.count == 1, "\(store.notificationEntries.prefix(4).map(\.item.title))")
            let entry = try #require(told.first)
            #expect(entry.item.isUnread == true && entry.activeNeedsAction == true && entry.item.sign == .reject)
            #expect(entry.item.order?.detail == "The position has no stop.", "\(entry.item.order?.detail ?? "")")
            #expect(!entry.item.body.contains("Cancelled") && !entry.item.body.lowercased().contains("expired"), "\(entry.item.body)")
            #expect(!entry.item.body.contains(CompletedOrder.endedUnseenText))
            // Orders/Cancelled UI shows "Cancelled", never the internal marker.
            let portfolio = await store.portfolioViewModel()
            let cancelledRow = try #require(portfolio.cancelledTab.rows.first { $0.orderId == original.id })
            #expect(cancelledRow.reasonText == "Cancelled", "\(cancelledRow.reasonText)")
            #expect(!cancelledRow.reasonText.contains(CompletedOrder.endedUnseenText))
        }
    }

    @Test("Connection lost during watched-stop judgement keeps the disk record intact and judges on the next connection")
    func connectionLostDuringJudgementKeepsRecordAndJudgesOnReconnect() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let stop = try stop(first)
        await first.shutdown()

        await runs.broker.goesUnseen(stop.id, isListed: true)
        let second = try await runs.start()
        #expect(second.trading.hasJudgedWatchedStops == false)
        #expect(second.trading.loadedWatchedStops?.count == 1)

        // Cancel the background timer so we drive the exact suspension point inside `judgeWatchedStops`.
        second.trading.watchedStopsTask?.cancel()
        second.trading.watchedStopsTask = nil
        runs.clock.advance(seconds: StopOfAFailedClose.secondsForThePosition + 0.5)

        let firstAttempt = Task { @MainActor in await second.followWatchedStops() }
        await Task.yield()
        #expect(second.trading.isJudgingWatchedStops == true)
        // A second judgement must not run beside the first.
        await second.followWatchedStops()
        #expect(second.trading.hasJudgedWatchedStops == false)
        // Lists/connection become unavailable synchronously on MainActor while `judgeWatchedStops` is suspended on disk.
        second.alertWatch.hasLiveOrders = false
        await firstAttempt.value
        await second.setSimulatedConnection(up: false)
        await second.flushBrokerEvents()

        #expect(second.trading.hasJudgedWatchedStops == false, "Interrupted judgement must not be marked done.")
        #expect(second.trading.isJudgingWatchedStops == false)
        #expect(second.trading.loadedWatchedStops?.count == 1, "Loaded stops must remain until judgement completes.")
        #expect(try await runs.watchedStops().count == 1, "Disk record must not be overwritten.")
        #expect(warnings(second).isEmpty)

        // Reconnect: judgement runs cleanly on the next connection's complete lists and tells once.
        await second.setSimulatedConnection(up: true)
        await second.flushBrokerEvents()
        let ticking = Task { while !Task.isCancelled { runs.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
        defer { ticking.cancel() }
        try await comes("judged on reconnect") { self.warnings(second).count == 1 }
        #expect(second.trading.hasJudgedWatchedStops == true)
        try await comes("disk cleared after judgement") { try await runs.watchedStops().isEmpty }
        await second.shutdown()
    }

    @Test("A stop filled in part and then cancelled while Keel was closed: the rest of the position has no stop")
    func stopFilledInPartThenCancelledWhileClosed() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let original = try stop(first)
        await first.shutdown()
        await runs.broker.goesUnseen(original.id, isListed: false)
        let second = try await runs.start()
        let ended = CompletedOrder(
            order: try Order(
                id: original.id, orderId: original.orderId, permId: original.permId, accountId: original.accountId, contract: original.contract,
                side: .sell, orderType: "STP", totalQuantity: original.totalQuantity, filledQuantity: 20, auxPrice: original.auxPrice, status: .cancelled
            ),
            completedAt: runs.clock.now, outcome: .cancelled, statusText: "Cancelled by Trader"
        )
        await runs.broker.say([.executionRecorded(try OrderExecution(
            execId: "try.1", orderId: original.orderId, clientId: original.clientId, accountId: original.accountId, contract: original.contract, side: .sell,
            quantity: 20, price: 168, venue: "NASDAQ", timestamp: runs.clock.now
        ))])
        await runs.broker.say([.ordersSnapshot(accountId: original.accountId, open: second.liveOpenOrders, completed: [ended])])
        await second.flushBrokerEvents()
        for _ in 0..<5 { runs.clock.advance(seconds: 1); for _ in 0..<50 { await Task.yield() }; await second.flushBrokerEvents() }
        #expect(warnings(second).count == 1)
        await second.shutdown()
    }

    @Test("A stop whose executions make up its whole size while Keel was closed is filled: no alarm")
    func stopFilledAcrossTwoExecutionsWhileClosedNoAlarm() async throws {
        let runs = try MultiRun()
        defer { try? FileManager.default.removeItem(at: runs.root) }
        let first = try await runs.start()
        let original = try stop(first)
        await first.shutdown()
        await runs.broker.goesUnseen(original.id, isListed: false)
        let second = try await runs.start()
        await runs.broker.say([
            .executionRecorded(try OrderExecution(
                execId: "full.1", orderId: original.orderId, clientId: original.clientId, accountId: original.accountId, contract: original.contract, side: .sell,
                quantity: 200, price: 172, venue: "NASDAQ", timestamp: runs.clock.now
            )),
            .executionRecorded(try OrderExecution(
                execId: "full.2", orderId: original.orderId, clientId: original.clientId, accountId: original.accountId, contract: original.contract, side: .sell,
                quantity: 400, price: 171.9, venue: "NASDAQ", timestamp: runs.clock.now
            ))
        ])
        await second.flushBrokerEvents()
        for _ in 0..<5 { runs.clock.advance(seconds: 1); for _ in 0..<50 { await Task.yield() }; await second.flushBrokerEvents() }
        #expect(warnings(second).isEmpty && partialWarnings(second).isEmpty)
        await second.shutdown()
    }
}
