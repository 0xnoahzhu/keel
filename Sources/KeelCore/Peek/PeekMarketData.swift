import Foundation
import KeelDomain

// MARK: - What the Panel Knows About a Symbol

/// What is known about a stock, ETF or index: IB's facts, or as long as they are on their way the contract that is already known.
///
/// A value that has not arrived is `nil`; the panel shows `—` for it.
internal struct PeekInstrument: Sendable {
    let symbol: String
    let name: String
    let kind: AssetKind
    let primaryExchange: String?
    let industry: String?
    let dividend: DividendInfo?
    let earnings: EarningsEstimate?
    let averageVolume: Int?
    var impliedVolatility: Double?
    var historicalVolatility: Double?
    private(set) var shortableShares: Int?
    let week52: Week52Range?
    let proxyETFSymbol: String?
    /// IBKR has said that no dividend is expected (`A92`).
    let expectsNoDividend: Bool
    /// IB's facts have arrived, so that a value they leave out does not exist.
    let hasFacts: Bool

    /// For a replay: IBKR says these for this moment only, and they are not shown under the clock of another one (`A108`).
    func withoutFiguresOfNow() -> PeekInstrument {
        var past = self
        past.impliedVolatility = nil
        past.historicalVolatility = nil
        past.shortableShares = nil
        return past
    }

    init(symbol: String, contract: Contract?, facts: ContractMetadata?, today: TradeDate?) {
        let source = facts?.contract ?? contract
        hasFacts = facts != nil
        self.symbol = symbol
        // An empty name is no name: the symbol stands there, as in the lists.
        name = [source?.name, contract?.name].lazy.compactMap { $0 }.first { !$0.isEmpty } ?? symbol
        kind = source?.kind ?? .stock
        primaryExchange = source?.primaryExchange ?? contract?.primaryExchange
        industry = source?.category ?? source?.industry
        switch facts?.nextDividend(on: today) {
        case .expected(let next): (dividend, expectsNoDividend) = (next, false)
        case .some(.none): (dividend, expectsNoDividend) = (nil, true)
        case .unknown: (dividend, expectsNoDividend) = (nil, false)
        case nil: (dividend, expectsNoDividend) = (source?.dividend, false)
        }
        earnings = facts?.earnings ?? source?.earnings
        averageVolume = facts?.averageVolume
        impliedVolatility = facts?.optionImpliedVolatility
        historicalVolatility = facts?.historicalVolatility
        shortableShares = facts?.shortableShares
        if let high = facts?.week52High, let low = facts?.week52Low {
            week52 = Week52Range(high: high, low: low)
        } else {
            week52 = nil
        }
        proxyETFSymbol = source?.proxyETFSymbol
            ?? (source?.kind == .index ? Self.trackingETF[symbol] : nil)
    }

    /// The ETF that follows an index, for the button that leads from the index to something that can be traded.
    private static let trackingETF: [String: String] = ["SPX": "SPY", "NDX": "QQQ", "RUT": "IWM", "DJX": "DIA"]
}

// MARK: - The Series the Panel Asks For

/// The bar series of the panel. The needs and the pictures take their keys from here, so that what is drawn is what was asked for.
internal enum PeekBarSeries: Sendable, Hashable {
    /// 5-minute bars of the trade date on screen.
    case today
    /// 1-minute bars of the trade date that is replayed: its price is read from them, as in the lists.
    case minutes
    /// 5-minute bars of one past trade date.
    case day(TradeDate)
    /// 30-minute bars of five trade dates.
    case fiveDays
    /// Daily bars of a year.
    case daily

    static let dailyCount = 252
    /// The longest trade date, a Monday from Sunday 6:00 PM on, has 312 bars. Without a count the hub asks for fewer than a day has.
    static let dayCount = 320

    /// - Parameter replayDate: the trade date that is replayed, `nil` while live.
    func request(for contract: Contract, replayDate: TradeDate?) -> (key: MarketBarSeriesKey, count: Int) {
        let extended = true
        let isLive = replayDate == nil
        switch self {
        case .today:
            return (
                MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: extended, isLive: isLive, tradeDate: replayDate),
                Self.dayCount
            )
        case .minutes:
            return (
                MarketBarSeriesKey(contract: contract, interval: .minute1, extendedHours: true, isLive: isLive, tradeDate: replayDate),
                MarketNeed.replayDayBarCount
            )
        case .day(let date):
            return (MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: extended, tradeDate: date), Self.dayCount)
        case .fiveDays:
            return (
                MarketBarSeriesKey(contract: contract, interval: .minute30, extendedHours: extended, isLive: isLive, tradeDate: replayDate),
                260
            )
        case .daily:
            return (
                MarketBarSeriesKey(contract: contract, interval: .day1, extendedHours: extended, tradeDate: replayDate),
                Self.dailyCount
            )
        }
    }

    func need(for contract: Contract, replayDate: TradeDate?) -> MarketNeed {
        let request = request(for: contract, replayDate: replayDate)
        return .bars(request.key, count: request.count)
    }
}

// MARK: - The Hub's Answers at One Moment

/// The answers of the market hub to what the panel needs, read together once per picture.
///
/// It holds only what was asked for: a tab that is not open finds nothing here.
internal struct PeekMarketData: Sendable {
    private var contracts: [String: Contract] = [:]
    private var factsBySymbol: [String: MarketReading<ContractMetadata>] = [:]
    private var quotesBySymbol: [String: MarketReading<Quote>] = [:]
    private var optionQuotesById: [String: MarketReading<Quote>] = [:]
    /// The volatility of 30 days, implied and historical (`MarketHub.newestVolatility`).
    private var volatilityBySymbol: [String: (implied: Double?, realized: Double?)] = [:]
    private var barsByKey: [MarketBarSeriesKey: MarketReading<[Bar]>] = [:]
    private var keptBarsByKey: [MarketBarSeriesKey: [Bar]] = [:]
    /// Until when Keel itself holds a question for candles back (`A100`).
    private var waitsUntilByKey: [MarketBarSeriesKey: Date] = [:]
    /// Since when the history of IBKR does not answer (`A110`).
    private(set) var historySilentSince: Date?
    /// IBKR gives this login no history for now (`A218`).
    private(set) var isHistoryTaken = false
    private var booksBySymbol: [String: MarketReading<OrderBookSnapshot>] = [:]
    private var tradesBySymbol: [String: MarketReading<[TradePrint]>] = [:]
    private var symbolsWaitingForTrades: Set<String> = []
    private var chainsByKey: [String: MarketReading<OptionChainSnapshot>] = [:]
    private var headlinesBySymbol: [String: MarketReading<[NewsHeadline]>] = [:]
    /// The trade date that is replayed, `nil` while live.
    let replayDate: TradeDate?
    /// The trade date of now, `nil` as long as nothing was asked for: a dividend whose day is over is none.
    private var today: TradeDate?
    /// Something the open tab shows has neither arrived nor been refused.
    private(set) var isIncomplete = false

    init(replayDate: TradeDate? = nil) {
        self.replayDate = replayDate
    }

    @MainActor
    init(needs: Set<MarketNeed>, hub: MarketHub, replayDate: TradeDate?, staleAsOf: [String: Date]) {
        self.replayDate = replayDate
        today = SessionSchedule.usEquities.tradeDate(at: hub.clock.now)
        historySilentSince = hub.historySilentSince
        isHistoryTaken = hub.isHistoryTaken
        /// A value that stopped moving when it was given back is waited for again.
        func current<Value: Sendable>(_ reading: MarketReading<Value>, of need: MarketNeed) -> MarketReading<Value> {
            guard let asOf = reading.asOf, let key = Self.movingKey(of: need), staleAsOf[key] == asOf else { return reading }
            return .waiting
        }
        for need in needs {
            switch need {
            case .facts(let symbol):
                let reading = hub.facts(symbol)
                factsBySymbol[symbol] = reading
                contracts[symbol] = hub.knownContract(symbol) ?? reading.value?.contract ?? contracts[symbol]
                note(reading)
            case .quote(let contract):
                let reading = current(hub.quote(contract), of: need)
                guard contract.kind != .option else {
                    optionQuotesById[contract.id] = reading
                    note(reading)
                    continue
                }
                volatilityBySymbol[contract.symbol] = (
                    hub.newestVolatility(of: contract, kind: .implied), hub.newestVolatility(of: contract, kind: .realized)
                )
                quotesBySymbol[contract.symbol] = reading
                contracts[contract.symbol] = contracts[contract.symbol] ?? contract
                note(reading)
            case .bars(let key, _):
                // A series that went on running while the panel was away has not stopped, also when the stock was quiet (`A100`).
                let runsOn = key.isLive && hub.barLeasesByKey[key]?.isLiveSubscribed == true && !hub.isFetchingBars(key)
                let reading = runsOn ? hub.bars(key) : current(hub.bars(key), of: need)
                barsByKey[key] = reading
                if case .waiting = reading {
                    keptBarsByKey[key] = hub.keptBars(key)
                    waitsUntilByKey[key] = hub.barsWaitUntil(key)
                }
                if key.contract.kind != .option {
                    contracts[key.contract.symbol] = contracts[key.contract.symbol] ?? key.contract
                }
                note(reading)
            case .book(let contract, _):
                let reading = current(hub.book(contract), of: need)
                booksBySymbol[contract.symbol] = reading
                note(reading)
            case .trades(let contract):
                // A quiet contract has no trades for a long time: they are not waited for.
                tradesBySymbol[contract.symbol] = hub.trades(contract)
                if hub.isWaitingToAskForTrades(contract) { symbolsWaitingForTrades.insert(contract.symbol) }
            case .chain(let symbol, let expiry):
                let reading = current(hub.chain(symbol, expiry: expiry), of: need)
                chainsByKey[Self.chainKey(symbol, expiry)] = reading
                note(reading)
            case .headlines(let symbol, _):
                let reading = hub.headlines(symbol)
                headlinesBySymbol[symbol ?? ""] = reading
                note(reading)
            default:
                continue
            }
        }
    }

    /// Names what moves while it is subscribed: a quote, a book, a chain and a running series. `nil` for everything else.
    static func movingKey(of need: MarketNeed) -> String? {
        switch need {
        case .quote(let contract): return "quote|\(contract.id)"
        case .book(let contract, _): return "book|\(contract.id)"
        case .bars(let key, _): return key.isLive ? "bars|\(key.contract.id)|\(key.interval.rawValue)|\(key.extendedHours)" : nil
        case .chain(let symbol, let expiry): return "chain|\(symbol)|\(expiry)"
        default: return nil
        }
    }

    private mutating func note<Value: Sendable>(_ reading: MarketReading<Value>) {
        if reading.isWaiting { isIncomplete = true }
    }

    private static func chainKey(_ symbol: String, _ expiry: String) -> String { "\(symbol)|\(expiry)" }

    func contract(_ symbol: String) -> Contract? { contracts[symbol] }

    func instrument(_ symbol: String) -> PeekInstrument? {
        let facts = factsBySymbol[symbol]?.value
        guard facts != nil || contracts[symbol] != nil else { return nil }
        var instrument = PeekInstrument(symbol: symbol, contract: contracts[symbol], facts: facts, today: today)
        instrument.impliedVolatility = volatilityBySymbol[symbol]?.implied ?? instrument.impliedVolatility
        instrument.historicalVolatility = volatilityBySymbol[symbol]?.realized ?? instrument.historicalVolatility
        return instrument
    }

    func schedule(_ symbol: String) -> SessionSchedule {
        factsBySymbol[symbol]?.value?.schedule ?? .usEquities
    }

    /// The hours of a contract: those IB gave for the symbol, for an option its own.
    func schedule(of contract: Contract) -> SessionSchedule {
        contract.kind == .option ? contract.sessionSchedule() : schedule(contract.symbol)
    }

    /// The bars of a contract that is not the stock of its symbol, such as an option.
    func bars(_ series: PeekBarSeries, of contract: Contract) -> MarketReading<[Bar]> {
        barsByKey[series.request(for: contract, replayDate: replayDate).key] ?? .waiting
    }

    /// The closes of the trading days, as the replay and the calendar read them.
    func closes(of contract: Contract) -> MarketReading<[Bar]> { barsByKey[.closes(of: contract)] ?? .waiting }

    func quote(_ symbol: String) -> MarketReading<Quote> { quotesBySymbol[symbol] ?? .waiting }

    /// The quote of an option from its own line.
    func optionQuote(_ contract: Contract) -> MarketReading<Quote> { optionQuotesById[contract.id] ?? .waiting }

    func bars(_ series: PeekBarSeries, _ symbol: String) -> MarketReading<[Bar]> {
        guard let contract = contracts[symbol] else {
            if let error = factsBySymbol[symbol]?.error { return .refused(error) }
            return .waiting
        }
        return barsByKey[series.request(for: contract, replayDate: replayDate).key] ?? .waiting
    }

    func waitsUntil(_ series: PeekBarSeries, _ symbol: String) -> Date? {
        contracts[symbol].flatMap { waitsUntilByKey[series.request(for: $0, replayDate: replayDate).key] }
    }

    /// The bars, or the finished ones that Keel has while the answer is on its way: for a line over many days, not for numbers.
    func barsSoFar(_ series: PeekBarSeries, _ symbol: String) -> [Bar] {
        if let bars = bars(series, symbol).value { return bars }
        guard replayDate == nil, let contract = contracts[symbol] else { return [] }
        return keptBarsByKey[series.request(for: contract, replayDate: nil).key] ?? []
    }

    func book(_ symbol: String) -> MarketReading<OrderBookSnapshot> { booksBySymbol[symbol] ?? .waiting }

    func trades(_ symbol: String) -> MarketReading<[TradePrint]> { tradesBySymbol[symbol] ?? .waiting }
    /// IBKR may be asked for the trades only in a moment.
    func isWaitingToAskForTrades(_ symbol: String) -> Bool { symbolsWaitingForTrades.contains(symbol) }

    func chain(_ symbol: String, expiry: String) -> MarketReading<OptionChainSnapshot> {
        chainsByKey[Self.chainKey(symbol, expiry)] ?? .waiting
    }

    /// Headlines that name the symbol, with the market-wide ones (`nil`) beside them.
    func headlines(_ symbol: String?) -> MarketReading<[NewsHeadline]> { headlinesBySymbol[symbol ?? ""] ?? .waiting }

    var quotedSymbols: [String] { Array(quotesBySymbol.keys) }

    /// Why there is no price for `symbol`, when IB refused to give one.
    func refusal(_ symbol: String) -> BrokerError? {
        if quotesBySymbol[symbol]?.value != nil { return nil }
        return quotesBySymbol[symbol]?.error ?? factsBySymbol[symbol]?.error
    }
}

// MARK: - Reading Bars for the Panel

extension PeekBuildContext {
    /// Not a number while nobody knows it: then a share of it is `—`, also in a replay (`A108`).
    var knownNetLiquidation: Double {
        account.netLiquidation > 0 && !account.missing.contains(.netLiquidation) ? account.netLiquidation : .nan
    }

    /// What is known about `symbol`, `nil` when neither its facts nor its contract have arrived.
    func instrument(_ symbol: String) -> PeekInstrument? {
        clock.isLive ? market.instrument(symbol) : market.instrument(symbol)?.withoutFiguresOfNow()
    }

    /// The quote at this moment. In a replay it is made from the bars that had ended by then. What has not arrived is `nil` in it.
    func quote(forSymbol rawSymbol: String) -> Quote {
        let symbol = Self.normalized(rawSymbol)
        guard !clock.isLive else {
            return market.quote(symbol).value ?? Quote(symbol: symbol)
        }
        let schedule = market.schedule(symbol)
        let known = instrument(symbol)
        let ended = fiveMinuteBars(for: symbol)
        let past = market.bars(.minutes, symbol).value.flatMap { minuteBars in
            MarketHub.pastQuote(
                symbol: symbol, at: clock.timestamp, minuteBars: minuteBars, dailyBars: market.bars(.daily, symbol).value ?? []
            )
        }
        let regular = ended.filter { Self.session(of: $0, schedule: schedule) == .regular }
        let day = BarStatistics.dayStats(bars: ended, tradeDate: clock.tradeDate, upTo: clock.timestamp, schedule: schedule)
        let range = BarStatistics.week52Range(dailyBars: pastDailyBars(symbol))
        return Quote(
            symbol: symbol,
            last: past?.last,
            open: regular.first?.open,
            high: regular.isEmpty ? nil : regular.map(\.high).max(),
            low: regular.isEmpty ? nil : regular.map(\.low).min(),
            previousClose: past?.previousClose,
            vwap: day?.vwap,
            volume: ended.isEmpty ? nil : ended.reduce(0) { $0 + max(0, $1.volume) },
            averageVolume: known?.averageVolume,
            week52High: range?.high,
            week52Low: range?.low,
            historicalVolatility: known?.historicalVolatility,
            optionImpliedVolatility: known?.impliedVolatility,
            shortableShares: known?.shortableShares,
            lastTradeTimestamp: clock.timestamp
        )
    }

    /// The 5-minute bars of the trade date on screen up to this moment.
    ///
    /// Before the first trade of a new trade date the last one IB has is shown. In a replay a bar that was still running
    /// shows only what its minutes had brought by then: its close and range came later.
    func fiveMinuteBars(for rawSymbol: String) -> [Bar] {
        let symbol = Self.normalized(rawSymbol)
        let schedule = market.schedule(symbol)
        let bars = market.bars(.today, symbol).value ?? []
        if clock.isLive {
            guard let shown = bars.last.map({ schedule.tradeDate(at: $0.timestamp) }) else { return [] }
            let date = bars.contains { schedule.tradeDate(at: $0.timestamp) == clock.tradeDate } ? clock.tradeDate : shown
            return bars.filter { schedule.tradeDate(at: $0.timestamp) == date }
        }
        return Self.known(
            bars.filter { schedule.tradeDate(at: $0.timestamp) == clock.tradeDate }, at: clock.timestamp, minutes: 5,
            minuteBars: market.bars(.minutes, symbol).value ?? []
        )
    }

    /// The 5-minute bars of one past trade date.
    func dayBars(_ rawSymbol: String, on date: TradeDate) -> [Bar] {
        let symbol = Self.normalized(rawSymbol)
        let schedule = market.schedule(symbol)
        return (market.bars(.day(date), symbol).value ?? []).filter { schedule.tradeDate(at: $0.timestamp) == date }
    }

    /// The bars of `date`: those of today, or of the past day that was asked for.
    func intradayBars(_ symbol: String, on date: TradeDate) -> [Bar] {
        date == clock.tradeDate ? fiveMinuteBars(for: symbol) : dayBars(symbol, on: date)
    }

    /// The daily bars of the last 252 trading days, the day on screen last.
    func dailyBars(_ rawSymbol: String) -> [Bar] {
        let symbol = Self.normalized(rawSymbol)
        let bars = market.bars(.daily, symbol).value ?? []
        guard !clock.isLive else { return Array(bars.suffix(PeekBarSeries.dailyCount)) }
        var past = pastDailyBars(symbol)
        let day = BarStatistics.dayStats(
            bars: fiveMinuteBars(for: symbol), tradeDate: clock.tradeDate, upTo: clock.timestamp, schedule: market.schedule(symbol)
        )
        if let day {
            past.append(
                Bar(
                    timestamp: clock.tradeDate.easternDate(minuteOfDay: 570),
                    open: day.open, high: day.high, low: day.low, close: day.close,
                    volume: day.volume, vwap: day.vwap, interval: .day1
                )
            )
        }
        return Array(past.suffix(PeekBarSeries.dailyCount))
    }

    /// The daily bars of a replay that had ended before the day that is replayed.
    private func pastDailyBars(_ symbol: String) -> [Bar] {
        (market.bars(.daily, symbol).value ?? []).filter {
            PeekStageBuilder.calendarDate(of: $0) < clock.tradeDate
        }
    }

    /// 52-week high and low as IB says them, so that Trade and the preview show one range (A111); else out of the daily bars. A day of
    /// the past has only the bars before it.
    func week52Range(_ rawSymbol: String, quote: Quote) -> Week52Range? {
        let symbol = Self.normalized(rawSymbol)
        if clock.isLive, let high = quote.week52High, let low = quote.week52Low { return Week52Range(high: high, low: low) }
        let daily = dailyBars(symbol)
        if !daily.isEmpty { return BarStatistics.week52Range(dailyBars: daily, quote: clock.isLive ? quote : nil) }
        if let high = quote.week52High, let low = quote.week52Low { return Week52Range(high: high, low: low) }
        return clock.isLive ? market.instrument(symbol)?.week52 : nil
    }

    /// The last price known at `moment` out of the bars of its trade date.
    func price(_ rawSymbol: String, at moment: Date) -> Double? {
        let symbol = Self.normalized(rawSymbol)
        let schedule = market.schedule(symbol)
        return BarStatistics.price(
            at: moment,
            in: intradayBars(symbol, on: schedule.tradeDate(at: moment)),
            schedule: schedule,
            decimals: 4
        )
    }

    /// Shares traded in the Regular session of the day on screen.
    func regularSessionVolume(_ rawSymbol: String) -> Int? {
        let symbol = Self.normalized(rawSymbol)
        let schedule = market.schedule(symbol)
        let bars = fiveMinuteBars(for: symbol)
        guard !bars.isEmpty else { return nil }
        return bars.filter { Self.session(of: $0, schedule: schedule) == .regular }.reduce(0) { $0 + max(0, $1.volume) }
    }

    /// Bars and look of the chart for `range`, with the sentence that stands in the frame when there are none.
    func series(for rawSymbol: String, range: PeekChartRange) -> PeekChartSeries {
        let symbol = Self.normalized(rawSymbol)
        let bars: [Bar]
        let kind: PeekBarSeries
        switch range {
        case .oneDay:
            kind = .today
            bars = fiveMinuteBars(for: symbol)
        case .fiveDays:
            kind = .fiveDays
            let schedule = market.schedule(symbol)
            let all = market.barsSoFar(.fiveDays, symbol)
            let known = clock.isLive ? all : Self.known(all, at: clock.timestamp, minutes: 30)
            var dates: [TradeDate] = []
            for bar in known.reversed() {
                let date = schedule.tradeDate(at: bar.timestamp)
                if dates.last != date {
                    if dates.count == 5 { break }
                    dates.append(date)
                }
            }
            bars = known.filter { dates.contains(schedule.tradeDate(at: $0.timestamp)) }
        case .oneMonth:
            kind = .daily
            bars = Array((clock.isLive ? market.barsSoFar(.daily, symbol) : dailyBars(symbol)).suffix(22))
        case .oneYear:
            kind = .daily
            bars = clock.isLive ? Array(market.barsSoFar(.daily, symbol).suffix(PeekBarSeries.dailyCount)) : dailyBars(symbol)
        }
        return PeekChartSeries(
            bars: bars,
            mode: range.chartMode,
            interval: range.barInterval,
            statusText: bars.isEmpty ? chartStatus(kind, symbol) : nil
        )
    }

    /// The bars of `date` for the 1D chart of something that happened on a past day.
    func pastDaySeries(for symbol: String, on date: TradeDate) -> PeekChartSeries {
        let bars = dayBars(symbol, on: date)
        return PeekChartSeries(
            bars: bars,
            mode: PeekChartRange.oneDay.chartMode,
            interval: PeekChartRange.oneDay.barInterval,
            statusText: bars.isEmpty ? chartStatus(.day(date), Self.normalized(symbol)) : nil
        )
    }

    /// Why a chart has no line: its bars are on their way, IB refused them, or IB has none.
    func chartStatus(_ series: PeekBarSeries, _ symbol: String) -> String {
        switch market.bars(series, symbol) {
        case .waiting:
            if isDisconnected { return waitingForCandlesText }
            return market.waitsUntil(series, symbol).map { localizer.keelWaits(until: $0, now: present.now) } ?? waitingForCandlesText
        case .refused(let error): return refusalOfCandles(error)
        case .ready: return localizer.string("peek.chart.noBars")
        }
    }

    var waitingForCandlesText: String {
        guard !isDisconnected else { return localizer.string(areServersAway ? "market.serversAway" : "market.notConnected") }
        return market.historySilentSince.map { localizer.historyAway(since: $0, now: present.now) } 
            ?? (market.isHistoryTaken ? localizer.string("market.elsewhere") : phraseBook.waitingHistory)
    }

    /// Why there are no candles: that IBKR's history does not answer is no refusal.
    func refusalOfCandles(_ error: BrokerError) -> String {
        MarketHub.isSilence(error) ? waitingForCandlesText : localizer.refusalSentence(error, now: present.now, areServersAway: areServersAway)
    }

    static func normalized(_ symbol: String) -> String {
        (try? Contract.normalizeUSSymbol(symbol)) ?? symbol.uppercased()
    }

    static func session(of bar: Bar, schedule: SessionSchedule) -> SessionKind {
        SessionKind(rawValue: bar.session ?? "") ?? schedule.session(at: bar.timestamp)
    }

    /// What was known of `bars` at `moment`: of the one that was still running its opening price, and what `minuteBars` add to it.
    private static func known(_ bars: [Bar], at moment: Date, minutes: Int, minuteBars: [Bar] = []) -> [Bar] {
        bars.compactMap { bar in
            guard bar.timestamp <= moment else { return nil }
            guard bar.timestamp.addingTimeInterval(Double(minutes) * 60.0) > moment else { return bar }
            let parts = minuteBars.isEmpty ? [] : known(minuteBars.filter { $0.timestamp >= bar.timestamp }, at: moment, minutes: 1)
            return Bar(
                timestamp: bar.timestamp, open: bar.open,
                high: parts.map(\.high).reduce(bar.open, max), low: parts.map(\.low).reduce(bar.open, min),
                close: parts.last?.close ?? bar.open,
                volume: parts.reduce(0) { $0 + max(0, $1.volume) }, interval: bar.interval, session: bar.session
            )
        }
    }
}

/// Bars and look of one chart of the panel.
internal struct PeekChartSeries: Sendable {
    let bars: [Bar]
    let mode: ChartMode
    let interval: BarInterval
    /// What the empty frame says; `nil` when there are bars.
    let statusText: String?
}
