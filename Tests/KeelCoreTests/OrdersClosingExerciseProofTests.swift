import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Step A127: core and store checks for the eight findings in PROOF-1 and PROOF-2.
@Suite("A127: orders, closing and exercise (core)", .timeLimit(.minutes(2)))
@MainActor
struct OrdersClosingExerciseProofTests {
    private func withStore(
        language: SupportedLanguage = .english,
        sound: SilentSoundOutput = SilentSoundOutput(),
        notifier: SilentUserNotifier = SilentUserNotifier(),
        _ body: (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a127-core")
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = KeelSettings(language: language == .simplifiedChinese ? .simplifiedChinese : .english)
        let effects = SystemEffects.silent(sound: sound, notifier: notifier)
        let (store, _) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, rootDirectory: root, initialSettings: settings, effects: effects
        )
        await store.open()
        await store.connect()
        await store.flushBrokerEvents()
        defer { Task { await store.shutdown() } }
        try await body(store, broker, clock)
        await store.shutdown()
    }

    // MARK: PRF-strategies-1

    @Test("PRF-strategies-1: a refused combination kept as inactive in open orders can still be fixed in the strategy builder from Notifications")
    func inactiveRejectedStrategyFromNotifications() async throws {
        try await withStore { store, broker, clock in
            let account = try #require(store.shownAccount)
            let nvda = try Contract.stock("NVDA")
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
            let put = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .put)
            let legs = [
                try ComboOrderLeg(conId: 0, ratio: 1, side: .buy, contract: call),
                try ComboOrderLeg(conId: 0, ratio: 1, side: .buy, contract: put)
            ]
            let rejected = try Order(
                id: "ord-straddle-inactive",
                orderId: 771,
                permId: 900_771,
                clientId: 0,
                accountId: account,
                contract: nvda,
                comboLegs: legs,
                side: .buy,
                orderType: "LMT",
                totalQuantity: 1,
                limitPrice: 11.19,
                tif: .day,
                status: .inactive,
                rejectReason: "Insufficient buying power"
            )
            await broker.say([.ordersSnapshot(accountId: account, open: store.liveOpenOrders + [rejected], completed: store.liveCompletedOrders)])
            await store.flushBrokerEvents()
            let item = NotificationItem(
                id: "rej-straddle-771",
                timestamp: clock.now,
                kind: .reject,
                symbol: "NVDA",
                title: "Order rejected: Buy 1 NVDA Straddle",
                body: "IBKR: Insufficient buying power.",
                destination: "orders",
                actionLabel: "Show in Orders",
                facts: [NotificationFact(label: KeelStore.orderIdFact, value: "771")],
                needsAction: true,
                isUnread: true
            )
            await store.deliverCategoryNotification(preferenceKind: .reject, soundCue: .reject, owner: .account(account), item: item)
            let vm = NotificationsViewModel(store: store)
            store.setSelection(.notification(id: item.id))
            let reader = try #require(vm.reader(width: 1_000))
            #expect(reader.primary?.title == store.localizer.string("notifications.go.ticketStop"), "\(String(describing: reader.primary))")
            _ = await vm.perform(.primary, on: item.id)
            #expect(store.activeOrderDraft == nil, "A combination must never open the stock order window.")
            #expect(store.navigation.page == .trade && store.navigation.tradeSubView == .optionChain)
            let again = try #require(store.takeStrategyAgain(of: "NVDA"))
            #expect(again.draft.legs.count == 2 && again.draft.netText == "11.19" && again.draft.isNetCredit == false)
        }
    }

    // MARK: PRF-fates-6

    @Test("PRF-fates-6: an exercise whose answer is lost notifies in the bell, sounds as a refusal, and posts to macOS in the background under default settings")
    func lostExerciseNotifiesLikeRefusal() async throws {
        let sound = SilentSoundOutput()
        let notifier = SilentUserNotifier()
        try await withStore(sound: sound, notifier: notifier) { store, broker, _ in
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call)
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            for _ in 0..<3 { await broker.stepTick() }
            await store.flushBrokerEvents()
            sound.reset()
            store.isAppInForeground = false
            await broker.meetNextOrder(with: .answerLost(arrives: false))
            let request = OptionExerciseRequest(accountId: CanonicalMarket.accountId, contract: call, action: .exercise, quantity: 3)
            await #expect(throws: BrokerError.exerciseNotAllowed(reason: BrokerError.exerciseUnanswered)) {
                try await store.exerciseOption(request)
            }
            let entry = try #require(store.notificationEntries.first { $0.item.id.hasPrefix("ex") }?.item)
            #expect(entry.isUnread && entry.needsAction)
            #expect(entry.title.hasPrefix("Not confirmed: the exercise of 3 NVDA"))
            #expect(entry.body.contains("TWS") && entry.body.contains("Client Portal"), "\(entry.body)")
            #expect(sound.playedCues.contains(.reject), "\(sound.playedCues)")
            #expect(notifier.postedRequests.contains { $0.inAppNotificationId == entry.id }, "\(notifier.postedRequests)")
        }
    }

    // MARK: PRF-orders-19

    @Test("PRF-orders-19: in the review of a changed stop, the distance to the last price follows live quote ticks")
    func changedStopDistanceFollowsQuote() throws {
        let nvda = try TradingFixture.nvda()
        var environment = try TradingFixture.environment(
            nvda,
            quote: Quote(symbol: "NVDA", last: 141.38, bid: 141.36, ask: 141.40, previousClose: 140.00),
            held: 400
        )
        let working = try Order(
            id: "o-stp-19",
            orderId: 19,
            contract: nvda,
            side: .sell,
            orderType: "STP",
            totalQuantity: 400,
            auxPrice: 138.27,
            status: .submitted
        )
        var ticket = OrderTicketViewModel(modifying: working, environment: environment)
        ticket.type("139.50", in: .stopPrice)
        #expect(ticket.commit(.stopPrice) == true)
        var review = OrderReviewViewModel.order(in: ticket, workingOrders: [working])
        let before = try #require(review.details.first { $0.label == "Stop" }?.value)
        #expect(before == "139.50, 1.3 % below the last price (141.38)", "\(before)")

        environment.quote = Quote(symbol: "NVDA", last: 141.22, bid: 141.20, ask: 141.24, previousClose: 140.00)
        review.receive(environment, workingOrders: [working])
        let after = try #require(review.details.first { $0.label == "Stop" }?.value)
        #expect(after == "139.50, 1.2 % below the last price (141.22)", "\(after)")
    }

    // MARK: PRF-fates-12

    @Test("PRF-fates-12: in Chinese a refused exercise replaces the sent note with localized contract words and no English leftovers")
    func refusedExerciseNoteLocalizedInChinese() async throws {
        try await withStore(language: .simplifiedChinese) { store, broker, _ in
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call)
            let request = OptionExerciseRequest(accountId: CanonicalMarket.accountId, contract: call, action: .exercise, quantity: 3)
            await store.postTradingNote("sent to IBKR: exercise", in: KeelStore.orderNotes)
            await broker.say([.exerciseAnswered(accountId: CanonicalMarket.accountId, exercise: request, code: 201, message: "Not today", isRefused: true)])
            await store.flushBrokerEvents()
            let note = try #require(store.undoSnapshot.note(for: KeelStore.orderNotes))
            #expect(note.kind == .warning)
            // "\u{62D2}\u{7EDD}" = refused; "\u{770B}\u{6DA8}" = Call; "\u{6708}" = month
            #expect(note.text.contains("\u{62D2}\u{7EDD}") && note.text.contains("12\u{6708}11\u{65E5}") && note.text.contains("\u{770B}\u{6DA8}"), "\(note.text)")
            #expect(!note.text.contains("Dec") && !note.text.contains(" C"), "No English expiry or option right in Chinese note: \(note.text)")
        }
    }

    // MARK: PRF-orders-13

    @Test("PRF-orders-13: price-focus belongs to one contract, is not consumed by another contract, and clears on refusal, close, another draft, or account change")
    func priceFocusLifecycleIsContractBound() async throws {
        let paper = CanonicalMarket.accountId
        let live = CanonicalMarket.liveAccountId
        try await TradingStoreFixture.run(login: [paper, live]) { store, clock in
            let broker = try #require(store.broker as? SimulatedBroker)
            let account = try #require(store.shownAccount)
            let share = try Contract.stock("ZZZQ")
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))

            @MainActor func openUnpricedClose() async throws {
                let positions = store.livePositions.filter { $0.contract.id != share.id }
                    + [try Position(contract: share, quantity: 75, averagePrice: 535.55)]
                await broker.say([
                    .positionsUpdated(accountId: account, positions: positions),
                    .marketLineRefused(contractId: share.id, line: .quote, code: 10_168, message: "Not subscribed")
                ])
                await store.flushBrokerEvents()
                let ticking = Task {
                    while !Task.isCancelled {
                        clock.advance(seconds: 0.2)
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                }
                defer { ticking.cancel() }
                #expect(await store.openClosingReview(contractId: share.id))
            }

            // 1. Opening refused when gate closes leaves no pending focus for any contract.
            try await openUnpricedClose()
            await store.setSimulatedConnection(up: false)
            await store.enterClosingPrice()
            #expect(store.activeOrderDraft == nil)
            #expect(!store.takeFocusesPriceInTicket(for: share.id))
            #expect(!store.takeFocusesPriceInTicket(for: nvda.id))

            // 2. When Enter a Price opens, another contract cannot consume the wish; the owning contract consumes it once.
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            try await openUnpricedClose()
            await store.enterClosingPrice()
            #expect(!store.takeFocusesPriceInTicket(for: nvda.id), "Another contract must not take or consume the wish.")
            #expect(store.takeFocusesPriceInTicket(for: share.id), "Owning contract takes it once.")
            #expect(!store.takeFocusesPriceInTicket(for: share.id), "Consumed after taking once.")

            // 3. Closing the window before taking clears the wish.
            await store.closeOrderWindow()
            try await openUnpricedClose()
            await store.enterClosingPrice()
            await store.closeOrderWindow()
            #expect(!store.takeFocusesPriceInTicket(for: share.id), "Closing the window clears the wish.")

            // 4. Opening an ordinary draft (same contract or another) clears an unconsumed wish.
            try await openUnpricedClose()
            await store.enterClosingPrice()
            #expect(await store.openOrderTicket(for: share, side: .sell))
            #expect(!store.takeFocusesPriceInTicket(for: share.id), "Ordinary ticket on the same contract clears the wish.")
            await store.closeOrderWindow()

            try await openUnpricedClose()
            await store.enterClosingPrice()
            #expect(await store.openOrderTicket(for: nvda, side: .buy))
            #expect(!store.takeFocusesPriceInTicket(for: share.id), "Opening another contract clears the wish.")
            #expect(!store.takeFocusesPriceInTicket(for: nvda.id))
            await store.closeOrderWindow()

            // 5. Changing account clears an unconsumed wish.
            try await openUnpricedClose()
            await store.enterClosingPrice()
            await store.changeAccount(to: live)
            await store.flushBrokerEvents()
            #expect(!store.takeFocusesPriceInTicket(for: share.id), "Account change clears the wish.")
        }
    }
}
