import Foundation
import KeelDomain

// The candles of one chart out of the market hub: which bars it asks for, and which of them it shows (`PLAN.md` A17).

/// What a chart shows, as far as it decides which bars are needed.
struct ChartSeriesRequest: Sendable, Hashable {
    let contract: Contract
    let interval: BarInterval
    var extendedHours: Bool
    var schedule: SessionSchedule = .usEquities
    /// The candles that fit the width.
    var visibleCount: Int
    /// The number of bars an interval always shows (the last 48 half hours); `nil` for the bars of the trade date.
    var fixedCount: Int?
    /// Active lookback range (`5D 1M 3M YTD 1Y 5Y Max`), or `nil` when showing an interval by itself (`A157`).
    var range: ChartRangeSpec? = nil
    /// More candles than the interval shows of itself, because the user zoomed out.
    var isZoomedOut = false
    /// The first candle of the part the user went to; it stays on the chart when a new trade date begins.
    var firstBar: Date?
    /// Candles added on the left by scrolling there.
    var olderCount = 0
    /// Bars before the first candle, for the moving averages.
    var warmUpCount = 0
    /// A bar anywhere in the trade date is pinned.
    var needsWholeDay = false

    init(contract: Contract, interval: BarInterval, extendedHours: Bool, visibleCount: Int, fixedCount: Int? = nil, schedule: SessionSchedule = .usEquities) {
        self.contract = contract
        self.interval = interval
        self.extendedHours = extendedHours
        self.schedule = schedule
        self.visibleCount = visibleCount
        self.fixedCount = fixedCount
    }

    init(
        contract: Contract,
        spec: ChartIntervalSpec,
        range: ChartRangeSpec? = nil,
        extendedHours: Bool,
        visibleCount: Int,
        schedule: SessionSchedule = .usEquities
    ) {
        self.init(contract: contract, interval: spec.barInterval, extendedHours: extendedHours, visibleCount: visibleCount, schedule: schedule)
        self.range = range
        if let range {
            let rangeWanted = range.wantedBarCount(barsPerTradeDate: barsPerTradeDate)
            // Share one 1-year daily fetch across 1M / 3M / YTD / 1Y / D so switching daily ranges on 9 tiles reuses cached bars (`A186`).
            fixedCount = spec.barInterval == .day1 ? max(260, rangeWanted) : rangeWanted
        } else {
            switch spec.barInterval {
            case .day1: fixedCount = Self.dailyCount
            case .week1: fixedCount = Self.weeklyCount
            case .month1: fixedCount = Self.monthlyCount
            // The twenty years of the monthly chart.
            case .quarter1: fixedCount = Self.monthlyCount / 3
            case .year1: fixedCount = Self.monthlyCount / 12
            default: fixedCount = spec.defaultIntradayBarCount
            }
        }
    }

    static let dailyCount = 250
    /// Five years, the range of that name.
    static let weeklyCount = 261
    static let monthlyCount = 240
    /// The candles of four hours. A trade date that has fewer yet is filled up with the last ones of the days before, so that the chart
    /// keeps its width from 9:30 AM on instead of starting with three days and jumping to one hour.
    var fewestDayBars: Int { 240 * 60 / max(1, interval.durationSecondsOrMinute) }

    /// Bars a full trade date has.
    var barsPerTradeDate: Int {
        guard interval.isIntraday else { return 1 }
        if let day = SessionCandles.perDay(interval, extendedHours: extendedHours, schedule: schedule) { return day.candles }
        let seconds: Int
        if extendedHours, schedule.profile == .usEquities {
            seconds = 1_440 * 60
        } else {
            seconds = schedule.normalDayTradingSeconds(extendedHours: extendedHours)
        }
        return (seconds + interval.durationSecondsOrMinute - 1) / interval.durationSecondsOrMinute
    }

    /// The size the broker is asked for: the bars themselves, or those they are built from.
    var askedInterval: BarInterval { interval.composition?.part ?? interval }

    /// Whether the broker keeps the bars up to date. IB does so from five seconds on; those of one second are built from the
    /// tape, which only shares have (`A34`).
    var runsLive: Bool {
        askedInterval.durationSecondsOrMinute >= 5 || contract.kind == .stock || contract.kind == .etf
    }

    /// Bars of `askedInterval` that `count` candles take; the first candle is seldom whole, so one more.
    func askedCount(_ count: Int) -> Int {
        Self.askedCount(count, of: interval, extendedHours: extendedHours, schedule: schedule)
    }

    static func askedCount(_ count: Int, of interval: BarInterval, extendedHours: Bool, schedule: SessionSchedule) -> Int {
        guard let parts = interval.composition?.count else { return count }
        // The last candle of a session is often short: as many half hours as the days have that hold the candles.
        if let day = SessionCandles.perDay(interval, extendedHours: extendedHours, schedule: schedule) {
            return (count * day.halfHours + day.candles - 1) / day.candles + parts
        }
        return (count + 1) * parts
    }

    /// How many of the newest candles the chart wants.
    /// Includes moving-average warm-up bars for ranges too so averages run from the very first candle (`A157`).
    var wantedCount: Int {
        let shown = max(fixedCount ?? 0, fixedCount == nil || isZoomedOut ? visibleCount : 0)
        let base = (interval.isIntraday || isZoomedOut || range != nil) ? shown + warmUpCount : shown
        return needsWholeDay && interval.isIntraday ? max(base, barsPerTradeDate + warmUpCount) : base
    }

    /// Returns the last `count` bars without copying when all bars already fit.
    private func tail(_ bars: [Bar], count: Int) -> [Bar] {
        count >= bars.count ? bars : Array(bars.suffix(count))
    }

    /// The part of `bars`, oldest first, that belongs on the chart. `tradeDate` names the day of a bar.
    func shownBars(of bars: [Bar], tradeDate: (Bar) -> TradeDate) -> [Bar] {
        guard let last = bars.last else { return [] }
        let viewed = firstBar.map { first in bars.reversed().prefix { $0.timestamp >= first }.count } ?? 0
        let zoomed = max(isZoomedOut ? visibleCount : 0, viewed)
        if range != nil {
            // Keep loaded candles ahead of the range start so averages warm up cleanly and panning left never jumps (`A157`).
            return bars
        }
        if !interval.isIntraday {
            return tail(bars, count: max(fixedCount ?? visibleCount, zoomed) + olderCount)
        }
        if let fixedCount {
            return tail(bars, count: max(fixedCount, zoomed) + olderCount)
        }
        let day = tradeDate(last)
        let ofDay = bars.reversed().prefix { tradeDate($0) == day }.count
        let base = max(ofDay, min(visibleCount, fewestDayBars))
        return tail(bars, count: max(base, zoomed) + olderCount)
    }
}

extension BarInterval {
    var durationSecondsOrMinute: Int { max(1, durationSeconds ?? 60) }
}

/// The candles of a chart, or why there are none yet.
struct ChartSeries: Sendable, Hashable {
    enum Status: Sendable, Hashable {
        case ready
        case waiting
        case refused(BrokerError)
        /// IB has no bars of this length for the contract.
        case unavailable(String)
    }

    var bars: [Bar]
    var status: Status
    /// The close of the bar before the first one shown, when it is known.
    var closeBefore: Double?
    /// The loaded candles before the first one shown, as many as the longest average takes (`A102`).
    var barsBefore: [Bar] = []
    /// These are the finished candles that Keel has; those since then are asked for (`A43`).
    var lacksEnd = false
    /// The last candle is the newest there can be: only then it may be called so (`A91`).
    var endsNow = true
    /// Keel itself waits, and says until when (`A100`).
    var keelWaits: String?
    /// Short note when a non-repeatable refusal stopped paging older candles (`A202`).
    var olderBarsNote: String? = nil
    /// The candles these are, or are built from: it knows when the last one came (`A110`).
    var key: MarketBarSeriesKey?

    static let waiting = ChartSeries(bars: [], status: .waiting)
}

// MARK: - KeelStore

extension KeelStore {
    /// The series `request` reads: today's with live bars, or the one that ends with the replayed day.
    func chartSeriesKey(_ request: ChartSeriesRequest) -> MarketBarSeriesKey {
        let isIntraday = request.interval.isIntraday
        return MarketBarSeriesKey(
            contract: request.contract,
            interval: request.askedInterval,
            extendedHours: isIntraday && request.extendedHours,
            isLive: replayedChartDate == nil && request.runsLive,
            tradeDate: replayedChartDate
        )
    }

    /// The past day a chart ends with; today's own bars serve a replay of this morning.
    private var replayedChartDate: TradeDate? {
        let engine = replayEngine
        guard engine.isReplaying, engine.moment.tradeDate != engine.liveTradeDate else { return nil }
        return engine.moment.tradeDate
    }

    /// The minutes of the replayed day of `contract` (`ReplayHistorySource` asks with the same key).
    func replayMinutesKey(_ contract: Contract) -> MarketBarSeriesKey {
        let day = replayedChartDate
        return MarketBarSeriesKey(contract: contract, interval: .minute1, extendedHours: true, isLive: day == nil, tradeDate: day)
    }

    func replayDailyKey(_ contract: Contract) -> MarketBarSeriesKey {
        MarketBarSeriesKey(contract: contract, interval: .day1)
    }

    /// False only after a whole, non-empty, non-error normal-day answer has proven this index has regular hours only today.
    public func isChartExtendedHoursAvailable(for contract: Contract?) -> Bool {
        guard let contract else { return true }
        return !market.isProvenRegularHoursOnly(contract)
    }

    /// Whether `contract` displays extended-hours shading and sessions (the user's preference stays unchanged for stocks).
    public func effectiveChartExtendedHours(for contract: Contract?) -> Bool {
        tradeChartState.showExtendedHours && isChartExtendedHoursAvailable(for: contract)
    }

    /// Whether `symbol` displays extended-hours shading and sessions.
    public func effectiveChartExtendedHours(forSymbol symbol: String) -> Bool {
        effectiveChartExtendedHours(for: chartContract(forSymbol: symbol))
    }

    /// Tooltip for the Extended Hours button or menu item on `contract`.
    public func chartExtendedHoursTooltip(for contract: Contract?) -> String {
        if let contract, !isChartExtendedHoursAvailable(for: contract) {
            return localizer.format("trade.extendedHours.indexRegularOnly", contract.symbol)
        }
        return localizer.string(tradeChartState.showExtendedHours ? "trade.hideExtendedTip" : "trade.showExtendedTip")
    }

    /// Why IB has no bars of this length for `contract`; `nil` when it has them.
    public func chartIntervalRefusal(_ interval: BarInterval, for contract: Contract?) -> String? {
        guard contract?.kind == .option, !interval.isIntraday else { return nil }
        return localizer.string("charts.optionNoDailyBars")
    }

    /// Why IB has no bars for `range` on `contract` (always the refusal of its paired interval, `A157`).
    public func chartRangeRefusal(_ range: ChartRangeSpec, for contract: Contract?) -> String? {
        chartIntervalRefusal(range.barInterval, for: contract)
    }

    /// Everything the candles of `request` need. The needs of a replay change with its day, not with its minute.
    func chartSeriesNeeds(_ request: ChartSeriesRequest) -> Set<MarketNeed> {
        guard chartIntervalRefusal(request.interval, for: request.contract) == nil else { return [] }
        var count = request.wantedCount
        var needs: Set<MarketNeed> = [.facts(request.contract)]
        if replayEngine.isReplaying {
            // The day is asked for to its end, whatever its minute.
            if request.interval.isIntraday { count += request.barsPerTradeDate }
            needs.insert(.bars(replayMinutesKey(request.contract), count: 1_560))
            // The close before the day, and the days of a week or month that is not over.
            let days = replayEngine.liveTradeDate.calendarDays(from: replayEngine.moment.tradeDate)
            needs.insert(.bars(replayDailyKey(request.contract), count: days * 5 / 7 + 30))
        }
        needs.insert(.bars(chartSeriesKey(request), count: request.askedCount(count)))
        return needs
    }

    /// The candles of `request` as they are now; `quote` moves the last one.
    func chartSeries(_ request: ChartSeriesRequest, quote: Quote?) -> ChartSeries {
        if let reason = chartIntervalRefusal(request.interval, for: request.contract) {
            return ChartSeries(bars: [], status: .unavailable(reason))
        }
        let bars: [Bar]
        var lacksEnd = false
        switch market.bars(chartSeriesKey(request)) {
        case .waiting:
            bars = replayEngine.isReplaying ? [] : market.keptBars(chartSeriesKey(request))
            guard !bars.isEmpty else {
                return ChartSeries(bars: [], status: .waiting, keelWaits: keelWaitsNote(chartSeriesKey(request)))
            }
            lacksEnd = true
        case .refused(let error): return ChartSeries(bars: [], status: .refused(error))
        case .ready(let ready, _): bars = ready
        }
        let schedule = chartSchedule(for: request.contract)
        let regularOnly = request.interval.isIntraday && !request.extendedHours
        var usable = (regularOnly && !bars.allSatisfy { $0.session == SessionKind.regular.rawValue })
            ? bars.filter { $0.session == SessionKind.regular.rawValue }
            : bars
        if replayEngine.isReplaying {
            let answer = market.bars(replayMinutesKey(request.contract))
            guard let minutes = answer.value else {
                return answer.error.map { ChartSeries(bars: [], status: .refused($0)) } ?? .waiting
            }
            usable = ReplayBars.cut(
                usable,
                at: replayEngine.moment.timestamp,
                minutes: minutes,
                dailyBars: market.bars(replayDailyKey(request.contract)).value ?? [],
                regularHoursOnly: regularOnly,
                schedule: schedule
            )
        }
        usable = BarFolding.fold(usable, into: request.interval, schedule: schedule)
        var shown = request.shownBars(of: usable) { BarStatistics.barTradeDate(of: $0, schedule: schedule) }
        var endsNow = !lacksEnd
        let displayExtended = request.extendedHours && isChartExtendedHoursAvailable(for: request.contract)
        // While the end is missing, the price of now belongs to a candle that is not there yet.
        if !lacksEnd, !replayEngine.isReplaying {
            let moved = followingPrice(
                shown, quote: quote, interval: request.interval, extendedHours: displayExtended, of: request.contract
            )
            (shown, lacksEnd, endsNow) = (moved.bars, moved.isBehind, moved.isLatest)
        }
        let before = shown.first.flatMap { first in usable.last { $0.timestamp < first.timestamp } }
        let seriesKey = chartSeriesKey(request)
        let note = lacksEnd ? keelWaitsNote(seriesKey, lastBar: shown.last) : nil
        let olderNote: String? = (!replayEngine.isReplaying && market.olderBarRefusal(for: seriesKey) != nil)
            ? localizer.string("chart.note.noOlderCandles")
            : nil
        var series = ChartSeries(
            bars: shown, status: .ready, closeBefore: before?.close, lacksEnd: lacksEnd, endsNow: endsNow,
            keelWaits: note, olderBarsNote: olderNote
        )
        series.key = seriesKey
        // Whatever lies before the first one shown: a price of now can have added a candle at the other end (`A110`).
        if let first = shown.first {
            series.barsBefore = Array(usable.prefix { $0.timestamp < first.timestamp }.suffix(ChartIntervalCatalog.availableMovingAverages.max() ?? 0))
        }
        return series
    }

    /// More candles on the left. The broker is asked only for those that are not there yet.
    func loadOlderBars(for request: ChartSeriesRequest) {
        let key = chartSeriesKey(request)
        let available = market.bars(key).value?.count ?? 0
        let missing = request.askedCount(request.wantedCount + request.olderCount) - available
        if missing > 0 { market.loadOlder(key, count: missing) }
    }

    /// Volume by price: IB's of the last five days, and while a past day is replayed Keel's own of that day so far.
    func chartVolumeByPrice(for contract: Contract) -> [VolumePriceBucket] {
        guard let day = replayedChartDate else {
            return market.volumeByPrice(contract, regularHoursOnly: true).value ?? []
        }
        return BarStatistics.volumeProfile(
            bars: market.bars(replayMinutesKey(contract)).value ?? [],
            tradeDate: day,
            upTo: replayEngine.moment.timestamp,
            schedule: chartSchedule(for: contract),
            decimals: contract.priceDecimals
        )
    }

    var isChartVolumeByPriceComputed: Bool { replayedChartDate != nil }

    func chartVolumeByPriceNeed(for contract: Contract) -> MarketNeed {
        replayedChartDate == nil
            ? .volumeByPrice(contract, regularHoursOnly: true)
            : .bars(replayMinutesKey(contract), count: 1_560)
    }

    /// The sentence of a chart without candles because they are on their way or IB refused them; `nil` when they came.
    func chartSeriesMessage(_ series: ChartSeries) -> String? {
        switch series.status {
        case .ready: return series.lacksEnd ? series.keelWaits ?? silentHistoryNote(lastBar: series.bars.last, of: series.key) : series.olderBarsNote
        case .waiting: return connectionState.isConnected ? (series.keelWaits ?? waitingForCandlesText) : noConnectionText
        case .refused(let error): return refusalText(for: error)
        case .unavailable(let reason): return reason
        }
    }

    /// What a tile without a curve says: its candles are on their way, or IB refused them. `nil` when they came.
    func smallChartMessage(for contract: Contract?, extendedHours: Bool) -> String? {
        guard let contract else { return nil }
        let key = replayEngine.isReplaying
            ? MarketBarSeriesKey(contract: contract, interval: .minute1, extendedHours: true, tradeDate: replayEngine.moment.tradeDate)
            : MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: extendedHours)
        switch market.bars(key) {
        case .ready: return nil
        case .waiting: return waitingForCandlesText
        case .refused(let error): return refusalText(for: error)
        }
    }

    /// Until when there are candles: the day, and the time on it when it is the running trade date.
    /// Its time is that of the last candle that came: one that has stopped does not go on with the clock (`A110`).
    func endOfCandles(_ last: Bar, of key: MarketBarSeriesKey?) -> String {
        let schedule = SessionSchedule.usEquities
        // A quarter or a year has the date of its first month, and reaches as far as its last one (`A205`).
        let reached = last.interval.isIntraday || last.interval.composition == nil ? last : key.flatMap { market.keptBars($0).last } ?? last
        let day = BarStatistics.barTradeDate(of: reached, schedule: schedule)
        guard last.interval.isIntraday, day == schedule.tradeDate(at: clock.now) else {
            let isMadeOfDays = key.map(market.endsWithDays) ?? false
            return isMadeOfDays ? localizer.format("chart.note.madeOfDays", chartDayLabel(day)) : chartDayLabel(day)
        }
        let came = max(last.timestamp, key.flatMap(market.candlesCameAt) ?? clock.now)
        let endDate = min(came, ChartGeometry.candleEnd(of: [last], at: 0, interval: last.interval, schedule: schedule))
        if localizer.clock.isDefault {
            let end = EasternWallTime(date: endDate)
            let time = localizer.format("ticket.when.time", end.timeLabel)
            // A trade date begins on the evening before, that of a Monday on Friday.
            return end.calendarDate == TradeDate(easternCalendarDateOf: clock.now) ? time : "\(chartDayLabel(end.calendarDate)), \(time)"
        }
        let localEnd = localizer.clock.wallTime(of: endDate)
        let localToday = localizer.clock.wallTime(of: clock.now).date
        let time = localizer.formattedTimeWithZone(of: endDate)
        return localEnd.date == localToday ? time : "\(chartDayLabel(localEnd.date)), \(time)"
    }

    /// `Fri, Dec 4` in the words of the language.
    func chartDayLabel(_ day: TradeDate) -> String {
        WorkspaceDayNames(language: localizer.language).translated(day.label)
    }
}

extension Contract {
    /// Decimals of the prices under which its volume is gathered: four below a tick of a cent. How a price is shown is decided by
    /// `KeelFormat.priceDecimals`.
    var priceDecimals: Int { minTick > 0.0 && minTick < 0.009 ? 4 : 2 }
}

extension Bar {
    /// This bar with `price` as its last trade.
    func following(_ price: Double) -> Bar {
        Bar(
            timestamp: timestamp,
            open: open,
            high: max(high, price),
            low: min(low, price),
            close: price,
            volume: volume,
            vwap: vwap,
            tradeCount: tradeCount,
            interval: interval,
            session: session,
            tradeDayOffset: tradeDayOffset
        )
    }
}
