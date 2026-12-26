import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore

/// A106: what became of an order is said as it was: the part that filled, the stop that went, and only what is known.
@Suite("A106: what became of an order", .timeLimit(.minutes(2)))
@MainActor
struct WhatBecameOfAnOrderTests {
    private typealias Fixture = TradingStoreFixture

    private func run(_ body: (KeelStore, SimulatedBroker, TestClock) async throws -> Void) async throws {
        try await Fixture.run { store, clock in try await body(store, try #require(store.broker as? SimulatedBroker), clock) }
    }

    private func passes(_ seconds: Int, _ store: KeelStore, _ clock: TestClock) async {
        for _ in 0..<seconds {
            for _ in 0..<50 { await Task.yield() }
            clock.advance(seconds: 1)
        }
        for _ in 0..<50 { await Task.yield() }
        await store.flushBrokerEvents()
    }

    private func ticks(_ count: Int, _ store: KeelStore, _ broker: SimulatedBroker) async {
        for _ in 0..<count { await broker.stepTick() }
        await store.flushBrokerEvents()
        for _ in 0..<50 { await Task.yield() }
    }

    private func note(_ store: KeelStore) -> String { store.undoSnapshot.note(for: KeelStore.orderNotes)?.text ?? "" }
    private func entry(_ prefix: String, _ store: KeelStore) -> StoredNotificationEntry? {
        store.notificationEntries.first { $0.id.hasPrefix(prefix) }
    }

    /// No English is left in the Chinese words of a notice but names.
    private func isTranslated(_ entry: StoredNotificationEntry) throws -> Bool {
        let order = try #require(entry.item.order)
        let words = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: entry.item.timestamp)
        let left = EnglishLeftovers.words(in: words.title(of: order) + words.body(of: order, at: entry.item.timestamp))
        #expect(left.subtracting([order.draft.contract.symbol]).isEmpty, "\(words.title(of: order)) / \(words.body(of: order, at: entry.item.timestamp))")
        return left.subtracting([order.draft.contract.symbol]).isEmpty
    }

    /// An order of Keel that stands far from the market, as IBKR's lists show it.
    private func adds(
        _ id: Int, _ contract: Contract, side: OrderSide, type: String = "LMT", price: Double, of total: Decimal, filled: Decimal = 0,
        parent: Int? = nil, byPermId: Bool = false, reference: String? = nil, to store: KeelStore, _ broker: SimulatedBroker
    ) async throws -> Order {
        let order = try Order(
            id: "k\(id)", orderId: id, permId: 700_000 + id, clientId: try #require(store.gatewayInfo?.clientId), parentId: byPermId ? nil : parent,
            parentPermId: byPermId ? parent.map { 700_000 + $0 } : nil, accountId: CanonicalMarket.accountId, contract: contract, side: side, orderType: type, totalQuantity: total, filledQuantity: filled,
            limitPrice: type == "LMT" ? price : nil, auxPrice: type == "LMT" ? nil : price, tif: .gtc, orderRef: reference, status: .submitted
        )
        await broker.addOrder(ofOtherProgram: order)
        await store.flushBrokerEvents()
        return order
    }

    /// 600 NVDA are being closed far above the market, and their stop went for it.
    private func closes(filled: Decimal = 0, _ store: KeelStore, _ broker: SimulatedBroker) async throws -> (closing: Order, stop: Order) {
        let stop = try #require(store.liveOpenOrders.first { $0.id == "o1" })
        try await broker.cancelOrder(id: stop.id, in: stop.accountId)
        await ticks(3, store, broker)
        try #require(!store.liveOpenOrders.contains { $0.id == stop.id })
        let closing = try await adds(
            9_100, stop.contract, side: .sell, price: 230, of: 600, filled: filled, reference: OrderReviewViewModel.closingReference, to: store, broker
        )
        store.trading.replacedOrders[closing.id] = [stop]
        return (closing, stop)
    }

    private func follows(_ order: Order, _ store: KeelStore) async {
        await store.undoStack.postNote(in: KeelStore.orderNotes, text: "Sent to IBKR: Sell 600 NVDA, limit 230.00.")
        await store.refreshTradingNotes()
        await store.startFollowingSentOrder(id: order.id, sentence: "Sell 600 NVDA, limit 230.00")
    }

    /// A long position in a stock that no order works on.
    private func withoutStop(_ store: KeelStore) throws -> Position {
        try #require(store.effectivePositions.first { held in
            held.contract.kind == .stock && held.quantity > 0 && !store.liveOpenOrders.contains { $0.contract.id == held.contract.id }
        })
    }

    // MARK: 1. An exercise without an answer

    private func holdsCalls(_ store: KeelStore, _ broker: SimulatedBroker, side: OrderSide = .buy, _ quantity: Int = 5) async throws -> Position {
        let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call)
        _ = try await broker.placeOrder(BrokerOrderRequest(contract: call, side: side, orderType: "MKT", quantity: quantity))
        await ticks(3, store, broker)
        return try #require(store.effectivePositions.first { $0.contract.option?.strike == 170 })
    }

    @Test("The answer to an exercise is lost: its review ends as unknown, and no second one goes out of the same sheet")
    func exerciseUnknown() async throws {
        try await run { store, broker, clock in
            let held = try await holdsCalls(store, broker)
            #expect(await store.openExerciseReview(held.contract, quantity: 2) == nil)
            let session = try #require(store.openedReview())
            await Fixture.arm(session, clock)
            await broker.meetNextOrder(with: .answerLost(arrives: false))
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            #expect(session.outcome == nil && session.review.isAnswerUnknown)
            let words = try #require(session.review.preview.refusalText)
            #expect(words.contains("not known") && words.contains("evening"), "\(words)")
            await broker.setConnectionUp(true)
            await store.flushBrokerEvents()
            session.typeContracts("1")
            session.typeContracts("2")
            await passes(2, store, clock)
            #expect(!session.review.arming.isArmed && !session.review.footer.isConfirmEnabled)
            #expect(store.trading.sentExercises.count == 1)
            // A new sheet says what went out.
            store.cancelReview()
            #expect(await store.openExerciseReview(held.contract, quantity: 2) == nil)
            #expect(store.openedReview()?.review.warnings.contains { $0.id == "exerciseSent" && $0.mustTick && $0.text.contains("of 2") } == true)
        }
    }

    @Test("An open review of an exercise counts what is sent meanwhile, and the line has to be ticked anew")
    func exercisesOfNow() async throws {
        try await run { store, broker, clock in
            let held = try await holdsCalls(store, broker)
            #expect(await store.openExerciseReview(held.contract, quantity: 1) == nil)
            let session = try #require(store.openedReview())
            await Fixture.arm(session, clock)
            #expect(!session.review.warnings.contains { $0.id == "exerciseSent" })
            for quantity in [2, 1] {
                await store.noteSentExercise(OptionExerciseRequest(accountId: held.accountId, contract: held.contract, quantity: quantity), held: 5)
                store.bumpVersion()
                await Fixture.settle { session.review.warnings.contains { $0.id == "exerciseSent" } }
                let line = try #require(session.review.warnings.first { $0.id == "exerciseSent" })
                #expect(line.text.contains(quantity == 2 ? "of 2 " : "of 3 ") && line.mustTick && !line.isTicked, "\(line.text)")
                session.toggleWarning(line.id)
            }
        }
    }

    // MARK: 2. Stop and target of an entry that has ended

    @Test("The size of an entry is changed and it fills at once: its stop of the old size has a notice")
    func fillsAfterTheChange() async throws {
        try await run { store, broker, clock in
            let entry = try await broker.placeOrder(BrokerOrderRequest(
                contract: Contract.stock("NVDA"), side: .buy, orderType: "LMT", quantity: 100, limitPrice: 150,
                bracket: BrokerBracketAttachment(stopPrice: 140, stopOrderType: "STP", targetPrice: 250)
            ))
            await store.flushBrokerEvents()
            await broker.keepSizeOfParts()
            _ = try await store.modifyOrder(id: entry.id, patch: BrokerOrderPatch(quantity: 50), in: entry.accountId)
            await broker.setPriceOverride(149, for: entry.contract)
            await ticks(1, store, broker)
            await broker.setPriceOverride(nil, for: entry.contract)
            #expect(store.liveCompletedOrders.contains { $0.order.id == entry.id && $0.outcome == .filled })
            await passes(8, store, clock)
            let told = try #require(entryNotice("parts-", entry.id, store))
            #expect(told.activeNeedsAction && told.item.body.contains("50") && told.item.body.contains("100"), "\(told.item.body)")
        }
    }

    private func entryNotice(_ prefix: String, _ id: String, _ store: KeelStore) -> StoredNotificationEntry? {
        store.notificationEntries.first { $0.id.hasPrefix(prefix) && $0.id.hasSuffix(id) && !$0.isOver }
    }

    @Test("The answer to a change of the size is lost and the change arrived: the stop of the old size has a notice")
    func lostChange() async throws {
        try await run { store, broker, clock in
            let entry = try await broker.placeOrder(BrokerOrderRequest(
                contract: Contract.stock("NVDA"), side: .buy, orderType: "LMT", quantity: 100, limitPrice: 150,
                bracket: BrokerBracketAttachment(stopPrice: 140, stopOrderType: "STP", targetPrice: 250)
            ))
            await store.flushBrokerEvents()
            await broker.keepSizeOfParts()
            await broker.meetNextOrder(with: .answerLost(arrives: true))
            await #expect(throws: BrokerError.answerUnknown(id: entry.id, isChange: true)) {
                _ = try await store.modifyOrder(id: entry.id, patch: BrokerOrderPatch(quantity: 50), in: entry.accountId)
            }
            await passes(8, store, clock)
            await broker.setConnectionUp(true)
            await store.flushBrokerEvents()
            await passes(8, store, clock)
            #expect(entryNotice("parts-", entry.id, store)?.activeNeedsAction == true, "\(store.notificationEntries.map(\.id))")
        }
    }

    @Test("An entry ends with 40 of 100 filled: parts that stay for 100 have a notice, a stop that went with it has one, whichever IBKR does", arguments: [true, false], [true, false])
    func entryEndsInPart(_ partsStay: Bool, isTiedByPermId: Bool) async throws {
        try await run { store, broker, clock in
            let held = try withoutStop(store)
            let entry = try await adds(9_200, held.contract, side: .buy, price: 1, of: 100, filled: 40, to: store, broker)
            let stop = try await adds(9_201, held.contract, side: .sell, type: "STP", price: 0.5, of: 100, parent: 9_200, byPermId: isTiedByPermId, to: store, broker)
            let target = try await adds(9_202, held.contract, side: .sell, price: 99_999, of: 100, parent: 9_200, byPermId: isTiedByPermId, to: store, broker)

            #expect(store.askCancelOrder(id: entry.id))
            let question = try #require(store.overlays.confirmationAlert?.message)
            #expect(question.contains("40 of 100") && question.contains("Sell stop 0.50") && question.contains("99,999.00"), "\(question)")
            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 1)
            if !partsStay {
                for part in [stop, target] { try await broker.cancelOrder(id: part.id, in: part.accountId) }
            }
            await ticks(3, store, broker)
            await passes(8, store, clock)

            if partsStay {
                let told = try #require(entryNotice("parts-filled-", entry.id, store))
                #expect(told.activeNeedsAction && told.item.body.contains("40") && told.item.body.contains("100"), "\(told.item.body)")
                #expect(try isTranslated(told))
                #expect(entryNotice("stop-gone-", entry.id, store) == nil)
            } else {
                #expect(entryNotice("parts-", entry.id, store) == nil)
                let told = try #require(entryNotice("stop-gone-", entry.id, store))
                #expect(told.activeNeedsAction && told.item.body.contains("40 of 100") && told.item.body.contains("Sell stop 0.50"), "\(told.item.body)")
                #expect(told.item.body.contains("the position has no stop"))
                #expect(try isTranslated(told))
                // Its button leads to the chart, where a stop can be written.
                #expect(NotificationDestination(rawValue: told.item.destination) == .chart && !told.item.actionLabel.isEmpty)
                // Another stop for the position: it is over.
                _ = try await adds(9_203, held.contract, side: .sell, type: "STP", price: 0.5, of: held.quantity, to: store, broker)
                await passes(1, store, clock)
                #expect(entryNotice("stop-gone-", entry.id, store) == nil)
            }
        }
    }

    @Test("The target of an entry fills as soon as the entry has ended: the stop went for the target, and nobody says that a stop is missing")
    func targetFills() async throws {
        try await run { store, broker, clock in
            let held = try withoutStop(store)
            let entry = try await adds(9_200, held.contract, side: .buy, price: 1, of: 100, filled: 40, to: store, broker)
            let stop = try await adds(9_201, held.contract, side: .sell, type: "STP", price: 0.5, of: 100, parent: 9_200, to: store, broker)
            _ = try await adds(9_202, held.contract, side: .sell, price: 99_999, of: 100, filled: 40, parent: 9_200, to: store, broker)
            try await broker.cancelOrder(id: entry.id, in: entry.accountId)
            for id in [stop.id, "k9202"] { try await broker.cancelOrder(id: id, in: entry.accountId) }
            await ticks(3, store, broker)
            await passes(8, store, clock)
            #expect(entry_(store).isEmpty, "\(entry_(store))")
        }
    }

    @Test("The row of a working order says in both languages how much of it has filled")
    func partialRow() async throws {
        try await run { store, broker, _ in
            let held = try withoutStop(store)
            let order = try await adds(9_300, held.contract, side: .sell, price: 99_999, of: 600, filled: 400, to: store, broker)
            #expect(OrderDescriber.describe(order, context: OrderDescriptionContext(quote: nil, now: TradingFixture.now)).state == "Partial 400 / 600")
            for (language, word) in [(AppLanguageChoice.english, "Partial"), (.simplifiedChinese, "\u{90E8}\u{5206}\u{6210}\u{4EA4}")] {
                try await store.setLanguage(language)
                for english in ["Partial 400 / 600", "partial 400 / 600"] {
                    #expect(store.tradingPhrases.line(english) == (language == .english ? english : "\(word) 400 / 600"))
                }
            }
        }
    }

    @Test("An entry that ends without a fill, and one that filled as a whole and was never changed, have no notice about their parts")
    func nothingToSay() async throws {
        try await run { store, broker, clock in
            let held = try withoutStop(store)
            let entry = try await adds(9_200, held.contract, side: .buy, price: 1, of: 100, to: store, broker)
            let stop = try await adds(9_201, held.contract, side: .sell, type: "STP", price: 0.5, of: 100, parent: 9_200, to: store, broker)
            for order in [entry, stop] { try await broker.cancelOrder(id: order.id, in: order.accountId) }
            await ticks(3, store, broker)
            await passes(8, store, clock)
            #expect(entry_(store).isEmpty, "\(entry_(store))")
        }
    }

    private func entry_(_ store: KeelStore) -> [String] {
        store.notificationEntries.map(\.id).filter { $0.hasPrefix("parts-") || $0.hasPrefix("stop-gone-") }
    }

    // MARK: 3. A closing order that ends without a fill

    @Test("A closing order ends after another note has come: the bell names the stop that went for it, until the position has another one")
    func closingEnds() async throws {
        try await run { store, broker, clock in
            let (closing, stop) = try await closes(store, broker)
            await follows(closing, store)
            await store.undoStack.postNote(in: KeelStore.orderNotes, text: "Another note.")
            await store.refreshTradingNotes()
            try await broker.cancelOrder(id: closing.id, in: closing.accountId)
            await ticks(3, store, broker)
            let told = try #require(entry("ord-end-\(closing.id)", store))
            #expect(told.activeNeedsAction && told.item.isUnread, "\(told)")
            #expect(told.item.body.contains("Sell stop 172.00") && told.item.body.contains("the position has no stop"), "\(told.item.body)")
            #expect(!told.item.body.contains("had filled"))
            #expect(try isTranslated(told))
            #expect(NotificationDestination(rawValue: told.item.destination) == .chart)
            #expect(store.trading.replacedOrders.isEmpty)

            _ = try await adds(9_101, stop.contract, side: .sell, type: "STP", price: 100, of: 600, to: store, broker)
            await passes(1, store, clock)
            #expect(entry("ord-end-\(closing.id)", store)?.activeNeedsAction == false)
        }
    }

    /// The lists of the start and of the end of an outage come one after the other.
    @Test("A closing order ends while the positions are not known: its stop is named as cancelled, and nothing is said about the position")
    func closingEndsUnseen() async throws {
        try await run { store, broker, _ in
            let (closing, stop) = try await closes(store, broker)
            store.alertWatch.hasLivePositions = false
            await store.tellEnd(closing, as: .cancelled, id: "ord-end-unseen", detail: "", replaced: [stop])
            let told = try #require(entry("ord-end-unseen", store))
            #expect(told.item.isUnread && told.item.body.contains("no longer working: Sell stop 172.00"), "\(told.item.body)")
            #expect(!told.item.body.contains("the position has no stop") && !told.activeNeedsAction)
        }
    }

    @Test("A closing order never reached IBKR: the bell names the stop that went for it, also to whoever wants no word about orders placed")
    func closingNeverArrived() async throws {
        try await run { store, broker, _ in
            let (closing, _) = try await closes(store, broker)
            try await store.changeSetting(.channels(.order, NotificationChannelFlags(inKeel: false, macOS: false, sound: false)))
            await store.tellNeverArrived(closing)
            let told = try #require(store.notificationEntries.first { $0.item.order?.news == .notArrived })
            #expect(told.activeNeedsAction && told.item.body.contains("Sell stop 172.00") && told.item.body.contains("the position has no stop"), "\(told.item.body)")
            #expect(try isTranslated(told))
            #expect(store.trading.replacedOrders.isEmpty)
        }
    }

    @Test("The answer to a closing order was lost and it did not arrive: the bell names its stop until the position has another one")
    func lostClosingNotArrived() async throws {
        try await run { store, broker, clock in
            let (closing, stop) = try await closes(store, broker)
            store.trading.replacedOrders = [:]
            store.trading.unanswered[closing.id] = UnansweredOrder(
                draft: nil, sentence: "Sell 600 NVDA", order: OrderTicketViewModel.draft(for: closing), sentAt: TradingFixture.now, cancelled: [stop]
            )
            await store.resolveUnansweredOrder(id: closing.id, isChange: false, hasArrived: false, order: nil)
            @MainActor func told() -> StoredNotificationEntry? { store.notificationEntries.first { $0.item.order?.news == .notArrived } }
            #expect(told()?.activeNeedsAction == true && told()?.item.body.contains("the position has no stop") == true, "\(told()?.item.body ?? "nothing")")
            _ = try await adds(9_101, stop.contract, side: .sell, type: "STP", price: 100, of: 600, to: store, broker)
            await passes(1, store, clock)
            #expect(told()?.activeNeedsAction == false)
        }
    }

    @Test("The answer to a closing order was lost and it has arrived: the stops that went for it are known to the note and to the bell")
    func closingFoundAgain() async throws {
        try await run { store, broker, _ in
            let (closing, stop) = try await closes(store, broker)
            store.trading.replacedOrders = [:]
            store.trading.unanswered[closing.id] = UnansweredOrder(
                draft: nil, sentence: "Sell 600 NVDA", order: OrderTicketViewModel.draft(for: closing), sentAt: TradingFixture.now, cancelled: [stop]
            )
            await store.resolveUnansweredOrder(id: closing.id, isChange: false, hasArrived: true, order: closing)
            #expect(store.trading.replacedOrders[closing.id] == [stop])
        }
    }

    @Test("An order that takes the place of a stop stands on the disk with that stop as soon as IBKR has answered, and no more when it has ended")
    func closingIsWrittenDown() async throws {
        try await run { store, broker, _ in
            let stop = try #require(store.liveOpenOrders.first { $0.id == "o1" })
            let request = BrokerOrderRequest(
                accountId: stop.accountId, contract: stop.contract, side: .sell, orderType: "LMT", quantity: 600, limitPrice: 230,
                orderRef: OrderReviewViewModel.closingReference, cancelsWorkingOrderIds: [stop.id]
            )
            let order = try await store.placeOrder(request)
            await ticks(3, store, broker)
            let kept = try await store.accountsDisk.sentOrderTimes().compactMap(\.closing)
            #expect(kept.map(\.order.id) == [order.id] && kept.first?.replaced.map(\.id) == [stop.id])
            try await broker.cancelOrder(id: order.id, in: order.accountId)
            await ticks(3, store, broker)
            #expect(try #require(entry("ord-end-\(order.id)", store)).item.body.contains("the position has no stop"))
            #expect(try await store.accountsDisk.sentOrderTimes().allSatisfy { $0.closing == nil })
        }
    }

    // MARK: 3. Across a restart

    enum WhileClosed: CaseIterable, Sendable { case works, ends, isForgotten }

    @Test("Keel is closed while a closing order works: the next start knows the stop that went for it, and tells of an end it did not see", arguments: WhileClosed.allCases)
    func closingAcrossARestart(_ what: WhileClosed) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a106-days")
        defer { try? FileManager.default.removeItem(at: root) }
        @MainActor func start() async throws -> KeelStore {
            let (store, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, rootDirectory: root)
            await store.open()
            await store.connect()
            await store.flushBrokerEvents()
            return store
        }
        func kept() async throws -> [SentClosing] { try await DiskStore(rootDirectory: root).sentOrderTimes().compactMap(\.closing) }

        let first = try await start()
        let (closing, stop) = try await closes(first, broker)
        await first.noteSentTime(of: closing, at: clock.now, replaced: [stop])
        #expect(try await kept() == [SentClosing(order: closing, replaced: [stop])])
        await first.shutdown()
        // Somebody cancels it in TWS meanwhile.
        if what != .works { try await broker.connect(); try await broker.cancelOrder(id: closing.id, in: closing.accountId) }
        for _ in 0..<3 { await broker.stepTick() }
        if what == .isForgotten { await broker.forgetCompletedOrders() }

        let next = try await start()
        for _ in 0..<8 where what != .works && !next.notificationEntries.contains(where: { $0.item.order?.stopsGone != nil }) { await passes(1, next, clock) }
        if what == .works {
            #expect(next.trading.replacedOrders[closing.id] == [stop])
            #expect(entry("ord-end-\(closing.id)", next) == nil)
            try await broker.cancelOrder(id: closing.id, in: closing.accountId)
            await ticks(3, next, broker)
        }
        let told = try #require(next.notificationEntries.first { $0.item.order?.stopsGone != nil }, "\(next.notificationEntries.map(\.id))")
        #expect(told.activeNeedsAction && told.item.body.contains("Sell stop 172.00") && told.item.body.contains("the position has no stop"), "\(told.item.body)")
        #expect(told.item.order?.news == (what == .isForgotten ? .endedUnseen : .cancelled) && told.item.body.contains("do not tell how") == (what == .isForgotten))
        #expect(try isTranslated(told))
        #expect(try await kept().isEmpty)
        #expect(next.notificationEntries.count { $0.item.order?.stopsGone != nil } == 1)
        await next.shutdown()
    }

    @Test("A refused closing order and one that filled leave nothing on the disk; one that expired behind a second stop names none")
    func nothingLeft() async throws {
        try await run { store, broker, clock in
            let (closing, stop) = try await closes(store, broker)
            await store.noteSentTime(of: closing, at: clock.now, replaced: [stop])
            _ = try await adds(9_101, stop.contract, side: .sell, type: "STP", price: 100, of: 600, to: store, broker)
            try await broker.cancelOrder(id: closing.id, in: closing.accountId)
            await ticks(3, store, broker)
            let told = try #require(entry("ord-end-\(closing.id)", store))
            #expect(!told.activeNeedsAction && told.item.order?.stopsGone == nil && !told.item.body.contains("Sell stop 172.00"), "\(told.item.body)")
            #expect(store.trading.sentTimes.allSatisfy { $0.closing == nil } && store.trading.replacedOrders.isEmpty)
        }
    }

    // MARK: 4. A part that filled

    @Test("400 of 600 are filled: the note after ten seconds, the note about the end and the bell say so")
    func filledInPart() async throws {
        try await run { store, broker, clock in
            let (closing, _) = try await closes(filled: 400, store, broker)
            await follows(closing, store)
            await passes(11, store, clock)
            #expect(note(store).contains("400 of 600 filled, 200 still work. The bid was") && !note(store).contains("not filled yet"), "\(note(store))")
            try await broker.cancelOrder(id: closing.id, in: closing.accountId)
            await ticks(3, store, broker)
            #expect(note(store).hasPrefix("Cancelled:") && note(store).contains("400 of 600 had filled."), "\(note(store))")
            #expect(note(store).hasSuffix("the position has no stop."), "\(note(store))")
            let told = try #require(entry("ord-end-\(closing.id)", store))
            #expect(told.item.body.contains("400 of 600 had filled."), "\(told.item.body)")
            await store.navigate(to: .portfolio)
            store.selectPortfolioTab(.cancelled)
            store.setSelection(.cancelledOrder(id: closing.id))
            store.openPeek()
            #expect(store.peekPanelViewModel().head.sentence.contains("400 of 600 filled"), "\(store.peekPanelViewModel().head.sentence)")
            #expect(try isTranslated(told))
        }
    }

    @Test("Cancel All says which orders had filled, as a whole or in part")
    func cancelAllCounts() async throws {
        try await run { store, broker, clock in
            let nvda = try #require(store.liveOpenOrders.first { $0.id == "o1" }?.contract)
            _ = try await adds(9_300, nvda, side: .sell, price: 230, of: 600, filled: 400, to: store, broker)
            let count = store.ordersOfCancelAll.count
            #expect(store.askCancelAllOrders())
            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 1)
            await ticks(3, store, broker)
            await passes(1, store, clock)
            #expect(note(store).hasPrefix("Cancel All: \(count) orders cancelled.") && note(store).contains("400 of 600 had filled"), "\(note(store))")
        }
    }

    @Test("An order fills while Cancel All is on its way: it is not counted as cancelled")
    func cancelAllAfterAFill() async throws {
        try await run { store, broker, clock in
            let held = try withoutStop(store)
            let price = try #require(store.quote(for: held.contract)?.last)
            let order = try await adds(9_301, held.contract, side: .sell, price: price + 5, of: 10, to: store, broker)
            let count = store.ordersOfCancelAll.count
            await broker.meetCancel(ofOrder: order.id, with: .refusedLater(code: 161, reason: "Too late"))
            #expect(store.askCancelAllOrders())
            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 1)
            await broker.setPriceOverride(price + 10, for: held.contract)
            await ticks(3, store, broker)
            await passes(1, store, clock)
            #expect(store.liveCompletedOrders.first { $0.order.id == order.id }?.outcome == .filled)
            #expect(note(store) == "Cancel All: \(count - 1) orders cancelled. One had filled already.", "\(note(store))")
        }
    }

    @Test("The price in the note after ten seconds has the time it came, not that of now")
    func timeOfThePrice() async throws {
        try await run { store, broker, clock in
            let (closing, _) = try await closes(store, broker)
            await broker.setHoldPrices(true)
            await store.flushBrokerEvents()
            await passes(1, store, clock)
            guard case .ready(_, let came) = store.market.quote(closing.contract) else { Issue.record("There is no price"); return }
            clock.advance(seconds: 1_200)
            await store.flushBrokerEvents()
            guard case .ready(_, let still) = store.market.quote(closing.contract), still == came else { Issue.record("The price went on"); return }
            await follows(closing, store)
            await passes(11, store, clock)
            let time = KeelFormat.timeOfDay(minute: EasternWallTime(date: came).minuteOfDay)
            #expect(note(store).contains("The bid was") && note(store).contains(time), "\(note(store)), it came at \(time)")
        }
    }

    // MARK: 5. Cancel All

    @Test("An order comes while the question of Cancel All stands: the first press cancels nothing and the question names it too")
    func asksAgain() async throws {
        try await run { store, broker, clock in
            let before = store.ordersOfCancelAll.count
            #expect(store.askCancelAllOrders())
            let held = try withoutStop(store)
            _ = try await adds(9_400, held.contract, side: .sell, type: "STP", price: 0.5, of: held.quantity, to: store, broker)
            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 1)
            await ticks(2, store, broker)
            #expect(store.ordersOfCancelAll.count == before + 1 && !store.liveOpenOrders.contains { $0.status == .pendingCancel })
            let again = try #require(store.overlays.confirmationAlert)
            #expect(again.kind == .cancelAllOrders && again.title.contains("\(before + 1)") && again.message.contains(held.contract.symbol))
            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 1)
            await ticks(3, store, broker)
            await passes(1, store, clock)
            #expect(store.ordersOfCancelAll.isEmpty)
        }
    }

    @Test("A question about orders does not come back after the PIN")
    func gone() async throws {
        try await run { store, _, _ in
            for isAll in [true, false] {
                #expect(isAll ? store.askCancelAllOrders() : store.askCancelOrder(id: "o1"))
                await store.lockWorkspace()
                _ = await store.enterLockPINText("123456")
                #expect(!store.isLocked && store.overlays.confirmationAlert == nil)
            }
        }
    }

    // MARK: 6. A parked change that is in force

    @Test("IBKR shows a parked change late: it leaves the row; one that is not in force stays")
    func parkedChange() async throws {
        try await run { store, broker, _ in
            let order = try #require(store.liveOpenOrders.first { $0.contract.kind == .stock && $0.limitPrice != nil })
            let price = try #require(order.limitPrice) - 1
            store.portfolioState.pendingModificationsByOrderId[order.id] = PortfolioPendingOrderModification.make(
                orderId: order.id, patch: BrokerOrderPatch(limitPrice: price), isOption: false, localizer: .english
            )
            await broker.say([.orderUpdated(order)])
            await store.flushBrokerEvents()
            #expect(store.portfolioState.pendingModificationsByOrderId[order.id] != nil)
            _ = try await broker.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: price), in: order.accountId)
            await store.flushBrokerEvents()
            #expect(store.liveOpenOrders.first { $0.id == order.id }?.limitPrice == price)
            #expect(store.portfolioState.pendingModificationsByOrderId[order.id] == nil)
        }
    }

    // MARK: 7. The review an answer belongs to

    @Test("The order of the review is what is told of a lost order, and the open sheet hears that it did not arrive although its words changed")
    func ownReview() async throws {
        try await run { store, broker, clock in
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("170", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true)
            #expect(ticket.draft.tradingHours == .regular)
            await broker.refusePreviews(with: .notTradedAroundTheClock(code: 10_378, message: "Not now", suggestedChoices: [.extended]))
            #expect(store.openReview(of: ticket))
            let session = try #require(store.openedReview())
            await Fixture.settle { session.review.arming.previewPhase != .asking }
            await broker.refusePreviews(with: nil)
            store.useHoursInReview(.extended)
            await Fixture.arm(session, clock)
            #expect(session.review.reviewedDraft?.tradingHours == .extended)
            await broker.meetNextOrder(with: .answerLost(arrives: false))
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            #expect(session.review.isAnswerUnknown)
            #expect(store.trading.unanswered.values.first?.order?.tradingHours == .extended)
            try await store.setLanguage(.simplifiedChinese)
            await broker.setConnectionUp(true)
            await store.flushBrokerEvents()
            await Fixture.settle { !session.review.isAnswerUnknown }
            #expect(!session.review.isAnswerUnknown)
        }
    }

    // MARK: 8. Shares behind a sold call

    @Test("Closing the shares behind five sold calls has a line with their number to tick; a sale that leaves enough has none")
    func soldCalls() async throws {
        try await run { store, broker, clock in
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 220, right: .call)
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: call, side: .sell, orderType: "MKT", quantity: 5))
            await ticks(3, store, broker)
            #expect(store.effectivePositions.first { $0.contract.id == call.id }?.quantity == -5)
            let shares = try #require(store.effectivePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
            try #require(shares.quantity == 600)
            #expect(await store.openClosingReview(contractId: shares.contract.id))
            let session = try #require(store.openedReview())
            let line = try #require(session.review.warnings.first { $0.id == "soldCalls" })
            #expect(line.mustTick && line.text.contains("5"), "\(line.text)")
            _ = await store.handleEscape()

            for (quantity, calls) in [(100, nil), (101, "1"), (300, "2")] {
                #expect(store.openOrderTicket(symbol: "NVDA", side: .sell))
                var ticket = try #require(store.orderTicket())
                ticket.type("\(quantity)", in: .size)
                #expect(ticket.commit(.size) == true)
                #expect(store.openReview(of: ticket))
                let line = store.openedReview()?.review.warnings.first { $0.id == "soldCalls" }
                #expect((line != nil) == (calls != nil) && line?.text.contains(calls ?? "") ?? true, "\(quantity): \(line?.text ?? "none")")
                store.cancelReview()
                _ = await store.handleEscape()
            }
        }
    }
}
