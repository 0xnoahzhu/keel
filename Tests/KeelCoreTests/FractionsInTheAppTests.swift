import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// 10.0371 NVDA and 0.5 MSFT, as reinvested dividends leave them, on every page that shows or closes them (`PLAN.md` A48).
@MainActor
@Suite("KeelCore A48: parts of a share")
struct FractionsInTheAppTests {
    private static let stays = "0.0371 shares stay. IBKR sells them only in its own apps."
    private static let tooSmall = "You hold 0.5 MSFT. IBKR sells less than one share only in its own apps."

    private func inStore(_ language: SupportedLanguage = .english, _ body: (KeelStore, TestClock) async throws -> Void) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock, heldQuantities: ["NVDA": Decimal(string: "10.0371")!, "MSFT": Decimal(string: "0.5")!])
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, initialSettings: KeelSettings(language: language == .english ? .english : .simplifiedChinese)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.flushBrokerEvents()
        do { try await body(store, clock) } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    @Test("The table writes 10.0371, and the value and the footer count the part")
    func table() async throws {
        try await inStore { store, _ in
            let rows = await store.portfolioViewModel().positionsTab.rows
            let row = try #require(rows.first { $0.positionId == "NVDA" })
            #expect(row.cells.contains { $0.text == "10.0371" }, "\(row.cells.map(\.text))")
            let position = try #require(store.effectivePositions.first { $0.id == "NVDA" })
            let last = try #require(position.marketPrice)
            #expect(row.cells.contains { $0.text == KeelFormat.decimal(10.0371 * last, decimals: 2) || $0.text == KeelFormat.integer(Int((10.0371 * last).rounded())) },
                    "\(row.cells.map(\.text)) at \(last)")
        }
    }

    @Test("Of less than one share Reduce and Close are dimmed with the reason, in the row, its menu and the preview", arguments: [
        SupportedLanguage.english, .simplifiedChinese
    ])
    func lessThanOneShare(language: SupportedLanguage) async throws {
        try await inStore(language) { store, _ in
            let reason = TradingPhrases(localizer: store.localizer, now: store.clock.now).text(Self.tooSmall)
            #expect((reason == Self.tooSmall) == (language == .english))
            store.setSelection(.position(id: "MSFT"))
            let rows = await store.portfolioViewModel().positionsTab.rows
            let row = try #require(rows.first { $0.positionId == "MSFT" })
            let menu = row.contextMenuItems.filter { $0.id.hasPrefix("reduce") || $0.id.hasPrefix("close") }
            #expect(menu.count == 2 && menu.allSatisfy { !$0.isEnabled && $0.disabledReason == reason }, "\(menu)")
            let whole = try #require(rows.first { $0.positionId == "NVDA" })
            #expect(whole.contextMenuItems.allSatisfy { $0.disabledReason != reason })
            store.openPeek()
            let panel = await store.settledPeekPanel()
            for id in ["cmd-reduce", "cmd-close"] {
                let button = try #require(panel.commandBar.buttons.first { $0.id == id })
                #expect(!button.isEnabled && button.disabledReason == reason && button.tooltip == reason, "\(button)")
            }
            // A command that comes all the same (the Trade menu) opens no review and says why.
            _ = await store.openClosingReview(contractId: "stock:MSFT")
            #expect(store.openedReview() == nil)
        }
    }

    @Test("The preview counts 10.0371 shares and says what a close sells", arguments: [SupportedLanguage.english, .simplifiedChinese])
    func preview(language: SupportedLanguage) async throws {
        try await inStore(language) { store, _ in
            store.setSelection(.position(id: "NVDA"))
            store.openPeek()
            let panel = await store.settledPeekPanel()
            let data = try JSONEncoder().encode(panel)
            let text = try #require(String(data: data, encoding: .utf8))
            #expect(text.contains(language == .english ? "10.0371 shares" : "10.0371 \u{80A1}"))
            let close = try #require(panel.commandBar.buttons.first { $0.id == "cmd-close" })
            #expect(close.isEnabled)
            #expect(close.tooltip == (language == .english
                ? "Sell all 10 shares: the review opens"
                : TradingPhrases(localizer: store.localizer, now: store.clock.now).text("Sell all 10 shares: the review opens")))
        }
    }

    @Test("The review of a close sells 10, says what stays, and leaves 0.0371", arguments: [SupportedLanguage.english, .simplifiedChinese])
    func closing(language: SupportedLanguage) async throws {
        try await inStore(language) { store, clock in
            #expect(await store.openClosingReview(contractId: "stock:NVDA"))
            let session = try #require(store.openedReview())
            #expect(session.review.previewRequest?.quantity == 10)
            let text = TradingPhrases(localizer: store.localizer, now: store.clock.now).text(Self.stays)
            #expect((text == Self.stays) == (language == .english))
            let said = session.review.warnings.filter { $0.text == text }
            #expect(said.count == 1 && said.allSatisfy { !$0.mustTick && !$0.isBlocking }, "\(session.review.warnings.map(\.text))")
            await TradingStoreFixture.arm(session, clock)
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            let broker = try #require(store.broker as? SimulatedBroker)
            for _ in 0..<40 where store.livePositions.first(where: { $0.id == "NVDA" })?.quantity.wholeShares != 0 {
                await broker.stepTick()
                await store.flushBrokerEvents()
            }
            #expect(store.livePositions.first { $0.id == "NVDA" }?.quantity == Decimal(string: "0.0371"))
        }
    }

    @Test("In the order window the shares of the position are whole ones: a quarter is 2, half 5, all of it 10", arguments: [
        ("25", 2), ("50", 5), ("100", 10)
    ])
    func sharesOfThePosition(pick: String, quantity: Int) throws {
        var environment = try TradingFixture.environment(held: 10)
        environment.position = try Position(contract: environment.contract, quantity: Decimal(string: "10.0371")!, averagePrice: 176.20)
        var ticket = try TradingFixture.ticket(side: .sell, environment: environment)
        ticket.pick(pick, in: .size)
        #expect(ticket.draft.quantity == quantity)
        #expect(ticket.reviewDisabledReason == nil)
        let says = OrderReviewViewModel.order(in: ticket).warnings.contains { $0.text == Self.stays }
        #expect(says == (quantity == 10))
    }

    @Test("A close of eleven is larger than 10.0371 and is refused")
    func elevenOfTen() throws {
        var environment = try TradingFixture.environment(held: 10)
        environment.position = try Position(contract: environment.contract, quantity: Decimal(string: "10.0371")!, averagePrice: 176.20)
        var ticket = try TradingFixture.ticket(side: .sell, environment: environment)
        ticket.focus(.size)
        ticket.type("11", in: .size)
        let isTaken = ticket.commit(.size)
        #expect(isTaken)
        #expect(OrderReviewViewModel.order(in: ticket).warnings.contains { $0.id == "short" && $0.text.contains("0.9629 more than you hold") })
    }

    // MARK: - Words of an Order

    @Test("The table of orders names the type in words, and Chinese sets no space between side and type")
    func wordsOfOrders() async throws {
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            try await inStore(language) { store, _ in
                let nvda = try Contract.stock("NVDA")
                for request in [
                    BrokerOrderRequest(contract: nvda, side: .sell, orderType: "TRAIL", quantity: 3, trailingPercent: 5, tif: .gtc),
                    BrokerOrderRequest(contract: nvda, side: .sell, orderType: "STP LMT", quantity: 3, limitPrice: 150, auxPrice: 151, tif: .gtc),
                    BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 3, limitPrice: 150, tif: .opg)
                ] { _ = try await store.broker.placeOrder(request) }
                await store.flushBrokerEvents()
                let model = await store.portfolioViewModel()
                let text = model.ordersTab.workingRows.map(\.titleText).joined(separator: "\n")
                if language == .english {
                    for title in ["Sell trailing stop 5", "Sell stop limit 150.00", "Buy limit on open 150.00"] { #expect(text.contains(title), "\(title)") }
                    for code in ["TRAIL", "STP LMT", "LOO"] { #expect(!text.contains(code), "\(code)") }
                } else {
                    // Sell + trailing stop, sell + stop limit, buy + limit on open.
                    for title in [
                        "\u{5356}\u{51FA}\u{8DDF}\u{8E2A}\u{6B62}\u{635F} 5", "\u{5356}\u{51FA}\u{6B62}\u{635F}\u{9650}\u{4EF7} 150.00",
                        "\u{4E70}\u{5165}\u{5F00}\u{76D8}\u{9650}\u{4EF7} 150.00"
                    ] { #expect(text.contains(title), "\(title)") }
                    #expect(!text.contains("\u{5356}\u{51FA} \u{6B62}") && !text.contains("\u{4E70}\u{5165} \u{9650}"))
                }
            }
        }
    }

    @Test("The review of an attached stop limit names its stop and its limit")
    func attachedStopLimit() throws {
        var settings = KeelSettings()
        settings.defaultBracketStopType = .stopLimit
        var ticket = try TradingFixture.ticket(environment: try TradingFixture.environment(settings: settings))
        ticket.setBracket(true)
        let stop = try #require(ticket.draft.bracketStopPrice)
        let price = KeelFormat.decimal(stop)
        let review = OrderReviewViewModel.order(in: ticket)
        #expect(review.previewRequest?.bracket?.stopLimitPrice == stop)
        #expect(review.notes.contains { $0.contains("Sell stop \(price), then limit \(price)") }, "\(review.notes)")
        settings.defaultBracketStopType = .stop
        var plain = try TradingFixture.ticket(environment: try TradingFixture.environment(settings: settings))
        plain.setBracket(true)
        #expect(OrderReviewViewModel.order(in: plain).notes.contains { $0.contains("Sell stop \(price)") && !$0.contains("then limit") })
    }

    @Test("While a field holds no price, neither the line under it nor the chart shows the last good one", arguments: ["", "abc"])
    func wrongPrice(text: String) throws {
        var ticket = try TradingFixture.ticket()
        #expect(ticket.chart.line(.entry) != nil)
        ticket.focus(.limitPrice)
        ticket.type(text, in: .limitPrice)
        let isTaken = ticket.commit(.limitPrice)
        #expect(!isTaken)
        let field = try #require(ticket.prices.fields.first { $0.id == .limitPrice })
        #expect(field.error != nil && field.help.isEmpty)
        #expect(ticket.chart.line(.entry) == nil)
        ticket.type("180", in: .limitPrice)
        let isRead = ticket.commit(.limitPrice)
        #expect(isRead)
        #expect(ticket.chart.line(.entry)?.price == 180)
    }
}
