import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A212: whatever opens the order window decides side, symbol and contract; a kept draft never changes them. A window that closes as it was
/// opened leaves everything as it stood before.
@Suite("A212: the order window opens as clicked (core)", .serialized, .timeLimit(.minutes(3)))
@MainActor
struct WindowOpensAsClickedA212CoreTests {
    /// Every call that opens the order window on an order, named after the places in the app that make it.
    enum Way: String, CaseIterable, Sendable {
        case bookAsk, bookBid
        /// The menus of a list, of the gallery and of a chart, and the empty Activity.
        case menuBuy, menuSell
        /// B and S, and the menu Trade: on Trade for the symbol, on Portfolio for the option of the selected row.
        case keyBuy, keySell, keyBuyOption, keySellOption
        case rowAdd, rowReduce, rowAddOption, rowReduceOption
        case previewAdd, previewReduce, previewBuy, previewSell, previewBuyOption, previewSellOption
        case fillBuyAgain, fillSellAgain
        case chainBuyShares, chainSellShares, chainBuyContract, chainSellContract
        case addStop, stopThatWasRejected, placeAgain

        var side: OrderSide {
            switch self {
            case .bookAsk, .menuBuy, .keyBuy, .keyBuyOption, .rowAdd, .rowAddOption, .previewAdd, .previewBuy, .previewBuyOption, .fillBuyAgain,
                 .chainBuyShares, .chainBuyContract, .placeAgain: .buy
            default: .sell
            }
        }

        var isOption: Bool {
            switch self {
            case .keyBuyOption, .keySellOption, .rowAddOption, .rowReduceOption, .previewBuyOption, .previewSellOption, .chainBuyContract,
                 .chainSellContract: true
            default: false
            }
        }

        /// These bring an order of their own; the draft they replace comes back by Undo.
        var bringsItsOwnOrder: Bool {
            switch self {
            case .fillBuyAgain, .fillSellAgain, .addStop, .stopThatWasRejected, .placeAgain: true
            default: false
            }
        }

        @MainActor
        func open(_ stock: Contract, _ option: Contract, in store: KeelStore) async throws {
            let held = try #require(store.effectivePositions.first { $0.contract.id == option.id })
            switch self {
            case .bookAsk: #expect(store.clickOrderBookLevel(side: .ask, price: 184.41, symbol: stock.symbol))
            case .bookBid: #expect(store.clickOrderBookLevel(side: .bid, price: 184.29, symbol: stock.symbol))
            case .menuBuy: #expect(store.openOrderTicket(symbol: stock.symbol, side: .buy))
            case .menuSell: #expect(store.openOrderTicket(symbol: stock.symbol, side: .sell))
            case .keyBuy, .keySell:
                await store.selectSymbol(stock.symbol, page: .trade)
                #expect(await store.dispatchCommand(self == .keyBuy ? .buy : .sell))
            case .keyBuyOption, .keySellOption:
                await store.navigate(to: .portfolio)
                store.setSelection(.position(id: held.id))
                #expect(await store.dispatchCommand(self == .keyBuyOption ? .buy : .sell))
            case .rowAdd: #expect(store.openPortfolioContractOrderTicket(contract: stock, side: .buy, draftHandling: .keepDraft))
            case .rowReduce:
                #expect(store.openPortfolioContractOrderTicket(contract: stock, side: .sell, draftHandling: .keepDraftOrSuggest(quantity: 100)))
            case .rowAddOption: #expect(store.openPortfolioContractOrderTicket(contract: option, side: .buy, draftHandling: .keepDraft))
            case .rowReduceOption:
                #expect(store.openPortfolioContractOrderTicket(contract: option, side: .sell, draftHandling: .keepDraftOrSuggest(quantity: 1)))
            case .previewAdd: #expect(await store.executePeekCommand(.addToPosition(symbol: stock.symbol, side: .buy)))
            case .previewReduce: #expect(await store.executePeekCommand(.reducePosition(symbol: stock.symbol, side: .sell, quantity: 100)))
            case .previewBuy: #expect(await store.executePeekCommand(.buySymbol(symbol: stock.symbol, optionContract: nil)))
            case .previewSell: #expect(await store.executePeekCommand(.sellSymbol(symbol: stock.symbol, optionContract: nil)))
            case .previewBuyOption: #expect(await store.executePeekCommand(.buySymbol(symbol: stock.symbol, optionContract: option)))
            case .previewSellOption: #expect(await store.executePeekCommand(.sellSymbol(symbol: stock.symbol, optionContract: option)))
            case .fillBuyAgain, .fillSellAgain:
                #expect(await store.executePeekCommand(
                    .buyOrSellFillAgain(symbol: stock.symbol, side: self == .fillBuyAgain ? .buy : .sell, quantity: 40, optionContract: nil)
                ))
            case .chainBuyShares: _ = await store.perform(.openTicket(stock, side: .buy))
            case .chainSellShares: _ = await store.perform(.openTicket(stock, side: .sell))
            case .chainBuyContract: _ = await store.perform(.openTicket(option, side: .buy))
            case .chainSellContract: _ = await store.perform(.openTicket(option, side: .sell))
            case .addStop:
                #expect(await store.executePeekCommand(.addProtectiveStop(symbol: stock.symbol, side: .sell, quantity: 600, stopPrice: 170)))
            case .stopThatWasRejected:
                #expect(store.openReplacementStopTicket(symbol: stock.symbol))
            case .placeAgain:
                let order = try Order(
                    id: "cancelled-1", orderId: 901, accountId: try #require(store.shownAccount), contract: stock, side: .buy, orderType: "LMT",
                    totalQuantity: 30, limitPrice: 181, status: .cancelled
                )
                #expect(await store.openOrderTicket(correcting: order))
            }
        }
    }

    private func withStore(
        language: AppLanguageChoice = .english, _ body: @MainActor (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, initialSettings: KeelSettings(language: language))
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        // The stop that works for the shares would be changed instead of a new one written.
        for order in store.liveOpenOrders where order.contract.symbol == "NVDA" { try await broker.cancelOrder(id: order.id, in: order.accountId) }
        await store.flushBrokerEvents()
        do { try await body(store, broker, clock) } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    private func stock(_ symbol: String, _ store: KeelStore) throws -> Contract { try #require(store.equityOrIndexContract(forSymbol: symbol)) }

    /// An option of NVDA that is held.
    private func heldOption(_ store: KeelStore, _ broker: SimulatedBroker) async throws -> Contract {
        let option = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
        _ = try await broker.placeOrder(BrokerOrderRequest(contract: option, side: .buy, orderType: "MKT", quantity: 3))
        for _ in 0..<4 { await store.stepSimulatedTick(count: 1) }
        await store.flushBrokerEvents()
        return try #require(store.effectivePositions.first { $0.contract.kind == .option && $0.contract.symbol == "NVDA" && $0.contract.option?.strike == 185 }).contract
    }

    private func written(_ contract: Contract, _ side: OrderSide, quantity: Int, limit: Double) -> OrderDraft {
        let isOption = contract.kind == .option, isBuying = side == .buy
        return OrderDraft(
            contract: contract, side: side, orderType: "LMT", quantity: quantity, limitPrice: limit, hasBracket: !isOption,
            bracketStopPrice: isOption ? nil : isBuying ? limit - 10 : limit + 10, bracketTargetPrice: isOption ? nil : isBuying ? limit + 25 : limit - 25,
            tif: .gtc, isTouched: true
        )
    }

    private func keep(_ draft: OrderDraft, in store: KeelStore) async {
        #expect(await store.openOrderTicket(draft: draft, reviews: false))
        await store.closeOrderWindow()
        #expect(store.activeOrderDraft == nil && store.parkedOrderDraftsByKey[draft.contract.id] == draft)
    }

    // MARK: - Every Way

    @Test("Side, symbol and contract are the ones that were clicked, whatever drafts are kept", arguments: Way.allCases)
    func everyWay(_ way: Way) async throws {
        try await withStore { store, broker, _ in
            let nvda = try stock("NVDA", store), aapl = try stock("AAPL", store)
            let option = try await heldOption(store, broker)
            let put = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .put)
            let clicked = way.isOption ? option : nvda
            let other: OrderSide = way.side == .buy ? .sell : .buy
            let drafts = [
                written(nvda, other, quantity: 250, limit: 180.25), written(option, other, quantity: 2, limit: 4.1),
                written(put, other, quantity: 4, limit: 3.2), written(aapl, other, quantity: 70, limit: 220)
            ]
            for draft in drafts { await keep(draft, in: store) }
            let kept = store.parkedOrderDraftsByKey
            let own = try #require(kept[clicked.id])

            let orders = await broker.openOrders().map(\.id)
            try await way.open(nvda, option, in: store)
            let shown = try #require(store.activeOrderDraft, "\(way)")
            #expect(shown.contract.id == clicked.id && shown.side == way.side, "\(way): \(shown.side) \(shown.contract.id)")
            #expect(store.overlays.sheet?.id == KeelStore.orderWindowSheetId)
            // The drafts of other contracts stay as they were.
            #expect(store.parkedOrderDraftsByKey == kept.filter { $0.key != clicked.id }, "\(way)")
            let ticket = try #require(store.orderTicket())
            if way.bringsItsOwnOrder {
                #expect(shown.quantity != own.quantity, "\(way)")
            } else {
                #expect(shown.quantity == own.quantity && shown.tif == .gtc && shown.orderType == "LMT", "\(way)")
                if !way.isOption {
                    // Stop and target of the other side are marked, and hold the review back.
                    #expect(ticket.bracket.fields.first { $0.id == .bracketStop }?.error == "The stop is on the wrong side of the entry.", "\(way)")
                    #expect(ticket.bracket.fields.first { $0.id == .bracketTarget }?.error == "The target is on the wrong side of the entry.", "\(way)")
                    #expect(ticket.footer.reviewDisabledReason != nil, "\(way)")
                }
            }

            // Closed as it was opened: nothing has happened.
            for _ in 0..<50 { await Task.yield() }
            await store.closeOrderWindow()
            if way.bringsItsOwnOrder {
                #expect(store.parkedOrderDraftsByKey == kept.filter { $0.key != clicked.id }, "\(way): an order that Keel filled in is no draft")
                #expect(await store.performUndo())
            }
            #expect(store.parkedOrderDraftsByKey == kept, "\(way)")

            // Changed by hand, it is the draft now.
            try await way.open(nvda, option, in: store)
            var changed = try #require(store.orderTicket())
            changed.type("7", in: .size)
            let isTaken = changed.commit(.size)
            #expect(isTaken)
            store.updateOrderDraft(changed.draft)
            await store.closeOrderWindow()
            let mine = try #require(store.parkedOrderDraftsByKey[clicked.id], "\(way)")
            #expect(mine.side == way.side && mine.quantity == 7, "\(way)")
            #expect(await broker.openOrders().map(\.id) == orders, "Opening and closing windows sends nothing.")
            #expect(store.parkedOrderDraftsByKey.count == kept.count)
        }
    }

    @Test("Without a draft the window opens on the clicked side, and closed as it was opened it leaves none", arguments: Way.allCases)
    func withoutADraft(_ way: Way) async throws {
        try await withStore { store, broker, _ in
            let nvda = try stock("NVDA", store)
            let option = try await heldOption(store, broker)
            try await way.open(nvda, option, in: store)
            #expect(store.activeOrderDraft?.side == way.side && store.activeOrderDraft?.contract.id == (way.isOption ? option : nvda).id, "\(way)")
            // The market moves meanwhile: that is no change of the person.
            await store.stepSimulatedTick(count: 3)
            await store.flushBrokerEvents()
            #expect(store.unsentOrderDraftCount == 0, "\(way)")
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey.isEmpty && store.unsentOrderDraftCount == 0, "\(way)")
        }
    }

    // MARK: - The Order Book

    @Test("An ask, closed, then a bid: a buy, then a sell; and the other way round")
    func askThenBid() async throws {
        try await withStore { store, _, _ in
            for (first, second) in [(TradeOrderBookRowViewModel.Side.ask, TradeOrderBookRowViewModel.Side.bid), (.bid, .ask)] {
                #expect(store.clickOrderBookLevel(side: first, price: 184.40, symbol: "NVDA"))
                #expect(store.activeOrderDraft?.side == (first == .ask ? .buy : .sell) && store.activeOrderDraft?.limitPrice == 184.40)
                await store.closeOrderWindow()
                #expect(store.parkedOrderDraftsByKey.isEmpty)
                #expect(store.clickOrderBookLevel(side: second, price: 184.30, symbol: "NVDA"))
                #expect(store.activeOrderDraft?.side == (second == .ask ? .buy : .sell) && store.activeOrderDraft?.limitPrice == 184.30)
                await store.closeOrderWindow()
            }
        }
    }

    @Test("A bid on a kept buy of more than is held: the window and the review say that it opens a short position")
    func shortPosition() async throws {
        try await withStore { store, _, clock in
            let nvda = try stock("NVDA", store)
            let held = try #require(store.effectivePositions.first { $0.contract.id == nvda.id }).quantity.wholeShares
            await keep(OrderDraft(contract: nvda, side: .buy, orderType: "LMT", quantity: held + 50, limitPrice: 180, tif: .gtc, isTouched: true), in: store)
            #expect(store.clickOrderBookLevel(side: .bid, price: 184.30, symbol: "NVDA"))
            let ticket = try #require(store.orderTicket())
            #expect(ticket.draft.side == .sell && ticket.draft.quantity == held + 50)
            #expect(ticket.footer.notices.contains { $0.text.contains("50 shares would open a short position") }, "\(ticket.footer.notices)")
            #expect(store.openOrderReview())
            let review = try #require(store.openedReview()).review
            let words = review.warnings.map(\.text)
            #expect(words.contains { $0.contains("more than you hold") && $0.contains("short sale") }, "\(words)")
        }
    }

    // MARK: - Prices of the Other Side

    /// What a turned draft may not carry over without a word, with the prices of a buy at a market near 184.
    enum Priced: String, CaseIterable, Sendable {
        case stop, stopLimit, touched, limitTouched, trailing, bracketStopOnly, bracketTargetOnly, bracket

        func draft(_ contract: Contract, _ side: OrderSide) -> OrderDraft {
            let isBuying = side == .buy
            var draft = OrderDraft(contract: contract, side: side, orderType: "LMT", quantity: 40, limitPrice: isBuying ? 181 : 188, tif: .gtc, isTouched: true)
            switch self {
            case .stop: (draft.orderType, draft.limitPrice, draft.stopPrice) = ("STP", nil, isBuying ? 195 : 173)
            case .stopLimit: (draft.orderType, draft.limitPrice, draft.stopPrice) = ("STP LMT", isBuying ? 196 : 172, isBuying ? 195 : 173)
            case .touched: (draft.orderType, draft.limitPrice, draft.triggerPrice) = ("MIT", nil, isBuying ? 173 : 195)
            case .limitTouched: (draft.orderType, draft.limitPrice, draft.triggerPrice) = ("LIT", isBuying ? 173 : 195, isBuying ? 173 : 195)
            case .trailing:
                (draft.orderType, draft.limitPrice, draft.trailing, draft.initialStop) = ("TRAIL", nil, .amount(5), isBuying ? 195 : 173)
            case .bracketStopOnly: (draft.hasBracket, draft.bracketStopPrice) = (true, isBuying ? 171 : 198)
            case .bracketTargetOnly: (draft.hasBracket, draft.bracketTargetPrice) = (true, isBuying ? 205 : 165)
            case .bracket: (draft.hasBracket, draft.bracketStopPrice, draft.bracketTargetPrice) = (true, isBuying ? 171 : 198, isBuying ? 205 : 165)
            }
            return draft
        }
    }

    @Test("The buttons, the keys in the window and the book: a price of the other side is said and never passes in silence", arguments: Priced.allCases, [OrderSide.buy, .sell])
    func pricesOfTheOtherSide(_ priced: Priced, _ was: OrderSide) async throws {
        try await withStore { store, _, _ in
            let nvda = try stock("NVDA", store)
            let side: OrderSide = was == .buy ? .sell : .buy
            let draft = priced.draft(nvda, was)
            await keep(draft, in: store)
            #expect(await store.openOrderTicket(for: nvda, side: was))
            let before = try #require(store.orderTicket()).footer
            #expect(before.reviewDisabledReason == nil, "\(priced): the draft was right before: \(before.reviewDisabledReason ?? "")")

            // The key in the open window.
            #expect(await store.dispatchCommand(side == .buy ? .buy : .sell))
            let byKey = try #require(store.activeOrderDraft)
            await store.discardOrderDraft(contractId: nvda.id)
            // The button that opens it.
            await keep(draft, in: store)
            #expect(store.openOrderTicket(symbol: "NVDA", side: side))
            #expect(store.activeOrderDraft == byKey, "\(priced): the button does what the key does")

            let after = try #require(store.orderTicket())
            let said = after.footer.reviewDisabledReason.map { [$0] } ?? []
            let told = after.footer.notices.map(\.text).filter { text in !before.notices.contains { $0.text == text } }
            // A trigger that is reached already is no price IBKR refuses: the window says what comes of it. All others hold the review back.
            if priced == .touched || priced == .limitTouched {
                #expect(told.contains { $0.contains("is already reached (last ") }, "\(priced) \(was): \(told)")
            } else {
                #expect(!said.isEmpty, "\(priced) \(was): \(told)")
            }
        }
    }
}
