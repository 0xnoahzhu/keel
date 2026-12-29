import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A216: Keel says that a stop still works, IBKR cancels it after all, and whoever counts on it hears that the position has no stop.
@Suite("A216: a stop that goes after it was said to work", .timeLimit(.minutes(3)))
@MainActor
struct StopThatGoesLaterA216Tests {
    private struct Days {
        let clock = TestClock()
        let broker: SimulatedBroker
        let root: URL

        init() throws {
            broker = SimulatedBroker(clock: clock)
            root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a216")
        }

        @MainActor func start(_ settings: KeelSettings? = nil, effects: SystemEffects = .silent()) async throws -> KeelStore {
            let (store, _) = try await KeelStore.makeInMemoryTestStore(
                clock: clock, broker: broker, rootDirectory: root, initialSettings: settings, effects: effects
            )
            await store.open()
            await store.connect()
            await store.flushBrokerEvents()
            return store
        }

        var disk: DiskStore { get throws { try DiskStore(rootDirectory: root) } }
        func kept() async throws -> [OrderQuestion] { try await disk.orderQuestions(of: CanonicalMarket.accountId).filter(\.isClosingUnderWay) }
    }

    private func days(_ body: (Days) async throws -> Void) async throws {
        let days = try Days()
        defer { try? FileManager.default.removeItem(at: days.root) }
        try await body(days)
    }

    private func run(_ body: (KeelStore, Days) async throws -> Void) async throws {
        try await days { days in
            let store = try await days.start()
            try await body(store, days)
            await store.shutdown()
        }
    }

    private func comes(_ what: String, _ isSo: () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<1000 {
            if try await isSo() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
    }

    private func stop(_ store: KeelStore) throws -> Order {
        try #require(store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder && $0.side == .sell })
    }

    private func warnings(_ store: KeelStore) -> [StoredNotificationEntry] { store.notificationEntries.filter { $0.item.title == "NVDA has no stop" } }

    /// The closing order was given up while the cancel of the stop had no answer.
    private func givesUp(_ store: KeelStore, _ stop: Order) async {
        await store.followCancels(ofFailedClose: .closeStopped(blocking: stop, reason: nil, cancelled: []), among: [stop], in: stop.accountId)
    }

    /// News of an order that has nothing to do with it.
    private func newsOfAnother(_ store: KeelStore, _ days: Days, times: Int = 1) async throws {
        let other = try #require(store.liveOpenOrders.first { $0.contract.symbol != "NVDA" && $0.status.isWorking })
        for _ in 0..<times {
            await days.broker.say([.orderUpdated(other)])
            await store.flushBrokerEvents()
        }
    }

    private func isSaidToWork(_ store: KeelStore) -> Bool {
        store.notificationEntries.contains { $0.item.order?.news == .cancelRefused && $0.item.symbol == "NVDA" }
    }

    private func cancels(_ order: Order, _ store: KeelStore, _ days: Days) async throws {
        try await days.broker.cancelOrder(id: order.id, in: order.accountId)
        for _ in 0..<3 { await days.broker.stepTick() }
        await store.flushBrokerEvents()
        await passes(StopOfAFailedClose.secondsForThePosition, store, days)
    }

    /// The time passes, and what waited for it has had its turn.
    private func passes(_ seconds: Double, _ store: KeelStore, _ days: Days) async {
        for _ in 0..<50 { await Task.yield() }
        days.clock.advance(seconds: seconds)
        for _ in 0..<200 { await Task.yield() }
        await store.flushBrokerEvents()
    }

    private func expectWarning(_ store: KeelStore, _ name: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let told = warnings(store)
        #expect(told.count == 1, "\(name): \(store.notificationEntries.prefix(5).map(\.item.title))", sourceLocation: sourceLocation)
        #expect(told.first?.item.isUnread == true && told.first?.activeNeedsAction == true && told.first?.item.kind == .order, "\(name)", sourceLocation: sourceLocation)
        // Nothing was refused, and it is as red as a refusal.
        #expect(told.first?.item.sign == .reject, sourceLocation: sourceLocation)
        #expect(told.first?.item.body.contains("The position has no stop.") == true, "\(name): \(told.first?.item.body ?? "")", sourceLocation: sourceLocation)
    }

    // MARK: - After a Closing Order That Was Not Sent

    @Test("Said to work once or five times, and cancelled then: told once, unread, with the page behind it", arguments: [1, 5])
    func afterOtherNews(_ times: Int) async throws {
        try await run { store, days in
            let stop = try stop(store)
            await givesUp(store, stop)
            try await newsOfAnother(store, days, times: times)
            #expect(isSaidToWork(store) && warnings(store).isEmpty)
            try await cancels(stop, store, days)
            try await newsOfAnother(store, days, times: 2)
            expectWarning(store, "after \(times)")
            let note = store.undoSnapshot.note(for: KeelStore.orderNotes)
            #expect(note?.kind == .warning && note?.text.hasSuffix("NVDA has no stop.") == true, "\(note?.text ?? "no note")")
            #expect(store.trading.stopsOfFailedClose.isEmpty)
        }
    }

    @Test("On a quiet account it is told without another message, also when the clock is some milliseconds behind the one that sleeps, or the positions are late", arguments: [false, true])
    func quietAccount(_ arePositionsLate: Bool) async throws {
        try await run { store, days in
            let stop = try stop(store)
            await givesUp(store, stop)
            try await newsOfAnother(store, days)
            try await days.broker.cancelOrder(id: stop.id, in: stop.accountId)
            for _ in 0..<3 { await days.broker.stepTick() }
            await store.flushBrokerEvents()
            let end = try #require(store.trading.stopsOfFailedClose[stop.id]?.end)
            store.trading.stopsOfFailedClose[stop.id]?.end = (end.completed, end.entryId, end.since.addingTimeInterval(0.005))
            if arePositionsLate { store.alertWatch.hasLivePositions = false }
            await passes(StopOfAFailedClose.secondsForThePosition, store, days)
            #expect(warnings(store).isEmpty, "Too early.")
            if arePositionsLate {
                for _ in 0..<3 { await passes(1, store, days) }
                #expect(warnings(store).isEmpty && store.trading.stopWatch != nil, "Nobody knows yet, and Keel goes on looking.")
                store.alertWatch.hasLivePositions = true
            }
            await passes(1, store, days)
            expectWarning(store, "late: \(arePositionsLate)")
            await passes(1, store, days)
            #expect(store.trading.stopWatch == nil, "Nothing is left to look at.")
        }
    }

    @Test("Heard and seen also with every switch for orders and refusals off: none of them is about a position without its stop")
    func switchesOff() async throws {
        try await days { days in
            let (sound, notifier) = (SilentSoundOutput(), SilentUserNotifier())
            var settings = KeelSettings()
            settings.enableMacOSNotifications = true
            for kind in [NotificationPreferenceKind.reject, .order] {
                settings.notificationChannels[kind] = NotificationChannelFlags(inKeel: false, macOS: false, sound: false)
            }
            let store = try await days.start(settings, effects: .silent(sound: sound, notifier: notifier))
            store.isAppInForeground = false
            let stop = try stop(store)
            await givesUp(store, stop)
            try await newsOfAnother(store, days)
            #expect(!sound.playedCues.contains(.reject), "That it was not cancelled is what the switches are about.")
            try await cancels(stop, store, days)
            expectWarning(store, "off")
            try await comes("it is heard") { sound.playedCues.contains(.reject) }
            try await comes("macOS tells it") { notifier.postedRequests.contains { $0.title.contains("NVDA has no stop") } }
            await store.shutdown()
        }
    }

    @Test("Not cancelled: one entry at the bell, which names the order, and the page says it too", arguments: [true, false])
    func toldInOneEntry(_ isOfClosing: Bool) async throws {
        try await run { store, days in
            let stop = try stop(store)
            let known = Set(store.notificationEntries.map(\.id))
            if isOfClosing { await givesUp(store, stop) }
            else { store.trading.answers.questions = [OrderAnswers.Question(number: 77, orders: [stop], isAll: false, isDue: true)] }
            try await newsOfAnother(store, days, times: 2)
            for _ in 0..<20 { await Task.yield() }
            let new = store.notificationEntries.filter { !known.contains($0.id) }.map(\.item)
            #expect(new.count == 1 && new.first?.title.contains("not cancelled") == true, "\(new.map(\.title))")
            #expect(new.first?.title.contains("NVDA") == true, "\(new.map(\.title))")
            #expect(store.undoSnapshot.note(for: KeelStore.orderNotes)?.text.hasPrefix("Not cancelled: ") == true)
        }
    }

    enum Lists: CaseIterable { case asCancelled, inNone }

    @Test("It goes while Keel is not connected: the lists of the next connection tell it, also when they do not name it", arguments: Lists.allCases)
    func duringAnOutage(_ lists: Lists) async throws {
        try await run { store, days in
            let stop = try stop(store)
            await givesUp(store, stop)
            try await newsOfAnother(store, days)
            // Confirmed while nobody listens: the store hears nothing before the connection is back.
            await store.setSimulatedConnection(up: false)
            await store.flushBrokerEvents()
            #expect(warnings(store).isEmpty)
            await days.broker.goesUnseen(stop.id, isListed: lists == .asCancelled)
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            let ticking = Task { while !Task.isCancelled { days.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
            defer { ticking.cancel() }
            try await comes("the end is told") { !warnings(store).isEmpty }
            expectWarning(store, "\(lists)")
            #expect(warnings(store).first?.item.body.contains("do not tell how") == (lists == .inNone), "\(warnings(store).first?.item.body ?? "")")
        }
    }

    @Test("Its end comes before the positions of the new connection: told when they are there")
    func positionsComeLater() async throws {
        try await run { store, days in
            let stop = try stop(store)
            await givesUp(store, stop)
            try await newsOfAnother(store, days)
            store.alertWatch.hasLivePositions = false
            let end = try Order(
                id: stop.id, orderId: stop.orderId, permId: stop.permId, accountId: stop.accountId, contract: stop.contract, side: stop.side,
                orderType: stop.orderType, totalQuantity: stop.totalQuantity, auxPrice: stop.auxPrice, status: .cancelled
            )
            let isKept = await store.tellEndAfterFailedClose(CompletedOrder(order: end, completedAt: days.clock.now, outcome: .cancelled), id: "ord-end-x")
            #expect(isKept && warnings(store).isEmpty && store.trading.stopsOfFailedClose[stop.id]?.end != nil)
            await passes(StopOfAFailedClose.secondsForThePosition, store, days)
            #expect(warnings(store).isEmpty, "Nobody knows yet.")
            store.alertWatch.hasLivePositions = true
            await store.followStopsThatMayGo()
            expectWarning(store, "positions")
        }
    }

    // MARK: - Another Try to Close

    @Test("Another try to close does not leave either, for a reason of its own: the stop is still followed, also when it went meanwhile", arguments: [false, true])
    func anotherTryFails(_ wentMeanwhile: Bool) async throws {
        try await run { store, days in
            let stop = try stop(store)
            await givesUp(store, stop)
            try await newsOfAnother(store, days)
            let followed = store.trading.stopsOfFailedClose
            store.trading.stopsOfFailedClose = [:]
            // As when the closing order leaves: the cancel is Keel's own.
            store.trading.cancelsSent = [stop.id]
            if wentMeanwhile { try await cancels(stop, store, days) }
            #expect(warnings(store).isEmpty)
            await store.followAgain(followed)
            await passes(StopOfAFailedClose.secondsForThePosition, store, days)
            if !wentMeanwhile { try await cancels(stop, store, days) }
            expectWarning(store, "meanwhile: \(wentMeanwhile)")
        }
    }

    // MARK: - After a New Start

    private func question(_ stop: Order, _ clock: TestClock) -> OrderQuestion {
        let draft = OrderDraft(contract: stop.contract, side: .sell, orderType: "LMT", quantity: stop.totalQuantity.wholeShares, limitPrice: 184.10)
        let request = BrokerOrderRequest(
            contract: stop.contract, side: .sell, orderType: "LMT", quantity: draft.quantity, limitPrice: 184.10, closesPosition: true,
            cancelsWorkingOrderIds: [stop.id]
        )
        return OrderQuestion(
            id: OrderQuestion.newClosingId(), account: CanonicalMarket.accountId, sentAt: clock.now, message: .order(request), draft: nil, told: draft,
            cancelled: [stop], clientId: stop.clientId
        )
    }

    @Test("Keel is closed after it has said that the stop works: what became of it is told by the next run, nothing while it works", arguments: [true, false])
    func afterANewStart(_ goesWhileClosed: Bool) async throws {
        try await days { days in
            let first = try await days.start()
            let stop = try stop(first), closing = question(stop, days.clock)
            try await days.disk.keepOrderQuestion(closing)
            first.trading.closingsOnTheDisk[closing.id] = ClosingOnTheDisk(account: closing.account, replaced: [stop.id])
            first.trading.writtenDownNow.insert(closing.id)
            await givesUp(first, stop)
            try await newsOfAnother(first, days)
            #expect(isSaidToWork(first))
            #expect(try await days.kept().first?.wasToldAsLost == true, "The disk keeps it as long as the stop works.")
            if goesWhileClosed { try await days.broker.cancelOrder(id: stop.id, in: stop.accountId) }
            await first.shutdown()

            let next = try await days.start()
            let ticking = Task { while !Task.isCancelled { days.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
            defer { ticking.cancel() }
            if !goesWhileClosed {
                try await comes("the stop is followed") { !next.trading.stopsOfFailedClose.isEmpty }
                try await newsOfAnother(next, days, times: 3)
                #expect(warnings(next).isEmpty && next.connectionBanner == nil, "Nothing is new.")
                #expect(!next.notificationEntries.contains { $0.item.id.hasPrefix("sent-closing-") })
                try await cancels(try self.stop(next), next, days)
            }
            try await comes("the end is told") { !warnings(next).isEmpty }
            expectWarning(next, "closed: \(goesWhileClosed)")
            try await newsOfAnother(next, days)
            try await comes("the disk has nothing any more") { try await days.kept().isEmpty }
            await next.shutdown()
        }
    }

    // MARK: - No False Alarm

    enum NoAlarm: CaseIterable { case itWorksOn, anotherStop, positionSold, targetFilled, itFilled, itRanOut }

    @Test("It works on, another stop has taken its place, the position is sold, the target beside it filled, it filled, or its day was over: no warning", arguments: NoAlarm.allCases)
    func noFalseAlarm(_ reason: NoAlarm) async throws {
        try await run { store, days in
            let stop = try stop(store)
            await givesUp(store, stop)
            try await newsOfAnother(store, days)
            #expect(isSaidToWork(store))
            func ends(_ status: IBOrderStatus, _ outcome: CompletedOrderOutcome) async throws {
                let end = CompletedOrder(
                    order: try Order(
                        id: stop.id, orderId: stop.orderId, permId: stop.permId, accountId: stop.accountId, contract: stop.contract, side: stop.side,
                        orderType: stop.orderType, totalQuantity: stop.totalQuantity, auxPrice: stop.auxPrice, status: status
                    ),
                    completedAt: days.clock.now, outcome: outcome
                )
                await days.broker.say([.ordersSnapshot(
                    accountId: stop.accountId, open: store.liveOpenOrders.filter { $0.id != stop.id }, completed: store.liveCompletedOrders + [end]
                )])
                await store.flushBrokerEvents()
            }
            switch reason {
            case .itWorksOn:
                try await newsOfAnother(store, days, times: 4)
                #expect(store.trading.stopsOfFailedClose[stop.id] != nil, "It is still followed.")
            case .anotherStop:
                _ = try await store.placeOrder(BrokerOrderRequest(
                    accountId: stop.accountId, contract: stop.contract, side: .sell, orderType: "STP", quantity: stop.totalQuantity.wholeShares, auxPrice: 150
                ))
                await store.flushBrokerEvents()
                try await cancels(stop, store, days)
            case .positionSold:
                let left = store.livePositions.filter { $0.contract.holdingKey != stop.contract.holdingKey }
                await days.broker.say([.positionsUpdated(accountId: stop.accountId, positions: left)])
                await store.flushBrokerEvents()
                #expect(store.trading.stopsOfFailedClose.isEmpty, "Nothing is left that it could protect.")
                try await ends(.cancelled, .cancelled)
            case .targetFilled:
                // IBKR cancels the stop at once, and the position goes a moment later.
                try await ends(.cancelled, .cancelled)
                #expect(warnings(store).isEmpty)
                await passes(1, store, days)
                await days.broker.say([.positionsUpdated(accountId: stop.accountId, positions: store.livePositions.filter { $0.contract.holdingKey != stop.contract.holdingKey })])
                await store.flushBrokerEvents()
            case .itFilled: try await ends(.filled, .filled)
            case .itRanOut: try await ends(.cancelled, .expired)
            }
            await passes(6, store, days)
            #expect(warnings(store).isEmpty, "\(reason): \(store.notificationEntries.prefix(4).map(\.item.title))")
            #expect(!store.notificationEntries.contains { $0.item.body.contains("The position has no stop.") }, "\(reason)")
        }
    }

    // MARK: - A Cancel by Hand

    @Test("The same for a stop that was cancelled by hand, alone or with all others", arguments: [false, true])
    func cancelledByHand(_ isAll: Bool) async throws {
        try await run { store, days in
            let stop = try stop(store)
            store.trading.answers.questions = [OrderAnswers.Question(number: 77, orders: [stop], isAll: isAll, isDue: true)]
            try await newsOfAnother(store, days)
            #expect(isSaidToWork(store) && warnings(store).isEmpty)
            try await cancels(stop, store, days)
            expectWarning(store, "all: \(isAll)")
            #expect(warnings(store).first?.item.body.contains("closing order") == false, "There was none.")
        }
    }

    @Test("Cancelled by hand once more, and gone: that is what the user asked for, and no alarm")
    func cancelledByHandAgain() async throws {
        try await run { store, days in
            let stop = try stop(store)
            store.trading.answers.questions = [OrderAnswers.Question(number: 77, orders: [stop], isAll: false, isDue: true)]
            try await newsOfAnother(store, days)
            #expect(isSaidToWork(store))
            await store.cancelAndTell(id: stop.id)
            for _ in 0..<3 { await days.broker.stepTick() }
            await store.flushBrokerEvents()
            #expect(!store.liveOpenOrders.contains { $0.id == stop.id && $0.status.isWorking } && warnings(store).isEmpty)
        }
    }
}
