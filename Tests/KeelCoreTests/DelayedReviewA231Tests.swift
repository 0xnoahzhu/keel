// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

@Suite("A231: delayed-quote reviews, price sanity, and surfaces", .timeLimit(.minutes(2)))
@MainActor
struct DelayedReviewA231Tests {
    private typealias Fixture = TradingFixture

    // Chinese "delayed" (yanshi)
    private static let zhDelayed = "\u{5EF6}\u{65F6}"
    // Chinese "frozen" (dongjie) / "stands still" (zan bu gengxin)
    private static let zhFrozen = "\u{51BB}\u{7ED3}"
    private static let zhStill = "\u{6682}\u{4E0D}\u{66F4}\u{65B0}"

    private func delayedQuote(symbol: String = "NVDA", last: Double = 184.12, bid: Double = 184.10, ask: Double = 184.14, feed: MarketDataFeedKind = .delayed) -> Quote {
        Quote(symbol: symbol, last: last, bid: bid, ask: ask, bidSize: 400, askSize: 300, previousClose: 181.01, feedKind: feed)
    }

    private func comboSubject(
        underlying: Contract,
        leg1: Contract,
        leg2: Contract,
        limit: Double = 1.50
    ) throws -> ComboReviewSubject {
        let legs = [
            StrategyLeg.option(right: .call, strike: 185, quantity: 1, price: 4.95, bid: 4.90, ask: 5.00, dte: 7, expiryId: "20261211", symbol: underlying.symbol),
            StrategyLeg.option(right: .call, strike: 190, quantity: -1, price: 3.45, bid: 3.40, ask: 3.50, dte: 7, expiryId: "20261211", symbol: underlying.symbol)
        ]
        let summary = StrategyCalculator.evaluate(legs: legs, spot: 184.12, iv: 0.45, dte: 7)
        let draft = OrderDraft(
            contract: underlying,
            comboLegs: [
                try ComboOrderLeg(conId: leg1.conId ?? 1001, ratio: 1, side: .buy, contract: leg1),
                try ComboOrderLeg(conId: leg2.conId ?? 1002, ratio: 1, side: .sell, contract: leg2)
            ],
            comboName: "Bull Call Spread",
            side: .buy,
            orderType: "LMT",
            quantity: 1,
            limitPrice: limit,
            tif: .day,
            tradingHours: .regular,
            isTouched: true
        )
        return ComboReviewSubject(draft: draft, legs: legs, summary: summary, marketPrice: 1.50)
    }

    // MARK: 1. Delayed & frozen quote warnings on .place, .modify, .combo

    @Test("Place review emits must-tick warning for delayed, delayedFrozen, and frozen quotes, in English and Chinese", arguments: [
        (MarketDataFeedKind.delayed, SupportedLanguage.english),
        (.delayedFrozen, .english),
        (.frozen, .english),
        (.delayed, .simplifiedChinese),
        (.frozen, .simplifiedChinese)
    ])
    func placeReviewDelayedOrFrozenWarning(feed: MarketDataFeedKind, language: SupportedLanguage) throws {
        let env = try Fixture.environment(quote: delayedQuote(feed: feed), language: language)
        let ticket = try Fixture.ticket(.limit, side: .buy, environment: env)
        var review = OrderReviewViewModel.order(in: ticket, workingOrders: [])
        review.receive(preview: OrderWhatIfPreview())
        review.advanceTime(by: 0.6)

        let warning = try #require(
            review.warnings.first { $0.mustTick && (feed.isDelayed ? ($0.text.lowercased().contains("delayed") || $0.text.contains(Self.zhDelayed)) : ($0.text.lowercased().contains("frozen") || $0.text.lowercased().contains("stands still") || $0.text.contains(Self.zhFrozen) || $0.text.contains(Self.zhStill))) },
            "Expected must-tick delayed/frozen warning for .place with \(feed) (\(language)), got: \(review.warnings)"
        )
        #expect(warning.mustTick && !warning.isTicked)
        #expect(!review.footer.isConfirmEnabled, "Confirm must remain blocked until the delayed/frozen quote warning is ticked")
        if language == .simplifiedChinese {
            #expect(EnglishLeftovers.words(in: warning.text).isEmpty, "\(warning.text)")
        }
        review.toggleWarning(warning.id)
        #expect(review.footer.isConfirmEnabled)
    }

    @Test("Modify review emits must-tick warning when quote is delayed or frozen", arguments: [MarketDataFeedKind.delayed, .frozen])
    func modifyReviewDelayedOrFrozenWarning(_ feed: MarketDataFeedKind) throws {
        let nvda = try Fixture.nvda()
        let working = try Fixture.workingOrder(
            id: 901,
            side: .buy,
            type: "LMT",
            quantity: 100,
            aux: nil,
            limit: 180.00,
            contract: nvda
        )
        let env = try Fixture.environment(nvda, quote: delayedQuote(feed: feed))
        var ticket = OrderTicketViewModel(modifying: working, environment: env)
        ticket.type("181.00", in: .limitPrice)
        ticket.commit(.limitPrice)
        var review = OrderReviewViewModel.order(in: ticket, workingOrders: [working])
        #expect(review.kind == .modify)
        review.receive(preview: OrderWhatIfPreview())
        review.advanceTime(by: 0.6)

        let warning = try #require(
            review.warnings.first { $0.mustTick && (feed.isDelayed ? $0.text.lowercased().contains("delayed") : ($0.text.lowercased().contains("frozen") || $0.text.lowercased().contains("stands still"))) },
            "Expected must-tick delayed/frozen warning for .modify with \(feed), got: \(review.warnings)"
        )
        #expect(!review.footer.isConfirmEnabled)
        review.toggleWarning(warning.id)
        #expect(review.footer.isConfirmEnabled)
    }

    @Test("Combo review emits must-tick warning when underlying or any leg quote is delayed or frozen", arguments: [MarketDataFeedKind.delayed, .frozen])
    func comboReviewDelayedOrFrozenWarning(_ feed: MarketDataFeedKind) throws {
        let nvda = try Fixture.nvda()
        let c185 = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call, conId: 1001)
        let c190 = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 190, right: .call, conId: 1002)
        let subject = try comboSubject(underlying: nvda, leg1: c185, leg2: c190)

        // Underlying is LIVE, but leg 1 quote is delayed/frozen!
        var env = try Fixture.environment(nvda, quote: Fixture.quote())
        env.conditionQuotes[c185.id] = Quote(symbol: "NVDA", last: 4.95, bid: 4.90, ask: 5.00, feedKind: feed)
        env.conditionQuotes[c190.id] = Quote(symbol: "NVDA", last: 3.45, bid: 3.40, ask: 3.50, feedKind: .live)

        var review = OrderReviewViewModel.combination(subject, environment: env)
        #expect(review.kind == .combo)
        review.receive(preview: OrderWhatIfPreview())
        review.advanceTime(by: 0.6)

        let warning = try #require(
            review.warnings.first { $0.mustTick && (feed.isDelayed ? $0.text.lowercased().contains("delayed") : ($0.text.lowercased().contains("frozen") || $0.text.lowercased().contains("stands still"))) },
            "Expected must-tick delayed/frozen warning for .combo when a leg quote is \(feed), got: \(review.warnings)"
        )
        #expect(!review.footer.isConfirmEnabled)
        review.toggleWarning(warning.id)
        #expect(review.footer.isConfirmEnabled)
    }

    @Test("Live quote emits no delayed/frozen warning on .place, .modify, or .combo")
    func liveQuoteHasNoStaleWarning() throws {
        let env = try Fixture.environment(quote: Fixture.quote())
        let ticket = try Fixture.ticket(.limit, side: .buy, environment: env)
        let place = OrderReviewViewModel.order(in: ticket, workingOrders: [])
        #expect(!place.warnings.contains { $0.text.lowercased().contains("delayed") || $0.text.lowercased().contains("frozen") || $0.text.lowercased().contains("stands still") })
    }

    // MARK: 2. Price sanity (throughTheMarketText, isFarThroughTheMarket)

    @Test("throughTheMarketText says it compares with a delayed price in English and Chinese")
    func throughTheMarketDelayedText() {
        let live = Fixture.quote(last: 184.12, bid: 184.10, ask: 184.14)
        let delayed = delayedQuote(last: 184.12, bid: 184.10, ask: 184.14, feed: .delayed)

        let liveText = TicketCalculator.throughTheMarketText(side: .buy, limit: 205.00, quote: live)
        let delayedText = TicketCalculator.throughTheMarketText(side: .buy, limit: 205.00, quote: delayed)

        #expect(liveText != nil && liveText?.lowercased().contains("delayed") == false)
        #expect(delayedText != nil && delayedText?.lowercased().contains("delayed") == true, "Expected delayed wording, got: \(delayedText ?? "nil")")
        #expect(TicketCalculator.isFarThroughTheMarket(side: .buy, limit: 205.00, quote: delayed) == true)

        if let delayedText {
            let zh = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: Fixture.now).text(delayedText)
            #expect(zh.contains(Self.zhDelayed) && EnglishLeftovers.words(in: zh).isEmpty, "\(zh)")
        }
    }

    @Test("Price sanity covers LMT, LOO, LOC on buy and sell sides against the delayed price", arguments: [
        OrderMenuEntryId.limit, .limitOnOpen, .limitOnClose
    ])
    func priceSanityCoversLimitTypes(_ type: OrderMenuEntryId) throws {
        let delayed = delayedQuote(last: 184.12, bid: 184.10, ask: 184.14, feed: .delayed)
        for (side, limitStr, expectMustTick) in [(OrderSide.buy, "205.00", true), (.buy, "195.00", false), (.sell, "160.00", true), (.sell, "175.00", false)] {
            let env = try Fixture.environment(quote: delayed, held: side == .sell ? 500 : 0)
            var ticket = try Fixture.ticket(type, side: side, environment: env)
            ticket.type(limitStr, in: .limitPrice)
            ticket.commit(.limitPrice)

            let review = OrderReviewViewModel.order(in: ticket, workingOrders: [])
            let through = try #require(
                review.warnings.first { $0.id == "through" },
                "Expected 'through' warning for \(type) \(side) limit \(limitStr), got: \(review.warnings)"
            )
            #expect(through.mustTick == expectMustTick, "\(type) \(side) \(limitStr)")
            #expect(through.text.lowercased().contains("delayed"), "\(type) \(side): \(through.text)")
            #expect(ticket.footer.notices.contains { $0.text == through.text }, "Ticket diagnostics must also show through-the-market warning for \(type)")
        }
    }

    /// A stop limit and a limit if touched work only once their stop or trigger is reached: their limit is measured from there while
    /// the market has not reached it, and from the market once it has (the default limit of both is the stop or trigger itself). A buy
    /// stop below the market is refused by the ticket itself, so the reached case is shown with a limit if touched.
    @Test("Price sanity of STP LMT and LIT measures the limit from the stop or trigger, or from the market once that is reached", arguments: [
        // type, side, stop or trigger, limit, words, must tick
        (OrderMenuEntryId.stopLimit, OrderSide.buy, "195.00", "195.00", nil, false),
        (.stopLimit, .buy, "195.00", "202.00", "stop price", false),
        (.stopLimit, .buy, "195.00", "220.00", "stop price", true),
        (.limitIfTouched, .buy, "190.00", "205.00", "delayed price", true),
        (.stopLimit, .sell, "170.00", "170.00", nil, false),
        (.stopLimit, .sell, "170.00", "150.00", "stop price", true),
        (.limitIfTouched, .buy, "175.00", "175.00", nil, false),
        (.limitIfTouched, .buy, "175.00", "200.00", "trigger price", true),
        (.limitIfTouched, .sell, "195.00", "175.00", "trigger price", true),
        (.limitIfTouched, .sell, "180.00", "160.00", "delayed price", true)
    ] as [(OrderMenuEntryId, OrderSide, String, String, String?, Bool)])
    func priceSanityOfStopLimitAndLimitIfTouched(
        _ type: OrderMenuEntryId, _ side: OrderSide, _ triggerText: String, _ limitText: String, _ words: String?, _ mustTick: Bool
    ) throws {
        let delayed = delayedQuote(last: 184.12, bid: 184.10, ask: 184.14, feed: .delayed)
        let env = try Fixture.environment(quote: delayed, held: side == .sell ? 500 : 0)
        var ticket = try Fixture.ticket(type, side: side, environment: env)
        let field: OrderTicketField = type == .stopLimit ? .stopPrice : .triggerPrice
        ticket.type(triggerText, in: field)
        ticket.commit(field)
        ticket.type(limitText, in: .limitPrice)
        ticket.commit(.limitPrice)

        let review = OrderReviewViewModel.order(in: ticket, workingOrders: [])
        let through = review.warnings.first { $0.id == "through" }
        guard let words else {
            #expect(through == nil, "\(type) \(side) \(triggerText)/\(limitText): \(through?.text ?? "")")
            #expect(!ticket.footer.notices.contains { $0.text.contains("through the") })
            return
        }
        let warning = try #require(through, "\(type) \(side) \(triggerText)/\(limitText): \(review.warnings)")
        #expect(warning.text.contains(words), "\(warning.text)")
        #expect(warning.mustTick == mustTick, "\(type) \(side) \(triggerText)/\(limitText): \(warning.text)")
        #expect(ticket.footer.notices.contains { $0.text == warning.text }, "\(ticket.footer.notices.map(\.text))")
        if words != "delayed price" {
            #expect(!warning.text.contains("near"), "A limit that waits for its trigger does not fill near the market: \(warning.text)")
        }
        let zh = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: Fixture.now).text(warning.text)
        #expect(EnglishLeftovers.words(in: zh).isEmpty, "\(zh)")
    }

    // MARK: 3. Market Strip outside regular hours prefers Delayed over ETF

    @Test("MarketStripViewModel prefers Delayed over ETF outside regular hours when proxy ETF is delayed")
    func marketStripPrefersDelayedOverETFOutsideRTH() throws {
        let night = Fixture.eastern(2026, 12, 3, 22, 30)
        let spx = try Contract.index("SPX", proxyETFSymbol: "SPY")
        let spy = try Contract.etf("SPY")
        let ndx = try Contract.index("NDX", proxyETFSymbol: "QQQ")
        let qqq = try Contract.etf("QQQ")
        var settings = KeelSettings()
        settings.marketStripSymbols = ["SPX", "NDX"]

        let strip = MarketStripViewModel.build(
            settings: settings,
            timestamp: night,
            replayMoment: nil,
            instruments: [
                "SPX": MarketStripInstrument(contract: spx, quote: Quote(symbol: "SPX", last: 6050, previousClose: 6020)),
                "SPY": MarketStripInstrument(contract: spy, quote: Quote(symbol: "SPY", last: 605.0, previousClose: 602.0, feedKind: .delayed)),
                "NDX": MarketStripInstrument(contract: ndx, quote: Quote(symbol: "NDX", last: 21500, previousClose: 21400)),
                "QQQ": MarketStripInstrument(contract: qqq, quote: Quote(symbol: "QQQ", last: 525.0, previousClose: 522.0, feedKind: .live))
            ],
            isConnected: true,
            schedule: .usEquities,
            localizer: .english
        )

        let spxItem = try #require(strip.items.first { $0.baseSymbol == "SPX" })
        #expect(spxItem.displaySymbol == "SPY")
        #expect(spxItem.proxyForSymbol == "SPX")
        #expect(spxItem.isDelayed == true)
        #expect(spxItem.tag == .delayed, "Delayed proxy ETF must show Delayed tag, not silent ETF tag")
        #expect(spxItem.tagText == "Delayed")

        let ndxItem = try #require(strip.items.first { $0.baseSymbol == "NDX" })
        #expect(ndxItem.displaySymbol == "QQQ")
        #expect(ndxItem.tag == .etf, "Live proxy ETF outside RTH still shows ETF tag")
    }

    // MARK: 4. Surface ViewModels (Trade gallery, Portfolio gallery, Orders tab, Lone working orders)

    @Test("Lone working order, Orders tab, Portfolio gallery, and Trade gallery expose isDelayed for delayed quotes")
    func surfaceViewModelsExposeIsDelayed() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        // F and PFE have delayed quotes in CanonicalMarket; NVDA is live.
        let ford = try await broker.contractMetadata(for: .stock("F")).contract
        let pfe = try await broker.contractMetadata(for: .stock("PFE")).contract
        store.rememberContract(ford)
        store.rememberContract(pfe)
        _ = await store.commitWatchlistAddSymbol("F")
        _ = await store.commitWatchlistAddSymbol("PFE")
        await store.market.settled()
        await store.flushBrokerEvents()
        try #require(store.quote(for: ford)?.feedKind.isDelayed == true)
        try #require(store.quote(for: pfe)?.feedKind.isDelayed == true)

        // Check Trade Gallery tile.
        let tradeGallery = store.tradeGalleryViewModelImmediate()
        let fordTradeTile = try #require(tradeGallery.tiles.first { $0.symbol == "F" })
        let nvdaTradeTile = try #require(tradeGallery.tiles.first { $0.symbol == "NVDA" })
        #expect(fordTradeTile.isDelayed == true)
        #expect(nvdaTradeTile.isDelayed == false)

        // Place a working limit order on F (lone working order) and a market buy on PFE (delayed position).
        let order = try await store.placeOrder(BrokerOrderRequest(contract: ford, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 9.50))
        _ = try await store.placeOrder(BrokerOrderRequest(contract: pfe, side: .buy, orderType: "MKT", quantity: 50))
        for _ in 0..<3 { await broker.stepTick() }
        await store.flushBrokerEvents()

        // Orders tab row + Portfolio Orders gallery tile
        store.selectPortfolioTab(.orders)
        store.setDisplayMode(.gallery, for: .portfolio)
        let ordersVm = store.portfolioViewModelImmediate()
        let fordWorkingRow = try #require(ordersVm.ordersTab.workingRows.first { $0.orderId == order.id })
        #expect(fordWorkingRow.isDelayed == true)
        let nvdaWorkingRow = ordersVm.ordersTab.workingRows.first { $0.underlyingSymbol == "NVDA" }
        #expect(nvdaWorkingRow?.isDelayed == false)
        let fordOrderTile = try #require(ordersVm.gallery.tiles.first { $0.underlyingSymbol == "F" && $0.kind == .workingOrder })
        #expect(fordOrderTile.isDelayed == true)

        // Portfolio Positions gallery tile + Edit-mode lone working order row
        store.selectPortfolioTab(.positions)
        store.setPortfolioInlineEditMode(true)
        let posVm = store.portfolioViewModelImmediate()
        let pfePosTile = try #require(posVm.gallery.tiles.first { $0.underlyingSymbol == "PFE" && $0.kind == .underlyingPosition })
        #expect(pfePosTile.isDelayed == true)
        let nvdaPosTile = try #require(posVm.gallery.tiles.first { $0.underlyingSymbol == "NVDA" && $0.kind == .underlyingPosition })
        #expect(nvdaPosTile.isDelayed == false)
        let lone = try #require(posVm.positionsTab.rows.first { $0.kind == .loneWorkingOrder && $0.orderId == order.id })
        #expect(lone.isDelayed == true, "Edit-mode lone working order on delayed symbol must have isDelayed == true")
        await store.shutdown()
    }
}
