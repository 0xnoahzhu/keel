import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A185: a price of the order book, a figure in a row of Portfolio, a kept draft that is opened again and Undo right after a discard: none of
/// them loses a draft of an order.
@Suite("A185: no draft goes without a word (core)", .serialized, .timeLimit(.minutes(2)))
@MainActor
struct NoDraftWithoutAWordA185CoreTests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func withStore(
        language: AppLanguageChoice = .english, _ body: @MainActor (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, initialSettings: KeelSettings(language: language))
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        let orders = await broker.openOrders()
        do { try await body(store, broker, clock) } catch {
            await store.shutdown()
            throw error
        }
        // Whatever happened to the drafts: no order was sent, changed or cancelled, unless the test says so.
        if store.trading.sentOrderId == nil { #expect(await broker.openOrders() == orders) }
        await store.shutdown()
    }

    private func stock(_ symbol: String, _ store: KeelStore) throws -> Contract { try #require(store.equityOrIndexContract(forSymbol: symbol)) }

    /// A draft in which every field stands that a person can set in it.
    private func written(_ contract: Contract, quantity: Int = 250, limit: Double = 170.25) -> OrderDraft {
        OrderDraft(
            contract: contract, side: .buy, orderType: "LMT", sizeMode: .dollars, quantity: quantity, dollarAmount: 42_500, riskDollars: 750,
            limitPrice: limit, hasBracket: true, bracketStopPrice: 160, bracketTargetPrice: 210, tif: .gtc, tradingHours: .extended,
            conditions: [OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 500)], note: "mine", isTouched: true
        )
    }

    private func open(_ draft: OrderDraft, in store: KeelStore) async { #expect(await store.openOrderTicket(draft: draft, reviews: false)) }

    private func keep(_ draft: OrderDraft, in store: KeelStore) async {
        await open(draft, in: store)
        await store.closeOrderWindow()
        #expect(store.activeOrderDraft == nil && store.parkedOrderDraftsByKey[draft.contract.id] == draft)
    }

    /// A figure is written into a row and Return is pressed.
    private func write(_ text: String, _ column: PortfolioEditableCellColumn, _ contract: Contract, in store: KeelStore) async throws {
        let position = try #require(store.effectivePositions.first { $0.contract.id == contract.id })
        #expect(store.beginPortfolioCellEdit(positionId: position.id, column: column))
        store.updatePortfolioCellEditText(text)
        #expect(await store.commitPortfolioCellEdit())
    }

    private func discarded(_ contract: Contract, _ store: KeelStore) -> String {
        let label = store.tradingPhrases.contractLabel(contract)
        return store.localizer.language == .english ? "Discarded the \(label) draft." : "\u{5DF2}\u{4E22}\u{5F03} \(label) \u{8349}\u{7A3F}\u{3002}"
    }

    /// Confirm was pressed for an order of this stock, and IBKR has not answered.
    private func sending(_ draft: OrderDraft, _ store: KeelStore, _ broker: SimulatedBroker, _ clock: TestClock) async throws -> Task<Void, Never> {
        #expect(await store.openOrderTicket(draft: draft, reviews: true))
        let session = try #require(store.openedReview())
        await TradingStoreFixture.arm(session, clock)
        await broker.meetNextOrder(with: .late)
        let sent = Task { await store.confirmReview(shown: store.openedReview()?.shownIdentity) }
        await TradingStoreFixture.settle { store.isReviewBeingSent }
        #expect(store.isReviewBeingSent)
        return sent
    }

    private func answer(_ sent: Task<Void, Never>, _ store: KeelStore, _ broker: SimulatedBroker) async {
        for _ in 0..<2_000 where !store.trading.onTheirWay.isEmpty {
            await broker.answerLateOrder()
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(store.trading.onTheirWay.isEmpty)
        if store.trading.onTheirWay.isEmpty { await sent.value }
    }

    // MARK: - 1. A Price in the Order Book

    enum Kind: String, CaseIterable, Sendable {
        case limit, market, stopLimit, trailing, touched, opening, midPrice, pegged, goodTill, closing

        func draft(_ contract: Contract, _ written: OrderDraft) -> OrderDraft {
            var draft = written
            switch self {
            case .limit: break
            case .market: (draft.orderType, draft.limitPrice, draft.sizeMode) = ("MKT", nil, .shares)
            case .stopLimit: (draft.orderType, draft.stopPrice, draft.sizeMode, draft.side) = ("STP LMT", 171, .riskDollars, .sell)
            case .trailing: (draft.orderType, draft.limitPrice, draft.trailing) = ("TRAIL", nil, TrailingDistance(mode: .percent, value: 4))
            case .touched: (draft.orderType, draft.limitPrice, draft.triggerPrice) = ("MIT", nil, 169)
            case .opening: (draft.tif, draft.tifBeforeOpeningAuction) = (.opg, .gtc)
            case .midPrice: (draft.orderType, draft.limitPrice, draft.priceCap, draft.tif) = ("MIDPRICE", nil, 172, .day)
            case .pegged: (draft.orderType, draft.limitPrice, draft.offsetValue) = ("REL", nil, 0.02)
            case .goodTill: (draft.tif, draft.goodTillDate, draft.displaySize, draft.goodAfterTime) = (.gtd, "Fri, Dec 11", 50, "10:00 AM")
            case .closing: (draft.orderType, draft.tif) = ("LOC", .day)
            }
            return draft
        }
    }

    @Test("A click in the order book on the side of the kept draft puts its price into it, as into the open one, and leaves the rest of the order; the other side turns it", arguments: Kind.allCases)
    func bookKeepsTheOrder(kind: Kind) async throws {
        try await withStore { store, _, _ in
            let nvda = try stock("NVDA", store)
            let draft = kind.draft(nvda, written(nvda))
            let isBuying = draft.side == .buy
            await open(draft, in: store)
            #expect(store.clickOrderBookLevel(side: isBuying ? .ask : .bid, price: 181.37, symbol: "NVDA"))
            let filled = try #require(store.activeOrderDraft)
            await store.discardOrderDraft(contractId: nvda.id)

            await keep(draft, in: store)
            let steps = store.undoSnapshot.undoEntries.count, note = store.undoSnapshot.note(for: KeelStore.draftNotes)
            #expect(store.clickOrderBookLevel(side: isBuying ? .ask : .bid, price: 181.37, symbol: "NVDA"))
            #expect(store.activeOrderDraft == filled)
            #expect(store.parkedOrderDraftsByKey.isEmpty)
            #expect(store.overlays.sheet?.id == KeelStore.orderWindowSheetId)

            // Only the price and what belongs to the type is another one.
            var expected = draft
            (expected.orderType, expected.limitPrice, expected.stopPrice, expected.triggerPrice) = ("LMT", 181.37, nil, nil)
            (expected.rememberedLimitPrice, expected.rememberedStopPrice, expected.rememberedTriggerPrice) = (181.37, draft.stopPrice, draft.triggerPrice)
            if draft.tif == .opg { (expected.tif, expected.tifBeforeOpeningAuction) = (.gtc, nil) }
            #expect(store.activeOrderDraft == expected)

            for _ in 0..<50 { await Task.yield() }
            #expect(store.undoSnapshot.undoEntries.count == steps && store.undoSnapshot.note(for: KeelStore.draftNotes) == note)
            // The other side of the book: the side that was clicked (A212).
            #expect(store.clickOrderBookLevel(side: isBuying ? .bid : .ask, price: 181.40, symbol: "NVDA"))
            #expect(store.activeOrderDraft?.limitPrice == 181.40 && store.activeOrderDraft?.side == (isBuying ? .sell : .buy))
            #expect(store.activeOrderDraft?.quantity == draft.quantity && store.activeOrderDraft?.tif == expected.tif)
        }
    }

    @Test("The price that was clicked stays when the market moves, also in a draft whose price followed it", arguments: [false, true])
    func clickedPriceStays(isOpen: Bool) async throws {
        try await withStore { store, broker, clock in
            let msft = try stock("MSFT", store)
            try await write("\(try #require(store.livePositions.first { $0.contract.id == msft.id }).quantity + 25)", .quantity, msft, in: store)
            #expect(store.parkedOrderDraftsByKey[msft.id]?.follows(.limit) == true)
            if isOpen { #expect(store.resumeParkedDraft(key: msft.id)) }
            #expect(store.clickOrderBookLevel(side: .ask, price: 390.12, symbol: "MSFT"))
            #expect(store.activeOrderDraft?.quantity == 25 && store.activeOrderDraft?.side == .buy)
            await broker.say([.quoteUpdated(
                contractId: msft.id, quote: Quote(symbol: "MSFT", last: 401, bid: 400.9, ask: 401.1, previousClose: 399, lastTradeTimestamp: clock.now)
            )])
            await store.flushBrokerEvents()
            #expect(store.activeOrderDraft?.limitPrice == 390.12)
        }
    }

    @Test("A click in the order book leaves other drafts alone: another stock, an option of the same symbol, a change of a working order", arguments: [false, true])
    func bookLeavesOthersAlone(isOpen: Bool) async throws {
        try await withStore { store, _, _ in
            let nvda = try stock("NVDA", store), aapl = try stock("AAPL", store)
            let option = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
            let call = OrderDraft(contract: option, side: .buy, orderType: "LMT", quantity: 3, limitPrice: 2.5, tif: .gtc, isTouched: true)
            await keep(written(aapl), in: store)
            await keep(call, in: store)
            let order = try #require(store.liveOpenOrders.first { $0.contract.id == nvda.id })
            let patch = PortfolioModifyFieldSpec.spec(for: order).buildPatch(for: order, parsedPrice: 171.5, parsedQuantity: nil)
            let change = try #require(PortfolioPendingOrderModification.make(orderId: order.id, patch: patch, isOption: false))
            store.portfolioState.pendingModificationsByOrderId[order.id] = change
            if isOpen { await open(call, in: store) }

            #expect(store.clickOrderBookLevel(side: .ask, price: 181.37, symbol: "NVDA"))
            let fresh = try #require(store.activeOrderDraft)
            #expect(fresh.contract.id == nvda.id && fresh.quantity == 100 && fresh.side == .buy && fresh.limitPrice == 181.37)
            #expect(store.parkedOrderDraftsByKey == [aapl.id: written(aapl), option.id: call])
            #expect(store.portfolioState.pendingModificationsByOrderId[order.id] == change)
        }
    }

    @Test("A click in the order book while another order is being sent keeps the kept draft kept", arguments: ["NVDA", "AMD"])
    func bookWhileSending(symbol: String) async throws {
        try await withStore { store, broker, clock in
            let nvda = try stock("NVDA", store)
            await keep(written(nvda), in: store)
            let other = OrderDraft(contract: try stock("AMD", store), side: .buy, orderType: "LMT", quantity: 10, limitPrice: 100, isTouched: true)
            let count = await broker.openOrders().count
            let sent = try await sending(other, store, broker, clock)
            _ = store.clickOrderBookLevel(side: .ask, price: 181.37, symbol: symbol)
            #expect(store.activeOrderDraft == other && store.isReviewBeingSent)
            #expect(store.parkedOrderDraftsByKey[nvda.id]?.quantity == 250 && store.parkedOrderDraftsByKey[nvda.id]?.hasBracket == true)
            await answer(sent, store, broker)
            #expect(await broker.openOrders().count == count + 1)
            // The order that was sent leaves no draft behind that could be sent once more.
            #expect(store.activeOrderDraft == nil && store.parkedOrderDraftsByKey.keys.sorted() == [nvda.id])
        }
    }

    // MARK: - 2. A Figure Written Into a Row of Portfolio

    @Test("A figure in a row takes the place of a draft, and Undo brings that one back whole", arguments: languages, [false, true])
    func rowRecordsTheDraft(language: AppLanguageChoice, wasOpen: Bool) async throws {
        for (column, text) in [(PortfolioEditableCellColumn.quantity, "1000"), (.stop, "-5%"), (.target, "+5%"), (.entry, "-1%")] {
            try await withStore(language: language) { store, _, _ in
                let msft = try stock("MSFT", store), draft = written(msft)
                if wasOpen { await open(draft, in: store) } else { await keep(draft, in: store) }
                let steps = store.undoSnapshot.undoEntries.count
                try await write(text, column, msft, in: store)
                let new = try #require(store.parkedOrderDraftsByKey[msft.id])
                #expect(new != draft && store.activeOrderDraft == nil, "\(column)")
                #expect(store.undoSnapshot.undoEntries.count == steps + 1)
                #expect(store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == discarded(msft, store))
                // The note of the row is the one that comes out of the bell, and the only one there.
                #expect(store.undoSnapshot.note(for: .orders)?.text.hasPrefix("Parked a draft: ") == true)
                #expect(store.toldNotices.count { $0.key == UndoArea.orders.rawValue } == 1)
                #expect(!store.toldNotices.contains { $0.spoken.contains(discarded(msft, store).dropLast()) })
                // It goes on in the order window, as after Command-Return: the draft is named once.
                #expect(store.resumeParkedDraft(key: msft.id))
                for _ in 0..<50 { await Task.yield() }
                #expect(store.activeOrderDraft == new && store.undoSnapshot.undoEntries.count == steps + 1)
                #expect(store.draftNote(forContractId: msft.id)?.text == discarded(msft, store))
                await store.closeOrderWindow()

                #expect(await store.dispatchCommand(.undo))
                #expect(store.parkedOrderDraftsByKey == [msft.id: draft] && store.activeOrderDraft == nil && !store.isOrderReviewOpen)
                #expect(await store.dispatchCommand(.redo))
                #expect(store.parkedOrderDraftsByKey == [msft.id: new] && store.activeOrderDraft == nil)
            }
        }
    }

    @Test("The same figure twice records nothing, and neither does a draft that nobody touched")
    func rowRecordsNothing() async throws {
        try await withStore { store, _, _ in
            let msft = try stock("MSFT", store)
            #expect(store.openOrderTicket(symbol: "MSFT", side: .buy))
            #expect(store.activeOrderDraft?.isTouched == false)
            try await write("1000", .quantity, msft, in: store)
            #expect(store.undoSnapshot.undoEntries.isEmpty && store.undoSnapshot.note(for: KeelStore.draftNotes) == nil)
            try await write("1000", .quantity, msft, in: store)
            #expect(store.parkedOrderDraftsByKey.count == 1)
            #expect(store.undoSnapshot.undoEntries.isEmpty && store.undoSnapshot.note(for: KeelStore.draftNotes) == nil)
        }
    }

    @Test("Two figures quickly, and two stocks: Undo goes back step by step and mixes nothing")
    func rowsQuickly() async throws {
        try await withStore { store, _, _ in
            let msft = try stock("MSFT", store), nvda = try stock("NVDA", store)
            await keep(written(msft), in: store)
            await keep(written(nvda, quantity: 70), in: store)
            try await write("1000", .quantity, msft, in: store)
            let first = store.parkedOrderDraftsByKey[msft.id]
            try await write("2000", .quantity, msft, in: store)
            try await write("900", .quantity, nvda, in: store)
            #expect(store.undoSnapshot.undoEntries.count == 3)
            #expect(await store.dispatchCommand(.undo))
            #expect(store.parkedOrderDraftsByKey[nvda.id] == written(nvda, quantity: 70))
            #expect(await store.dispatchCommand(.undo))
            #expect(store.parkedOrderDraftsByKey[msft.id] == first)
            #expect(await store.dispatchCommand(.undo))
            #expect(store.parkedOrderDraftsByKey == [msft.id: written(msft), nvda.id: written(nvda, quantity: 70)])
        }
    }

    @Test("A figure in the row of an option takes the place of its draft only", arguments: languages)
    func optionRow(language: AppLanguageChoice) async throws {
        try await withStore(language: language) { store, _, _ in
            let option = try #require(store.effectivePositions.first { $0.contract.kind == .option }).contract
            let draft = OrderDraft(contract: option, side: .sell, orderType: "STP LMT", quantity: 4, limitPrice: 9, stopPrice: 9.5, tif: .gtc, isTouched: true)
            let shares = written(try stock("TSLA", store))
            await keep(shares, in: store)
            await keep(draft, in: store)
            try await write("20.00", .target, option, in: store)
            #expect(store.parkedOrderDraftsByKey[option.id]?.limitPrice == 20)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == discarded(option, store))
            #expect(await store.dispatchCommand(.undo))
            #expect(store.parkedOrderDraftsByKey == [shares.contract.id: shares, option.id: draft])
        }
    }

    @Test("When no order can be written any more, a figure in a row replaces no draft")
    func rowBehindTheGate() async throws {
        try await withStore { store, _, _ in
            let msft = try stock("MSFT", store), draft = written(msft)
            await keep(draft, in: store)
            let position = try #require(store.effectivePositions.first { $0.contract.id == msft.id })
            #expect(store.beginPortfolioCellEdit(positionId: position.id, column: .quantity))
            store.updatePortfolioCellEditText("1000")
            await store.setSimulatedConnection(up: false)
            await store.flushBrokerEvents()
            #expect(!store.currentTradeGate(forSymbol: "MSFT").isAllowed)
            #expect(await store.commitPortfolioCellEdit() == false)
            #expect(store.parkedOrderDraftsByKey == [msft.id: draft] && store.undoSnapshot.undoEntries.isEmpty)
        }
    }

    @Test("A figure in a row while an order of the same stock is being sent: that order is not discarded, and no second one is sent")
    func rowWhileSending() async throws {
        try await withStore { store, broker, clock in
            let msft = try stock("MSFT", store)
            let order = OrderDraft(contract: msft, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 300, isTouched: true)
            let count = await broker.openOrders().count
            let sent = try await sending(order, store, broker, clock)
            try await write("1000", .quantity, msft, in: store)
            #expect(store.activeOrderDraft == order && store.isReviewBeingSent)
            #expect(!store.undoSnapshot.undoEntries.contains { $0.area == KeelStore.draftNotes })
            await answer(sent, store, broker)
            #expect(await broker.openOrders().count == count + 1)
            #expect(store.activeOrderDraft == nil && store.parkedOrderDraftsByKey[msft.id]?.sizeMode == .shares)
        }
    }

    // MARK: - 3. Going On With a Kept Draft

    @Test("A kept draft that is opened keeps the open one of another stock", arguments: [false, true])
    func resumeKeepsTheOther(isOption: Bool) async throws {
        try await withStore { store, _, _ in
            let msft = try stock("MSFT", store)
            let other = isOption ? try #require(store.effectivePositions.first { $0.contract.kind == .option }).contract : try stock("AAPL", store)
            let kept = OrderDraft(contract: other, side: .sell, orderType: "LMT", quantity: 2, limitPrice: 30, tif: .gtc, isTouched: true)
            await keep(kept, in: store)
            await open(written(msft), in: store)
            #expect(store.resumeParkedDraft(key: other.id))
            #expect(store.activeOrderDraft == kept)
            #expect(store.parkedOrderDraftsByKey == [msft.id: written(msft)])
            #expect(store.resumeParkedDraft(key: msft.id))
            #expect(store.activeOrderDraft == written(msft) && store.parkedOrderDraftsByKey == [other.id: kept])
            for _ in 0..<50 { await Task.yield() }
            #expect(store.undoSnapshot.undoEntries.isEmpty)
        }
    }

    @Test("A kept draft that takes the place of the open one of the same stock: Undo brings that one back", arguments: languages)
    func resumeRecordsTheSame(language: AppLanguageChoice) async throws {
        try await withStore(language: language) { store, _, _ in
            let msft = try stock("MSFT", store), kept = written(msft, quantity: 40)
            await open(written(msft), in: store)
            store.parkOrderDraft(kept, key: msft.id)
            #expect(store.resumeParkedDraft(key: msft.id))
            #expect(store.activeOrderDraft == kept)
            await TradingStoreFixture.settle { !store.undoSnapshot.undoEntries.isEmpty }
            #expect(store.draftNote(forContractId: msft.id)?.text == discarded(msft, store))
            await store.closeOrderWindow()
            #expect(await store.dispatchCommand(.undo))
            #expect(store.parkedOrderDraftsByKey == [msft.id: written(msft)])
            #expect(await store.dispatchCommand(.redo))
            #expect(store.parkedOrderDraftsByKey == [msft.id: kept])
        }
    }

    @Test("While an order is being sent a kept draft stays where it is")
    func resumeWhileSending() async throws {
        try await withStore { store, broker, clock in
            let msft = try stock("MSFT", store)
            await keep(written(msft), in: store)
            let order = OrderDraft(contract: try stock("AMD", store), side: .buy, orderType: "LMT", quantity: 10, limitPrice: 100, isTouched: true)
            let count = await broker.openOrders().count
            let sent = try await sending(order, store, broker, clock)
            _ = store.resumeParkedDraft(key: msft.id)
            #expect(store.activeOrderDraft == order && store.isReviewBeingSent)
            #expect(store.parkedOrderDraftsByKey == [msft.id: written(msft)])
            await answer(sent, store, broker)
            #expect(await broker.openOrders().count == count + 1)
            #expect(store.parkedOrderDraftsByKey == [msft.id: written(msft)])
        }
    }

    // MARK: - 4. Undo Right After a Discard

    enum Way: String, CaseIterable, Sendable { case ofRow, ofWindow, replaced, cleared }

    @Test("⌘Z while the list for Undo answers late, before the discard stands on it, brings the draft back", arguments: Way.allCases, [false, true])
    func undoAtOnce(way: Way, hasOlder: Bool) async throws {
        try await withStore { store, _, _ in
            let msft = try stock("MSFT", store), draft = written(msft)
            if hasOlder { try await store.changeSetting(.attachBracket(!store.settings.attachBracketByDefault)) }
            let older = store.settings.attachBracketByDefault, steps = store.undoSnapshot.undoEntries.count
            if way == .cleared { await open(draft, in: store) } else { await keep(draft, in: store) }
            let holds = DispatchSemaphore(value: 0), goes = DispatchSemaphore(value: 0)
            Task.detached { await store.undoStack.stand(holds, until: goes) }
            while !isHeld(holds) { try await Task.sleep(for: .milliseconds(1)) }
            let discarding = Task {
                switch way {
                case .ofRow: _ = await store.discardOrderDraft(key: msft.id)
                case .ofWindow: await store.discardOrderDraft(contractId: msft.id)
                case .replaced: try? await write("1000", .quantity, msft, in: store)
                case .cleared: await store.clearOrderDraft()
                }
            }
            for _ in 0..<50 { await Task.yield() }
            if way == .cleared { store.closeOrderWindowParkingDraft() }
            #expect(store.parkedOrderDraftsByKey[msft.id] != draft)
            let undoing = Task { await store.dispatchCommand(.undo) }
            for _ in 0..<50 { await Task.yield() }
            goes.signal()
            await discarding.value
            #expect(await undoing.value)
            #expect(store.parkedOrderDraftsByKey == [msft.id: draft] && store.activeOrderDraft == nil && !store.isOrderReviewOpen)
            #expect(store.settings.attachBracketByDefault == older)
            #expect(store.undoSnapshot.undoEntries.count == steps)
        }
    }

    private func isHeld(_ holds: DispatchSemaphore) -> Bool { holds.wait(timeout: .now()) == .success }

    @Test("⌘Z right after Clear or a template in the strategy builder brings the strategy back")
    func undoOfAStrategyAtOnce() async throws {
        try await withStore { store, _, _ in
            let note = StrategyNote(text: "Cleared the strategy.", undoLabel: "Clear", before: StrategyDraft())
            var restored = 0
            let clearing = Task { await store.record(note, symbol: "NVDA") { _ in restored += 1 } }
            await Task.yield()
            #expect(await store.dispatchCommand(.undo))
            await clearing.value
            #expect(restored == 1)
        }
    }

    @Test("A discard while the order is being sent does not take it away, and leaves nothing for Undo", arguments: [false, true])
    func discardWhileSending(isOfRow: Bool) async throws {
        try await withStore { store, broker, clock in
            let msft = try stock("MSFT", store)
            let order = OrderDraft(contract: msft, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 300, isTouched: true)
            let sent = try await sending(order, store, broker, clock)
            if isOfRow { _ = await store.discardOrderDraft(key: msft.id) } else { await store.discardOrderDraft(contractId: msft.id) }
            #expect(store.activeOrderDraft == order && store.isReviewBeingSent)
            #expect(!store.undoSnapshot.undoEntries.contains { $0.area == KeelStore.draftNotes })
            await answer(sent, store, broker)
            #expect(store.activeOrderDraft == nil && store.parkedOrderDraftsByKey.isEmpty)
        }
    }

    @Test("The draft of an order that was sent and has no answer is never brought back by Undo", arguments: ["discard", "row", "resume", "new order"])
    func undoNeverOffersASentOrder(way: String) async throws {
        try await withStore { store, _, clock in
            let msft = try stock("MSFT", store), draft = written(msft)
            await open(draft, in: store)
            store.trading.unanswered["sent-1"] = UnansweredOrder(draft: draft, sentence: "", order: nil, sentAt: clock.now)
            switch way {
            case "discard": _ = await store.discardOrderDraft(key: "MSFT")
            case "row": try await write("1000", .quantity, msft, in: store)
            case "resume":
                store.parkOrderDraft(written(msft, quantity: 40), key: msft.id)
                #expect(store.resumeParkedDraft(key: msft.id))
            default: #expect(store.openOrderTicket(symbol: "MSFT", side: .sell, menuOrderType: .limit, quantity: 5))
            }
            for _ in 0..<200 { await Task.yield() }
            #expect(!store.undoSnapshot.undoEntries.contains { $0.area == KeelStore.draftNotes })
            #expect(store.activeOrderDraft != draft && store.parkedOrderDraftsByKey[msft.id] != draft)
        }
    }

    @Test("A new order after a discard in Portfolio does not say in its window that a draft was discarded")
    func newOrderSaysNothing() async throws {
        try await withStore { store, _, _ in
            let msft = try stock("MSFT", store)
            await keep(written(msft), in: store)
            #expect(await store.discardOrderDraft(key: "MSFT"))
            #expect(store.openOrderTicket(symbol: "MSFT", side: .buy))
            #expect(store.draftNote(forContractId: msft.id) == nil)
        }
    }

    @Test("Undo and Redo of a discard leave a newer draft of the same stock alone", arguments: [false, true])
    func undoLeavesNewerAlone(isOfRow: Bool) async throws {
        try await withStore { store, _, _ in
            let msft = try stock("MSFT", store), newer = written(msft, quantity: 40)
            await keep(written(msft), in: store)
            if isOfRow { #expect(await store.discardOrderDraft(key: msft.id)) } else { await store.discardOrderDraft(contractId: msft.id) }
            await keep(newer, in: store)
            #expect(await store.dispatchCommand(.undo))
            #expect(store.parkedOrderDraftsByKey == [msft.id: newer])
            #expect(await store.dispatchCommand(.redo))
            #expect(store.parkedOrderDraftsByKey == [msft.id: newer])
        }
    }
}

extension UndoStack {
    fileprivate func stand(_ holds: DispatchSemaphore, until goes: DispatchSemaphore) {
        holds.signal()
        goes.wait()
    }
}
