import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// One account at a time: what goes when it changes, what comes back, and what comes too late (`PLAN.md` A49).
@Suite("KeelCore A49: another account")
@MainActor
struct AccountChangeTests {
    typealias Fixture = TradingStoreFixture

    private static let paper = CanonicalMarket.accountId
    private static let live = CanonicalMarket.liveAccountId
    private static let both = [paper, live]
    private static let third: AccountNumber = "U0000042"
    private static let nvda = try! Contract.stock("NVDA")

    private func broker(_ store: KeelStore) throws -> SimulatedBroker { try #require(store.broker as? SimulatedBroker) }

    /// Whose everything is that the store shows.
    private func owners(_ store: KeelStore) -> Set<AccountNumber> {
        var found = Set(store.livePositions.map(\.accountId))
        found.formUnion(store.liveOpenOrders.map(\.accountId))
        found.formUnion(store.liveCompletedOrders.map(\.order.accountId))
        found.formUnion(store.liveExecutions.map(\.accountId))
        found.formUnion(store.notificationEntries.compactMap { $0.owner?.account })
        found.formUnion([store.liveAccount?.accountId, store.gatewayInfo?.accountId, store.shownAccount].compactMap(\.self))
        found.formUnion([store.tradeHistory.content.account].compactMap(\.self))
        return found
    }

    private func addAlert(_ store: KeelStore, on subject: AlertSubject, above value: Double) async throws -> String {
        try await store.saveAlert(
            subject: subject, condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(value)]),
            repeatRule: .everyTime, hours: .preMarketToAfterHours, note: "", context: AlertSubjectContext(subject: subject)
        ).id
    }

    private func positionAlert(_ store: KeelStore) async throws -> String {
        let held = try #require(store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
        let subject = AlertSubject.stockPosition(held)
        return try await store.saveAlert(
            subject: subject, condition: AlertCondition(kind: .positionPnLAbove, parameters: [.value: .number(90_000)]),
            repeatRule: .everyTime, hours: .preMarketToAfterHours, note: "", context: AlertSubjectContext(subject: subject)
        ).id
    }

    // MARK: - Everything goes, everything comes back

    @Test("Positions, orders, fills, notices, alerts of the account and all that was open go with it; what belongs to the market stays; back it is all there")
    func thereAndBack() async throws {
        try await Fixture.run(login: Self.both) { store, _ in
            #expect(store.shownAccount == Self.paper && owners(store) == [Self.paper])
            let ofPosition = try await positionAlert(store)
            let ofSymbol = try await addAlert(store, on: .symbol(Self.nvda), above: 900)
            let before = (
                store.livePositions.map(\.id), store.liveOpenOrders.map(\.id), store.liveCompletedOrders.map(\.id),
                store.liveExecutions.map(\.id), store.notificationEntries.map(\.id), store.alertEngineState.rules.map(\.id), store.tradeHistory.content.trades.count
            )
            #expect(before.0.count > 3 && !before.1.isEmpty && !before.2.isEmpty && !before.3.isEmpty && before.6 == 99)
            #expect(before.4.count > store.notificationEntries.count { $0.owner == .everyone })
            let watchlists = store.watchlists

            store.setSelection(.position(id: before.0[0]))
            store.openPeek()
            store.setT16WhatIfOpenFlag(true)
            #expect(store.isWhatIfOpen)
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("170", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true)
            #expect(store.openReview(of: ticket))

            await store.changeAccount(to: Self.live)
            await store.flushBrokerEvents()
            #expect(store.shownAccount == Self.live && store.connectionState.accountId == Self.live)
            #expect(owners(store) == [Self.live])
            #expect(store.livePositions.map(\.contract.symbol).sorted() == ["AAPL", "MSFT", "QQQ"])
            #expect(store.liveOpenOrders.isEmpty && store.liveCompletedOrders.isEmpty && store.liveExecutions.isEmpty)
            #expect(store.tradeHistory.content.trades.isEmpty)
            #expect(store.notificationEntries.allSatisfy { $0.owner == .everyone })
            #expect(store.notificationBadge.needsActionCount == 0)
            #expect(store.selection == nil && !store.overlays.isPeekOpen && store.overlays.sheet == nil && !store.isWhatIfOpen)
            #expect(store.openedReview() == nil && store.activeOrderDraft == nil && store.parkedOrderDraftsByKey.isEmpty)
            #expect(store.undoSnapshot.undoEntries.isEmpty && store.undoSnapshot.notesByArea.isEmpty)
            let rules = store.alertEngineState.rules
            #expect(!rules.contains { $0.id == ofPosition } && rules.contains { $0.id == ofSymbol })
            #expect(store.watchlists == watchlists)
            #expect(store.toolbarStatus.account == Self.live && store.accountDesk.note == nil, "After the person's choice no line says so.")

            await store.changeAccount(to: Self.paper)
            await store.flushBrokerEvents()
            #expect(owners(store) == [Self.paper])
            #expect(store.livePositions.map(\.id) == before.0 && store.liveOpenOrders.map(\.id) == before.1)
            #expect(store.liveCompletedOrders.map(\.id) == before.2 && store.liveExecutions.map(\.id) == before.3)
            #expect(store.notificationEntries.map(\.id) == before.4 && store.alertEngineState.rules.map(\.id) == before.5)
            #expect(store.tradeHistory.content.trades.count == before.6)
            #expect(store.selection == nil && store.activeOrderDraft == nil, "What was open is not opened again.")
            #expect(store.parkedOrderDraftsByKey.values.map(\.limitPrice) == [170], "What was typed is kept.")
        }
    }

    @Test("The alert on a symbol sounds in the other account too, the one on a position does not, and its notice belongs to nobody")
    func alertsInTheOtherAccount() async throws {
        try await Fixture.run(login: Self.both) { store, _ in
            _ = try await positionAlert(store)
            let price = try #require(store.liveQuotesByContractId[Self.nvda.id]?.last)
            let ofSymbol = try await addAlert(store, on: .symbol(Self.nvda), above: price + 5)
            await store.changeAccount(to: Self.live)
            await store.flushBrokerEvents()
            let known = Set(store.notificationEntries.map(\.id))
            let former = try #require(store.liveQuotesByContractId[Self.nvda.id])
            let quote = Quote(symbol: "NVDA", last: price + 10, bid: price + 9.9, ask: price + 10.1, previousClose: former.previousClose)
            try await broker(store).say([.quoteUpdated(contractId: Self.nvda.id, quote: quote)])
            await store.flushBrokerEvents()
            let new = store.notificationEntries.filter { !known.contains($0.id) }
            #expect(!new.isEmpty && new.allSatisfy { $0.item.kind == .priceAlert && $0.owner == .everyone }, "\(new.map(\.item.title))")
            #expect(store.alertEngineState.rules.first { $0.id == ofSymbol }?.lastSound != nil)
            await store.changeAccount(to: Self.paper)
            #expect(store.notificationEntries.contains { $0.id == new.first?.id })
        }
    }

    // MARK: - Too late

    @Test("Messages about the account of before change nothing, of whatever kind they are")
    func lateMessages() async throws {
        try await Fixture.run(login: Self.both) { store, clock in
            let order = try #require(store.liveOpenOrders.first), fill = try #require(store.liveExecutions.first)
            let position = try #require(store.livePositions.first), figures = try #require(store.liveAccount)
            let completed = store.liveCompletedOrders
            await store.changeAccount(to: Self.live)
            await store.flushBrokerEvents()
            let before = (store.livePositions, store.liveAccount, store.notificationEntries.map(\.id))
            let late: [BrokerEvent] = [
                .accountUpdated(figures),
                .accountPnLUpdated(accountId: Self.paper, pnl: LiveAccountPnLUpdate(dayPnL: 1, unrealizedPnL: 2)),
                .positionsUpdated(accountId: Self.paper, positions: [position]),
                .positionPnLUpdated(accountId: Self.paper, positionId: position.id, marketPrice: 1, dayPnL: 2, unrealizedPnL: 3, realizedPnL: 4),
                .orderUpdated(order),
                .ordersSnapshot(accountId: Self.paper, open: [order], completed: completed),
                .orderRejected(accountId: Self.paper, orderId: order.id, code: 201, reason: "Late"),
                .orderChangeRefused(accountId: Self.paper, orderId: order.id, code: 201, reason: "Late"),
                .sentOrderResolved(accountId: Self.paper, orderId: order.id, isChange: false, hasArrived: false, order: nil),
                .executionRecorded(fill), .executionUpdated(fill),
                .orderCancelled(accountId: Self.paper, orderId: order.id, reason: "Late", timestamp: clock.now),
                .orderCancelRefused(accountId: Self.paper, orderId: order.id, code: 161, reason: "Late"),
                .orderNotice(accountId: Self.paper, orderId: order.id, code: 2_109, message: "Late", timestamp: clock.now),
                .marginWarning(accountId: Self.paper, message: "Late", timestamp: clock.now)
            ]
            for event in late {
                #expect(event.accountId == Self.paper)
                try await broker(store).say([event])
                await store.flushBrokerEvents()
                #expect(store.livePositions == before.0 && store.liveAccount?.accountId == before.1?.accountId, "\(event)")
                #expect(store.liveAccount?.netLiquidation == before.1?.netLiquidation, "\(event)")
                #expect(store.liveOpenOrders.isEmpty && store.liveCompletedOrders.isEmpty && store.liveExecutions.isEmpty, "\(event)")
                #expect(store.notificationEntries.map(\.id) == before.2, "\(event)")
                #expect(store.connectionState.accountId == Self.live && store.shownAccount == Self.live)
            }
        }
    }

    @Test("A message that says the old account is connected, come too late, does not take Keel back there")
    func lateConnectionMessage() async throws {
        try await Fixture.run(login: Self.both) { store, _ in
            let old = store.connectionState
            await store.changeAccount(to: Self.live)
            await store.flushBrokerEvents()
            try await broker(store).say([.connectionChanged(old)])
            await store.flushBrokerEvents()
            await store.settleAccount()
            #expect(store.shownAccount == Self.live && store.connectionState.accountId == Self.live)
            #expect(owners(store) == [Self.live])
        }
    }

    // MARK: - Picking

    @Test("Two quick picks: the last one counts, and nothing is left of the one between")
    func twoQuickPicks() async throws {
        try await Fixture.run(login: Self.both) { store, _ in
            // Begins at once, so that the second one comes while the first is under way.
            let first = Task.immediate { await store.changeAccount(to: Self.live) }
            await store.changeAccount(to: Self.paper)
            await first.value
            await store.settleAccount()
            await store.flushBrokerEvents()
            #expect(store.shownAccount == Self.paper && owners(store) == [Self.paper])
            #expect(!store.livePositions.isEmpty && !store.accountDesk.isChanging && store.accountDesk.wanted == nil)
        }
    }

    @Test("A login with three accounts: exactly these, the choice changes everything, an order goes to the account on show, and no other is taken")
    func threeAccounts() async throws {
        let login = [Self.live, Self.third, "U0000077"]
        try await Fixture.run(likeGateway: true, login: login) { store, _ in
            #expect(store.accountsOfLogin == login && store.toolbarStatus.accountsOfLogin == login && store.shownAccount == Self.live)
            #expect(store.tradeHistory.accounts.isEmpty || !store.accountsOfLogin.contains(Self.paper))
            let first = store.livePositions
            await store.changeAccount(to: Self.third)
            await store.flushBrokerEvents()
            #expect(store.shownAccount == Self.third && owners(store) == [Self.third] && store.livePositions != first)
            #expect(store.accountDesk.note == nil, "After the choice of the person no line says so.")
            let request = BrokerOrderRequest(
                accountId: Self.third, contract: Self.nvda, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100
            )
            let order = try await store.placeOrder(request)
            #expect(order.accountId == Self.third)
            await #expect(throws: BrokerError.anotherAccount(Self.live)) {
                _ = try await store.placeOrder(BrokerOrderRequest(accountId: Self.live, contract: Self.nvda, side: .buy, orderType: "MKT", quantity: 1))
            }
            await store.changeAccount(to: Self.paper)
            #expect(store.shownAccount == Self.third && store.connectionState.accountId == Self.third, "The login does not name it.")

            // The next login has one of them, and there is nothing left to choose.
            await store.gatewaySignsIn(to: [Self.live])
            #expect(store.shownAccount == Self.live && store.accountsOfLogin.isEmpty && store.toolbarStatus.accountsOfLogin.isEmpty)
            // Of several, the one that was used last comes first.
            await store.gatewaySignsIn(to: login)
            #expect(store.shownAccount == Self.live && store.accountsOfLogin == login)
            await store.changeAccount(to: "U0000077")
            await store.gatewaySignsIn(to: [Self.paper])
            await store.gatewaySignsIn(to: login)
            #expect(store.shownAccount == "U0000077")
            #expect(store.accountDesk.note?.others == 2)
            guard case .accountChanged(let title, _, _)? = store.connectionBanner else { Issue.record("No line"); return }
            #expect(title.hasSuffix("and 2 more now."), "\(title)")
        }
    }

    @Test("Before any account was named there is no number and no tag, and the hours begin without a dot")
    func noAccountYet() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(gatewayRun: .likeGateway, isLikeGateway: true)
        defer { try? FileManager.default.removeItem(at: root) }
        await (store.broker as? SimulatedBroker)?.meetConnections(with: .refuses(.gatewayProblem(.notPaper)))
        await store.open()
        await store.connect()
        let status = store.toolbarStatus
        #expect(status.account == nil && status.accountsOfLogin.isEmpty && !status.isConnected && !status.subtitleText.hasPrefix("\u{00B7}"))
        #expect(!store.connectionState.isConnected && store.connectionBanner != nil)
        await store.shutdown()
    }

    @Test("Keel's own market has the tag DEMO and no number, in the toolbar, the order window, the review and the texts of its alerts")
    func demo() async throws {
        try await Fixture.run { store, _ in
            #expect(store.isDemo && store.toolbarStatus.isDemo && store.toolbarStatus.accountModeBadgeText == "DEMO")
            #expect(store.fullName(of: Self.paper) == "DEMO")
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            let ticket = try #require(store.orderTicket())
            #expect(ticket.header.modeTag == "DEMO" && ticket.header.accountText == "Nothing is sent to IBKR" && !ticket.header.isLive)
            #expect(store.openReview(of: ticket))
            let review = try #require(store.openedReview()).review
            #expect(review.isDemo && !review.isLive)
            #expect(review.modeTag == "DEMO" && review.accountText == "Nothing is sent to IBKR")
            await store.closeOrderWindow()

            await store.tradeHistory.load()
            store.cards.open(about: nil)
            let card = try #require(store.cards.model())
            #expect(card.page.options.paper == "DEMO" && card.page.options.alt.contains("DEMO") && !card.page.options.alt.contains("PAPER"))
            store.cards.close()
            #expect(store.turnsAwayNotice(of: Self.live))
            #expect(store.overlays.confirmationAlert?.message == "Sign in to IB Gateway with this account to open it.")
        }
    }

    // MARK: - The Gateway is signed in to another one

    @Test("IB Gateway is signed in to another account: Keel follows, and one line says so; about an order only when something was typed", arguments: [false, true])
    func gatewayChanged(_ isOpen: Bool) async throws {
        try await Fixture.run(likeGateway: true) { store, _ in
            if isOpen { #expect(store.openOrderTicket(symbol: "NVDA", side: .buy)) }
            await store.gatewaySignsIn(to: [Self.live])
            #expect(store.shownAccount == Self.live && owners(store) == [Self.live])
            #expect(store.accountDesk.note == AccountChangeNote(account: Self.live, others: 0, former: Self.paper, kept: 0, stillHere: 0))
            #expect(store.activeOrderDraft == nil && store.overlays.sheet == nil)
            guard case .accountChanged(let title, let body, _)? = store.connectionBanner else { Issue.record("No line"); return }
            #expect(title == "IB Gateway is signed in to LIVE \(Self.live.masked) now." && body.isEmpty, "\(title) \(body)")
            store.dismissConnectionBanner()
            #expect(store.connectionBanner == nil)
        }
    }

    @Test("What was typed into an order waits with its account: not in the other one, not on the disk, and back when the login is back")
    func draftsAreKept() async throws {
        try await Fixture.run(likeGateway: true) { store, _ in
            for symbol in ["NVDA", "AAPL"] {
                #expect(store.openOrderTicket(symbol: symbol, side: .buy))
                var ticket = try #require(store.orderTicket())
                ticket.type("170", in: .limitPrice)
                #expect(ticket.commit(.limitPrice) == true)
                store.updateOrderDraft(ticket.draft)
                if symbol == "NVDA" { await store.closeOrderWindow() }
            }
            @MainActor func line() -> String {
                guard case .accountChanged(_, let body, _)? = store.connectionBanner else { return "no line" }
                return body
            }
            await store.gatewaySignsIn(to: [Self.live])
            #expect(line() == "The 2 orders you were writing are kept with \(Self.paper.masked).")
            #expect(store.parkedOrderDraftsByKey.isEmpty && store.activeOrderDraft == nil && store.overlays.sheet == nil)
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy) && store.activeOrderDraft?.limitPrice != 170)
            await store.closeOrderWindow()
            let files = FileManager.default.enumerator(at: store.diskStore.rootDirectory, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            for file in files where file.pathExtension == "json" {
                #expect((try? String(contentsOf: file, encoding: .utf8))?.contains("limitPrice\" : 170") != true, "\(file.lastPathComponent)")
            }

            await store.gatewaySignsIn(to: [Self.paper])
            #expect(line() == "The 2 orders you were writing are still here.")
            #expect(store.overlays.sheet == nil, "Nothing opens of its own.")
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy) && store.activeOrderDraft?.limitPrice == 170)
        }
    }

    @Test("The login changes while the preview of a review is awaited: the review closes, nothing is sent, and the late preview changes nothing")
    func previewAwaited() async throws {
        try await Fixture.run(likeGateway: true) { store, clock in
            let orders = store.liveOpenOrders.count
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("170", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true && store.openReview(of: ticket))
            let session = try #require(store.openedReview())
            #expect(session.review.arming.previewPhase == .asking)
            await store.gatewaySignsIn(to: [Self.live])
            clock.advance(seconds: 5)
            await Fixture.settle { session.review.arming.previewPhase != .asking }
            await session.confirm()
            await store.flushBrokerEvents()
            #expect(store.openedReview() == nil && store.overlays.sheet == nil && store.liveOpenOrders.isEmpty)
            let broker = try broker(store)
            #expect(await broker.openOrders(of: Self.live).isEmpty)
            #expect(store.accountDesk.note?.kept == 1)
            await store.gatewaySignsIn(to: [Self.paper])
            #expect(store.liveOpenOrders.count == orders)
        }
    }

    @Test("It happens while the connection is down, behind the lock and in a replay: when it is back, the other account is there and live")
    func gatewayChangedMeanwhile() async throws {
        try await Fixture.run { store, _ in
            #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: nil))
            await store.setSimulatedConnection(up: false)
            await store.gatewaySignsIn(to: [Self.live])
            #expect(store.shownAccount == Self.paper && !store.livePositions.isEmpty, "Nothing has changed yet.")
            #expect(await store.lockWorkspace())
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            await store.settleAccount()
            #expect(store.isLocked && store.shownAccount == Self.live && owners(store) == [Self.live])
            #expect(!store.replayEngine.isReplaying)
        }
    }

    @Test("What macOS still shows of the orders of an account goes with it, a price alert stays, and the badge counts for the next one")
    func noticesOfMacOS() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let notifier = SilentUserNotifier()
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, effects: .silent(notifier: notifier))
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let apple = try Contract.stock("AAPL")
        _ = try await addAlert(store, on: .symbol(apple), above: 250)
        store.isAppInForeground = false
        await store.gatewaySignsIn(to: Self.both)
        // The working order to sell AAPL at 238 fills, and the alert sounds.
        await broker.setPriceOverride(252.40, for: apple)
        await store.stepSimulatedTick()
        await store.flushBrokerEvents()
        for _ in 0..<50 { await Task.yield() }
        let shown = notifier.activeDeliveredById.values.map(\.title)
        #expect(shown.count == 2, "\(shown)")
        await store.changeAccount(to: Self.live)
        for _ in 0..<50 { await Task.yield() }
        let left = notifier.activeDeliveredById.values.map(\.title)
        #expect(left.count == 1 && left[0].contains("250"), "\(left)")
        #expect(notifier.currentBadgeCount == store.notificationBadge.unreadCount)
    }

    // MARK: - Orders on their way

    @Test("While an order waits for its answer the change waits: the answer is told in its own account first")
    func waitsForTheAnswer() async throws {
        try await Fixture.run(login: Self.both) { store, _ in
            let orders = store.liveOpenOrders.count
            try await broker(store).meetNextOrder(with: .late)
            let request = BrokerOrderRequest(
                accountId: Self.paper, contract: Self.nvda, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100
            )
            let sending = Task { try await store.placeOrder(request) }
            await Fixture.settle { store.accountDesk.ordersOnTheirWay == 1 }
            let change = Task { await store.changeAccount(to: Self.live) }
            for _ in 0..<500 { await Task.yield() }
            #expect(store.shownAccount == Self.paper && store.liveOpenOrders.count == orders)
            // `late` is reached before the answer is asked for.
            for _ in 0..<500 where !sending.isCancelled && store.accountDesk.ordersOnTheirWay == 1 {
                try await broker(store).answerLateOrder()
                await Task.yield()
            }
            #expect(try await sending.value.accountId == Self.paper)
            await change.value
            await store.flushBrokerEvents()
            #expect(store.shownAccount == Self.live && store.liveOpenOrders.isEmpty)
            await store.changeAccount(to: Self.paper)
            #expect(store.liveOpenOrders.count == orders + 1)
        }
    }

    @Test("The connection breaks before the answer: the change goes on, and a notice in the account of the order says that nobody knows")
    func answerNeverCame() async throws {
        try await Fixture.run(login: Self.both) { store, clock in
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("170", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true && store.openReview(of: ticket))
            let session = try #require(store.openedReview())
            await Fixture.arm(session, clock)
            try await broker(store).meetNextOrder(with: .answerLost(arrives: true))
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            await store.flushBrokerEvents()
            #expect(!store.trading.unanswered.isEmpty)
            await store.changeAccount(to: Self.live)
            await store.flushBrokerEvents()
            #expect(store.shownAccount == Self.live && store.trading.unanswered.isEmpty && owners(store) == [Self.live])
            await store.changeAccount(to: Self.paper)
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            let notice = try #require(store.notificationEntries.first { $0.item.order?.news == .answerLost })
            #expect(notice.owner == .account(Self.paper) && notice.item.needsAction && notice.item.symbol == "NVDA")
            #expect(store.liveOpenOrders.contains { $0.limitPrice == 170 && $0.contract.symbol == "NVDA" })
        }
    }

    /// A held option, and an exercise of one contract of it that IBKR has not worked on.
    private func exercise(_ store: KeelStore) async throws -> OptionExerciseRequest {
        let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call), market = try broker(store)
        _ = try await market.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
        for _ in 0..<3 { await market.stepTick() }
        await store.flushBrokerEvents()
        let held = try #require(store.livePositions.first { $0.contract.option?.strike == 170 && $0.quantity == 3 })
        let request = OptionExerciseRequest(accountId: held.accountId, contract: held.contract, quantity: 1)
        await store.noteSentExercise(request, held: held.quantity)
        return request
    }

    @Test("Exercises count for the account they were sent in, still after 8:00 PM, and a refusal is told there although another one is on show (JOIN2-7, JOIN2-8, JOIN2-X3)")
    func exercisesByAccount() async throws {
        try await Fixture.run(login: Self.both) { store, clock in
            let request = try await exercise(store)
            @MainActor func sent() -> Int? { store.orderTicketEnvironment(for: request.contract)?.exercisesSentToday }
            #expect(sent() == 1)
            await store.changeAccount(to: Self.live)
            await store.flushBrokerEvents()
            #expect(store.shownAccount == Self.live && sent() == 0)
            #expect(store.trading.sentExercises.allSatisfy { !$0.isToldAsLost }, "The login still has the account: a refusal reaches Keel.")
            await store.changeAccount(to: Self.paper)
            await store.flushBrokerEvents()
            #expect(sent() == 1)
            clock.advance(by: .seconds(7 * 3_600))
            #expect(EasternWallTime(date: clock.now).minuteOfDay > TradeDate.rollMinuteET && sent() == 1)
            await store.changeAccount(to: Self.live)
            try await broker(store).say([
                .exerciseAnswered(accountId: Self.paper, exercise: request, code: 201, message: "Not today", isRefused: true)
            ])
            await store.flushBrokerEvents()
            #expect(store.trading.sentExercises.isEmpty && !store.notificationEntries.contains { $0.item.body == "IBKR: Not today." })
            await store.changeAccount(to: Self.paper)
            await store.flushBrokerEvents()
            let told = try #require(store.notificationEntries.first { $0.item.body == "IBKR: Not today." })
            #expect(told.owner == .account(Self.paper) && told.item.kind == .reject && sent() == 0)
        }
    }

    @Test("The login changes: the account that is left is told once of an exercise that IBKR has not worked on (JOIN2-X3)")
    func exerciseOfTheFormerLogin() async throws {
        try await Fixture.run(login: Self.both) { store, _ in
            let request = try await exercise(store)
            for _ in 0..<2 {
                await store.gatewaySignsIn(to: [Self.third])
                await store.flushBrokerEvents()
                #expect(store.shownAccount == Self.third)
                await store.gatewaySignsIn(to: [Self.paper])
                await store.flushBrokerEvents()
                #expect(store.shownAccount == Self.paper)
            }
            let told = store.notificationEntries.filter { $0.item.title.hasPrefix("Not confirmed: the exercise of 1 \(request.contract.symbol)") }
            #expect(told.count == 1 && told.first?.owner == .account(Self.paper) && told.first?.item.needsAction == true)
            #expect(store.orderTicketEnvironment(for: request.contract)?.exercisesSentToday == 1, "It may stand.")
            let item = try #require(told.first?.item), chinese = EngineText(localizer: Localizer(language: .simplifiedChinese), now: item.timestamp)
            #expect(chinese.title(of: item).hasPrefix("\u{672A}\u{786E}\u{8BA4}"), "Not confirmed: \(chinese.title(of: item))")
            #expect(chinese.body(of: item) == Localizer(language: .simplifiedChinese).string("notifications.fact.exerciseLeft"))
        }
    }

    @Test("A closing order without an answer, and the login changes: the notice names the stop that was cancelled for it (JOIN2-4)")
    func cancelledForALostClose() async throws {
        try await Fixture.run(login: Self.both) { store, clock in
            let stop = try TradingFixture.workingOrder()
            let close = OrderDraft(contract: Self.nvda, side: .sell, orderType: "MKT", quantity: 300, isTouched: true)
            store.trading.unanswered["order-7"] = UnansweredOrder(
                draft: close, sentence: "", order: close, sentAt: clock.now, cancelled: [stop]
            )
            await store.gatewaySignsIn(to: [Self.third])
            await store.gatewaySignsIn(to: [Self.paper])
            await store.flushBrokerEvents()
            let told = try #require(store.notificationEntries.first { $0.item.order?.news == .answerLost })
            #expect(told.owner == .account(Self.paper) && told.item.body.contains("Cancelled before that, and no longer working: "), "\(told.item.body)")
        }
    }

    @Test("What IBKR says about an order, and its warning about the margin, stand in the account they are about and in no other")
    func wordsOfIBKR() async throws {
        try await Fixture.run(login: Self.both) { store, clock in
            let order = try #require(store.liveOpenOrders.first)
            func say(_ events: [BrokerEvent]) async throws {
                try await broker(store).say(events)
                await store.flushBrokerEvents()
            }
            @MainActor func told() -> [String] { store.notificationEntries.map { $0.item.order?.brokerWords ?? $0.item.body } }
            try await say([
                .orderNotice(accountId: Self.paper, orderId: order.id, code: 2_109, message: "About an order", timestamp: clock.now),
                .orderCancelRefused(accountId: Self.paper, orderId: order.id, code: 161, reason: "Too late"),
                .marginWarning(accountId: Self.paper, message: "Paper is close", timestamp: clock.now)
            ])
            for words in ["About an order", "Too late", "Paper is close"] {
                #expect(told().contains(words), "\(words)")
                #expect(store.notificationEntries.first { ($0.item.order?.brokerWords ?? $0.item.body) == words }?.owner == .account(Self.paper))
            }
            #expect(store.trading.answers.notices[order.id] != nil)

            await store.changeAccount(to: Self.live)
            await store.flushBrokerEvents()
            #expect(owners(store) == [Self.live] && store.trading.answers.notices.isEmpty)
            #expect(Set(told()).isDisjoint(with: ["About an order", "Too late", "Paper is close"]))
            try await say([.marginWarning(accountId: Self.live, message: "Live is close", timestamp: clock.now)])
            #expect(told().contains("Live is close"))

            await store.changeAccount(to: Self.paper)
            await store.flushBrokerEvents()
            #expect(Set(told()).isSuperset(of: ["About an order", "Too late", "Paper is close"]) && !told().contains("Live is close"))
        }
    }

    @Test("A cancel without an answer when the account changes: its own account says that nobody knows, and its 5 seconds end nothing in the other one")
    func openCancel() async throws {
        try await Fixture.run(login: Self.both) { store, clock in
            let broker = try broker(store)
            @MainActor func note() -> String? { store.undoSnapshot.note(for: .orders)?.text }
            func passes(_ seconds: Double) async {
                clock.advance(seconds: seconds)
                for _ in 0..<200 { await Task.yield() }
                await store.flushBrokerEvents()
            }
            await broker.meetCancel(ofOrder: "o3", with: .ignored)
            await store.cancelAndTell(id: "o3")
            await store.flushBrokerEvents()
            await Fixture.settle { clock.hasSleeper(dueIn: .seconds(OrderAnswers.patience)) }
            await passes(3)
            await store.changeAccount(to: Self.live)
            await store.flushBrokerEvents()

            let order = try await store.placeOrder(BrokerOrderRequest(
                accountId: Self.live, contract: Self.nvda, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100
            ))
            await broker.meetCancel(ofOrder: order.id, with: .ignored)
            await store.cancelAndTell(id: order.id)
            await Fixture.settle { clock.hasSleeper(dueIn: .seconds(OrderAnswers.patience)) }
            await broker.stepTick()
            await passes(3)
            #expect(note() == nil, "Those were the 5 seconds of the other account.")
            await passes(2)
            await Fixture.settle { note() != nil }
            #expect(note()?.contains("NVDA") == true && note()?.hasSuffix("It is still working.") == true, "\(note() ?? "")")
            #expect(owners(store) == [Self.live])
            #expect(!store.notificationEntries.contains { $0.item.symbol == "AAPL" && $0.item.order?.news == .answerLost })

            await store.changeAccount(to: Self.paper)
            await store.flushBrokerEvents()
            await broker.stepTick()
            await store.flushBrokerEvents()
            #expect(note() == nil && store.liveOpenOrders.first { $0.id == "o3" }?.status == .submitted)
            let told = store.notificationEntries.filter { $0.item.order?.news == .answerLost }
            #expect(told.map(\.owner) == [.account(Self.paper)] && told.first?.item.symbol == "AAPL")
            let body = told.first.map { store.engineText.body(of: $0.item) } ?? ""
            #expect(body.hasSuffix("Keel went to another account before IBKR confirmed the cancel. Look in Orders to see whether it is still working."), "\(body)")
            #expect(!store.notificationEntries.contains { $0.item.order?.news == .cancelRefused }, "Nobody knows it, so nobody says it.")
        }
    }

    @Test("An order, a change, a cancel and Close All of the account of before are not sent, and the sentence says why")
    func sendingAfterTheChange() async throws {
        try await Fixture.run(login: Self.both) { store, _ in
            let order = try #require(store.liveOpenOrders.first)
            let request = BrokerOrderRequest(
                accountId: Self.paper, contract: Self.nvda, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100
            )
            await store.changeAccount(to: Self.live)
            let refusal = BrokerError.anotherAccount(Self.paper)
            await #expect(throws: refusal) { _ = try await store.placeOrder(request) }
            await #expect(throws: refusal) { _ = try await store.previewOrder(request) }
            await #expect(throws: refusal) { _ = try await store.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: 1), in: Self.paper) }
            await #expect(throws: refusal) { try await store.cancelOrder(id: order.id, in: Self.paper) }
            await #expect(throws: refusal) { try await store.cancelAllOrders(in: Self.paper) }
            for language in SupportedLanguage.allCases {
                let text = OrderReviewViewModel.message(
                    for: refusal, phrases: TradingPhrases(localizer: Localizer(language: language), now: store.clock.now)
                )
                #expect(text.contains(Self.paper.masked) && !text.contains(Self.paper.text), "\(text)")
            }
            await store.changeAccount(to: Self.paper)
            #expect(store.liveOpenOrders.contains(order))
        }
    }
}
