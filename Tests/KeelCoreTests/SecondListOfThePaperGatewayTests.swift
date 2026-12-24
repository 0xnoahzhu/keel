import Foundation
import KeelSimulate
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// What the paper Gateway showed, the second list (`PLAN.md` A116).
@MainActor
@Suite("A116: the second list of the paper Gateway")
struct SecondListOfThePaperGatewayTests {
    private static let start = OtherMarketBroker.referenceNow
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")
    private static let english = Localizer.english
    private static let chinese = Localizer(language: .simplifiedChinese)

    @MainActor
    private final class Fixture {
        let clock = TestClock(now: SecondListOfThePaperGatewayTests.start)
        let broker: OtherMarketBroker
        let store: KeelStore

        init() async throws {
            broker = OtherMarketBroker(clock: clock, mode: .silent)
            (store, _) = try await KeelStore.makeIsolated(broker: broker, clock: clock, firstStart: .empty)
            try await store.start()
            _ = try await store.watchlistStore.addSymbol("ZZTA", toListId: WatchlistSet.defaultSelectedId)
            await store.refreshT16UndoAndWatchlists()
            await store.selectWatchlist(id: WatchlistSet.defaultSelectedId)
            await settle()
        }

        func settle() async { for _ in 0..<40 { await store.flushBrokerEvents() } }

        func say(_ quote: Quote) async {
            await broker.emit(.quoteUpdated(contractId: SecondListOfThePaperGatewayTests.zzta.id, quote: quote))
            await settle()
        }
    }

    // MARK: - 1. Last Is the Last Trade

    private static func row(_ contract: Contract, mark: Double, quote: Quote?) throws -> PositionRow {
        let held = try Position(
            id: "p", accountId: OtherMarketBroker.accountId, contract: contract, quantity: contract.kind == .option ? 2 : 200, averagePrice: 5,
            marketPrice: mark, unrealizedPnL: 77
        )
        return try #require(PortfolioCalculator.positionRows(
            positions: [held], quotesBySymbol: contract.kind == .option ? [:] : quote.map { [contract.symbol: $0] } ?? [:],
            optionQuotesByContractId: contract.kind == .option ? quote.map { [contract.id: $0] } ?? [:] : [:],
            referenceTradeDate: SessionSchedule.usEquities.tradeDate(at: start), now: start
        ).first)
    }

    @Test("1: Last of a position is the last trade as soon as a quote is there; the value stays with IBKR's own price")
    func lastTrade() throws {
        let quote = Quote(symbol: "ZZTA", last: 7.40, bid: 7.39, ask: 7.41, previousClose: 7.10, markPrice: 7.36, lastTradeTimestamp: Self.start)
        let known = try Self.row(Self.zzta, mark: 7.36, quote: quote), waiting = try Self.row(Self.zzta, mark: 7.36, quote: nil)
        #expect(known.lastPrice == 7.40 && waiting.lastPrice == 7.36)
        #expect(known.valuationPrice == waiting.valuationPrice || known.valuationPrice == 7.40, "\(known)")
        // No trade today: the close.
        let untraded = try Self.row(Self.zzta, mark: 7.36, quote: Quote(symbol: "ZZTA", last: nil, previousClose: 7.10))
        #expect(untraded.lastPrice == 7.10)
        // The close beside itself is no change of 0.00%.
        #expect(untraded.changePercent == nil, "\(String(describing: untraded.changePercent))")
    }

    @Test("1: the last trade of an option counts on its day only; of an earlier day it is no price of today, and IBKR's stands there")
    func lastTradeOfAnOption() throws {
        let option = try Contract.option(underlying: "ZZTA", expiry: "20270115", strike: 5, right: .call)
        func last(_ time: Date) throws -> Double? {
            try Self.row(option, mark: 2.45, quote: Quote(
                symbol: option.symbol, last: 2.10, bid: 2.40, ask: 2.50, previousClose: 2.30, volume: 4, lastTradeTimestamp: time
            )).lastPrice
        }
        #expect(try last(Self.start) == 2.10)
        #expect(try last(Self.start.addingTimeInterval(-3 * 86_400)) == 2.45)
    }

    // MARK: - 2. A Stock That Has Not Traded Today

    @Test("2: a stock without a trade today shows its close by name, and a dash for the change without an arrow: in the list and at the head of Trade")
    func noTradeToday() async throws {
        let fixture = try await Fixture()
        let store = fixture.store
        await store.selectSymbol("ZZTA", page: .trade, tradeSubView: .chart)
        await fixture.say(Quote(symbol: "ZZTA", last: nil, previousClose: 7.10, markPrice: 7.02, volume: 0, lastTradeTimestamp: nil))
        let row = try #require(await store.watchlistViewModel().rows.first { $0.symbol == "ZZTA" })
        let head = await store.tradeChartViewModel().quoteHeader
        for (place, text) in [("list", String(describing: row)), ("head", String(describing: head))] {
            #expect(text.contains("7.10") && !text.contains("7.02"), "\(place): \(text)")
            #expect(!text.contains("\u{25B2}") && !text.contains("\u{25BC}") && !text.contains("%"), "\(place): \(text)")
        }
        #expect(head.lastText == "7.10" && head.sessionTag == "Close" && head.changeText.contains(KeelFormat.emDash), "\(head)")

        await fixture.say(Quote(symbol: "ZZTA", last: 7.45, previousClose: 7.10, volume: 100, lastTradeTimestamp: fixture.clock.now))
        let traded = await store.tradeChartViewModel().quoteHeader
        #expect(traded.lastText == "7.45" && traded.sessionTag != "Close" && traded.changeText.contains("0.35"), "\(traded)")
    }

    @Test("2: a change needs a last price: neither a mark nor a close alone makes one")
    func noChange() {
        #expect(Quote(symbol: "ZZTA", last: nil, previousClose: 7.10, markPrice: 7.40).change == nil)
        #expect(Quote(symbol: "ZZTA", last: 7.40, previousClose: 7.10).change != nil)
        #expect(Self.chinese.string("quote.close") == "\u{6628}\u{6536}") // "previous close"
    }

    // MARK: - 3. The Tag of an Index

    @Test("3: an index whose value moves before the open is not closed; one that stands still is")
    func tagOfAnIndex() throws {
        let early = TradeDate(year: 2026, month: 12, day: 24).easternDate(hour: 5, minute: 0)
        func item(_ symbol: String, _ value: Date?, _ feed: MarketDataFeedKind) throws -> MarketStripItemViewModel {
            let strip = MarketStripViewModel.build(
                settings: KeelSettings(), timestamp: early, replayMoment: nil,
                instruments: [symbol: MarketStripInstrument(contract: try .index(symbol), quote: Quote(
                    symbol: symbol, last: 17.2, previousClose: 16.9, feedKind: feed, lastTradeTimestamp: value
                ))]
            )
            return try #require(strip.items.first { $0.baseSymbol == symbol })
        }
        #expect(try !item("VIX", early.addingTimeInterval(-16 * 60), .delayed).isClosed)
        #expect(try !item("VIX", early.addingTimeInterval(-10), .live).isClosed)
        #expect(try item("SPX", early.addingTimeInterval(-13 * 3_600), .delayed).isClosed)
        // An hour without a new value is no movement.
        #expect(try item("VIX", early.addingTimeInterval(-3_600), .live).isClosed)
    }

    @Test("3: VIX goes on until 4:15 PM: delayed it still shows values of the regular session after the close, and it is closed once they stop")
    func tagOfVIXAfterTheClose() throws {
        let day = TradeDate(year: 2026, month: 12, day: 23)
        func tag(at now: (Int, Int), of value: (Int, Int), _ feed: MarketDataFeedKind) throws -> MarketStripCellTag? {
            MarketStripViewModel.build(
                settings: KeelSettings(), timestamp: day.easternDate(hour: now.0, minute: now.1), replayMoment: nil,
                instruments: ["VIX": MarketStripInstrument(contract: try .index("VIX"), quote: Quote(
                    symbol: "VIX", last: 17.2, previousClose: 16.9, feedKind: feed, lastTradeTimestamp: day.easternDate(hour: value.0, minute: value.1)
                ))]
            ).items.first { $0.baseSymbol == "VIX" }?.tag
        }
        #expect(try tag(at: (16, 5), of: (15, 50), .delayed) == .delayed)
        #expect(try tag(at: (16, 12), of: (16, 12), .live) == nil)
        #expect(try tag(at: (16, 41), of: (16, 15), .delayed) == .closed)
        #expect(try tag(at: (16, 26), of: (16, 15), .live) == .closed)
    }

    // MARK: - 4. The Margin Outlook

    @Test("4: without an expiring option the outlook has no part about the days after an expiry, and never a name in place of a date", arguments: SupportedLanguage.allCases)
    func noExpiry(_ language: SupportedLanguage) throws {
        func outlook(_ label: String?) throws -> MarginOutlookPopoverViewModel {
            let tags = ["NetLiquidation": "100000", "InitMarginReq": "0", "PostExpirationMargin": "0.00", "PostExpirationExcess": "0.00", "AccountReady": "true"]
                .map { RawIBAccountTagValue(key: $0.key, value: $0.value, currency: "USD") }
            let figures = try AccountProjection.normalizeIBAccountTags(accountId: OtherMarketBroker.accountId, tags: tags, postExpirationLabel: label).figures
            return AccountHeaderViewModel.build(
                snapshot: figures, upcomingTradingDays: [], positionRows: [], localizer: Localizer(language: language), now: Self.start
            ).marginOutlook
        }
        let none = try outlook(nil)
        #expect(none.postExpirationTitle.isEmpty && !String(describing: none).contains("Upcoming expiry"), "\(none)")
        #expect(try !outlook("Fri, Jan 15 2027").postExpirationTitle.isEmpty)
    }

    // MARK: - 5 and 6. The Book and Its Prints

    @Test("5: the line under the book joins the exchanges with the mark of the language")
    func venues() async throws {
        let store = try await Fixture().store
        let note = "Without the depth of NYSE, ARCA, NASDAQ. Best bid and ask only: 15 more."
        #expect(store.bookNote(note) == note)
        try await store.changeSetting(.language(.simplifiedChinese))
        let words = store.bookNote(note)
        #expect(words.contains("NYSE\u{3001}ARCA\u{3001}NASDAQ") && !words.contains("NYSE,") && words.contains("15"), "\(words)")
        #expect(!words.contains { $0.isASCII && $0.isLowercase }, "\(words)")
    }

    @Test("6: the prints that are missing are a line with their two times between those before and after")
    func gap() async throws {
        let fixture = try await Fixture()
        let store = fixture.store
        await store.selectSymbol("ZZTA", page: .trade, tradeSubView: .chart)
        store.selectTradeDetailTab(.book)
        await fixture.settle()
        func print(_ time: Date, _ price: Double, since: Date? = nil) async {
            var print = TradePrint(timestamp: time, price: price, size: 100, venue: "NASDAQ")
            print.missingSince = since
            await fixture.broker.emit(.tradePrint(contractId: Self.zzta.id, print: print))
            await fixture.settle()
        }
        await print(Self.start, 7.31)
        await print(Self.start.addingTimeInterval(367), 7.35, since: Self.start)
        await print(Self.start.addingTimeInterval(368), 7.36)
        let rows = await store.tradeDetailViewModel().tape.rows
        #expect(rows.map(\.price) == [7.36, 7.35, 0, 7.31], "\(rows)")
        let text = try #require(rows.first { $0.gapText != nil }?.gapText)
        let from = KeelStore.timeWithSeconds(EasternWallTime(date: Self.start)), to = KeelStore.timeWithSeconds(EasternWallTime(date: Self.start.addingTimeInterval(367)))
        #expect(text.contains(from) && text.contains(to), "\(text)")
    }

    // MARK: - 7. The Daily Restart

    @Test("7: no text calls the restart nightly; the notice that an earlier Keel stored is shown with today's words in both languages")
    func dailyRestart() throws {
        for language in SupportedLanguage.allCases {
            let words = Localizer(language: language)
            for key in Localizer.allKeys(for: language) where words.string(key).contains("Gateway") {
                let text = words.string(key)
                #expect(!text.lowercased().contains("nightly") && !text.contains("\u{591C}\u{95F4}"), "\(key): \(text)") // "at night"
            }
        }
        let stored = NotificationItem(id: "r", timestamp: Self.start, kind: .system, title: "IB Gateway nightly restart completed", body: "Reconnected after 96s.")
        // As a file of before has it.
        let file = String(decoding: try JSONEncoder().encode(stored), as: UTF8.self).replacingOccurrences(of: "daily", with: "nightly")
        let read = try JSONDecoder().decode(NotificationItem.self, from: Data(file.utf8))
        #expect(read.title == Self.english.string("notifications.text.restarted") && !read.title.contains("nightly"))
        #expect(EngineText.titleKey(of: read) == "notifications.text.restarted")
        #expect(Self.chinese.string("notifications.text.restarted").contains("\u{6BCF}\u{65E5}\u{91CD}\u{542F}")) // "daily restart"
    }

    // MARK: - 8. The Order Window's Book

    @Test("8: while the book has not come the order window says that it is loading, not a dash", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func bookIsLoading(_ language: AppLanguageChoice) async throws {
        let store = try await Fixture().store
        try await store.changeSetting(.language(language))
        #expect(store.bookWaitingText(of: Self.zzta) == store.localizer.string("detail.book.loading"))
        // Without a connection nothing is on its way.
        await store.broker.disconnect()
        for _ in 0..<40 { await store.flushBrokerEvents() }
        #expect(store.bookWaitingText(of: Self.zzta) != store.localizer.string("detail.book.loading"))
    }

    // MARK: - 9. A Silent List

    @Test("9: ten seconds without the list of open orders: the review has a line to tick, and it goes when the list comes late")
    func silentList() async throws {
        let quote = Quote(symbol: "NVDA", last: 184.12, bid: 184.10, ask: 184.14, previousClose: 181.01)
        var environment = try TradingFixture.environment(nil, quote: quote, held: 600, language: .english)
        environment.quoteTime = TradingFixture.now
        environment.areOrdersKnown = false
        var review = try OrderReviewViewModel.close(environment: environment).get()
        // Within the ten seconds: as in A114.
        #expect(!review.arming.problems.isEmpty && !review.warnings.contains { $0.id == OrderReviewViewModel.ordersNotKnownId })
        #expect(review.acceptsUnknownOrders == nil)

        environment.areOrdersSilent = true
        review.receive(environment, workingOrders: [])
        let line = try #require(review.warnings.first { $0.id == OrderReviewViewModel.ordersNotKnownId })
        #expect(line.mustTick && review.arming.problems.isEmpty, "\(review.arming.problems)")
        review.receive(preview: TradingFixture.preview())
        review.advanceTime(by: 1)
        for warning in review.warnings where warning.mustTick && warning.id != line.id && !warning.isTicked { review.toggleWarning(warning.id) }
        #expect(review.confirm() == nil && review.acceptsUnknownOrders == nil)

        var late = review
        review.toggleWarning(line.id)
        #expect(review.acceptsUnknownOrders == true)
        review.advanceTime(by: 1)
        let submission = review.confirm()
        try #require(submission != nil)
        #expect(String(describing: submission).contains("acceptsUnknownOrders: Optional(true)"), "\(submission)")

        late.toggleWarning(line.id)
        environment.areOrdersKnown = true
        environment.areOrdersSilent = false
        late.receive(environment, workingOrders: [])
        #expect(!late.warnings.contains { $0.id == line.id } && late.acceptsUnknownOrders == nil)
    }

    @Test("9: the ten seconds are those of this connection, end by themselves, and are over when the list comes")
    func tenSeconds() async throws {
        let fixture = try await Fixture()
        let store = fixture.store
        func list() async {
            await fixture.broker.emit(.positionsUpdated(accountId: OtherMarketBroker.accountId, positions: []))
            await fixture.broker.emit(.ordersSnapshot(accountId: OtherMarketBroker.accountId, open: [], completed: []))
            await fixture.settle()
        }
        await list()
        #expect(store.areOrdersKnown && !store.areOrdersSilent)
        store.alertWatch.lineWasLost()
        store.ordersCame()
        #expect(!store.areOrdersKnown && !store.areOrdersSilent)
        // The wait has to have begun before the clock moves.
        try await Task.sleep(for: .milliseconds(50))
        fixture.clock.advance(by: .seconds(9))
        await fixture.settle()
        #expect(!store.areOrdersSilent)
        let version = store.stateVersion
        fixture.clock.advance(by: .seconds(1))
        for _ in 0..<200 where store.stateVersion == version { try await Task.sleep(for: .milliseconds(5)) }
        #expect(store.areOrdersSilent && store.stateVersion != version, "The screen is drawn anew by itself.")
        await list()
        #expect(store.areOrdersKnown && !store.areOrdersSilent)
    }
}
