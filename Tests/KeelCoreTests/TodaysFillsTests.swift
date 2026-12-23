import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Filled shows today, and an earlier day has no portfolio (`PLAN.md` A42).
@Suite("KeelCore A42: the fills of today, and earlier days")
@MainActor
struct TodaysFillsTests {
    private static func fill(_ contract: Contract, _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> FillRow {
        FillRow(try OrderExecution(
            execId: "a42.\(month).\(day).\(hour).\(minute)", orderId: 1, accountId: "DU0000000", contract: contract, side: .buy, quantity: 1,
            price: 1, venue: "SMART", timestamp: TradeDate(year: year, month: month, day: day).easternDate(hour: hour, minute: minute)
        ))
    }

    @Test("Session, trade date and time of a fill come from HOURS-SPEC, on half days, for options and on Sunday evening")
    func sessions() throws {
        let nvda = try Contract.stock("NVDA")
        func expect(_ row: FillRow, _ session: SessionKind, _ month: Int, _ day: Int, _ label: String) {
            #expect(row.session == session && row.tradeDate == TradeDate(year: 2026, month: month, day: day), "\(label): \(row.session)")
            #expect(row.displayTimeLabel == label)
        }
        // Dec 24 closes at 1:00 PM; after hours end at 5:00 PM.
        expect(try Self.fill(nvda, 2026, 12, 24, 12, 55), .regular, 12, 24, "12:55 PM")
        expect(try Self.fill(nvda, 2026, 12, 24, 16, 30), .after, 12, 24, "4:30 PM")
        // Friday is Christmas: Thursday evening belongs to Monday.
        let christmasEve = try Self.fill(nvda, 2026, 12, 24, 20, 15)
        #expect(christmasEve.tradeDate == TradeDate(year: 2026, month: 12, day: 28))
        // Options on SPY trade until 4:15 PM.
        let spy = try CanonicalMarket.optionContract(underlying: "SPY", expiry: "20261218", strike: 600, right: .call)
        expect(try Self.fill(spy, 2026, 12, 4, 16, 8), .regular, 12, 4, "4:08 PM")
        let evening = try Self.fill(nvda, 2026, 12, 6, 18, 30)
        #expect(evening.isPriorEveningFill && evening.tradeDate == TradeDate(year: 2026, month: 12, day: 7))
        #expect(evening.displayTimeLabel == "Sun 6:30 PM" && evening.priorEveningExplanation?.contains("6:00 PM on Sunday") == true)
    }

    @Test("Filled begins anew at midnight in New York while the app is open, not when the trade date changes")
    func midnight() async throws {
        let clock = TestClock()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.setHoldPrices(true)
        #expect(store.shownFills.count == 3)
        // On the strip of the tile each fill stands at its own time: 12:48 PM, 9:41 AM and 6:15 AM of a day that began at 8:00 PM.
        store.selectPortfolioTab(.filled)
        store.setDisplayMode(.gallery, for: .portfolio)
        let lines = await store.portfolioViewModel().gallery.tiles.first?.lines ?? []
        #expect(lines.compactMap(\.dayPlace) == [1008, 821, 615].map { $0 / 1440 })
        #expect(lines.map(\.tone) == [.negative, .positive, .positive])
        store.setDisplayMode(.list, for: .portfolio)
        let today = store.newYorkDay
        // 8:30 PM: the next trade date has begun, the fills are still those of this day.
        clock.advance(by: .seconds(today.easternDate(hour: 20, minute: 30).timeIntervalSince(clock.now)))
        for _ in 0..<50 { await Task.yield() }
        await store.flushBrokerEvents()
        #expect(store.shownFills.count == 3)
        clock.advance(by: .seconds(today.addingCalendarDays(1).easternDate(hour: 0, minute: 0).timeIntervalSince(clock.now) + 1))
        for _ in 0..<4_000 where !store.liveCompletedOrders.isEmpty { await Task.yield() }
        #expect(store.shownFills.isEmpty && store.liveCompletedOrders.isEmpty)
        #expect(await store.portfolioViewModel().filledTab.daySections.isEmpty)
        await store.shutdown()
    }

    @Test("In a replay of today the portfolio is known from midnight on; the evening before and earlier days have none")
    func knownFromMidnight() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        for (day, minute, isKnown, fills) in [(0, 0, true, 0), (0, 400, true, 1), (0, 600, true, 2), (0, -30, false, 0), (-1, 700, false, 0)] {
            #expect(store.enterReplay(dayOffset: day, relativeMinuteET: minute), "\(day) \(minute)")
            await store.market.settled()
            #expect(store.isPortfolioKnown == isKnown, "\(day) \(minute)")
            let page = await store.portfolioViewModel()
            #expect(page.isAccountKnown == isKnown && page.positionsTab.rows.isEmpty == !isKnown, "\(day) \(minute)")
            #expect(store.shownFills.count == fills, "\(day) \(minute)")
            let bar = store.replayTimelineViewModel(trackWidth: 800, trackHeight: 40)
            #expect(bar.isDayPnLKnown == isKnown, "\(day) \(minute)")
        }
        _ = store.returnToLive()
        #expect(store.isPortfolioKnown && store.shownFills.count == 3)
        await store.shutdown()
    }

    @Test("Replay This Moment of a trade opens its symbol at its minute; an unknown symbol is refused with the reason, everywhere")
    func replayOfATrade() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.tradeHistory.importStatement(StatementWriter(rows: [
            .init(symbol: "NVDA", time: "2026-11-30, 10:15:00", quantity: "1", price: "180"),
            .init(symbol: "AMD", time: "2026-11-23, 20:30:00", quantity: "1", price: "140"),
            .init(symbol: "ZZGONE", time: "2026-06-01, 10:15:00", quantity: "1", price: "3"),
            .init(symbol: "AAPL", time: "2019-06-03, 10:15:00", quantity: "1", price: "3")
        ], stocks: []).data)
        await store.navigate(to: .history)
        let trades = store.tradeHistory.content.trades
        #expect(trades.map(\.contract.symbol) == ["NVDA", "AMD", "ZZGONE", "AAPL"])
        func menu(_ trade: RecordedTrade) async -> [ContextMenuItemSpec] {
            store.setSelection(.trade(trade.id))
            for _ in 0..<2 {
                store.setHistoryRowsLookedAt(hovered: nil, selected: .trade(trade.id))
                await store.market.settled()
            }
            return store.historyMenu(for: .trade(trade.id))
        }
        let titles = await menu(trades[0]).map(\.title)
        #expect(titles == ["Quick Look", "-", "Replay This Moment", "Show on Chart", "-", "Show Only NVDA"])
        #expect(await menu(trades[0]).allSatisfy(\.isEnabled))
        for (trade, why) in [(trades[2], "IBKR does not know ZZGONE any more, so it has no prices."), (trades[3], "IBKR has no prices for AAPL on that day.")] {
            let replay = try #require(await menu(trade).first { $0.id == "replay-history" })
            #expect(!replay.isEnabled && replay.disabledReason == why, "\(replay.disabledReason ?? "")")
            await store.replayTrade(.trade(trade.id))
            #expect(!store.replayEngine.isReplaying)
            store.openPeek()
            let panel = await store.settledPeekPanel()
            #expect(panel.kind == .fill && panel.stage.statusText != nil && panel.stage.rail.isEmpty)
            #expect(panel.commandBar.buttons.first { $0.id == "cmd-replay" }?.isEnabled == false)
            store.closePeek()
        }
        await store.replayTrade(.trade(trades[1].id))
        #expect(store.navigation.page == .trade && store.navigation.activeSymbol == "AMD")
        #expect(store.replayEngine.moment.timestamp == trades[1].time.addingTimeInterval(0))
        #expect(store.replayEngine.moment.tradeDate == TradeDate(year: 2026, month: 11, day: 24))
        await store.shutdown()
    }
}
