import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A188 core tests:
/// - Safeguard A: review is installed before notifying observers once (zero nil-review frames, locked opens nothing, known facts do not double-notify).
/// - Safeguard B: `ShownReview(sessionId, contentVersion)` gates `confirmReview(shown:)`, logs kinds only (no amounts), redraws on mismatch, and restarts 0.6 s only for another review or user change.
/// - Visible-only 0.6 s arming on `store.clock` (preview starts immediately; arming pauses when hidden).
/// - `ConfirmationAlertOverlay` identity (`id: UUID`) gates `answerConfirmationAlert(id:buttonIndex:)`.
@Suite("KeelCore A188 — review shows at once, Safeguard B, visible arming, and alert identity", .timeLimit(.minutes(1)))
@MainActor
struct ReviewShowsAtOnceA188CoreTests {
    private typealias Fixture = TradingStoreFixture

    private func runWithBroker(
        refreshInterval: Duration = .zero,
        _ body: (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock, log: .silent)
        let (store, root) = try await KeelStore.makeIsolated(
            broker: broker, simulationControl: broker, clock: clock, refreshInterval: refreshInterval
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        do {
            try await body(store, broker, clock)
        } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    private func seedLongOption(
        symbol: String = "NVDA",
        strike: Double = 170,
        right: OptionRight = .call,
        quantity: Int = 2,
        in store: KeelStore,
        broker: SimulatedBroker
    ) async throws -> Position {
        let account = try #require(store.shownAccount)
        let opt = try Contract.option(underlying: symbol, expiry: "20261211", strike: strike, right: right)
        _ = try await broker.placeOrder(BrokerOrderRequest(
            accountId: account, contract: opt, side: .buy, orderType: "MKT", quantity: quantity
        ))
        for _ in 0..<3 { await broker.stepTick() }
        await store.flushBrokerEvents()
        return try #require(store.effectivePositions.first { $0.contract.id == opt.id && $0.quantity >= Decimal(quantity) })
    }

    @Test("Safeguard A: every review kind notifies observers once with openedReview() already installed, even with facts already known")
    func everyKindInstallsBeforeNotifyingOnce() async throws {
        try await runWithBroker { store, broker, _ in
            let held = try await seedLongOption(in: store, broker: broker)
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let working = try #require(store.liveOpenOrders.first { $0.orderType == "STP" && $0.contract.symbol == "NVDA" })

            // Pre-load facts so loadFacts() has nothing new to fetch.
            await store.loadFacts(for: nvda)
            await store.loadFacts(for: held.contract)

            var notifications = 0
            var firstNotificationHadReview = false
            var sawNilReviewWhileOpen = 0
            let token = store.addObserver(isVisible: { true }, restsWithMainWindow: false) {
                notifications += 1
                if notifications == 1 {
                    firstNotificationHadReview = store.isOrderReviewOpen && store.openedReview() != nil
                }
                if store.isOrderReviewOpen && store.openedReview() == nil {
                    sawNilReviewWhileOpen += 1
                }
            }
            defer { store.removeObserver(token) }

            // 1. Exercise
            notifications = 0
            firstNotificationHadReview = false
            #expect(await store.openExerciseReview(held.contract, action: .exercise, quantity: 1) == nil)
            #expect(store.openedReview()?.review.kind == .exercise)
            #expect(notifications == 1 && firstNotificationHadReview, "Exercise opening must notify once with review installed, got \(notifications)")
            store.cancelReview()

            // 2. Lapse
            notifications = 0
            firstNotificationHadReview = false
            #expect(await store.openExerciseReview(held.contract, action: .lapse, quantity: 1) == nil)
            #expect(store.openedReview()?.review.kind == .exercise)
            #expect(notifications == 1 && firstNotificationHadReview, "Lapse opening must notify once with review installed, got \(notifications)")
            store.cancelReview()

            // 3. Close (opening itself installs review on the very first notification before loadFacts)
            notifications = 0
            firstNotificationHadReview = false
            #expect(await store.openClosingReview(contractId: nvda.id))
            #expect(store.openedReview()?.review.kind == .close)
            #expect(firstNotificationHadReview, "Close must already have openedReview() on its first notification")
            store.cancelReview()

            // 4. New order (openOrderReview)
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            notifications = 0
            firstNotificationHadReview = false
            #expect(store.openOrderReview())
            #expect(store.openedReview()?.review.kind == .place)
            #expect(notifications == 1 && firstNotificationHadReview, "openOrderReview must notify once with review installed, got \(notifications)")
            store.cancelReview()
            await store.closeOrderWindow()

            // 5. Modify (showOrderChange straight to review with kept change)
            store.portfolioState.pendingModificationsByOrderId[working.id] = PortfolioPendingOrderModification.make(
                orderId: working.id, patch: BrokerOrderPatch(stopPrice: 173), isOption: false, localizer: store.localizer
            )
            notifications = 0
            firstNotificationHadReview = false
            #expect(await store.openOrderChange(id: working.id))
            #expect(store.openedReview()?.review.kind == .modify)
            #expect(firstNotificationHadReview, "Modify must already have openedReview() on its first notification")
            store.cancelReview()

            #expect(sawNilReviewWhileOpen == 0, "No observer may ever see isOrderReviewOpen==true while openedReview()==nil")
        }
    }

    @Test("Safeguard A: locked Keel opens no review, no sheet, and no alert")
    func lockedOpensNothing() async throws {
        try await runWithBroker { store, broker, _ in
            let held = try await seedLongOption(in: store, broker: broker)
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let working = try #require(store.liveOpenOrders.first { $0.status.isWorking })
            #expect(await store.lockWorkspace())

            #expect(await store.openExerciseReview(held.contract) != nil)
            #expect(await store.openClosingReview(contractId: nvda.id) == false)
            #expect(await store.openOrderChange(id: working.id) == false)
            #expect(store.openOrderReview() == false)
            #expect(store.openedReview() == nil)
            #expect(!store.isOrderReviewOpen)
            #expect(store.overlays.sheet == nil)
            #expect(store.overlays.confirmationAlert == nil)
        }
    }

    @Test("Visible-only 0.6 s arming: preview runs immediately, arming waits for visible draw and pauses while hidden")
    func visibleOnlyArmingOnClock() async throws {
        let clock = TestClock()
        var previewCalls = 0
        var sentCount = 0
        let draft = OrderDraft.fresh(contract: try TradingFixture.nvda(), side: .buy, menuType: .limit, quote: TradingFixture.quote())
        let ticket = OrderTicketViewModel(draft: draft, environment: try TradingFixture.environment())
        let session = OrderReviewSession(
            review: OrderReviewViewModel.order(in: ticket),
            clock: clock,
            actions: .init(
                preview: { _ in
                    previewCalls += 1
                    return TradingFixture.preview()
                },
                send: { _ in sentCount += 1 }
            )
        )

        session.start()
        // Preview starts right away, before the window has drawn anything.
        await Fixture.settle { session.review.arming.previewPhase == .ready }
        #expect(previewCalls == 1)

        // Clock advances without draw: arming stays at 0.
        clock.advance(by: .seconds(5))
        for _ in 0..<20 { await Task.yield() }
        #expect(session.review.arming.elapsedSeconds == 0)
        #expect(!session.review.footer.isConfirmEnabled)

        // Drawn while hidden/covered: arming STILL stays at 0.
        session.noteDrawn(version: session.contentVersion, isVisible: false)
        clock.advance(by: .seconds(5))
        for _ in 0..<20 { await Task.yield() }
        #expect(session.review.arming.elapsedSeconds == 0)
        #expect(!session.review.footer.isConfirmEnabled)

        // Visible for 0.3 s, then hidden for 5 s: only 0.3 s counted.
        session.noteDrawn(version: session.contentVersion, isVisible: true)
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(by: .milliseconds(300))
        session.setVisibility(false)
        await Fixture.settle { clock.pendingSleeperCount == 0 }
        clock.advance(by: .seconds(5))
        for _ in 0..<20 { await Task.yield() }
        #expect(!session.review.footer.isConfirmEnabled)
        #expect(session.review.arming.elapsedSeconds >= 0.29 && session.review.arming.elapsedSeconds < 0.6)

        // Visible again for another 0.3 s -> now armed.
        session.setVisibility(true)
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(by: .milliseconds(300))
        await Fixture.settle { session.review.footer.isConfirmEnabled }
        #expect(session.review.footer.isConfirmEnabled)

        await session.confirm()
        #expect(sentCount == 1)
    }

    @Test("Safeguard B: confirmReview(shown:) rejects nil, wrong session, and stale contentVersion; logs kinds only; restarts 0.6 s only on another review")
    func confirmReviewShownGuard() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a188-log")
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = LogWriter(rootDirectory: folder)
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock, log: writer.log)
        writer.log.setBroker(.simulated)
        writer.log.setKeelClock(clock)
        let (store, _) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, rootDirectory: folder, logWriter: writer
        )
        try await store.start()
        do {
            let beforeOrders = store.liveOpenOrders.count
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("170", in: .limitPrice)
            _ = ticket.commit(.limitPrice)
            store.updateOrderDraft(ticket.draft)
            #expect(store.openOrderReview())

            let session = try #require(store.openedReview())
            await Fixture.arm(session, clock)
            #expect(session.review.footer.isConfirmEnabled)

            // 1. Stale contentVersion (same session): refuses, redraws, does NOT restart 0.6 s.
            let versionBefore = store.stateVersion
            let staleVersion = ShownReview(sessionId: session.id, contentVersion: session.contentVersion - 1)
            await store.confirmReview(shown: staleVersion)
            #expect(store.liveOpenOrders.count == beforeOrders)
            #expect(store.stateVersion > versionBefore, "Mismatch must immediately bump version to redraw")
            #expect(session.review.arming.hasWaitedArmingDelay, "Same session version mismatch must NOT restart 0.6 s")
            #expect(session.review.footer.isConfirmEnabled)

            // 2. Nil shown: refuses, redraws, restarts 0.6 s.
            let versionBeforeNil = store.stateVersion
            await store.confirmReview(shown: nil)
            #expect(store.liveOpenOrders.count == beforeOrders)
            #expect(store.stateVersion > versionBeforeNil)
            #expect(!session.review.arming.hasWaitedArmingDelay, "Nil shown (different session) must restart 0.6 s")

            // Re-arm.
            await Fixture.arm(session, clock)
            #expect(session.review.footer.isConfirmEnabled)

            // 3. Another session's UUID: refuses, redraws, restarts 0.6 s.
            let wrongSession = ShownReview(sessionId: UUID(), contentVersion: session.contentVersion)
            await store.confirmReview(shown: wrongSession)
            #expect(store.liveOpenOrders.count == beforeOrders)
            #expect(!session.review.arming.hasWaitedArmingDelay, "Different session must restart 0.6 s")

            // 4. Re-arm and confirm with matching ShownReview -> sends exactly 1 order.
            await Fixture.arm(session, clock)
            await store.confirmReview(shown: session.shownIdentity)
            await store.flushBrokerEvents()
            #expect(store.liveOpenOrders.count == beforeOrders + 1)
        } catch {
            await store.shutdown()
            writer.end(why: "test")
            throw error
        }
        await store.shutdown()
        writer.end(why: "test")

        let refusalLogs = LogReader(rootDirectory: folder).lines().filter {
            $0.event == "confirm-review" && $0["result"]?.text == "refused"
        }
        #expect(refusalLogs.count >= 3, "Expected >= 3 refusal logs, got \(refusalLogs.count)")
        for entry in refusalLogs {
            #expect(entry["kind"]?.text == "place", "Log must record review kind only: \(entry.fields)")
            let rendered = String(describing: entry.fields)
            #expect(!rendered.contains("170") && !rendered.contains("100"), "Log must not include amounts/prices: \(entry.fields)")
        }
    }

    @Test("contentVersion grows on every change that alters what is sent or read")
    func contentVersionGrowsOnChanges() async throws {
        try await runWithBroker { store, broker, clock in
            let held = try await seedLongOption(symbol: "NVDA", strike: 170, right: .call, quantity: 3, in: store, broker: broker)
            #expect(await store.openExerciseReview(held.contract, action: .exercise, quantity: 2) == nil)
            let ex = try #require(store.openedReview())
            let v1 = ex.contentVersion
            ex.stepContracts(1, isLarge: false)
            #expect(ex.contentVersion > v1, "Changing exercise contracts must grow contentVersion")

            let v2 = ex.contentVersion
            if let warn = ex.review.warnings.first(where: \.mustTick) {
                ex.toggleWarning(warn.id)
                #expect(ex.contentVersion > v2, "Toggling warning tick must grow contentVersion")
            }
            store.cancelReview()

            // Order preview + hours fix
            #expect(store.openOrderTicket(symbol: "BRK B", side: .buy))
            await Fixture.settle { store.orderTicket()?.draft.limitPrice != nil }
            var ticket = try #require(store.orderTicket())
            ticket.chooseHours(.always)
            store.updateOrderDraft(ticket.draft)
            #expect(store.openOrderReview())
            let ord = try #require(store.openedReview())
            let pv1 = ord.contentVersion
            await Fixture.settle { ord.review.arming.previewPhase != .asking }
            #expect(ord.contentVersion > pv1, "Preview answer must grow contentVersion")
            let pv2 = ord.contentVersion
            store.useHoursInReview(.extended)
            #expect(ord.contentVersion > pv2, "Changing trading hours must grow contentVersion")
            store.cancelReview()
            await store.closeOrderWindow()

            // Closing order whose limit follows a quote tick
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            #expect(await store.openClosingReview(contractId: nvda.id))
            let close = try #require(store.openedReview())
            await Fixture.arm(close, clock)
            let cv1 = close.contentVersion
            let oldBid = store.quote(for: nvda)?.bid ?? 184.0
            await broker.say([.quoteUpdated(contractId: nvda.id, quote: Quote(
                symbol: "NVDA", last: oldBid + 1.0, bid: oldBid + 1.0, ask: oldBid + 1.05, lastTradeTimestamp: clock.now
            ))])
            await store.flushBrokerEvents()
            #expect(close.contentVersion > cv1, "Closing limit following tick must grow contentVersion")
            #expect(close.review.arming.hasWaitedArmingDelay, "Quote tick must NOT restart 0.6 s arming")
            store.cancelReview()
        }
    }

    @Test("Item 11: ConfirmationAlertOverlay identity gates answerConfirmationAlert(id:buttonIndex:) for Cancel Order, Cancel All, and Quit")
    func confirmationAlertIdentityGuard() async throws {
        try await runWithBroker { store, broker, clock in
            let own = store.liveOpenOrders.filter { $0.clientId == (store.gatewayInfo?.clientId ?? 0) && $0.status.isWorking }
            try #require(own.count >= 2)

            // 1. Cancel Order A replaced by Cancel Order B: answering with A's id or nil cancels NOTHING and redraws B.
            #expect(store.askCancelOrder(id: own[0].id))
            let alertA = try #require(store.overlays.confirmationAlert)
            #expect(store.askCancelOrder(id: own[1].id))
            let alertB = try #require(store.overlays.confirmationAlert)
            #expect(alertA.id != alertB.id)

            let cancelIdx = try #require(alertB.buttons.firstIndex { $0.role == .destructive })
            let vBeforeNil = store.stateVersion
            await store.answerConfirmationAlert(id: nil, buttonIndex: cancelIdx)
            #expect(store.overlays.confirmationAlert?.id == alertB.id)
            #expect(store.stateVersion > vBeforeNil)

            let vBeforeWrong = store.stateVersion
            await store.answerConfirmationAlert(id: alertA.id, buttonIndex: cancelIdx)
            #expect(store.overlays.confirmationAlert?.id == alertB.id)
            #expect(store.stateVersion > vBeforeWrong)
            #expect(store.liveOpenOrders.contains { $0.id == own[1].id && $0.status.isWorking })

            // Answering with B's own id cancels B.
            await store.answerConfirmationAlert(id: alertB.id, buttonIndex: cancelIdx)
            #expect(store.overlays.confirmationAlert == nil)

            // 2. Cancel All identity check.
            #expect(store.askCancelAllOrders())
            let allAlert = try #require(store.overlays.confirmationAlert)
            let allCancelIdx = try #require(allAlert.buttons.firstIndex { $0.role == .destructive })
            await store.answerConfirmationAlert(id: UUID(), buttonIndex: allCancelIdx)
            #expect(store.overlays.confirmationAlert?.id == allAlert.id)
            // Keep orders by cancelling the alert with matching id.
            let keepIdx = try #require(allAlert.buttons.firstIndex { $0.role == .cancel })
            await store.answerConfirmationAlert(id: allAlert.id, buttonIndex: keepIdx)
            #expect(store.overlays.confirmationAlert == nil)

            // 3. Quit with an order on its way: wrong id leaves alert open and does not trigger quit.
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("170", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true && store.openReview(of: ticket))
            let session = try #require(store.openedReview())
            await Fixture.arm(session, clock)
            await broker.meetNextOrder(with: .late)
            let sending = Task { await store.confirmReview(shown: session.shownIdentity) }
            await Fixture.settle { session.review.arming.isSending && store.hasOrderOnItsWay }
            var quitCalled = false
            store.quitsAnyway = { quitCalled = true }
            #expect(store.asksBeforeQuitting())
            let quitAlert = try #require(store.overlays.confirmationAlert)
            #expect(quitAlert.kind == .quitWithOrderOnItsWay)
            let quitBtn = try #require(quitAlert.buttons.firstIndex { $0.role == .destructive })
            await store.answerConfirmationAlert(id: UUID(), buttonIndex: quitBtn)
            #expect(!quitCalled)
            #expect(store.overlays.confirmationAlert?.id == quitAlert.id)
            let waitBtn = try #require(quitAlert.buttons.firstIndex { $0.role == .cancel })
            await store.answerConfirmationAlert(id: quitAlert.id, buttonIndex: waitBtn)
            #expect(store.overlays.confirmationAlert == nil && !quitCalled)
            for _ in 0..<2_000 where !store.trading.onTheirWay.isEmpty {
                await broker.answerLateOrder()
                await Task.yield()
            }
            await sending.value
        }
    }

    @Test("Item 15: loadFacts still notifies surfaces via tradingDidChange even when facts are already known")
    func item15_loadFactsStillNotifiesWhenFactsKnown() async throws {
        try await runWithBroker { store, _, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            await store.loadFacts(for: nvda)
            let versionBefore = store.stateVersion
            await store.loadFacts(for: nvda)
            #expect(store.stateVersion > versionBefore, "loadFacts must still notify via tradingDidChange() when facts are already known")
        }
    }

    @Test("Item 16: post-refresh check stops & restarts 0.6 s on non-price change (exercise warning flip & closing hold-back), while live price-in-text tick does not stop exercise")
    func item16_postRefreshCheckBlocksNonPriceAndAllowsBusyMarketPriceText() async throws {
        try await runWithBroker(refreshInterval: .milliseconds(200)) { store, broker, clock in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let itmCall = try await seedLongOption(symbol: "NVDA", strike: 170, right: .call, quantity: 2, in: store, broker: broker)
            let otmCall = try await seedLongOption(symbol: "NVDA", strike: 185, right: .call, quantity: 2, in: store, broker: broker)

            // Part A: Exercise warning flips mustTick (option bid jumps above intrinsic -> exerciseSale flips false -> true)
            // between initial check and session.confirm(): MUST send nothing, redraw, and restart 0.6 s.
            await broker.say([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: 195.0, bid: 194.95, ask: 195.05, feedKind: .live, lastTradeTimestamp: clock.now)),
                .quoteUpdated(contractId: itmCall.contract.id, quote: Quote(symbol: "NVDA", last: 24.50, bid: 24.50, ask: 25.50, feedKind: .live, lastTradeTimestamp: clock.now))
            ])
            await store.flushBrokerEvents()
            clock.advance(by: .milliseconds(250))
            for _ in 0..<20 { await Task.yield() }

            #expect(await store.openExerciseReview(itmCall.contract, action: .exercise, quantity: 1) == nil)
            let ex1 = try #require(store.openedReview())
            await Fixture.arm(ex1, clock)
            #expect(ex1.review.footer.isConfirmEnabled)

            // Bid jumps above intrinsic (26.50 > 25.00) BEFORE coalesced 200 ms refresh fires.
            await broker.say([
                .quoteUpdated(contractId: itmCall.contract.id, quote: Quote(symbol: "NVDA", last: 26.50, bid: 26.50, ask: 27.00, feedKind: .live, lastTradeTimestamp: clock.now))
            ])
            await store.flushBrokerEvents()
            let exCountBefore = store.trading.sentExercises.count
            let vBeforeEx = store.stateVersion
            await store.confirmReview(shown: ex1.shownIdentity)
            #expect(store.trading.sentExercises.count == exCountBefore, "Non-price warning flip must send nothing")
            #expect(store.stateVersion > vBeforeEx, "Window must be redrawn on mismatch")
            #expect(!ex1.review.arming.hasWaitedArmingDelay, "More than a price in a text must restart the 0.6 s arming delay")
            store.cancelReview()

            // Part B: Closing order held back because market dropped below limit at Confirm -> sends nothing, redraws, restarts 0.6 s.
            await broker.say([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: 195.0, bid: 194.95, ask: 195.05, feedKind: .live, lastTradeTimestamp: clock.now))
            ])
            await store.flushBrokerEvents()
            clock.advance(by: .milliseconds(250))
            for _ in 0..<20 { await Task.yield() }

            #expect(await store.openClosingReview(contractId: nvda.id))
            let close = try #require(store.openedReview())
            await Fixture.arm(close, clock)
            #expect(close.review.footer.isConfirmEnabled)

            // Bid drops strictly below the drawn closing limit BEFORE coalesced refresh runs.
            let drawnCloseLimit = try #require(close.review.ticket?.draft.limitPrice)
            let droppedBid = max(1.0, ((drawnCloseLimit - 2.0) * 100).rounded() / 100)
            await broker.say([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: droppedBid, bid: droppedBid, ask: droppedBid + 0.10, feedKind: .live, lastTradeTimestamp: clock.now))
            ])
            await store.flushBrokerEvents()
            let vBeforeClose = store.stateVersion
            await store.confirmReview(shown: close.shownIdentity)
            #expect(close.outcome == nil && !close.review.arming.isSending, "Held-back closing order must send nothing")
            #expect(store.stateVersion > vBeforeClose)
            #expect(!close.review.arming.hasWaitedArmingDelay, "Submission/limit change before sending must restart 0.6 s")
            store.cancelReview()

            // Part C: Busy-market live price tick that ONLY changes the dollar figure in an already-ticked exerciseLoss text
            // MUST NOT stop the exercise.
            await broker.say([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: 180.0, bid: 179.95, ask: 180.05, feedKind: .live, lastTradeTimestamp: clock.now)),
                .quoteUpdated(contractId: otmCall.contract.id, quote: Quote(symbol: "NVDA", last: 0.50, bid: 0.40, ask: 0.60, feedKind: .live, lastTradeTimestamp: clock.now))
            ])
            await store.flushBrokerEvents()
            clock.advance(by: .milliseconds(250))
            for _ in 0..<20 { await Task.yield() }

            #expect(await store.openExerciseReview(otmCall.contract, action: .exercise, quantity: 1) == nil)
            let ex2 = try #require(store.openedReview())
            await Fixture.arm(ex2, clock)
            #expect(ex2.review.warnings.contains { $0.id == "exerciseLoss" && $0.isTicked })
            #expect(ex2.review.footer.isConfirmEnabled)

            // Live price moves 180.00 -> 179.00 (same live regime; only amount in exerciseLoss text moves $500 -> $600).
            await broker.say([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: 179.0, bid: 178.95, ask: 179.05, feedKind: .live, lastTradeTimestamp: clock.now))
            ])
            await store.flushBrokerEvents()
            let beforeBusyEx = store.trading.sentExercises.count
            await store.confirmReview(shown: ex2.shownIdentity)
            #expect(store.trading.sentExercises.count == beforeBusyEx + 1, "A live price tick that only updates a warning's dollar text must not stop an exercise")
        }
    }

    @Test("Item 17: Return in KeelStore.handleKeyEvent refuses to dismiss a .default alert without a matching drawnAlertId")
    func item17_storeHandleKeyEventReturnRequiresDrawnAlertId() async throws {
        try await runWithBroker { store, _, _ in
            await store.setSimulatedConnection(up: false)
            #expect(!store.openOrderTicket(symbol: "NVDA", side: .buy))
            let alert = try #require(store.overlays.confirmationAlert)
            #expect(alert.buttons.contains { $0.role == .default })

            // Without a drawn alert id from the view, Return must NOT dismiss the alert.
            let v1 = store.stateVersion
            let outcome = await store.handleKeyEvent(KeyInputEvent(key: .return))
            #expect(outcome == .handledByAlertDefault)
            #expect(store.overlays.confirmationAlert?.id == alert.id, "handleKeyEvent must not pass alert.id behind the view's back")
            #expect(store.stateVersion > v1)

            // Wrong drawnAlertId must also refuse to dismiss and redraw.
            let v2 = store.stateVersion
            _ = await store.handleKeyEvent(KeyInputEvent(key: .return), drawnAlertId: UUID())
            #expect(store.overlays.confirmationAlert?.id == alert.id)
            #expect(store.stateVersion > v2)

            // Matching drawnAlertId from the view dismisses the safe `.default` OK alert.
            _ = await store.handleKeyEvent(KeyInputEvent(key: .return), drawnAlertId: alert.id)
            #expect(store.overlays.confirmationAlert == nil)
        }
    }
}
