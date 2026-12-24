import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// What the pages say while a question for history waits for its turn (`PLAN.md` `A82`).
@Suite("A82: yesterday is not now")
@MainActor
struct WaitingForHistoryTests {
    private typealias Market = OtherMarketChartsAndReplayTests
    private static let contract = OtherMarketBroker.contract(for: "ZZTA")

    /// The page asked, the disk had the days before, and the answer is on its way.
    private func keepYesterday(in store: KeelStore) {
        let end = OtherMarketBroker.referenceNow.addingTimeInterval(-86_400)
        for key in store.market.barLeasesByKey.keys where key.contract.id == Self.contract.id {
            let length = Double(key.interval.durationSeconds ?? 300)
            let bars = (0..<300).map { n in
                Bar(
                    timestamp: end.addingTimeInterval(Double(n - 300) * length), open: 7, high: 7.5, low: 6.5, close: 7, volume: 10,
                    interval: key.interval, session: SessionKind.regular.rawValue
                )
            }
            #expect(store.market.seriesStore.storeKept(bars, for: key))
        }
    }

    @Test("Trade: while the candles of today are missing the chart says so, and calls no candle the latest")
    func tradeChart() async throws {
        try await Market.withStore(mode: .silent) { market in
            let store = market.store
            store.setTradeChartVisible(Market.box)
            for _ in 0..<20 { await Task.yield() }
            keepYesterday(in: store)
            let chart = await store.tradeChartViewModel(box: Market.box)
            #expect(!chart.bars.isEmpty)
            #expect(chart.historyNote == "Waiting for IB history\u{2026} Candles until Mon, May 17.")
            #expect(chart.readout.tagText == nil)
            #expect(chart.bars.last?.close == 7, "the price of now is not that of a candle of the day before")
        }
    }

    @Test("A100: while Keel itself holds the question back, the chart says so and about when it goes on, with and without older candles")
    func keelWaits() async throws {
        try await Market.withStore(mode: .silent) { market in
            let store = market.store
            store.setTradeChartVisible(Market.box)
            for _ in 0..<20 { await Task.yield() }
            let key = try #require(store.market.barLeasesByKey.keys.first { $0.contract.id == Self.contract.id && $0.isLive && $0.interval == .minute5 })
            let until = store.clock.now.addingTimeInterval(420)
            let time = EasternWallTime(date: until).timeLabel
            store.market.barAttention[key]?.waits(until: until)
            var chart = await store.tradeChartViewModel(box: Market.box)
            let empty = "Keel has asked IBKR for as many candles as it may in ten minutes. These come at about \(time)."
            #expect(chart.emptyState?.message == empty, "\(String(describing: chart.emptyState))")
            keepYesterday(in: store)
            chart = await store.tradeChartViewModel(box: Market.box)
            #expect(chart.historyNote
                == "Keel has asked IBKR for as many candles as it may in ten minutes. Candles until Mon, May 17, the rest at about \(time).")
            // The last two minutes are counted, and the seconds go on although nothing else changes.
            store.market.barAttention[key]?.waits(until: store.clock.now.addingTimeInterval(93))
            for _ in 0..<20 { await Task.yield() }
            #expect(await store.tradeChartViewModel(box: Market.box).historyNote
                == "Keel has asked IBKR for as many candles as it may in ten minutes. Candles until Mon, May 17, the rest in about 95 seconds.")
            var isTold = false
            let observer = store.addObserver { isTold = true }
            for _ in 0..<12 {
                market.clock.advance(by: .seconds(5))
                for _ in 0..<20 { await Task.yield() }
            }
            #expect(isTold)
            store.removeObserver(observer)
            #expect(await store.tradeChartViewModel(box: Market.box).historyNote?.hasSuffix("the rest in about 35 seconds.") == true)
            store.market.barAttention[key]?.waits(until: nil)
            #expect(await store.tradeChartViewModel(box: Market.box).historyNote == "Waiting for IB history\u{2026} Candles until Mon, May 17.")
        }
    }

    @Test("A100: the sentence that Keel waits is there in both languages, in seconds at the end", arguments: [SupportedLanguage.english, .simplifiedChinese])
    func bothLanguages(language: SupportedLanguage) {
        let localizer = Localizer(language: language), now = Date(timeIntervalSince1970: 1_800_000_000)
        for (seconds, day) in [(420.0, nil), (420, "Mon"), (31, nil), (31, "Mon"), (-3, nil)] as [(Double, String?)] {
            let until = now.addingTimeInterval(seconds)
            let text = localizer.keelWaits(until: until, now: now, lastDay: day)
            #expect(text.contains("IBKR") && !text.contains("history.") && !text.contains("%"))
            #expect(text.contains(seconds > 120 ? EasternWallTime(date: until).timeLabel : seconds > 0 ? "35" : "5"), "\(text)")
            #expect(day == nil || text.contains("Mon"))
        }
    }

    @Test("A100: a stock that was quiet while the panel was closed has its running candles when it opens again")
    func quietStockInPeek() async throws {
        try await Market.withStore { market in
            let store = market.store
            store.setSelection(.symbol("ZZTA"))
            store.openPeek()
            _ = await store.settledPeekPanel()
            let running = try #require(store.market.barLeasesByKey.keys.first { $0.contract.id == Self.contract.id && $0.isLive })
            store.closePeek()
            store.updatePeekMarketNeeds()
            market.clock.advance(by: .seconds(60))
            for _ in 0..<40 { await Task.yield() }
            store.openPeek()
            store.updatePeekMarketNeeds()
            #expect(store.market.barLeasesByKey[running]?.isLiveSubscribed == true)
            let data = PeekMarketData(
                needs: [.bars(running, count: 100)], hub: store.market, replayDate: nil, staleAsOf: store.stalePeekReadings()
            )
            #expect(!data.isIncomplete, "\(store.stalePeekReadings())")
        }
    }

    @Test("Trade: with the candles of today there is no note, and the last one is the latest")
    func tradeChartAnswered() async throws {
        try await Market.withStore { market in
            let store = market.store
            store.setTradeChartVisible(Market.box)
            await store.market.settled()
            let chart = await store.tradeChartViewModel(box: Market.box)
            #expect(chart.historyNote == nil && chart.readout.tagText == "Latest")
        }
    }

    @Test("A book that nobody kept up to date is not shown when the page is opened again")
    func bookOfTheVisitBefore() async throws {
        try await Market.withStore { market in
            let hub = market.store.market
            let need = MarketNeed.book(Self.contract)
            hub.setNeeds([need], for: .peek)
            await hub.settled()
            #expect(hub.book(Self.contract).isReady)
            hub.release(.peek)
            await hub.settled()
            market.clock.advance(by: .seconds(120))
            for _ in 0..<50 { await Task.yield() }
            await hub.settled()
            #expect(await !market.broker.activeDepthContractIds().contains(Self.contract.id), "the line has ended")

            hub.setNeeds([need], for: .peek)
            #expect(hub.book(Self.contract).isWaiting)
            await hub.settled()
            #expect(hub.book(Self.contract).isReady)
        }
    }

    @Test("The figures of a chain that need the volatility follow when it has come")
    func chainFigures() throws {
        let today = TradeDate(year: 2026, month: 12, day: 4)
        let now = today.easternDate(minuteOfDay: 630)
        let bare = OptionExpirationSpec(
            summary: .make(tradeDate: TradeDate(year: 2026, month: 12, day: 11), now: now, spot: 0, impliedVolatility: 0),
            strikes: [180, 185], multiplier: 100, tradingClass: "NVDA"
        )
        #expect(bare.expectedMove == 0)
        #expect(bare.counted(at: now, spot: 184) == bare)
        let moved = bare.counted(at: now, spot: 184, volatility: 0.48)
        #expect(moved.expectedMove > 5 && moved.expectedMove < 20 && moved.strikes == [180, 185] && moved.id == bare.id)
        let own = OptionExpirationSpec(
            tradeDate: bare.tradeDate, dte: bare.dte, kind: bare.kind, expectedMove: 0, expectedMovePercent: 0, strikes: bare.strikes,
            tradingClass: "NVDA", volatility: 0.48
        )
        #expect(own.counted(at: now, spot: 184, volatility: 0.9).expectedMove == moved.expectedMove, "a volatility of the broker comes first")

        let chain = OptionChainSnapshot(chain: OptionChain(
            symbol: "NVDA", expiryId: bare.id, expiryDate: bare.tradeDate, expiryLabel: "Dec 11", dte: 7, spot: 184, impliedVolatility: 0, ivRank: 0, expectedMove: 0,
            strikeStep: 5, rows: []
        ))
        let filled = chain.atThisMoment(spot: 184, now: now, rank: nil, volatility: 0.48).chain
        #expect(filled.impliedVolatility == 0.48 && filled.expectedMove == moved.expectedMove)
    }
}
