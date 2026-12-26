import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// Step A127: real-window checks for the eight findings in PROOF-1 and PROOF-2.
@Suite("Using the app: orders, closing and exercise after the proof (A127)")
@MainActor
struct UsingOrdersClosingExerciseProofTests {
    private func shows(_ part: String, _ user: AppUser) -> Bool {
        user.sight.things().contains { $0.name.contains(part) || $0.value.contains(part) }
            || user.drawnTexts().contains { $0.text.contains(part) }
    }

    // MARK: PRF-strategies-1

    @Test("PRF-strategies-1: Place Again on a cancelled iron condor from Orders > Done today opens the builder, not the stock window")
    func condorAgainFromDoneToday() async throws {
        try await AppUser.opensKeel { user in
            let page = user.controller.tradePageViewController.optionChainViewController
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.named("Iron condor"))
            #expect(await user.waits { page.viewModel.builder.reviewSubject != nil })
            var sent = try #require(page.viewModel.builder.reviewSubject).draft
            sent.limitPrice = 4.5
            let order = try await user.broker.placeOrder(BrokerOrderRequest(draft: sent))
            #expect(await user.waits { user.store.effectiveOpenOrders.contains { $0.id == order.id } })
            try await user.broker.cancelOrder(id: order.id)
            #expect(await user.waits { user.store.liveCompletedOrders.contains { $0.order.id == order.id } })
            try await user.click(.named("Clear", in: StrategyBuilderView.self))
            #expect(await user.waits { page.viewModel.builder.legs.isEmpty })

            await user.press("1", .command)
            try await user.click(.named("Orders \(user.store.liveOpenOrders.count { $0.status.isWorking })"))
            try await user.rightClick(.row("Sell NVDA Iron condor", in: PortfolioTableView.self))
            try await user.click(.row("Place Again\u{2026}"))
            #expect(await user.waits { page.viewModel.builder.legs.count == 4 })
            #expect(user.draft == nil)
            #expect(user.sees(.kind(StrategyBuilderView.self)))
            #expect(await user.waits { page.viewModel.builder.reviewSubject?.draft.limitPrice == 4.5 })
        }
    }

    @Test("PRF-strategies-1: Place Again on a refused straddle in Chinese from Quick Look closes Peek so the builder is visible even in a narrow window")
    func refusedStraddleFromPeekInNarrowWindow() async throws {
        try await AppUser.opensKeel(width: 1040, height: 760, settings: KeelSettings(language: .simplifiedChinese)) { user in
            let account = try #require(user.store.shownAccount)
            let nvda = try Contract.stock("NVDA")
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
            let put = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .put)
            let legs = [
                try ComboOrderLeg(conId: 0, ratio: 1, side: .buy, contract: call),
                try ComboOrderLeg(conId: 0, ratio: 1, side: .buy, contract: put)
            ]
            let rejected = try Order(
                id: "ord-rej-straddle",
                orderId: 882,
                permId: 900_882,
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
            let completed = CompletedOrder(order: rejected, completedAt: user.clock.now, outcome: .rejected, statusText: "Insufficient buying power")
            await user.broker.say([.ordersSnapshot(accountId: account, open: user.store.liveOpenOrders, completed: user.store.liveCompletedOrders + [completed])])
            await user.settle()

            let ordersTab = "\u{6302}\u{5355} \(user.store.liveOpenOrders.count { $0.status.isWorking })" // Orders N
            try await user.click(.named(ordersTab))
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            // Select the rejected straddle row directly if needed so Quick Look opens on it.
            user.store.setSelection(.cancelledOrder(id: rejected.id))
            await user.settle()
            await user.press(" ")
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            // "\u{91CD}\u{65B0}\u{4E0B}\u{5355}\u{2026}" = Place Again…
            try await user.click(.named("\u{91CD}\u{65B0}\u{4E0B}\u{5355}\u{2026}"))
            let page = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { page.viewModel.builder.legs.count == 2 })
            #expect(user.draft == nil, "Must not open stock order window.")
            #expect(!user.store.overlays.isPeekOpen, "Docked Peek must close so the strategy builder is visible in a 1040 pt window.")
            #expect(user.sees(.kind(StrategyBuilderView.self)))
            #expect(page.viewModel.builder.draft.netText == "11.19" && page.viewModel.builder.isCredit == false)
        }
    }

    // MARK: PRF-orders-13

    @Test("PRF-orders-13: Close without prices names Not subscribed and Enter a Price puts the keyboard in Limit price, keeping whole quantity")
    func enterClosingPriceFocusesLimitField() async throws {
        try await AppUser.opensKeel { user in
            let account = try #require(user.store.shownAccount)
            let share = try Contract.stock("ZZZQ")
            await user.broker.say([
                .positionsUpdated(accountId: account, positions: user.store.livePositions + [try Position(contract: share, quantity: 75, averagePrice: 535.55)]),
                .marketLineRefused(contractId: share.id, line: .quote, code: 10_168, message: "Not subscribed")
            ])
            await user.settle()
            let closing = Task { await user.store.openClosingReview(contractId: share.id) }
            for _ in 0..<40 where user.store.openedReview() == nil {
                user.clock.advance(seconds: 0.2)
                await user.settle()
            }
            _ = await closing.value
            await user.settle()
            let review = try #require(user.store.openedReview()?.review)
            #expect(review.arming.problems.contains { $0.contains("Not subscribed") }, "\(review.arming.problems)")
            #expect(!review.warnings.contains { $0.id == "price" }, "No 'does not follow' warning without a limit.")
            try await user.click("Enter a Price\u{2026}")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.type("534.10")
            await user.press(.tab)
            #expect(await user.waits { user.draft?.limitPrice == 534.10 }, "Typing after Enter a Price must fill Limit price, not Quantity: \(String(describing: user.draft))")
            #expect(user.draft?.quantity == 75 && user.draft?.side == .sell)
        }
    }

    @Test("PRF-orders-13: refused Enter a Price while gate is closed does not steal focus into Limit price of the next Buy order")
    func refusedEnterClosingPriceDoesNotLeakFocusToNextOrder() async throws {
        try await AppUser.opensKeel { user in
            let account = try #require(user.store.shownAccount)
            let share = try Contract.stock("ZZZQ")
            await user.broker.say([
                .positionsUpdated(accountId: account, positions: user.store.livePositions + [try Position(contract: share, quantity: 75, averagePrice: 535.55)]),
                .marketLineRefused(contractId: share.id, line: .quote, code: 10_168, message: "Not subscribed")
            ])
            await user.settle()
            let closing = Task { await user.store.openClosingReview(contractId: share.id) }
            for _ in 0..<40 where user.store.openedReview() == nil {
                user.clock.advance(seconds: 0.2)
                await user.settle()
            }
            _ = await closing.value
            await user.settle()
            #expect(user.sees("Enter a Price\u{2026}"))

            // Gate closes while the closing review is open.
            await user.store.setSimulatedConnection(up: false)
            await user.settle()
            try await user.click("Enter a Price\u{2026}")
            await user.settle()
            #expect(user.draft == nil, "Gate refused opening the order window.")
            if user.store.overlays.confirmationAlert != nil {
                await user.press(.escape)
                await user.settle()
            }

            // Gate opens again, and an ordinary Buy of another symbol opens.
            await user.store.setSimulatedConnection(up: true)
            await user.settle()
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            #expect(await user.store.openOrderTicket(for: nvda, side: .buy))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.follows(.limit) == true)

            await user.type("37")
            await user.press(.tab)
            #expect(await user.waits { user.draft?.quantity == 37 }, "Number typed into an ordinary Buy must be quantity, not limit price: \(String(describing: user.draft))")
            #expect(user.draft?.follows(.limit) == true && (user.draft?.limitPrice ?? 0) > 100, "Proposed limit price must stay untouched: \(String(describing: user.draft))")
        }
    }

    @Test("PRF-orders-13: closing the Enter a Price window with Esc and reopening the same contract via Sell starts in Quantity")
    func closedEnterClosingPriceReopenedSameContractStartsInQuantity() async throws {
        try await AppUser.opensKeel { user in
            let account = try #require(user.store.shownAccount)
            let share = try Contract.stock("ZZZQ")
            await user.broker.say([
                .positionsUpdated(accountId: account, positions: user.store.livePositions + [try Position(contract: share, quantity: 75, averagePrice: 535.55)]),
                .marketLineRefused(contractId: share.id, line: .quote, code: 10_168, message: "Not subscribed")
            ])
            await user.settle()
            let closing = Task { await user.store.openClosingReview(contractId: share.id) }
            for _ in 0..<40 where user.store.openedReview() == nil {
                user.clock.advance(seconds: 0.2)
                await user.settle()
            }
            _ = await closing.value
            await user.settle()
            try await user.click("Enter a Price\u{2026}")
            #expect(await user.nowSees(.kind(OrderFormView.self)))

            // Close with Esc, then reopen the same contract with an ordinary Sell.
            await user.press(.escape)
            #expect(await user.waits { user.store.overlays.sheet == nil && user.draft == nil })
            #expect(await user.store.openOrderTicket(for: share, side: .sell))
            #expect(await user.nowSees(.kind(OrderFormView.self)))

            await user.type("40")
            await user.press(.tab)
            #expect(await user.waits { user.draft?.quantity == 40 }, "Reopened ordinary Sell must start in Quantity: \(String(describing: user.draft))")
            #expect(user.draft?.limitPrice == nil)
        }
    }

    // MARK: PRF-orders-15

    @Test("PRF-orders-15: without prices a limit far below the position mark asks for a tick; without any price it says nothing was compared")
    func limitFarThroughWithoutPrices() async throws {
        try await AppUser.opensKeel { user in
            let account = try #require(user.store.shownAccount)
            let share = try Contract.stock("ZZZQ")
            await user.broker.say([
                .positionsUpdated(
                    accountId: account,
                    positions: user.store.livePositions + [try Position(contract: share, quantity: 100, averagePrice: 500.0, marketPrice: 535.55)]
                ),
                .marketLineRefused(contractId: share.id, line: .quote, code: 10_168, message: "Not subscribed")
            ])
            await user.settle()
            let draft = OrderDraft(contract: share, side: .sell, orderType: "LMT", quantity: 100, limitPrice: 300.0, isTouched: true)
            await user.store.openOrderTicket(draft: draft, reviews: false)
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.click("Review\u{2026}")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let session = try #require(user.store.openedReview())
            let warning = try #require(session.review.warnings.first { $0.id == "limitWithoutPrice" })
            #expect(warning.mustTick && !warning.isTicked && warning.text.contains("44.0% below") && warning.text.contains("535.55"), "\(warning.text)")
            #expect(await user.waits { user.button("Confirm") != nil })
            #expect(user.button("Confirm")?.isEnabled == false)
            await user.press(.escape)
            await user.settle()
            await user.store.closeOrderWindow()
            await user.settle()

            // A stock with neither quote, bar nor mark: says nothing was compared.
            let unpriced = try Contract.stock("ZZZY")
            await user.broker.say([.marketLineRefused(contractId: unpriced.id, line: .quote, code: 10_168, message: "Not subscribed")])
            await user.settle()
            let buyDraft = OrderDraft(contract: unpriced, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 50.0, isTouched: true)
            await user.store.openOrderTicket(draft: buyDraft, reviews: false)
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.click("Review\u{2026}")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let uncompared = try #require(user.store.openedReview()?.review.warnings.first { $0.id == "limitWithoutPrice" })
            #expect(!uncompared.mustTick && uncompared.text == "Keel has no price to compare this limit with.", "\(uncompared.text)")
        }
    }

    // MARK: PRF-fates-6

    @Test("PRF-fates-6: an exercise whose answer is lost leaves an unread entry in the bell naming TWS or the Client Portal")
    func lostExerciseInBell() async throws {
        try await AppUser.opensKeel { user in
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call)
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(await user.waits { user.store.effectivePositions.contains { $0.contract.id == call.id && $0.quantity == 3 } })

            #expect(await user.store.openExerciseReview(call, action: .exercise, quantity: 3) == nil)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            try await user.ticksAllWarnings()
            await user.broker.meetNextOrder(with: .answerLost(arrives: false))
            try await user.click(user.button("Confirm"))
            #expect(await user.waits { user.store.notificationEntries.contains { $0.item.id.hasPrefix("ex") && $0.item.needsAction } })
            await user.press(.escape)
            await user.settle()

            await user.store.navigate(to: .notifications)
            await user.settle()
            let entry = try #require(user.store.notificationEntries.first { $0.item.id.hasPrefix("ex") }?.item)
            #expect(entry.isUnread && entry.needsAction)
            #expect(entry.title.hasPrefix("Not confirmed: the exercise of 3 NVDA"))
            #expect(entry.body.contains("TWS") && entry.body.contains("Client Portal"), "\(entry.body)")
            #expect(shows(entry.title, user))
        }
    }

    // MARK: PRF-fates-7

    @Test("PRF-fates-7: closing the 5 bought 620 calls beside 200 SPY shares and 5 short 630 calls warns with a tick that 3 sold calls stand uncovered")
    func closingBoughtLegOfSpreadWarnsUncoveredCalls() async throws {
        try await AppUser.opensKeel { user in
            let account = try #require(user.store.shownAccount)
            let spy = try Contract.etf("SPY")
            let longCall = try Contract.option(underlying: "SPY", expiry: "20270115", strike: 620, right: .call)
            let shortCall = try Contract.option(underlying: "SPY", expiry: "20270115", strike: 630, right: .call)
            await user.broker.say([
                .positionsUpdated(accountId: account, positions: [
                    try Position(contract: spy, quantity: 200, averagePrice: 600),
                    try Position(contract: longCall, quantity: 5, averagePrice: 12),
                    try Position(contract: shortCall, quantity: -5, averagePrice: 6)
                ]),
                .quoteUpdated(contractId: longCall.id, quote: Quote(symbol: "SPY", last: 12.10, bid: 12.00, ask: 12.20, previousClose: 11.90))
            ])
            await user.settle()

            #expect(await user.store.openClosingReview(contractId: longCall.id))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let session = try #require(user.store.openedReview())
            let warning = try #require(session.review.warnings.first { $0.id == "soldCalls" })
            #expect(warning.mustTick && !warning.isTicked && warning.text.contains("3 SPY calls"), "\(warning.text)")
            #expect(await user.waits { user.button("Confirm") != nil })
            #expect(user.button("Confirm")?.isEnabled == false)
        }
    }

    // MARK: PRF-orders-19

    @Test("PRF-orders-19: in the open review of a changed stop, the distance to the last price follows live ticks")
    func changedStopDistanceUpdatesInOpenReview() async throws {
        try await AppUser.opensKeel { user in
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let stop = try #require(user.store.liveOpenOrders.first { $0.id == "o1" })
            #expect(await user.store.openOrderChange(id: stop.id))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.type("171.50")
            await user.press(.tab)
            #expect(await user.waits { user.store.orderTicket()?.draft.stopPrice == 171.50 })
            try await user.click("Review Change\u{2026}")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))

            await user.broker.say([.quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: 184.00, bid: 183.98, ask: 184.02, previousClose: 181.01))])
            #expect(await user.waits { shows("171.50, 6.8 % below the last price (184.00)", user) }, "\(user.drawnTexts().map(\.text))")

            await user.broker.say([.quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: 190.00, bid: 189.98, ask: 190.02, previousClose: 181.01))])
            #expect(await user.waits { shows("171.50, 9.7 % below the last price (190.00)", user) }, "\(user.drawnTexts().map(\.text))")
        }
    }

    // MARK: PRF-fates-12

    @Test("PRF-fates-12: in Chinese, a late IBKR refusal of an exercise takes the place of the sent one at the bell, in Chinese words only")
    func refusedExerciseReplacesTopNoteInChinese() async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese)) { user in
            let account = try #require(user.store.shownAccount)
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call)
            let request = OptionExerciseRequest(accountId: account, contract: call, action: .exercise, quantity: 3)
            await user.store.postTradingNote("\u{5DF2}\u{53D1}\u{5F80} IBKR\u{FF1A}\u{884C}\u{6743}", in: KeelStore.orderNotes) // Sent to IBKR: exercise
            // "\u{5DF2}\u{53D1}\u{5F80}" = sent to
            #expect(await user.waits { user.capsule?.notice?.spoken.contains("\u{5DF2}\u{53D1}\u{5F80}") == true }, "\(user.store.toldNotices.map(\.spoken))")

            await user.broker.say([.exerciseAnswered(accountId: account, exercise: request, code: 201, message: "Not today", isRefused: true)])
            #expect(await user.waits { user.capsule?.notice?.isGrave == true }, "\(user.store.toldNotices.map(\.spoken))")
            let refused = try #require(user.capsule?.notice).spoken
            // "\u{62D2}" = refuse; "12\u{6708}11\u{65E5}" = Dec 11; "\u{770B}\u{6DA8}" = Call
            #expect(refused.contains("\u{62D2}") && refused.contains("12\u{6708}11\u{65E5}") && refused.contains("\u{770B}\u{6DA8}"), "\(refused)")
            #expect(!refused.contains("Dec") && !refused.contains(" C"), "\(refused)")
        }
    }

    // MARK: PRF-fates-24

    @Test("PRF-fates-24: when another order arrives while Cancel All is open, pressing Cancel All asks once more and names the added order")
    func cancelAllAsksAgainAndNamesAddedOrder() async throws {
        try await AppUser.opensKeel { user in
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            try await user.chooses("Trade", "Cancel All Orders\u{2026}")
            #expect(await user.nowSees("Cancel All Orders"))
            #expect(!shows("been added", user))

            let added = try await user.broker.placeOrder(BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 120.00))
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.id == added.id } })

            try await user.click("Cancel All Orders")
            #expect(await user.waits { shows("Since you opened this question, one order has been added:", user) })
            #expect(shows("Buy limit 120.00", user))
            #expect(user.store.liveOpenOrders.contains { $0.id == added.id && $0.status.isWorking }, "Nothing cancelled on the first press.")

            try await user.click("Cancel All Orders")
            #expect(await user.nowMisses("Cancel All Orders"))
            #expect(await user.waits { user.store.liveOpenOrders.allSatisfy { !$0.status.isWorking } })
        }
    }
}
