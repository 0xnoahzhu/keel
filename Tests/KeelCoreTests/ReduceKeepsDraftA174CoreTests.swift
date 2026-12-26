import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A174: "Reduce... Keeps the Draft of a Stock" — core behavior tests.
@Suite("A174: reduce keeps the draft of a stock (core)")
@MainActor
struct ReduceKeepsDraftA174CoreTests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func withStore(
        language: AppLanguageChoice = .english,
        sizeMode: OrderSizeMode = .shares,
        held: [String: Decimal] = [:],
        _ body: @MainActor (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock, heldQuantities: held)
        var settings = KeelSettings(language: language)
        settings.defaultQuantityMode = sizeMode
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

    private func expectedKeptTitle(for contract: Contract, in store: KeelStore) -> String {
        let label = store.tradingPhrases.contractLabel(contract)
        switch store.localizer.language {
        case .english:
            return "Draft kept: \(label)"
        case .simplifiedChinese:
            // Draft kept: %@
            return "\u{8349}\u{7A3F}\u{5DF2}\u{4FDD}\u{7559}\u{FF1A}\(label)"
        }
    }

    private func expectedKeptText(in store: KeelStore) -> String {
        switch store.localizer.language {
        case .english:
            return "Open its order window to continue"
        case .simplifiedChinese:
            // Open its order window to continue
            return "\u{6253}\u{5F00}\u{5B83}\u{7684}\u{4E0B}\u{5355}\u{7A97}\u{53E3}\u{5373}\u{53EF}\u{7EE7}\u{7EED}"
        }
    }

    private func makeEditedStockDraft(
        symbol: String,
        side: OrderSide,
        quantity: String,
        limit: String,
        stop: String,
        target: String,
        tif: TimeInForce = .gtc,
        in store: KeelStore
    ) throws -> OrderDraft {
        #expect(store.openOrderTicket(symbol: symbol, side: side))
        var ticket = try #require(store.orderTicket())
        if ticket.draft.sizeMode != .shares {
            ticket.chooseSizeMode(.shares)
        }
        ticket.type(quantity, in: .size)
        #expect(ticket.commit(.size) == true)
        ticket.type(limit, in: .limitPrice)
        #expect(ticket.commit(.limitPrice) == true)
        ticket.setBracket(true)
        ticket.type(stop, in: .bracketStop)
        #expect(ticket.commit(.bracketStop) == true)
        ticket.type(target, in: .bracketTarget)
        #expect(ticket.commit(.bracketTarget) == true)
        ticket.chooseTimeInForce(tif)
        store.updateOrderDraft(ticket.draft)
        return try #require(store.activeOrderDraft)
    }

    // MARK: - Fault 1: Open stock draft must stay whole and only turn its side

    @Test("A174-F1: open stock draft stays whole on Reduce (long & short, EN & ZH), wrong-side bracket blocks Review", arguments: languages)
    func openStockDraftKeptOnReduce(_ language: AppLanguageChoice) async throws {
        try await withStore(language: language, held: ["AMD": -200]) { store, _, _ in
            // 1. Long NVDA (600 shares): Buy 250 @ 180.50 GTC, Stop 175.00, Target 195.00 left OPEN.
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let opened = try makeEditedStockDraft(
                symbol: "NVDA", side: .buy, quantity: "250",
                limit: "180.50", stop: "175.00", target: "195.00", tif: .gtc, in: store
            )
            #expect(opened.side == .buy && opened.quantity == 250 && store.parkedOrderDraftsByKey[nvda.id] == nil)

            // Invoke Reduce via preview command while the draft is still OPEN.
            #expect(await store.executePeekCommand(.reducePosition(symbol: "NVDA", side: .sell, quantity: 100)))
            let turned = try #require(store.activeOrderDraft)
            #expect(turned.side == .sell)
            #expect(turned.quantity == 250)
            #expect(turned.orderType == "LMT")
            #expect(turned.limitPrice == 180.50)
            #expect(turned.hasBracket == true)
            #expect(turned.bracketStopPrice == 175.00)
            #expect(turned.bracketTargetPrice == 195.00)
            #expect(turned.tif == .gtc)
            #expect(store.isActiveOrderDraftTouched == true)

            let ticket = try #require(store.orderTicket())
            let stopField = try #require(ticket.bracket.fields.first { $0.id == .bracketStop })
            let targetField = try #require(ticket.bracket.fields.first { $0.id == .bracketTarget })
            #expect(stopField.error == store.localizer.string("ticket.fact.stopWrongSide"))
            #expect(targetField.error == store.localizer.string("ticket.fact.targetWrongSide"))
            #expect(ticket.footer.reviewDisabledReason?.contains(store.localizer.string("ticket.fact.stopWrongSide")) == true)

            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[nvda.id]?.side == .sell)
            #expect(store.parkedOrderDraftsByKey[nvda.id]?.quantity == 250)
            let notice = try #require(store.toldNotices.last)
            #expect(notice.title == expectedKeptTitle(for: nvda, in: store))
            #expect(notice.text == expectedKeptText(in: store))

            // 2. Short AMD (-200 shares): Sell 250 @ 145.00 GTC, Stop 152.00, Target 130.00 left OPEN.
            let amd = try #require(store.equityOrIndexContract(forSymbol: "AMD"))
            _ = try makeEditedStockDraft(
                symbol: "AMD", side: .sell, quantity: "250",
                limit: "145.00", stop: "152.00", target: "130.00", tif: .gtc, in: store
            )
            #expect(store.parkedOrderDraftsByKey[amd.id] == nil)

            #expect(await store.executePeekCommand(.reducePosition(symbol: "AMD", side: .buy, quantity: 100)))
            let turnedShort = try #require(store.activeOrderDraft)
            #expect(turnedShort.side == .buy)
            #expect(turnedShort.quantity == 250)
            #expect(turnedShort.orderType == "LMT")
            #expect(turnedShort.limitPrice == 145.00)
            #expect(turnedShort.hasBracket == true)
            #expect(turnedShort.bracketStopPrice == 152.00)
            #expect(turnedShort.bracketTargetPrice == 130.00)
            #expect(turnedShort.tif == .gtc)

            let shortTicket = try #require(store.orderTicket())
            #expect(shortTicket.bracket.fields.first { $0.id == .bracketStop }?.error == store.localizer.string("ticket.fact.stopWrongSide"))
            #expect(shortTicket.bracket.fields.first { $0.id == .bracketTarget }?.error == store.localizer.string("ticket.fact.targetWrongSide"))
            #expect(shortTicket.footer.reviewDisabledReason != nil)
        }
    }

    // MARK: - Fault 2: Reduce without a draft on < 100 shares stays untouched

    @Test("A174-F2: Reduce without a draft on 40 shares (long META, short AMD) stays untouched and leaves no draft on close", arguments: languages)
    func reduceWithoutDraftUnder100SharesIsUntouched(_ language: AppLanguageChoice) async throws {
        try await withStore(language: language, held: ["AMD": -40]) { store, _, _ in
            let meta = try #require(store.equityOrIndexContract(forSymbol: "META"))
            let amd = try #require(store.equityOrIndexContract(forSymbol: "AMD"))

            // Long META (40 shares) -> Reduce suggests Sell 40 shares, untouched.
            #expect(await store.executePeekCommand(.reducePosition(symbol: "META", side: .sell, quantity: 40)))
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.activeOrderDraft?.sizeMode == .shares)
            #expect(store.activeOrderDraft?.quantity == 40)
            #expect(store.activeOrderDraft?.isTouched == false)
            #expect(store.isActiveOrderDraftTouched == false)
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[meta.id] == nil, "Untouched 40-share Reduce must leave no draft")
            #expect(store.toldNotices.isEmpty, "Untouched 40-share Reduce must say nothing on close")

            // Short AMD (-40 shares) -> Reduce suggests Buy 40 shares, untouched.
            #expect(await store.executePeekCommand(.reducePosition(symbol: "AMD", side: .buy, quantity: 40)))
            #expect(store.activeOrderDraft?.side == .buy)
            #expect(store.activeOrderDraft?.sizeMode == .shares)
            #expect(store.activeOrderDraft?.quantity == 40)
            #expect(store.activeOrderDraft?.isTouched == false)
            #expect(store.isActiveOrderDraftTouched == false)
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[amd.id] == nil, "Untouched short 40-share Reduce must leave no draft")
            #expect(store.toldNotices.isEmpty, "Untouched short 40-share Reduce must say nothing on close")
        }
    }

    // MARK: - Fault 3: Reduce without a draft keeps suggested 100 shares even when Settings uses $ or Risk $

    @Test("A174-F3: Reduce without a draft uses suggested shares even when Settings defaults to $ or Risk $", arguments: [OrderSizeMode.dollars, .riskDollars])
    func reduceWithoutDraftKeepsSuggestedSharesOverSettingsSizeMode(_ sizeMode: OrderSizeMode) async throws {
        try await withStore(sizeMode: sizeMode, held: ["AMD": -200]) { store, _, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let amd = try #require(store.equityOrIndexContract(forSymbol: "AMD"))

            // Long NVDA (600 shares) -> suggested 100 shares in .shares mode, untouched.
            #expect(await store.executePeekCommand(.reducePosition(symbol: "NVDA", side: .sell, quantity: 100)))
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.activeOrderDraft?.sizeMode == .shares)
            #expect(store.activeOrderDraft?.quantity == 100)
            #expect(store.activeOrderDraft?.isTouched == false)
            #expect(store.isActiveOrderDraftTouched == false)
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[nvda.id] == nil)
            #expect(store.toldNotices.isEmpty)

            // Short AMD (-200 shares) -> suggested 100 shares in .shares mode, untouched.
            #expect(await store.executePeekCommand(.reducePosition(symbol: "AMD", side: .buy, quantity: 100)))
            #expect(store.activeOrderDraft?.side == .buy)
            #expect(store.activeOrderDraft?.sizeMode == .shares)
            #expect(store.activeOrderDraft?.quantity == 100)
            #expect(store.activeOrderDraft?.isTouched == false)
            #expect(store.isActiveOrderDraftTouched == false)
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[amd.id] == nil)
            #expect(store.toldNotices.isEmpty)
        }
    }

    // MARK: - Fault 4: Buy Again / Sell Again in fill preview must replace a kept or open draft

    @Test("A174-F4: Buy Again and Sell Again in fill preview replace a parked or open stock draft with the fill quantity")
    func buyAndSellAgainReplaceExistingStockDraft() async throws {
        try await withStore(sizeMode: .dollars) { store, _, _ in
            let aapl = try #require(store.equityOrIndexContract(forSymbol: "AAPL"))
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))

            // 1. Parked AAPL draft (Buy 250 @ 210.00 GTC) replaced by Sell Again 50 (canonical fill f1).
            _ = try makeEditedStockDraft(
                symbol: "AAPL", side: .buy, quantity: "250",
                limit: "210.00", stop: "205.00", target: "225.00", tif: .gtc, in: store
            )
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[aapl.id]?.quantity == 250)

            #expect(await store.executePeekCommand(.buyOrSellFillAgain(symbol: "AAPL", side: .sell, quantity: 50, optionContract: nil)))
            let aaplAgain = try #require(store.activeOrderDraft)
            #expect(aaplAgain.side == .sell)
            #expect(aaplAgain.sizeMode == .shares)
            #expect(aaplAgain.quantity == 50)
            #expect(aaplAgain.orderType == "LMT")
            #expect(aaplAgain.hasBracket == false)
            #expect(store.isActiveOrderDraftTouched == true)
            await Task.yield()
            #expect(await store.performUndo())
            #expect(store.activeOrderDraft?.quantity == 250)
            #expect(store.activeOrderDraft?.limitPrice == 210.00)
            await store.closeOrderWindow()

            // 2. Parked NVDA draft (Buy 250 @ 180.50 GTC) replaced by Buy Again 100 (canonical fill f2 — quantity == 100!).
            _ = try makeEditedStockDraft(
                symbol: "NVDA", side: .buy, quantity: "250",
                limit: "180.50", stop: "175.00", target: "195.00", tif: .gtc, in: store
            )
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[nvda.id]?.quantity == 250)

            #expect(await store.executePeekCommand(.buyOrSellFillAgain(symbol: "NVDA", side: .buy, quantity: 100, optionContract: nil)))
            let nvdaAgain = try #require(store.activeOrderDraft)
            #expect(nvdaAgain.side == .buy)
            #expect(nvdaAgain.sizeMode == .shares)
            #expect(nvdaAgain.quantity == 100)
            #expect(nvdaAgain.hasBracket == false)
            #expect(store.isActiveOrderDraftTouched == true)
            await Task.yield()
            #expect(await store.performUndo())
            #expect(store.activeOrderDraft?.quantity == 250)
            #expect(store.activeOrderDraft?.limitPrice == 180.50)

            // 3. Open NVDA draft (Buy 250) replaced by Buy Again 100; Undo brings open draft back.
            #expect(await store.executePeekCommand(.buyOrSellFillAgain(symbol: "NVDA", side: .buy, quantity: 100, optionContract: nil)))
            #expect(store.activeOrderDraft?.quantity == 100)
            #expect(store.activeOrderDraft?.sizeMode == .shares)
            #expect(store.activeOrderDraft?.hasBracket == false)
            await Task.yield()
            #expect(await store.performUndo())
            #expect(store.activeOrderDraft?.quantity == 250)
        }
    }

    @Test("A174-explicit-intent: caller intent controls both stock and option branches without guessing from 100, 1, or LMT")
    func explicitDraftHandlingIntentForStocksAndOptions() async throws {
        try await withStore(sizeMode: .riskDollars) { store, _, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let option = CanonicalMarket.heldTSLAPutContract

            // 1. Non-Limit stock draft (Stop Limit, 150 shares, Stop 186.00, Limit 186.50, GTC) stays whole on Reduce.
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.chooseSizeMode(.shares)
            ticket.chooseType(.stopLimit)
            ticket.type("150", in: .size)
            #expect(ticket.commit(.size) == true)
            ticket.type("186.00", in: .stopPrice)
            #expect(ticket.commit(.stopPrice) == true)
            ticket.type("186.50", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true)
            ticket.chooseTimeInForce(.gtc)
            store.updateOrderDraft(ticket.draft)
            await store.closeOrderWindow()

            #expect(store.openPortfolioContractOrderTicket(
                contract: nvda,
                side: .sell,
                draftHandling: .keepDraftOrSuggest(quantity: 100)
            ))
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.activeOrderDraft?.orderType == "STP LMT")
            #expect(store.activeOrderDraft?.quantity == 150)
            #expect(store.activeOrderDraft?.stopPrice == 186.00)
            #expect(store.activeOrderDraft?.limitPrice == 186.50)
            #expect(store.activeOrderDraft?.tif == .gtc)
            await store.closeOrderWindow()

            // 2. Option branch: .replaceWithOrder with quantity 1 & LMT still replaces a parked 7-contract option draft (no guessing!).
            #expect(store.openPortfolioContractOrderTicket(contract: option, side: .sell, draftHandling: .keepDraft))
            var optTicket = try #require(store.orderTicket())
            optTicket.type("7", in: .size)
            #expect(optTicket.commit(.size) == true)
            optTicket.type("12.35", in: .limitPrice)
            #expect(optTicket.commit(.limitPrice) == true)
            optTicket.chooseTimeInForce(.gtc)
            store.updateOrderDraft(optTicket.draft)
            await store.closeOrderWindow()

            // Reduce (.keepDraftOrSuggest) keeps 7 @ 12.35 GTC and turns side to .buy.
            #expect(store.openPortfolioContractOrderTicket(
                contract: option,
                side: .buy,
                draftHandling: .keepDraftOrSuggest(quantity: 1)
            ))
            #expect(store.activeOrderDraft?.side == .buy)
            #expect(store.activeOrderDraft?.quantity == 7)
            #expect(store.activeOrderDraft?.limitPrice == 12.35)
            #expect(store.activeOrderDraft?.tif == .gtc)

            // Explicit .replaceWithOrder with LMT & quantity 1 replaces the open 7-contract option draft; Undo restores 7.
            #expect(store.openPortfolioContractOrderTicket(
                contract: option,
                side: .sell,
                orderType: "LMT",
                quantity: 1,
                draftHandling: .replaceWithOrder
            ))
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.activeOrderDraft?.quantity == 1)
            #expect(store.isActiveOrderDraftTouched == true)
            await Task.yield()
            #expect(await store.performUndo())
            #expect(store.activeOrderDraft?.quantity == 7)
            #expect(store.activeOrderDraft?.limitPrice == 12.35)
        }
    }

    // MARK: - Already right (proven on old code too): parked Reduce, explicit commands, and openCustomPeekOrderDraft

    @Test("A174-proven: parked stock draft kept by preview Reduce; Close, Add Stop, Place Again, and refused stop replace draft")
    func parkedReduceAndExplicitCommands() async throws {
        try await withStore { store, _, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let aapl = try #require(store.equityOrIndexContract(forSymbol: "AAPL"))

            // 1. Parked NVDA draft kept whole by preview Reduce (turns only side).
            _ = try makeEditedStockDraft(
                symbol: "NVDA", side: .buy, quantity: "250",
                limit: "180.50", stop: "175.00", target: "195.00", tif: .gtc, in: store
            )
            await store.closeOrderWindow()
            #expect(await store.executePeekCommand(.reducePosition(symbol: "NVDA", side: .sell, quantity: 100)))
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.activeOrderDraft?.quantity == 250)
            #expect(store.activeOrderDraft?.limitPrice == 180.50)
            #expect(store.activeOrderDraft?.bracketStopPrice == 175.00)
            #expect(store.activeOrderDraft?.bracketTargetPrice == 195.00)
            #expect(store.activeOrderDraft?.tif == .gtc)
            #expect(store.orderTicket()?.footer.reviewDisabledReason != nil)
            await store.closeOrderWindow()

            // 2. Close... reviews full 600 shares, not the 250-share draft.
            #expect(await store.openClosingReview(contractId: nvda.id))
            #expect(store.openedReview()?.review.ticket?.draft.quantity == 600)
            #expect(store.openedReview()?.review.ticket?.draft.side == .sell)
            store.cancelReview()

            // 3. Add Stop... on AAPL (300 shares, no working stop) replaces parked 250 draft with STP 300 GTC, and Undo restores 250.
            _ = try makeEditedStockDraft(
                symbol: "AAPL", side: .buy, quantity: "250",
                limit: "210.00", stop: "205.00", target: "225.00", tif: .gtc, in: store
            )
            await store.closeOrderWindow()
            let aaplPos = try #require(store.effectivePositions.first { $0.contract.id == aapl.id })
            #expect(await store.openProtectiveStopTicket(of: aaplPos))
            #expect(store.activeOrderDraft?.orderType == "STP")
            #expect(store.activeOrderDraft?.quantity == 300)
            #expect(store.activeOrderDraft?.tif == .gtc)
            #expect(await store.performUndo())
            #expect(store.activeOrderDraft?.quantity == 250)
            #expect(store.activeOrderDraft?.limitPrice == 210.00)
            await store.closeOrderWindow()

            // 4. Place Again... on cancelled NVDA order replaces parked 250 draft with cancelled order's fields, and Undo restores 250.
            let cancelledNVDA = try #require(
                store.effectiveCompletedOrders.first { $0.outcome == .cancelled && $0.order.contract.symbol == "NVDA" }?.order
            )
            #expect(await store.openOrderTicket(correcting: cancelledNVDA))
            #expect(store.activeOrderDraft?.quantity == cancelledNVDA.totalQuantity.wholeShares)
            #expect(store.activeOrderDraft?.limitPrice == cancelledNVDA.limitPrice)
            #expect(await store.performUndo())
            #expect(store.activeOrderDraft?.quantity == 250)
            await store.closeOrderWindow()

            // 5. Refused stop replaces parked AAPL draft with refused stop's quantity, and Undo restores 250.
            let rejected = try #require(RejectedStop(notificationTitle: "Order rejected \u{00B7} Sell 75 AAPL stop 208.00"))
            #expect(store.openReplacementStopTicket(symbol: "AAPL", rejected: rejected))
            #expect(store.activeOrderDraft?.orderType == "STP")
            #expect(store.activeOrderDraft?.quantity == 75)
            await Task.yield()
            #expect(await store.performUndo())
            #expect(store.activeOrderDraft?.quantity == 250)
            await store.closeOrderWindow()

            // 6. openCustomPeekOrderDraft (preview Add Stop without a position on AMZN) replaces a parked AMZN draft
            //    with the stop order's quantity and records an undo step that restores the replaced draft (fixed in A181).
            let amzn = try #require(store.equityOrIndexContract(forSymbol: "AMZN"))
            #expect(!store.effectivePositions.contains { $0.contract.symbol == "AMZN" && $0.contract.kind != .option })
            _ = try makeEditedStockDraft(
                symbol: "AMZN", side: .buy, quantity: "250",
                limit: "215.00", stop: "210.00", target: "230.00", tif: .gtc, in: store
            )
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[amzn.id]?.quantity == 250)
            let undoCountBefore = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00)))
            #expect(store.activeOrderDraft?.orderType == "STP")
            #expect(store.activeOrderDraft?.quantity == 80)
            #expect(store.activeOrderDraft?.stopPrice == 212.00)
            #expect(store.parkedOrderDraftsByKey[amzn.id] == nil)
            // A181: openCustomPeekOrderDraft now records the discarded draft so Undo restores it.
            #expect(store.undoSnapshot.undoEntries.count == undoCountBefore + 1)
            #expect(await store.performUndo())
            #expect(store.activeOrderDraft?.quantity == 250)
            #expect(store.activeOrderDraft?.limitPrice == 215.00)
        }
    }
}
