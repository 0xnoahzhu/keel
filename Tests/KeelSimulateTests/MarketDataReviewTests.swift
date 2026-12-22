import Foundation
import Testing
@testable import KeelDomain
@testable import KeelSimulate

/// The findings of the reviews of `T13` and `T21` that concern the simulated market data (`docs/dev/reviews/`), one test per fault.
@Suite("KeelSimulate T24 — Bars, Searches, Replayed Positions, Option Model, Books, and Prints")
struct MarketDataReviewTests {

    // MARK: - Shared Fixtures

    private static func stock(_ symbol: String) throws -> Contract {
        try #require(CanonicalMarket.contract(for: symbol))
    }

    private static func offset(_ month: Int, _ day: Int) -> Int {
        TradeDate(year: 2026, month: month, day: day).mockDayOffset
    }

    /// Eastern time of a day of 2026.
    private static func moment(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int, second: Int = 0) -> Date {
        TradeDate(year: 2026, month: month, day: day).easternDate(hour: hour, minute: minute, second: second)
    }

    private static func bars(
        _ contract: Contract,
        _ interval: BarInterval,
        endingAt end: Date,
        count: Int? = nil
    ) -> [Bar] {
        BarGenerator.bars(contract: contract, interval: interval, query: .ending(at: end, count: count), extendedHours: true)
    }

    // MARK: - T13 Finding 2: Bars

    @Test("Option bars of hours and of seconds keep their own length")
    func optionBarsKeepTheirLength() {
        func gaps(_ interval: BarInterval, _ query: BarQuery) -> [TimeInterval] {
            let bars = BarGenerator.bars(
                contract: CanonicalMarket.heldTSLAPutContract, interval: interval, query: query, extendedHours: false
            )
            #expect(bars.allSatisfy { $0.interval == interval })
            return zip(bars, bars.dropFirst()).map { $1.timestamp.timeIntervalSince($0.timestamp) }
        }
        #expect(gaps(.hour1, .mockDayOffset(-1)) == Array(repeating: 3_600, count: 6))
        #expect(gaps(.hour4, .mockDayOffset(-1)) == [14_400])
        #expect(gaps(.second15, .latest(count: 8)) == Array(repeating: 15, count: 7))
    }

    @Test("An option has no bars after the close of its expiration day, and a count reaches back to the last real ones")
    func optionBarsEndWithTheExpiration() throws {
        let expired = try Contract.option(underlying: "NVDA", expiry: "20261127", strike: 180.0, right: .put)
        func bars(_ interval: BarInterval, _ query: BarQuery) -> [Bar] {
            BarGenerator.bars(contract: expired, interval: interval, query: query, extendedHours: true)
        }
        #expect(!bars(.minute30, .tradeDay(TradeDate(year: 2026, month: 11, day: 25))).isEmpty)
        #expect(bars(.minute30, .tradeDay(.canonicalMockToday)).isEmpty)
        #expect(bars(.minute30, .tradeDay(TradeDate(year: 2026, month: 11, day: 30))).isEmpty)

        // Fri Nov 27 was a half day: the last trade is before 1:00 PM.
        #expect(bars(.minute30, .latest(count: 5)).map(\.timestamp).last == Self.moment(11, 27, 12, 30))
        #expect(bars(.minute30, .latest(count: 5)).count == 5)
        #expect(bars(.second15, .latest(count: 4)).map(\.timestamp).last == Self.moment(11, 27, 12, 59, second: 45))

        // One minute before the end nothing is left but the intrinsic value.
        let last = try #require(bars(.minute1, .latest(count: 1)).last)
        let spot = try #require(BarGenerator.price(symbol: "NVDA", dayOffset: Self.offset(11, 27), minuteET: 780))
        #expect(abs(last.close - max(0.01, 180.0 - spot)) < 0.15)

        // The last trade is at the end of the option's own regular session: 4:15 PM for SPY, 4:00 PM for NVDA.
        for (underlying, strike, lastBar) in [("SPY", 600.0, Self.moment(11, 20, 16, 0)), ("NVDA", 180.0, Self.moment(11, 20, 15, 45))] {
            let option = try Contract.option(underlying: underlying, expiry: "20261120", strike: strike, right: .put)
            let bars = BarGenerator.bars(contract: option, interval: .minute15, query: .latest(count: 3), extendedHours: true)
            #expect(bars.last?.timestamp == lastBar, "\(underlying)")
        }
    }

    @Test("Bars that end on a closed evening, a weekend or a holiday stop at that moment")
    func barsEndingWhileTheMarketIsClosed() throws {
        let nvda = try Self.stock("NVDA")

        // Fri Nov 20, 9:30 PM: the week is over, Friday's after-hours session was the last one.
        #expect(Self.bars(nvda, .minute15, endingAt: Self.moment(11, 20, 21, 30), count: 12).map(\.timestamp).last == Self.moment(11, 20, 19, 45))
        // Sat Nov 28, 9:30 PM and Sun Nov 29, 5:00 PM: Friday was a half day and ended at 5:00 PM.
        let saturday = Self.bars(nvda, .minute15, endingAt: Self.moment(11, 28, 21, 30), count: 12)
        #expect(saturday.count == 12)
        #expect(saturday.last?.timestamp == Self.moment(11, 27, 16, 45))
        #expect(Self.bars(nvda, .minute15, endingAt: Self.moment(11, 29, 17, 0)).last?.timestamp == Self.moment(11, 27, 16, 45))
        // Thu Jul 2, 9:30 PM: Friday is the holiday, Monday's first session begins on Sunday evening. Thursday was a half day too.
        let holiday = Self.bars(nvda, .minute30, endingAt: Self.moment(7, 2, 21, 30), count: 10)
        #expect(holiday.count == 10)
        #expect(holiday.last?.timestamp == Self.moment(7, 2, 16, 30))
    }

    @Test("Bars that end in an evening session hold that session up to its minute")
    func barsEndingInAnEveningSession() throws {
        let nvda = try Self.stock("NVDA")

        // Sun Nov 29: Early for Monday runs from 6:00 PM.
        let sunday = Self.bars(nvda, .minute15, endingAt: Self.moment(11, 29, 19, 0))
        #expect(sunday.map(\.timestamp) == [0, 15, 30, 45].map { Self.moment(11, 29, 18, $0) })
        #expect(sunday.allSatisfy { $0.session == SessionKind.early.rawValue && $0.tradeDayOffset == -4 })
        // Wed Dec 2, 9:30 PM: Early and the first half hour of the overnight session of Thursday.
        let wednesday = Self.bars(nvda, .minute15, endingAt: Self.moment(12, 2, 21, 30))
        #expect(wednesday.count == 6)
        #expect(wednesday.last?.timestamp == Self.moment(12, 2, 21, 15))
        // An end that is still to come: the newest bars there are.
        #expect(Self.bars(nvda, .minute15, endingAt: Self.moment(12, 6, 19, 0), count: 4).last?.timestamp == Self.moment(12, 4, 13, 45))
    }

    @Test("A number of trading days means all bars of these days")
    func barsOfTradingDays() throws {
        let nvda = try Self.stock("NVDA")
        func bars(_ contract: Contract, _ interval: BarInterval, _ query: BarQuery, extendedHours: Bool = false) -> [Bar] {
            BarGenerator.bars(contract: contract, interval: interval, query: query, extendedHours: extendedHours)
        }

        // Four full days of seven hours and today's five up to 1:52 PM.
        let hours = bars(nvda, .hour1, BarQuery(durationTradingDays: 5))
        #expect(hours.count == 33)
        #expect(Set(hours.compactMap(\.tradeDayOffset)) == [0, -1, -2, -3, -4])
        #expect(bars(nvda, .hour4, BarQuery(durationTradingDays: 5)).count == 10)
        #expect(bars(CanonicalMarket.heldTSLAPutContract, .hour1, BarQuery(durationTradingDays: 5)).count == 33)
        #expect(bars(try Self.stock("SPX"), .hour1, BarQuery(durationTradingDays: 5)).count == 33)

        // With the other sessions, from the evening before.
        let around = bars(nvda, .hour1, BarQuery(durationTradingDays: 2), extendedHours: true)
        #expect(Set(around.compactMap(\.tradeDayOffset)) == [0, -1])
        #expect(around.first?.timestamp == Self.moment(12, 2, 20, 0))

        // Two bars of 30 seconds for each of today's 262 minutes.
        #expect(bars(nvda, .second30, BarQuery(durationTradingDays: 1)).count == 524)
        #expect(bars(CanonicalMarket.heldTSLAPutContract, .second30, BarQuery(durationTradingDays: 1)).count == 524)

        // A count is still the most that comes back, and an end counts the days back from there.
        #expect(bars(nvda, .hour1, BarQuery(maxCount: 6, durationTradingDays: 5)) == Array(hours.suffix(6)))
        let toMonday = bars(nvda, .hour1, .ending(at: Self.moment(11, 30, 12, 0), durationTradingDays: 2))
        #expect(Set(toMonday.compactMap(\.tradeDayOffset)) == [-4, -7])
        #expect(toMonday.last?.timestamp == Self.moment(11, 30, 11, 30))
    }

    @Test("The bars of seconds hold all the volume of their minute")
    func barsOfSecondsKeepTheVolume() throws {
        for contract in [try Self.stock("NVDA"), CanonicalMarket.heldTSLAPutContract] {
            func bars(_ interval: BarInterval, count: Int) -> [Bar] {
                BarGenerator.bars(contract: contract, interval: interval, query: .latest(count: count), extendedHours: false)
            }
            let minutes = bars(.minute1, count: 5)
            #expect(minutes.count == 5)
            for (interval, perMinute) in [(BarInterval.second15, 4), (.second30, 2)] {
                let pieces = bars(interval, count: 5 * perMinute)
                let sums = (0..<5).map { index in pieces[(index * perMinute)..<((index + 1) * perMinute)].reduce(0) { $0 + $1.volume } }
                #expect(sums == minutes.map(\.volume))
            }
        }
    }

    @Test("A minute without a trade gives flat bars of seconds")
    func barsOfSecondsStayFlatWithoutATrade() {
        // Thu 9:29 PM: nobody trades PLD overnight.
        let bars = BarGenerator.bars(symbol: "PLD", interval: .second15, dayOffset: 0, untilMinuteET: -150, count: 4)
        #expect(bars.count == 4)
        #expect(bars.allSatisfy { $0.volume == 0 && $0.open == $0.close && $0.high == $0.open && $0.low == $0.open })
    }

    @Test("The volume by price of an option is made of its own prices")
    func volumeProfileOfAnOption() {
        let put = CanonicalMarket.heldTSLAPutContract
        let profile = BarGenerator.volumeProfile(contract: put)
        #expect(profile.count == 24)
        #expect(profile.allSatisfy { $0.price > 0 && $0.price < 30.0 })
        let traded = BarGenerator.bars(contract: put, interval: .minute1, query: .latest(), extendedHours: false)
        #expect(profile.reduce(0.0) { $0 + $1.size } == Double(traded.reduce(0) { $0 + $1.volume }))
        // A Saturday shows Friday, for the option as for the shares.
        #expect(BarGenerator.volumeProfile(contract: put, dayOffset: -6) == BarGenerator.volumeProfile(contract: put, dayOffset: -7))
    }

    @Test("Sparklines and volume by price stay within the days there is data for")
    func daysWithoutDataAreClamped() throws {
        let oldest = BarGenerator.tradingDayOffsets[BarGenerator.maxHistoricalDailyBars]
        for (asked, shown) in [(40, 0), (Int.max, 0), (oldest - 200, oldest), (Int.min, oldest)] {
            let line = BarGenerator.sparkline(symbol: "NVDA", dayOffset: asked)
            #expect(line.count == 40)
            #expect(line == BarGenerator.sparkline(symbol: "NVDA", dayOffset: shown))
            for regular in [true, false] {
                let profile = BarGenerator.volumeProfile(symbol: "NVDA", dayOffset: asked, regularHoursOnly: regular)
                #expect(profile.count == 24)
                #expect(profile == BarGenerator.volumeProfile(symbol: "NVDA", dayOffset: shown, regularHoursOnly: regular))
            }
        }
    }

    @Test("The search for a trading day ends at the edges of the calendar")
    func tradingDaySearchAtTheEdges() {
        #expect(BarGenerator.previousTradingDay(before: .min) == BarGenerator.dayMinOffset)
        #expect(BarGenerator.nextTradingDay(after: .max) == BarGenerator.dayMaxOffset)
        #expect(BarGenerator.isTradingDay(dayOffset: BarGenerator.previousTradingDay(before: .max)))
        #expect(BarGenerator.isTradingDay(dayOffset: BarGenerator.nextTradingDay(after: .min)))
        #expect(BarGenerator.previousTradingDay(before: 0) == -1)
        #expect(BarGenerator.nextTradingDay(after: 0) == 3)
    }

    // MARK: - T13 Finding 3: Searches, Market Strip, Replayed Positions, Finished Orders

    @Test("A company is found by its name as it is written")
    func searchByPunctuatedName() {
        func found(_ query: String) -> [String] {
            CanonicalMarket.searchSymbols(query: query).map(\.symbol)
        }
        #expect(found("Amazon.com").first == "AMZN")
        #expect(found("S&P").prefix(2) == ["SPX", "SPY"])
        #expect(found("Chase & Co").first == "JPM")
        #expect(found("JPMorgan Chase").first == "JPM")
        #expect(found("20-Year").first == "TLT")
        #expect(found("20+ Year").first == "TLT")
        #expect(found("brk.b").first == "BRK B")
        #expect(found("&").isEmpty)
    }

    @Test("The list of the lock screen is searched by the name as it is written")
    func lockSearchByPunctuatedName() {
        func found(_ query: String) -> [String] {
            CanonicalMarket.searchLockCatalog(query: query).map(\.symbol)
        }
        #expect(found("Amazon.com") == ["AMZN"])
        #expect(found("S&P") == ["SPY"])
        #expect(found("Chase & Co") == ["JPM"])
        #expect(found("brk.b") == ["BRK B"])
        #expect(found("&").isEmpty)
    }

    @Test("No cell of the market strip moves while the market is closed")
    func marketStripWhileClosed() {
        // A Saturday morning and Christmas.
        for (day, minute) in [(1, 600), (Self.offset(12, 25), 660)] {
            let still = CanonicalMarket.marketStrip(tick: 0, minuteET: minute, dayOffset: day)
            #expect(still.map(\.symbol) == ["SPY", "QQQ", "IWM", "VIX"])
            for tick in [1, 5, 7] {
                let cells = CanonicalMarket.marketStrip(tick: tick, minuteET: minute, dayOffset: day)
                #expect(cells == still)
                #expect(cells.allSatisfy { $0.isClosed && $0.tickDirection == 0 })
            }
        }
        // In the evening the funds trade, only the VIX stands still.
        let evening = (0...7).map { CanonicalMarket.marketStrip(tick: $0, minuteET: 1_230, dayOffset: 3) }
        #expect(Set(evening.map { $0[0].last }).count > 1)
        #expect(Set(evening.map { $0[3].last }).count == 1)
    }

    @Test("The positions of the present moment are the same in the replay")
    func replayedPositionsOfNow() {
        #expect(CanonicalMarket.positionsAt(dayOffset: 0, minuteET: 832) == CanonicalMarket.positions(tick: 0))
    }

    @Test("A replayed position knows what its own day realized")
    func replayedRealizedPnL() {
        func realized(_ id: String, _ day: Int, _ minute: Int) -> Double? {
            CanonicalMarket.positionsAt(dayOffset: day, minuteET: minute).first { $0.id == id }?.realizedPnL
        }
        // MSFT was sold on Thursday at 3:12 PM, AMD on Monday at 3:58 PM, AAPL today at 12:48 PM.
        #expect(realized("MSFT", -1, 960) == 904.00)
        #expect(realized("MSFT", -1, 911) == nil)
        #expect(realized("AMD", -4, 960) == 1_429.00)
        #expect(realized("AMD", -1, 960) == nil)
        #expect(realized("AAPL", 0, 767) == nil)
        // Thursday's trade date ends at 8:00 PM.
        #expect(realized("MSFT", -1, 1_199) == 904.00)
        #expect(realized("MSFT", -1, 1_201) == nil)
    }

    @Test("A replayed position is measured from the close before its own day")
    func replayedPreviousClose() throws {
        func previousClose(_ id: String, _ day: Int, _ minute: Int) -> Double? {
            CanonicalMarket.positionsAt(dayOffset: day, minuteET: minute).first { $0.id == id }?.previousClose
        }
        #expect(previousClose("MSFT", -1, 960) == 451.30)
        #expect(previousClose("TSLA-P340", -1, 960) == ChainAndBookGenerator.heldOptionMark(dayOffset: -2, minuteET: 960))
        // On Thursday evening the trade date is Friday, and Thursday's close is the one before it.
        let friday = CanonicalMarket.positions(tick: 0).first { $0.id == "MSFT" }?.previousClose
        #expect(previousClose("MSFT", -1, 1_230) == friday)
        // Monday is measured from the early close of the Friday after Thanksgiving.
        #expect(previousClose("NVDA", -4, 700) == BarGenerator.price(symbol: "NVDA", dayOffset: -7, minuteET: 780))
    }

    @Test("A replayed option carries the greeks of its moment")
    func replayedGreeks() throws {
        let put = try #require(CanonicalMarket.positionsAt(dayOffset: -1, minuteET: 960).first { $0.id == "TSLA-P340" })
        let greeks = try #require(put.greeks)
        #expect(greeks.optionPrice == put.marketPrice)
        #expect(greeks.underlyingPrice == BarGenerator.price(symbol: "TSLA", dayOffset: -1, minuteET: 960))
        let delta = try #require(greeks.delta)
        #expect(delta > -0.6 && delta < -0.2)
        #expect(CanonicalMarket.positionsAt(dayOffset: -1, minuteET: 960).filter { $0.greeks != nil }.count == 1)
    }

    @Test("A finished order names the option it was for, and an order cancelled in the evening belongs to the next trade date")
    func finishedOrdersOfATradeDate() throws {
        let wednesday = CanonicalMarket.completedOrders(onTradeDay: -2, fills: CanonicalMarket.rawFills, cancellations: [])
        #expect(wednesday.map(\.order.contract.id).contains(CanonicalMarket.heldTSLAPutContract.id))
        #expect(!wednesday.map(\.order.contract.id).contains(try Self.stock("TSLA").id))

        let evening = CanonicalCancelledOrder(
            id: "c-evening",
            orderId: 4_160,
            dayOffset: -1,
            tradeDayOffset: 0,
            minuteET: 1_230,
            timestamp: BarGenerator.easternTimestamp(dayOffset: -1, minuteET: 1_230),
            contract: try Self.stock("NVDA"),
            side: .buy,
            orderType: "LMT",
            limitPrice: 180.00,
            auxPrice: nil,
            quantity: 10,
            tif: .gtc,
            reason: "Cancelled by Trader",
            source: .ibGateway
        )
        #expect(CanonicalMarket.completedOrders(onTradeDay: 0, fills: [], cancellations: [evening]).map(\.order.id) == ["c-evening"])
        #expect(CanonicalMarket.completedOrders(onTradeDay: -1, fills: [], cancellations: [evening]).isEmpty)
        #expect(CanonicalMarket.completedOrdersToday.map(\.order.id) == ["done-f1", "done-f2", "done-f3", "c1", "c2"])
    }

    // MARK: - T13 Finding 4: Option Model, Quotes at a Fill, Expirations, Articles

    @Test("The venues of an option's book are drawn from any seed")
    func venueIndexOfAnySeed() {
        for seed in [Int32.min, -1, 0, 1, .max] {
            #expect((0..<7).contains(ChainAndBookGenerator.firstVenueIndex(seed: seed, count: 7)))
        }
    }

    @Test("There is no quote at a fill for an unknown underlying or after the option's last trade")
    func quoteAtFillNeedsAMarket() throws {
        let unknown = try Contract.option(underlying: "ZZZZ", expiry: "20261218", strike: 100.0, right: .call)
        #expect(ChainAndBookGenerator.quoteAtFill(contract: unknown, at: CanonicalMarket.canonicalTimestamp) == nil)
        #expect(ChainAndBookGenerator.orderBook(contract: unknown).asks.isEmpty)
        #expect(ChainAndBookGenerator.timeAndSales(contract: unknown).isEmpty)

        // Fri Nov 27 closed at 1:00 PM.
        let expired = try Contract.option(underlying: "NVDA", expiry: "20261127", strike: 180.0, right: .put)
        #expect(ChainAndBookGenerator.quoteAtFill(contract: expired, at: Self.moment(11, 27, 12, 0)) != nil)
        #expect(ChainAndBookGenerator.quoteAtFill(contract: expired, at: Self.moment(11, 27, 13, 30)) == nil)
        #expect(ChainAndBookGenerator.quoteAtFill(contract: expired, at: Self.moment(11, 30, 10, 0)) == nil)
        // On a full day options on SPY trade until 4:15 PM.
        let spy = try Contract.option(underlying: "SPY", expiry: "20261120", strike: 600.0, right: .put)
        #expect(ChainAndBookGenerator.quoteAtFill(contract: spy, at: Self.moment(11, 20, 16, 10)) != nil)
        #expect(ChainAndBookGenerator.quoteAtFill(contract: spy, at: Self.moment(11, 20, 16, 16)) == nil)

        let sold = try #require(CanonicalMarket.executions.first { $0.id == "f6" })
        let snapshot = try #require(ChainAndBookGenerator.quoteAtFill(contract: sold.contract, at: sold.timestamp))
        #expect(snapshot.bid > 0 && snapshot.ask > snapshot.bid)
    }

    @Test("The option model refuses figures that cannot be", arguments: [
        (price: -1.0, volatility: nil, spot: 346.77),
        (price: 0.0, volatility: nil, spot: 346.77),
        (price: .infinity, volatility: nil, spot: 346.77),
        (price: .nan, volatility: nil, spot: 346.77),
        (price: nil, volatility: .nan, spot: 346.77),
        (price: nil, volatility: -0.2, spot: 346.77),
        (price: nil, volatility: 0.45, spot: -10.0),
        (price: nil, volatility: 0.45, spot: .nan),
        // More than the strike is worth, for a put.
        (price: 341.0, volatility: nil, spot: 346.77)
    ] as [(price: Double?, volatility: Double?, spot: Double)])
    func optionModelRefuses(_ input: (price: Double?, volatility: Double?, spot: Double)) {
        #expect(throws: BrokerError.self) {
            _ = try ChainAndBookGenerator.calculateOptionModel(
                contract: CanonicalMarket.heldTSLAPutContract, optionPrice: input.price, impliedVol: input.volatility, spot: input.spot
            )
        }
    }

    @Test("The option model refuses a call below its intrinsic value and an underlying nobody knows")
    func optionModelNeedsAPriceItCanReach() throws {
        let deepCall = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 300.0, right: .call)
        #expect(throws: BrokerError.self) {
            _ = try ChainAndBookGenerator.calculateOptionModel(contract: deepCall, optionPrice: 1.00, impliedVol: nil, spot: 346.77)
        }
        let unknown = try Contract.option(underlying: "ZZZZ", expiry: "20261218", strike: 100.0, right: .call)
        #expect(throws: BrokerError.unknownSymbol("ZZZZ")) {
            _ = try ChainAndBookGenerator.calculateOptionModel(contract: unknown, optionPrice: nil, impliedVol: 0.30, spot: 0.0)
        }
        // Without a price of the shares the model takes the last one it knows.
        let priced = try ChainAndBookGenerator.calculateOptionModel(
            contract: CanonicalMarket.heldTSLAPutContract, optionPrice: nil, impliedVol: nil, spot: 0.0
        )
        #expect(priced.optionPrice == 8.95)
    }

    @Test("The price of the option model belongs to the volatility it was given")
    func optionModelPriceFollowsTheVolatility() throws {
        let model = try ChainAndBookGenerator.calculateOptionModel(
            contract: CanonicalMarket.heldTSLAPutContract,
            optionPrice: 25.00,
            impliedVol: ChainAndBookGenerator.heldOptionSolvedIV,
            spot: 346.77
        )
        #expect(model.optionPrice == 8.95)
        #expect(model.greeks.optionPrice == 8.95)
    }

    @Test("An expiration is understood the way IB writes it")
    func expirationsAsIBWritesThem() throws {
        let written = "20261218 16:00:00 US/Eastern"
        #expect(ChainAndBookGenerator.optionChain(underlying: "TSLA", expiryId: written)?.expiryId == "20261218")
        #expect(ChainAndBookGenerator.optionQuote(underlying: "TSLA", expiryId: written, strike: 340.0, right: .put)?.markPrice == 8.95)
        // In the evening after the close as well, where the contract's own hours decide.
        let evening = ChainAndBookGenerator.optionQuote(
            underlying: "TSLA", expiryId: written, strike: 340.0, right: .put, at: Self.moment(12, 3, 18, 0)
        )
        #expect(evening?.previousClose == 8.85)
        #expect(evening?.markPrice == ChainAndBookGenerator.optionQuote(
            underlying: "TSLA", expiryId: "20261218", strike: 340.0, right: .put, at: Self.moment(12, 3, 18, 0)
        )?.markPrice)
    }

    @Test("An article needs its provider")
    func articlesNeedAProvider() throws {
        #expect(throws: BrokerError.articleNotFound(providerCode: "", articleId: "h1")) {
            _ = try NewsAndScannerDataset.article(providerCode: "   ", articleId: "h1")
        }
        let headline = try #require(NewsAndScannerDataset.allHeadlines.first)
        #expect(try NewsAndScannerDataset.article(providerCode: headline.providerCode, articleId: headline.articleId).headline == headline.headline)
    }

    // MARK: - T21 Findings 2 and 4: Prints, Books, Hours of a Contract

    private static func call(_ underlying: String, _ strike: Double) throws -> Contract {
        try CanonicalMarket.optionContract(underlying: underlying, expiry: "20261218", strike: strike, right: .call)
    }

    @Test("The prints of an option are tagged by its own hours")
    func optionPrintsFollowTheirOwnHours() throws {
        // Tick 5,400 is 4:07 PM: options on SPY still trade in regular hours, those on AAPL after hours, those on QCOM have closed.
        func sessions(_ contract: Contract) -> [String?] {
            ChainAndBookGenerator.timeAndSales(contract: contract, tick: 5_400, count: 3).map(\.session)
        }
        #expect(sessions(try Self.call("SPY", 615.0)) == Array(repeating: SessionKind.regular.rawValue, count: 3))
        #expect(sessions(try Self.call("AAPL", 220.0)) == Array(repeating: SessionKind.after.rawValue, count: 3))
        #expect(sessions(try Self.call("QCOM", 175.0)).isEmpty)
    }

    @Test("The prints of an option at a given moment end at the opening of its session")
    func optionPrintsAtAMoment() throws {
        func prints(_ contract: Contract, _ moment: Date, count: Int = 1) -> [TradePrint] {
            ChainAndBookGenerator.timeAndSales(contract: contract, tick: 0, count: count, at: moment)
        }
        let spy = try Self.call("SPY", 615.0), aapl = try Self.call("AAPL", 220.0), qcom = try Self.call("QCOM", 175.0)
        // 8:00 AM: AAPL options have a session before the open, QCOM options do not.
        #expect(prints(qcom, Self.moment(12, 4, 8, 0)).isEmpty)
        #expect(prints(aapl, Self.moment(12, 4, 8, 0)).map(\.session) == [SessionKind.pre.rawValue])
        let late = prints(spy, Self.moment(12, 4, 16, 5))
        #expect(late.map(\.session) == [SessionKind.regular.rawValue])
        #expect(late.map(\.timestamp) == [Self.moment(12, 4, 16, 5)])
        // Three seconds after the open there are three prints, however many are asked for.
        #expect(prints(qcom, Self.moment(12, 4, 9, 30, second: 3), count: 10).map(\.timestamp) == [
            Self.moment(12, 4, 9, 30, second: 3), Self.moment(12, 4, 9, 30, second: 1), Self.moment(12, 4, 9, 30)
        ])
        #expect(prints(spy, Self.moment(12, 5, 11, 0)).isEmpty)
        // Without a moment nothing changes: the newest print is the one of the tick.
        #expect(ChainAndBookGenerator.timeAndSales(contract: spy, tick: 0, count: 30).map(\.timestamp).first == CanonicalMarket.canonicalTimestamp)
        #expect(ChainAndBookGenerator.timeAndSales(contract: spy, tick: 0, count: 30).count == 30)
    }

    @Test("An option nobody bids for has no bids in its book")
    func bookWithoutABid() throws {
        let chain = try #require(ChainAndBookGenerator.optionChain(underlying: "NVDA", expiryId: "20261204"))
        let row = try #require(chain.rows.first { $0.put.bid == 0 })
        let contract = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261204", strike: row.strike, right: .put)
        // The chain's own moment, one tick with a time, and a minute later.
        for moment in [nil, Self.moment(12, 4, 13, 52), Self.moment(12, 4, 13, 53)] {
            let book = ChainAndBookGenerator.orderBook(contract: contract, tick: 0, levels: 5, at: moment)
            #expect(book.bids.isEmpty)
            #expect(book.asks.count == 5)
            #expect(book.asks.first?.price == row.put.ask)
        }
        // One that has a bid keeps its five levels.
        #expect(ChainAndBookGenerator.orderBook(contract: CanonicalMarket.heldTSLAPutContract, levels: 5).bids.count == 5)
    }

    @Test("The details of a stock keep the hours its contract brought along")
    func contractDetailsKeepTheirHours() throws {
        let known = try Self.stock("NVDA")
        let trading = "20261207:0400-20261207:1700", liquid = "20261207:0930-20261207:1300"
        let given = try Contract(
            conId: known.conId, symbol: known.symbol, name: known.name, kind: known.kind, primaryExchange: known.primaryExchange,
            tradingHours: trading, liquidHours: liquid
        )
        let details = try CanonicalMarket.contractMetadata(for: given)
        #expect(details.tradingHours == trading)
        #expect(details.liquidHours == liquid)
        #expect(details.contract.liquidHours == liquid)
        #expect(details.schedule.regularCloseMinute(on: TradeDate(year: 2026, month: 12, day: 7)) == 780)
        #expect(details.contract.supportedOrderTypes == known.supportedOrderTypes)

        // Without hours of its own the contract has the usual ones.
        let usual = try CanonicalMarket.contractMetadata(for: known)
        #expect(usual.tradingHours == known.tradingHours)
        #expect(usual.schedule.regularCloseMinute(on: TradeDate(year: 2026, month: 12, day: 7)) == 960)
    }
}
