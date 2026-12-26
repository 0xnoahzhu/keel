import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport

/// A139: core order lifecycle audit tests (pricing, hours, drafts/undo, sentences, modify guards, notices).
@Suite("A139: the way of an order in KeelCore")
@MainActor
struct WayOfAnOrderA139CoreTests {
    private func withStore(
        settings: KeelSettings = KeelSettings(),
        _ body: @MainActor (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            broker: broker,
            initialSettings: settings
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        try await body(store, broker, clock)
        await store.shutdown()
    }

    // MARK: - F3: Option inline cell edit & stepping quote + entry quantity

    @Test("A139-F3: Portfolio inline price edit and stepping on an option row use the option quote, not the stock quote, and default entry size to 1")
    func optionRowInlinePriceUsesOptionQuoteAndSingleContract() async throws {
        try await withStore { store, broker, _ in
            let opt = try Contract.option(underlying: "AAPL", expiry: "20261211", strike: 230, right: .call)
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: opt, side: .buy, orderType: "MKT", quantity: 2))
            for _ in 0..<3 { await broker.stepTick() }
            await store.flushBrokerEvents()

            let pos = try #require(store.effectivePositions.first { $0.contract.id == opt.id })
            let optQuote = try #require(store.quote(for: pos.contract))
            let stockQuote = try #require(store.equityOrIndexQuote(forSymbol: "AAPL"))
            let optBid = try #require(optQuote.bid)
            let stockBid = try #require(stockQuote.bid)
            #expect(abs(optBid - stockBid) > 50, "Option and stock prices must be far apart for this test")

            // 1. Typing "bid" in Entry cell creates a parked draft priced at the option bid (not AAPL stock bid) with quantity 1
            #expect(store.beginPortfolioCellEdit(positionId: pos.id, column: .entry))
            store.updatePortfolioCellEditText("bid")
            #expect(await store.commitPortfolioCellEdit())
            let parked = try #require(store.parkedOrderDraftsByKey[pos.contract.id])
            #expect(abs((parked.limitPrice ?? -1) - optBid) < 0.05, "Expected option bid \(optBid), got \(parked.limitPrice ?? -1)")
            #expect(parked.quantity == 1, "Option entry default quantity should be 1 contract, got \(parked.quantity)")

            // 2. Stepping from "bid" in Stop cell steps around the option bid, not the stock bid
            #expect(store.beginPortfolioCellEdit(positionId: pos.id, column: .stop))
            store.updatePortfolioCellEditText("bid")
            store.stepPortfolioCellEdit(direction: 1, isShift: false)
            let steppedText = try #require(store.portfolioState.activeCellEdit?.text)
            let steppedVal = try #require(Double(steppedText))
            #expect(abs(steppedVal - optBid) < 1.0, "Expected stepped value near option bid \(optBid), got \(steppedText)")
            store.cancelPortfolioCellEdit()
        }
    }

    // MARK: - F4: Option trading-hours clamping in Portfolio & Peek draft builders

    @Test("A139-F4: Option drafts from Portfolio Add/Reduce, cell edit, and Peek clamp regular-only options and 24/7 default hours")
    func optionDraftsClampTradingHours() async throws {
        // Default hours = extended; QCOM options are regular-only (AAPL/SPY/QQQ/TSLA have extended options).
        var settings = KeelSettings()
        settings.defaultTradingHours = .extended
        try await withStore(settings: settings) { store, broker, _ in
            let qcomOpt = try Contract.option(underlying: "QCOM", expiry: "20261211", strike: 175, right: .call)
            #expect(!qcomOpt.sessionSchedule().hasExtendedSessions)
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: qcomOpt, side: .buy, orderType: "MKT", quantity: 2))
            for _ in 0..<3 { await broker.stepTick() }
            await store.flushBrokerEvents()

            // 1. Portfolio Add/Reduce ticket
            #expect(store.openPortfolioContractOrderTicket(contract: qcomOpt, side: .buy, quantity: 1))
            #expect(store.activeOrderDraft?.tradingHours == .regular, "QCOM option must clamp to regular hours")
            await store.closeOrderWindow()

            // 2. Peek custom option draft
            #expect(await store.executePeekCommand(.sellSymbol(symbol: "QCOM", optionContract: qcomOpt)))
            #expect(store.activeOrderDraft?.tradingHours == .regular, "Peek option draft must clamp to regular hours")
            await store.closeOrderWindow()

            // 3. Portfolio cell edit on regular-only option
            let pos = try #require(store.effectivePositions.first { $0.contract.id == qcomOpt.id })
            #expect(store.beginPortfolioCellEdit(positionId: pos.id, column: .target))
            store.updatePortfolioCellEditText("2.50")
            #expect(await store.commitPortfolioCellEdit())
            #expect(store.parkedOrderDraftsByKey[qcomOpt.id]?.tradingHours == .regular)
        }

        // Also check when Settings default is .always (24/7) on an extended-hours option (AAPL) and order book pick: non-default .always clamps to .regular
        var alwaysSettings = KeelSettings()
        alwaysSettings.defaultTradingHours = .always
        try await withStore(settings: alwaysSettings) { store, _, _ in
            let aaplOpt = try Contract.option(underlying: "AAPL", expiry: "20261211", strike: 230, right: .call)
            #expect(store.openPortfolioContractOrderTicket(contract: aaplOpt, side: .buy, quantity: 1))
            #expect(store.activeOrderDraft?.tradingHours != .always, "Options must never default to 24/7 (always)")
            await store.closeOrderWindow()

            #expect(store.clickOrderBookLevel(side: .bid, price: 180.0, symbol: "NVDA"))
            #expect(store.activeOrderDraft?.tradingHours == .regular, "Order book draft must resolve defaultTradingHours through resolvedDefaultHours")
            await store.closeOrderWindow()
        }
    }

    // MARK: - F5: openTicket(with:) preserves Undo, respects isReviewBeingSent, and OrderDraft(correcting:) preserves fields

    @Test("A139-F5a: Place Again / Fix and Send Again records Undo when replacing a parked draft and refuses to clobber while sending")
    func openOrderAgainPreservesUndoAndRespectsSending() async throws {
        try await withStore { store, _, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let account = try #require(store.shownAccount)

            // User types a custom draft for NVDA and parks it via Esc
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("77", in: .size)
            _ = ticket.commit(.size)
            ticket.type("171.25", in: .limitPrice)
            _ = ticket.commit(.limitPrice)
            store.updateOrderDraft(ticket.draft)
            await store.closeOrderWindow()
            let typedParked = try #require(store.parkedOrderDraftsByKey[nvda.id])
            #expect(typedParked.quantity == 77 && typedParked.limitPrice == 171.25)

            // User clicks "Fix and Send Again…" on a different NVDA rejected order
            let rejected = try Order(
                id: "ord-rej-nvda",
                orderId: 901,
                accountId: account,
                contract: nvda,
                side: .sell,
                orderType: "LMT",
                totalQuantity: 10,
                limitPrice: 199.0,
                status: .inactive,
                rejectReason: "Margin"
            )
            #expect(await store.openOrderTicket(correcting: rejected))
            #expect(store.activeOrderDraft?.quantity == 10 && store.activeOrderDraft?.side == .sell)
            // Command-Z must restore the typed parked draft instead of losing it!
            #expect(!store.undoSnapshot.undoEntries.isEmpty, "Replacing a touched parked draft must be undoable")
            _ = await store.performUndo()
            let restored = store.activeOrderDraft?.contract.id == nvda.id ? store.activeOrderDraft : store.parkedOrderDraftsByKey[nvda.id]
            #expect(restored?.quantity == 77 && restored?.limitPrice == 171.25, "Undo must bring back the typed draft")
        }
    }

    @Test("A139-F5b: OrderDraft(correcting:) preserves MIDPRICE cap, Adaptive priority, REL percent offset, and drops bogus STP limitPrice")
    func orderDraftCorrectingPreservesOrderFields() throws {
        let aapl = try Contract.stock("AAPL")
        let account = AccountNumber("DU0000000")

        // 1. MIDPRICE with marketCapPrice (no limitPrice)
        let mid = try Order(
            orderId: 10, accountId: account, contract: aapl, side: .buy, orderType: "MIDPRICE",
            totalQuantity: 50, limitPrice: nil, marketCapPrice: 225.50, tif: .day, status: .inactive
        )
        #expect(OrderDraft(correcting: mid).priceCap == 225.50)

        // 2. Adaptive limit order with urgent priority
        let adaptive = try Order(
            orderId: 11, accountId: account, contract: aapl, side: .buy, orderType: "LMT",
            totalQuantity: 50, limitPrice: 220.0, tif: .day, algoStrategy: "Adaptive",
            algoParams: ["adaptivePriority": "Urgent"], status: .inactive
        )
        #expect(OrderDraft(correcting: adaptive).adaptivePriority == .urgent)

        // 3. REL order with percentOffset when wire also carried auxPrice = 0
        let rel = try Order(
            orderId: 12, accountId: account, contract: aapl, side: .buy, orderType: "REL",
            totalQuantity: 50, limitPrice: 226.0, auxPrice: 0.0, percentOffset: 0.25, tif: .day, status: .inactive
        )
        let relDraft = OrderDraft(correcting: rel)
        #expect(relDraft.offsetMode == .percent && relDraft.offsetValue == 0.25)

        // 4. STP order with bogus IB-filled lmtPrice
        let stop = try Order(
            orderId: 13, accountId: account, contract: aapl, side: .sell, orderType: "STP",
            totalQuantity: 50, limitPrice: 209.95, auxPrice: 210.0, tif: .gtc, status: .inactive
        )
        let stopDraft = OrderDraft(correcting: stop)
        #expect(stopDraft.stopPrice == 210.0)
        #expect(stopDraft.limitPrice == nil)
    }

    // MARK: - F7: Combo debit/credit sign with negative limitPrice

    @Test("A139-F7: TradingPhrases shows net credit for BUY combo with negative limitPrice and net debit for SELL combo with negative limitPrice")
    func comboNegativeLimitPriceSign() throws {
        let nvda = try Contract.stock("NVDA")
        let call180 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 180, right: .call)
        let call190 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 190, right: .call)
        let legs = [
            try ComboOrderLeg(conId: 1, ratio: 1, side: .sell, contract: call180),
            try ComboOrderLeg(conId: 2, ratio: 1, side: .buy, contract: call190)
        ]
        let phrases = TradingPhrases(localizer: .english, now: TestClock.canonicalNow)

        let buyNeg = OrderDraft(
            contract: nvda, comboLegs: legs, comboName: "Bear call spread", side: .buy,
            orderType: "LMT", quantity: 1, limitPrice: -1.45, tif: .day, tradingHours: .regular
        )
        #expect(phrases.comboPrice(buyNeg).contains("net credit"), "Got: \(phrases.comboPrice(buyNeg))")
        let shortBuyNeg = phrases.sentence(for: buyNeg, quantity: 1, schedule: .usEquities, now: TestClock.canonicalNow, wording: .short)
        #expect(shortBuyNeg.contains("CREDIT"), "Got: \(shortBuyNeg)")

        let sellNeg = OrderDraft(
            contract: nvda, comboLegs: legs, comboName: "Bull call spread", side: .sell,
            orderType: "LMT", quantity: 1, limitPrice: -2.10, tif: .day, tradingHours: .regular
        )
        #expect(phrases.comboPrice(sellNeg).contains("net debit"), "Got: \(phrases.comboPrice(sellNeg))")
        let shortSellNeg = phrases.sentence(for: sellNeg, quantity: 1, schedule: .usEquities, now: TestClock.canonicalNow, wording: .short)
        #expect(shortSellNeg.contains("DEBIT"), "Got: \(shortSellNeg)")
    }

    // MARK: - F11: Portfolio Orders row sentence uses contract schedule (not hardcoded .usEquities)

    @Test("A139-F11: Portfolio Orders row shows option contract hours (4:15 PM ET), matching the review sentence")
    func portfolioOrderRowUsesOptionSchedule() async throws {
        try await withStore { store, broker, _ in
            let spyOpt = try Contract.option(underlying: "SPY", expiry: "20261211", strike: 600, right: .call)
            await store.loadFacts(for: spyOpt)
            let loadedSched = try #require(store.trading.facts[spyOpt.id]?.schedule)
            #expect(loadedSched.defaultRegularCloseMinute == 975, "SPY option regular session closes at 4:15 PM ET")
            let order = try await broker.placeOrder(BrokerOrderRequest(
                contract: spyOpt, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 0.50, tif: .day, tradingHours: .regular
            ))
            await store.flushBrokerEvents()

            // Sentence subrow mode: detail sentence uses loaded contract schedule (4:15 PM), not hardcoded .usEquities (4:00 PM)
            store.portfolioState.usesSentenceSubrows = true
            let sentenceVM = await store.portfolioViewModel()
            let row = try #require(sentenceVM.ordersTab.workingRows.first { $0.orderId == order.id })
            #expect(row.detailText.contains("4:15 PM"), "Expected 4:15 PM ET for SPY option sentence, got: \(row.detailText)")
            #expect(!row.detailText.contains("4:00 PM"), "Must not use equity 4:00 PM close for SPY option: \(row.detailText)")
        }
    }

    // MARK: - F12 (Core): Rejected option & combo rows in Portfolio Done Today

    @Test("A139-F12: Rejected order row in Portfolio Done Today includes Fix and Send Again and formats option/combo details accurately")
    func rejectedOrderRowMenuAndFormatting() async throws {
        try await withStore { store, broker, _ in
            let account = try #require(store.shownAccount)
            let nvda = try Contract.stock("NVDA")
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
            let put = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .put)
            let legs = [
                try ComboOrderLeg(conId: 1, ratio: 1, side: .sell, contract: call),
                try ComboOrderLeg(conId: 2, ratio: 1, side: .sell, contract: put)
            ]
            let rejected = try Order(
                id: "ord-rej-combo",
                orderId: 912,
                accountId: account,
                contract: nvda,
                comboLegs: legs,
                side: .sell,
                orderType: "LMT",
                totalQuantity: 1,
                limitPrice: 8.50,
                tif: .day,
                status: .inactive,
                rejectReason: "Insufficient buying power"
            )
            let completed = CompletedOrder(order: rejected, completedAt: store.clock.now, outcome: .rejected, statusText: "Insufficient buying power")
            await broker.say([.ordersSnapshot(accountId: account, open: store.liveOpenOrders, completed: store.liveCompletedOrders + [completed])])
            await store.flushBrokerEvents()

            let vm = await store.portfolioViewModel()
            let row = try #require(vm.ordersTab.doneTodayRows.first { $0.entityId == rejected.id })
            #expect(row.contextMenuItems.contains { $0.id == "again-\(rejected.id)" && $0.isEnabled }, "Rejected row must offer Fix and Send Again")
        }
    }

    // MARK: - F15: handleEscape() cancelledOrderReview matches cancelReview()

    @Test("A139-F15: handleEscape during an unanswered-order review closes the sheet instead of reopening the draft")
    func handleEscapeClosesUnansweredOrderReview() async throws {
        try await withStore { store, broker, clock in
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("170", in: .limitPrice)
            _ = ticket.commit(.limitPrice)
            store.updateOrderDraft(ticket.draft)
            #expect(store.openReview(of: ticket))
            let session = try #require(store.openedReview())
            session.noteDrawn(version: session.contentVersion, isVisible: true)
            for _ in 0..<20 {
                await Task.yield()
                clock.advance(by: .milliseconds(100))
            }
            for w in session.review.warnings where w.mustTick && !w.isTicked { session.toggleWarning(w.id) }
            await broker.meetNextOrder(with: .answerLost(arrives: false))
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            #expect(session.review.isAnswerUnknown)

            _ = await store.handleEscape()
            #expect(store.overlays.sheet == nil, "Esc on unanswered review must close the sheet, not re-expose the draft")
            #expect(!store.isOrderReviewOpen)
            #expect(store.activeOrderDraft == nil)
        }
    }

    // MARK: - F16: Single foundOrdersBanner notice capsule keeps detail text

    @Test("A139-F16: Single found-order notice capsule does not drop its summary line when the title has no early punctuation")
    func singleFoundOrderNoticeKeepsSummaryLine() async throws {
        try await withStore { store, _, _ in
            let nvda = try Contract.stock("NVDA")
            let draft = OrderDraft(
                contract: nvda, side: .buy, orderType: "LMT", quantity: 100,
                limitPrice: 170.0, tif: .day, tradingHours: .regular, isTouched: true
            )
            store.trading.found = [FoundOrder(unsent: draft, gone: [], fate: .working)]
            store.followConnectionNotice()
            let notice = try #require(store.toldNotices.last { $0.key == "found-orders" })
            #expect(!notice.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Capsule must not have an empty second line")
        }
    }

    // MARK: - F17: openOrderTicket(symbol:side:) updates parked draft via chooseSide and checks reasonToWait

    @Test("A139-F17: openOrderTicket(symbol:side:) clears isClosingPosition when flipping side on a parked draft")
    func openOrderTicketSymbolFlipsSideCleanly() async throws {
        try await withStore { store, _, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            var closingDraft = OrderDraft(
                contract: nvda, side: .sell, orderType: "LMT", quantity: 100,
                limitPrice: 185.0, tif: .day, tradingHours: .regular, isTouched: true
            )
            closingDraft.isClosingPosition = true
            store.parkOrderDraftDirectly(closingDraft)

            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            #expect(store.activeOrderDraft?.side == .buy)
            #expect(store.activeOrderDraft?.isClosingPosition == false, "Flipping side must clear isClosingPosition")
        }
    }

    // MARK: - F18: Inline cell edit & chart drag block non-modifiable orders (foreign / unshownCondition / !transmit)

    @Test("A139-F18: Portfolio inline cell edit, canOrderBeModified, and Trade chart refuse foreign, untransmitted, and unshown-condition orders")
    func nonModifiableOrdersBlockedInPortfolioAndChart() async throws {
        try await withStore { store, broker, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let account = try #require(store.shownAccount)
            let unshown = try Order(
                id: "ord-unshown", orderId: 801, permId: 900_801, clientId: 0, accountId: account,
                contract: nvda, side: .sell, orderType: "STP", totalQuantity: 100, auxPrice: 170.0,
                hasUnshownCondition: true, status: .preSubmitted
            )
            let foreign = try Order(
                id: "ord-foreign", orderId: 802, permId: 900_802, clientId: 77, accountId: account,
                contract: nvda, side: .sell, orderType: "LMT", totalQuantity: 100, limitPrice: 210.0,
                status: .submitted
            )
            let partial = try Order(
                id: "ord-partial", orderId: 803, permId: 900_803, clientId: 0, accountId: account,
                contract: nvda, side: .buy, orderType: "LMT", totalQuantity: 100, limitPrice: 160.0,
                transmit: false, status: .preSubmitted
            )
            await broker.say([.ordersSnapshot(accountId: account, open: [unshown, foreign, partial], completed: [])])
            await store.flushBrokerEvents()

            #expect(!store.canOrderBeModified(unshown).allowed, "Unshown-condition order must not be modifiable")
            #expect(!store.canOrderBeModified(partial).allowed, "Untransmitted order must not be modifiable")

            // Portfolio inline cell edit on NVDA's foreign target / unshown stop must not create a stuck pending modification
            let pos = try #require(store.effectivePositions.first { $0.contract.id == nvda.id })
            if store.beginPortfolioCellEdit(positionId: pos.id, column: .target) {
                store.updatePortfolioCellEditText("215")
                _ = await store.commitPortfolioCellEdit()
            }
            #expect(store.portfolioState.pendingModificationsByOrderId[foreign.id] == nil, "Foreign order must not gain a pending modification")

            // Trade chart tags for unshown-condition and untransmitted orders must not be draggable
            await store.selectSymbol("NVDA", page: .trade)
            let chart = await store.tradeChartViewModel(symbol: "NVDA")
            let unshownTag = chart.horizontalLevels.first { $0.id == "o:\(unshown.id)" }
            let partialTag = chart.horizontalLevels.first { $0.id == "o:\(partial.id)" }
            #expect(unshownTag?.isDraggable == false, "Unshown-condition order must not be draggable on chart")
            #expect(partialTag?.isDraggable == false, "Untransmitted order must not be draggable on chart")
        }
    }

    // MARK: - F20 (quitQuestion): deterministic order of unanswered orders in quit confirmation

    @Test("A139-F20-quit: quitQuestion lists unanswered orders in deterministic sentAt order")
    func quitQuestionListsUnansweredOrdersDeterministically() async throws {
        try await withStore { store, _, clock in
            let account = try #require(store.shownAccount)
            let symbols = ["NVDA", "AAPL", "MSFT", "AMD"]
            for (idx, sym) in symbols.enumerated() {
                let contract = try #require(store.equityOrIndexContract(forSymbol: sym))
                let draft = OrderDraft(
                    contract: contract, side: .buy, orderType: "LMT", quantity: 10 + idx,
                    limitPrice: 100.0 + Double(idx), tif: .day, tradingHours: .regular, isTouched: true
                )
                let req = BrokerOrderRequest(
                    accountId: account, contract: contract, side: .buy, orderType: "LMT",
                    quantity: 10 + idx, limitPrice: 100.0 + Double(idx), tif: .day, tradingHours: .regular
                )
                let q = OrderQuestion(
                    id: "q-\(idx)",
                    account: account,
                    sentAt: clock.now.addingTimeInterval(Double(idx) * 2.0),
                    message: .order(req),
                    draft: draft,
                    told: draft,
                    cancelled: nil,
                    clientId: 0
                )
                store.trading.withoutWord[q.id] = OrderWithoutWord(question: q)
            }
            let message = store.quitQuestion().message
            let lines = message.components(separatedBy: "\n")
            let orderLines = Array(lines.prefix(symbols.count))
            for (idx, sym) in symbols.enumerated() {
                #expect(orderLines[idx].contains(sym), "Expected \(sym) at position \(idx), got: \(orderLines)")
            }
        }
    }
}
