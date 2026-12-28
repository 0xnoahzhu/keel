import Foundation
import Testing
@testable import KeelDomain
@testable import KeelSimulate

@Suite("KeelSimulate T26 — Broker Schedule, Volatility, Quote Roles, and Sample Parity")
struct T26BrokerAndSampleParityTests {

    // MARK: - 1. Sample Parity: `BarStatistics`, `TradingCalendar`, and `PastAccount` vs `BarGenerator` & `CanonicalMarket`

    @Test("BarStatistics matches BarGenerator and ChainAndBookGenerator across dayStats, week52Range, sparkline, volumeProfile, and ivRank on the sample")
    func barStatisticsMatchesSampleGenerators() throws {
        let sampleSymbols = ["NVDA", "AAPL", "MSFT", "TSLA", "SPY", "QQQ", "AMD", "SPX"]
        let sampleOffsets = [0, -1, -2, -3, -4, -7] // `-7` is Black Friday half day (Fri Nov 27, 2026)

        for sym in sampleSymbols {
            let contract = try #require(CanonicalMarket.contract(for: sym))
            let schedule = BarGenerator.sessionSchedule(for: contract)
            let liveQuote = try #require(BarGenerator.quote(symbol: sym, tick: 0))

            // 1. `week52Range` out of 252 daily bars vs `BarGenerator.week52Range`.
            let dailyBars = BarGenerator.bars(symbol: sym, interval: .day1, count: 252)
            let expectedW52 = try #require(BarGenerator.week52Range(symbol: sym))
            let computedW52 = try #require(BarStatistics.week52Range(dailyBars: dailyBars))
            #expect(computedW52.high == expectedW52.high)
            #expect(computedW52.low == expectedW52.low)

            // 2. `ivRank` out of 252 implied-volatility points vs `ChainAndBookGenerator.ivRank`.
            if contract.kind != .index {
                let volPts = BarGenerator.volatilityPoints(symbol: sym, kind: .implied, lastDays: 252)
                let expectedRank = ChainAndBookGenerator.ivRank(underlying: sym)
                let computedRank = try #require(BarStatistics.ivRank(points: volPts))
                #expect(computedRank == expectedRank)
            }

            // 3. `dayStats`, `sparkline`, and `volumeProfile` across today (`0`), past days (`-1..-4`), and Black Friday half day (`-7`).
            for offset in sampleOffsets {
                let td = TradeDate(mockDayOffset: offset)
                let prevOffset = BarGenerator.previousTradingDay(before: offset)
                let prevBars = BarGenerator.bars(symbol: sym, interval: .minute1, dayOffset: prevOffset, extendedHours: false)
                let dayBarsExt = BarGenerator.bars(symbol: sym, interval: .minute1, dayOffset: offset, extendedHours: true)
                let combinedBars = prevBars + dayBarsExt

                let expectedStats = try #require(BarGenerator.dayStats(symbol: sym, dayOffset: offset))
                let computedStats = try #require(
                    BarStatistics.dayStats(
                        bars: combinedBars,
                        tradeDate: td,
                        quote: offset == 0 ? liveQuote : nil,
                        schedule: schedule,
                        regularHoursOnly: true,
                        decimals: 2
                    )
                )
                #expect(computedStats.open == expectedStats.open)
                #expect(computedStats.high == expectedStats.high)
                #expect(computedStats.low == expectedStats.low)
                #expect(computedStats.close == expectedStats.close)
                #expect(computedStats.volume == expectedStats.volume)
                #expect(computedStats.vwap == expectedStats.vwap)
                #expect(computedStats.previousClose == expectedStats.previousClose)
                #expect(computedStats.changePercent == expectedStats.changePercent)

                let expectedSpark = BarGenerator.sparkline(symbol: sym, count: 40, dayOffset: offset)
                let computedSpark = BarStatistics.sparkline(
                    bars: dayBarsExt,
                    count: 40,
                    tradeDate: td,
                    quote: offset == 0 ? liveQuote : nil,
                    schedule: schedule,
                    regularHoursOnly: true,
                    decimals: 2
                )
                #expect(computedSpark == expectedSpark)

                for regOnly in [true, false] {
                    let expectedVP = BarGenerator.volumeProfile(
                        symbol: sym,
                        dayOffset: offset,
                        bins: 24,
                        regularHoursOnly: regOnly
                    )
                    let computedVP = BarStatistics.volumeProfile(
                        bars: dayBarsExt,
                        tradeDate: td,
                        bins: 24,
                        regularHoursOnly: regOnly,
                        schedule: schedule
                    )
                    #expect(computedVP == expectedVP)
                }
            }

            // Closed holiday (Thu Nov 26, 2026 Thanksgiving, offset `-8`): `dayStats` returns `nil` just like `BarGenerator.dayStats`.
            let thanksgiving = TradeDate(year: 2026, month: 11, day: 26)
            #expect(BarGenerator.dayStats(symbol: sym, dayOffset: -8) == nil)
            #expect(BarStatistics.dayStats(bars: dailyBars, tradeDate: thanksgiving, schedule: schedule) == nil)
        }
    }

    @Test("TradingCalendar matches CanonicalMarket dayInfo and replayCalendar across full days, Sunday rolls, half days, and holidays")
    func tradingCalendarMatchesCanonicalMarket() throws {
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let schedule = BarGenerator.sessionSchedule(for: nvda)
        let clock = TestClock(now: CanonicalMarket.canonicalTimestamp)
        let calendar = TradingCalendar(schedule: schedule, clock: clock)

        #expect(calendar.today == CanonicalMarket.canonicalTradeDate)
        #expect(calendar.currentMinuteET == CanonicalMarket.canonicalMinuteET)
        #expect(calendar.currentSession == .regular)

        // Compare `dayInfo` across today (`0`), Monday (`-4`, starts Sun 6:00 PM), Black Friday half day (`-7`), and Thanksgiving holiday (`-8`).
        for offset in [0, -1, -2, -3, -4, -7, -8, -9] {
            let td = TradeDate(mockDayOffset: offset)
            let expected = CanonicalMarket.dayInfo(tradeDayOffset: offset)
            let actual = calendar.dayInfo(for: td)

            #expect(actual.tradeDate == expected.tradeDate)
            #expect(actual.label == expected.label)
            #expect(actual.shortLabel == expected.shortLabel)
            #expect(actual.isTradingDay == expected.isTradingDay)
            #expect(actual.isHalfDay == expected.isHalfDay)
            #expect(actual.holidayName == expected.holidayName)
            #expect(actual.closeMinuteET == expected.closeMinuteET)
            #expect(actual.startsAt == expected.startsAt)
            #expect(actual.startsLabel == expected.startsLabel)
            #expect(actual.sessions.count == expected.sessions.count)

            for (actSess, expSess) in zip(actual.sessions, expected.sessions) {
                #expect(actSess.session == expSess.session)
                #expect(actSess.label == expSess.label)
                #expect(actSess.startDate == TradeDate(mockDayOffset: expSess.startDayOffset))
                #expect(actSess.startMinuteET == expSess.startMinuteET)
                #expect(actSess.endDate == TradeDate(mockDayOffset: expSess.endDayOffset))
                #expect(actSess.endMinuteET == expSess.endMinuteET)
                #expect(actSess.timeRangeText == expSess.timeRangeText)
                #expect(actSess.durationHours == expSess.durationHours)
            }
        }

        // The holidays and half days of the two months around it (`HOURS-SPEC.md`).
        let cells = [11, 12].flatMap { calendar.replayCalendar(year: 2026, month: $0).joined() }.filter(\.isInDisplayedMonth)
        #expect(cells.count == 61)
        #expect(Dictionary(uniqueKeysWithValues: cells.compactMap { cell in cell.holidayName.map { (cell.tradeDate.shortLabel, $0) } })
            == ["Nov 26": "Thanksgiving", "Dec 25": "Christmas"])
        #expect(cells.filter(\.isHalfDay).map(\.tradeDate.shortLabel) == ["Nov 27", "Dec 24"])
        #expect(cells.filter(\.isTradingDay).count == 20 + 22)
    }

    @Test("From midnight in New York on, PastAccount goes back through the fills of the sample day to what was held before them")
    func pastAccountOfTheSampleDay() throws {
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let now = CanonicalMarket.canonicalTimestamp
        let accountNow = CanonicalMarket.accountFigures(tick: 0), positionsNow = CanonicalMarket.positions(tick: 0)
        let past = PastAccount(
            accountNow: accountNow, positionsNow: positionsNow, executions: CanonicalMarket.executions,
            knownTradeDates: [CanonicalMarket.canonicalTradeDate], now: now, schedule: BarGenerator.sessionSchedule(for: nvda),
            countsCommissions: false // The invented account of the sample leaves commissions out of cash and average cost.
        )
        let priceAt: (Contract, Date) -> Double? = { contract, instant in
            let wall = EasternWallTime(date: instant), day = wall.calendarDate.mockDayOffset
            return contract.kind == .option
                ? ChainAndBookGenerator.heldOptionMark(dayOffset: day, minuteET: wall.minuteOfDay)
                : BarGenerator.price(symbol: contract.symbol, dayOffset: day, minuteET: wall.minuteOfDay)
        }

        // At the present moment nothing is taken back.
        let account = try #require(past.accountAt(now, priceAt: priceAt)), positions = try #require(past.positionsAt(now, priceAt: priceAt))
        #expect(account.netLiquidation == accountNow.netLiquidation && account.dayPnL == accountNow.dayPnL)
        #expect(account.realizedPnL == accountNow.realizedPnL)
        #expect(positions.map(\.id) == positionsNow.map(\.id) && positions.map(\.quantity) == positionsNow.map(\.quantity))

        // Midnight, then after AMD at 6:15 AM, after NVDA at 9:41 AM, after AAPL at 12:48 PM.
        for minute in [0, 360, 420, 575, 660, 767, 780] {
            let moment = BarGenerator.easternTimestamp(dayOffset: 0, minuteET: minute)
            let later = CanonicalMarket.executions.filter { $0.timestamp > moment }
            let then = try #require(past.positionsAt(moment, priceAt: priceAt))
            for position in positionsNow {
                let changed = later.filter { $0.contract.id == position.contract.id }.reduce(0) { $0 + ($1.side == .buy ? $1.quantity : -$1.quantity) }
                #expect(then.first { $0.id == position.id }?.quantity ?? 0 == position.quantity - changed, "\(position.id) at \(minute)")
            }
            let sold = CanonicalMarket.executions.filter { $0.timestamp <= moment }.compactMap(\.realizedPnL).reduce(0, +)
            #expect(try #require(past.accountAt(moment, priceAt: priceAt)).realizedPnL == sold, "at \(minute)")
        }

        // Fri Nov 27 is not covered: unknown, not empty.
        let friday = TradeDate(year: 2026, month: 11, day: 27)
        #expect(!past.isTradeDateKnown(friday))
        #expect(past.evaluate(at: friday.easternDate(hour: 13, minute: 0), priceAt: priceAt) == .unknownTradeDate(friday))
        #expect(past.positionsAt(friday.easternDate(hour: 13, minute: 0), priceAt: priceAt) == nil)
    }

    // MARK: - 2. `SimulatedBroker`: `tradingSchedule`, `volatilityHistory`, and `QuoteReaderRole` Line Shedding

    @Test("SimulatedBroker serves tradingSchedule for stocks, options, and indices and volatilityHistory for implied and realized kinds")
    func simulatedBrokerTradingScheduleAndVolatilityHistory() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let spx = try #require(CanonicalMarket.contract(for: "SPX"))
        let spyOption = try CanonicalMarket.optionContract(underlying: "SPY", expiry: "20261218", strike: 610, right: .call)
        let koOption = try Contract.option(underlying: "QCOM", expiry: "20261218", strike: 170, right: .call)

        // 1. `tradingSchedule` over last 10 trading days includes Black Friday half day (Nov 27) and omits Thanksgiving holiday (Nov 26),
        //    so `SessionSchedule.applyingHistoricalSchedule` reconstructs both accurately.
        let nvdaDays = try await broker.tradingSchedule(for: nvda, lastDays: 10)
        #expect(nvdaDays.count == 10)
        #expect(nvdaDays.last?.tradeDate == TradeDate(year: 2026, month: 12, day: 4))

        let thanksgiving = TradeDate(year: 2026, month: 11, day: 26)
        let blackFriday = TradeDate(year: 2026, month: 11, day: 27)
        #expect(!nvdaDays.contains { $0.tradeDate == thanksgiving })
        let bfSchedule = try #require(nvdaDays.first { $0.tradeDate == blackFriday })
        #expect(bfSchedule.regularCloseMinute == 780)
        #expect(bfSchedule.extendedCloseMinute == 1_020)

        let range = try #require(nvdaDays.first).tradeDate...nvdaDays.last!.tradeDate
        let applied = SessionSchedule.usEquities.applyingHistoricalSchedule(days: nvdaDays, coveredRange: range)
        #expect(!applied.isTradingDay(thanksgiving))
        #expect(applied.holidayName(on: thanksgiving) == "Thanksgiving")
        #expect(applied.isHalfDay(blackFriday))
        #expect(applied.regularCloseMinute(on: blackFriday) == 780)

        // Extended ETF option (`SPY`, regular close 4:15 PM = `975`) vs regular-only stock option (`QCOM`, `960`) vs index (`SPX`, `960`).
        let spyOptDays = try await broker.tradingSchedule(for: spyOption, lastDays: 5)
        #expect(spyOptDays.last?.regularCloseMinute == 975)
        #expect(spyOptDays.last?.extendedCloseMinute == 975)
        #expect(spyOptDays.last?.tradingIntervals.count == 2)

        let qcomOptDays = try await broker.tradingSchedule(for: koOption, lastDays: 5)
        #expect(qcomOptDays.last?.regularCloseMinute == 960)
        #expect(qcomOptDays.last?.tradingIntervals.count == 1)

        let spxDays = try await broker.tradingSchedule(for: spx, lastDays: 5)
        #expect(spxDays.last?.regularCloseMinute == 960)

        // 2. `volatilityHistory` for `.implied` and `.realized` matches `BarGenerator.volatilityHistory`.
        let impliedPts = try await broker.volatilityHistory(for: nvda, kind: .implied, lastDays: 60)
        let realizedPts = try await broker.volatilityHistory(for: nvda, kind: .realized, lastDays: 60)
        let canonicalPts = BarGenerator.volatilityHistory(symbol: "NVDA", days: 60)

        #expect(impliedPts.count == 60)
        #expect(realizedPts.count == 60)
        #expect(impliedPts.map(\.tradeDate) == canonicalPts.map(\.tradeDate))
        #expect(impliedPts.map(\.value) == canonicalPts.map(\.impliedVolatility))
        #expect(realizedPts.map(\.value) == canonicalPts.map(\.historicalVolatility))

        await broker.disconnect()
    }

    @Test("SimulatedSubscriptionTracker and SimulatedBroker shed alert-only quote lines first and restore them when foreground lines close")
    func quoteReaderRolesShedAlertOnlyLinesFirstAndRestore() async throws {
        // 1. Direct unit test of `SimulatedSubscriptionTracker` with a compact 3-line ceiling:
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
        let msft = try #require(CanonicalMarket.contract(for: "MSFT"))
        let tsla = try #require(CanonicalMarket.contract(for: "TSLA"))
        let amd = try #require(CanonicalMarket.contract(for: "AMD"))

        var tracker = SimulatedSubscriptionTracker(marketDataLinesLimit: 3)

        // Subscribe `NVDA` (.foreground, oldest!), `AAPL` (.foreground + .alert shared), and `MSFT` (.alert only, newest!).
        tracker.subscribeQuotes([nvda]) // default 1-arg means `.foreground`
        tracker.subscribeQuotes([aapl], for: .foreground)
        tracker.subscribeQuotes([aapl], for: .alert)
        tracker.subscribeQuotes([msft], for: .alert)

        #expect(tracker.quoteContracts.map(\.symbol) == ["NVDA", "AAPL", "MSFT"])
        #expect(tracker.quoteReaderCount(for: nvda, role: .foreground) == 1)
        #expect(tracker.quoteReaderCount(for: aapl) == 2)
        #expect(!tracker.isAlertOnlyQuote(aapl))
        #expect(tracker.isAlertOnlyQuote(msft))

        // Open 4th quote `TSLA` for `.foreground`: even though `NVDA` is older than `MSFT`, `MSFT` is alert-only and MUST go first!
        tracker.subscribeQuotes([tsla], for: .foreground)
        #expect(tracker.quoteContracts.map(\.symbol) == ["NVDA", "AAPL", "TSLA"])
        #expect(tracker.deferredAlertContracts.map(\.symbol) == ["MSFT"])

        // Requesting another alert-only quote `AMD` while all 3 lines are held by `.foreground` readers defers `AMD` without evicting UI data!
        let amdBatch = tracker.subscribeQuotes([amd], for: .alert)
        #expect(amdBatch.isEmpty)
        #expect(tracker.quoteContracts.map(\.symbol) == ["NVDA", "AAPL", "TSLA"])
        #expect(tracker.deferredAlertContracts.map(\.symbol) == ["MSFT", "AMD"])

        // `AAPL`'s `.foreground` reader leaves: `AAPL` stays active on its `.alert` lease, becoming alert-only!
        let promotedOnPartialRelease = tracker.unsubscribeQuotes([aapl], for: .foreground)
        #expect(promotedOnPartialRelease.isEmpty)
        #expect(tracker.isAlertOnlyQuote(aapl))

        // `NVDA` unsubscribes completely: capacity opens to 2/3, automatically promoting `MSFT` back onto an active line!
        let promoted = tracker.unsubscribeQuotes([nvda], for: .foreground)
        #expect(promoted.map(\.symbol) == ["MSFT"])
        #expect(tracker.quoteContracts.map(\.symbol) == ["AAPL", "TSLA", "MSFT"])
        #expect(tracker.deferredAlertContracts.map(\.symbol) == ["AMD"])

        // 2. End-to-end `SimulatedBroker` verification at the 100-line ceiling (99 foreground live bars + 1 alert-only quote -> new foreground quote sheds the alert-only quote first, then stopping a live bar restores it!).
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        let barContracts = CanonicalMarket.dataKitStockAndETFSymbols.prefix(25).compactMap { CanonicalMarket.contract(for: $0) }
        #expect(barContracts.count == 25)
        // Register 99 live-bar streams (25 x 3 + 24 x 1 = 99 lines).
        for interval in [BarInterval.minute1, .minute5, .minute15] {
            for c in barContracts {
                _ = try await broker.bars(contract: c, interval: interval, query: .latest(count: 3), extendedHours: false, keepUpToDate: true)
            }
        }
        for c in barContracts.prefix(24) {
            _ = try await broker.bars(contract: c, interval: .minute30, query: .latest(count: 3), extendedHours: false, keepUpToDate: true)
        }
        #expect((await broker.gatewayInfo()).budget.liveBarStreamsUsed == 99)

        // Line 100: alert-only quote on `WMT`.
        let wmt = try #require(CanonicalMarket.contract(for: "WMT"))
        let lly = try #require(CanonicalMarket.contract(for: "LLY"))
        await broker.subscribeQuotes([wmt], for: .alert)
        let budgetAt100 = (await broker.gatewayInfo()).budget
        #expect(budgetAt100.marketDataLinesUsed == 100)
        #expect(budgetAt100.liveBarStreamsUsed == 99)

        // Line 101: foreground quote on `LLY` MUST shed alert-only `WMT` first (preserving all 99 live-bar streams!).
        await broker.subscribeQuotes([lly], for: .foreground)
        let budgetAfterForeground = (await broker.gatewayInfo()).budget
        #expect(budgetAfterForeground.marketDataLinesUsed == 100)
        #expect(budgetAfterForeground.liveBarStreamsUsed == 99)

        // Stopping one live-bar stream frees a slot and promotes `WMT`'s deferred alert quote back to active!
        await broker.stopLiveBars(contract: barContracts[0], interval: .minute1, extendedHours: false)
        let budgetAfterStop = (await broker.gatewayInfo()).budget
        #expect(budgetAfterStop.liveBarStreamsUsed == 98)
        #expect(budgetAfterStop.marketDataLinesUsed == 100) // 98 live bars + `LLY` foreground + `WMT` restored alert!

        await broker.disconnect()
    }

    @Test("The invented history of the simulated market is one statement of the prototype: 99 trades, nothing of today")
    func sampleStatements() async throws {
        let statements = await SimulatedBroker(clock: TestClock()).sampleStatements()
        let statement = try #require(statements.first)
        #expect(statements.count == 1 && statement.trades.count == 99)
        #expect(statement.account == CanonicalMarket.accountId)
        #expect(statement.period.upperBound == TradeDate(year: 2026, month: 11, day: 30))
        #expect(statement.trades.allSatisfy { statement.period.contains($0.tradeDate) })
        // Each of them can be replayed: the simulated market has prices for its symbol on its day.
        #expect(statement.trades.allSatisfy {
            BarGenerator.dayStats(symbol: $0.contract.symbol, dayOffset: $0.tradeDate.mockDayOffset) != nil
        })
    }
}
