import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// `PLAN.md` A102: Trade, the gallery and the strip of the day after the rehearsal.
@MainActor
@Suite("A102: Trade after the rehearsal")
struct TradeAfterTheRehearsalTests {
    private static let day = TradeDate(year: 2026, month: 12, day: 22)

    private static func bar(_ day: TradeDate, _ hour: Int, _ minute: Int, _ close: Double) -> Bar {
        Bar(timestamp: day.easternDate(hour: hour, minute: minute), open: close, high: close + 1, low: close - 1, close: close, volume: 100)
    }

    // MARK: 7

    @Test("REH-X25: while trading is halted the hours of an order say that it waits, in both languages")
    func haltedOrder() throws {
        for language in SupportedLanguage.allCases {
            var environment = try TradingFixture.environment(language: language)
            let working = try TradingFixture.ticket(environment: environment)
            environment.isHalted = true
            let halted = try TradingFixture.ticket(environment: environment)
            let words = environment.localizer.string("ticket.haltedWaits").replacingOccurrences(of: "{sym}", with: "NVDA")
            #expect(environment.statusInHalt("x", of: "Working now") == words)
            #expect(environment.statusInHalt("x", of: "Waits until 9:30 AM") == "x")
            #expect(halted.header.marks.contains { $0.title == environment.localizer.string("trade.halted") })
            #expect(!working.header.marks.contains { $0.title == environment.localizer.string("trade.halted") })
            #expect(OrderReviewViewModel.order(in: working, workingOrders: []).hours?.status != words)
            let hours = OrderReviewViewModel.order(in: halted, workingOrders: []).hours
            #expect(hours?.status == words && hours?.isWaiting == true)
        }
    }

    @Test("REH-T12: a halt is said of a live price only")
    func haltedPrice() {
        #expect(Quote(symbol: "NVDA", last: 10, isHalted: true).isHaltedNow)
        #expect(!Quote(symbol: "NVDA", last: 10, isHalted: false).isHaltedNow)
        #expect(!Quote(symbol: "NVDA", last: 10, isHalted: true, feedKind: .frozen).isHaltedNow)
    }

    // MARK: 8

    @Test("REH-T13: the gallery has the symbols of the side bar in their order, what is held through an option only included")
    func galleryLikeSideBar() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        store.setDisplayMode(.gallery, for: .trade)
        for list in [WatchlistSet.automaticHeldId, WatchlistSet.automaticAllId] {
            _ = await store.selectWatchlist(id: list)
            let sideBar = await store.watchlistViewModel().rows.map(\.symbol)
            #expect(sideBar.count > 4)
            #expect(store.tradeGalleryViewModelImmediate().tiles.map(\.symbol) == sideBar)
            await store.sortWatchlist(WatchlistSortState(field: .symbol, ascending: false), forListId: list)
            #expect(store.tradeGalleryViewModelImmediate().tiles.map(\.symbol) == sideBar.sorted(by: >))
        }
        let options = Set(store.effectivePositions.filter { $0.contract.kind == .option }.map(\.contract.symbol))
        _ = await store.selectWatchlist(id: WatchlistSet.automaticHeldId)
        #expect(!options.isEmpty && options.isSubset(of: store.tradeGalleryViewModelImmediate().tiles.map(\.symbol)))
    }

    @Test("REH-T10, REH-T14: a tile draws the candles of one day, and without a quote they give its colour")
    func dayOfATile() {
        let before = Self.day.addingCalendarDays(-1)
        let old = [Self.bar(before, 15, 50, 100), Self.bar(before, 15, 55, 101)]
        let new = [Self.bar(Self.day, 10, 0, 100), Self.bar(Self.day, 10, 5, 99)]
        func day(_ bars: [Bar], lacksEnd: Bool = false) -> GalleryDay {
            GalleryDay(of: bars, closeBefore: 90, lacksEnd: lacksEnd, today: Self.day, message: "why", schedule: .usEquities)
        }
        let both = day(old + new)
        #expect(both.bars == new && both.closeBefore == 101 && both.message == nil)
        #expect(both.tone(previousClose: nil, symbol: "NVDA") == .negative)
        #expect(both.tone(previousClose: 98, symbol: "NVDA") == .positive)
        #expect(both.tone(previousClose: nil, symbol: "VIX") == .positive, "a falling VIX is good news")
        let waits = day(old, lacksEnd: true)
        #expect(waits.bars.isEmpty && waits.message == "why")
        #expect(day(old).bars == old, "nothing has traded since")
        #expect(day([]).tone(previousClose: nil, symbol: "NVDA") == .neutral)
    }

    // MARK: 11

    @Test("REH-C24: until a set is chosen, Charts opens Held in place of an empty set")
    func firstSet() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let empty = WatchlistSet(id: "mine", name: "Mine", symbols: [])
        let held = WatchlistSet(id: WatchlistSet.automaticHeldId, name: "Held", symbols: ["NVDA"], isAutomatic: true)
        store.chartsGridState.activeSetId = "mine"
        #expect(store.chartsSet(among: [empty, held])?.id == held.id)
        #expect(store.chartsSet(among: [empty])?.id == "mine", "nothing is held")
        #expect(store.chartsSet(among: [WatchlistSet(id: "mine", name: "Mine", symbols: ["KO"]), held])?.id == "mine")
        store.selectChartsGridSet(id: "mine")
        #expect(store.chartsSet(among: [empty, held])?.id == "mine", "the user wants the empty one")
    }

    @Test("Whoever takes the last symbol out of the set on the page stays on that set")
    func lastSymbolGoes() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.navigate(to: .charts)
        let set = try #require(await store.chartsGridViewModel().activeSetId)
        let symbols = try #require(store.watchlists.first { $0.id == set }).symbols
        #expect(!symbols.isEmpty)
        for symbol in symbols { _ = await store.removeSymbolFromActiveChartsSet(symbol) }
        #expect(store.watchlists.first { $0.id == set }?.symbols.isEmpty == true)
        #expect(await store.chartsGridViewModel().activeSetId == set)
    }

    // MARK: 12

    @Test("REH-T18: the date of the next dividend is in the language of Keel")
    func dividendDate() {
        let today = Self.day
        let english = WorkspaceDayNames(language: .english), chinese = WorkspaceDayNames(language: .simplifiedChinese)
        #expect(english.upcomingDay(TradeDate(year: 2027, month: 3, day: 10), today: today) == "Wed, Mar 10, 2027")
        #expect(english.upcomingDay(TradeDate(year: 2026, month: 12, day: 30), today: today) == "Wed, Dec 30")
        let words = chinese.upcomingDay(TradeDate(year: 2027, month: 3, day: 10), today: today)
        #expect(words.contains("2027\u{5E74}") && !words.contains("Mar"))
    }

    @Test("REH-T20: in a replay of today the book is the one of now, and nothing stands for a bid and an ask nobody recorded")
    func replayOfToday() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        let now = EasternWallTime(date: store.clock.now).minuteOfDay
        _ = store.replayEngine.enterReplay(dayOffset: 0, relativeMinuteET: now - 30)
        #expect(store.replayEngine.isReplaying && store.replayEngine.moment.tradeDate == store.replayEngine.liveTradeDate)
        #expect(store.replayedBookNote == "Not replayed: this is the book at \(KeelFormat.timeOfDay(minute: now)).")
        let head = await store.tradeChartViewModel().quoteHeader
        #expect(head.bidAskText?.contains(KeelFormat.emDash) != true)
    }

    // MARK: 14

    @Test("A99: the entry of an outage keeps every time without a connection, also when it is read from the disk again")
    func timesOfAnOutage() throws {
        let gaps = [
            DateInterval(start: Self.day.easternDate(hour: 10, minute: 0), duration: 42),
            DateInterval(start: Self.day.easternDate(hour: 10, minute: 5), duration: 180)
        ]
        let item = NotificationItem(
            id: "conn-1", timestamp: gaps[1].end, kind: .connection, title: "IB Gateway connection lost 2 times", body: "", interruptions: gaps
        )
        let entry = StoredNotificationEntry(item: item, owner: .everyone)
        #expect(entry.item.interruptions == gaps)
        #expect(try JSONDecoder().decode(NotificationItem.self, from: JSONEncoder().encode(item)).interruptions == gaps)
        #expect(item.named("other").interruptions == gaps)
    }
}
