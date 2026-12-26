import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A169: "Where the Draft Is" — core behaviour tests.
@Suite("A169: where the draft is (core)")
@MainActor
struct WhereTheDraftIsA169CoreTests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func withStore(
        language: AppLanguageChoice = .english,
        _ body: @MainActor (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            broker: broker,
            initialSettings: KeelSettings(language: language)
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

    @Test("A169: closing an unanswered draft does not park it and says nothing about keeping it")
    func unansweredDraftSaysNothingOnClose() async throws {
        try await withStore { store, _, clock in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("7", in: .size)
            #expect(ticket.commit(.size) == true)
            store.updateOrderDraft(ticket.draft)
            let draft = try #require(store.activeOrderDraft)
            store.trading.unanswered["unanswered-1"] = UnansweredOrder(
                draft: draft,
                sentence: "Buy 7 NVDA",
                order: nil,
                sentAt: clock.now
            )

            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[nvda.id] == nil, "Unanswered draft must not be parked")
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes) == nil, "No draft-kept note when unanswered")
            #expect(store.toldNotices.isEmpty, "No bell notice when draft was not kept: \(store.toldNotices.map(\.spoken))")
        }
    }

    @Test("A169: closeOrderWindow posts two-line kept notice with contractLabel in both languages", arguments: languages)
    func closeOrderWindowTwoLineNotice(_ language: AppLanguageChoice) async throws {
        try await withStore(language: language) { store, _, _ in
            let option = CanonicalMarket.heldTSLAPutContract
            #expect(await store.openOrderTicket(for: option, side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("7", in: .size)
            #expect(ticket.commit(.size) == true)
            store.updateOrderDraft(ticket.draft)

            await store.closeOrderWindow()
            let told = try #require(store.toldNotices.last)
            #expect(told.title == expectedKeptTitle(for: option, in: store))
            #expect(told.text == expectedKeptText(in: store))
            #expect(store.draftNote(forContractId: option.id) == nil, "Kept note is not shown inside the order window")
        }
    }

    @Test("A169: openPortfolioContractOrderTicket restores option draft and turns side without clobbering quantity or price")
    func portfolioOptionDraftPreserved() async throws {
        try await withStore { store, _, _ in
            let option = CanonicalMarket.heldTSLAPutContract
            #expect(store.openPortfolioContractOrderTicket(contract: option, side: .buy, quantity: 1))
            // Untouched fresh option draft from Portfolio must not park or post kept notice.
            #expect(store.isActiveOrderDraftTouched == false)
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[option.id] == nil)
            #expect(store.toldNotices.isEmpty)

            // Edit to 7 contracts @ 12.35 and close.
            #expect(store.openPortfolioContractOrderTicket(contract: option, side: .buy, quantity: 1))
            var ticket = try #require(store.orderTicket())
            ticket.type("7", in: .size)
            #expect(ticket.commit(.size) == true)
            ticket.type("12.35", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true)
            store.updateOrderDraft(ticket.draft)
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[option.id]?.quantity == 7)

            // Reopen with Add (.buy): keeps 7 and 12.35.
            #expect(store.openPortfolioContractOrderTicket(contract: option, side: .buy, quantity: 1))
            #expect(store.activeOrderDraft?.side == .buy)
            #expect(store.activeOrderDraft?.quantity == 7)
            #expect(store.activeOrderDraft?.limitPrice == 12.35)
            await store.closeOrderWindow()

            // Reopen with Reduce (.sell): turns side to .sell, keeps 7 and 12.35.
            #expect(store.openPortfolioContractOrderTicket(contract: option, side: .sell, quantity: 1))
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.activeOrderDraft?.quantity == 7)
            #expect(store.activeOrderDraft?.limitPrice == 12.35)
            await store.closeOrderWindow()

            // Reopen via Peek option Buy/Sell: must also preserve 7 and 12.35 and turn side.
            #expect(await store.executePeekCommand(.buySymbol(symbol: "TSLA", optionContract: option)))
            #expect(store.activeOrderDraft?.side == .buy)
            #expect(store.activeOrderDraft?.quantity == 7)
            #expect(store.activeOrderDraft?.limitPrice == 12.35)
            await store.closeOrderWindow()

            #expect(await store.executePeekCommand(.sellSymbol(symbol: "TSLA", optionContract: option)))
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.activeOrderDraft?.quantity == 7)
            #expect(store.activeOrderDraft?.limitPrice == 12.35)
        }
    }

    @Test("A169: draft resumes across Buy/Sell, option chain, and another symbol opened in between")
    func draftResumesAcrossPaths() async throws {
        try await withStore { store, _, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let option = CanonicalMarket.heldTSLAPutContract

            // Stock: fill 7 on Buy, close, open AAPL in between, reopen NVDA from Sell.
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var stockTicket = try #require(store.orderTicket())
            stockTicket.type("7", in: .size)
            #expect(stockTicket.commit(.size) == true)
            store.updateOrderDraft(stockTicket.draft)
            await store.closeOrderWindow()

            #expect(store.openOrderTicket(symbol: "AAPL", side: .buy))
            await store.closeOrderWindow()

            #expect(store.openOrderTicket(symbol: "NVDA", side: .sell))
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.activeOrderDraft?.quantity == 7)
            #expect(store.activeOrderDraft?.contract.id == nvda.id)
            await store.closeOrderWindow()

            // Option: fill 7 via Portfolio, open AAPL in between, reopen via Option Chain action.
            #expect(store.openPortfolioContractOrderTicket(contract: option, side: .buy, quantity: 1))
            var optTicket = try #require(store.orderTicket())
            optTicket.type("7", in: .size)
            #expect(optTicket.commit(.size) == true)
            optTicket.type("11.40", in: .limitPrice)
            #expect(optTicket.commit(.limitPrice) == true)
            store.updateOrderDraft(optTicket.draft)
            await store.closeOrderWindow()

            #expect(store.openOrderTicket(symbol: "AAPL", side: .sell))
            await store.closeOrderWindow()

            _ = await store.perform(.openTicket(option, side: .sell))
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.activeOrderDraft?.quantity == 7)
            #expect(store.activeOrderDraft?.limitPrice == 11.40)
        }
    }
}
