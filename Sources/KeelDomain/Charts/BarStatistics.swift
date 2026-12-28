import Foundation

/// Regular- or full-session OHLC, volume, VWAP, and daily change computed for one `TradeDate` up to an optional cutoff instant (`PLAN.md` `T26`).
public struct DayStatistics: Sendable, Hashable, Codable {
    public let tradeDate: TradeDate
    public let open: Double
    public let high: Double
    public let low: Double
    public let close: Double
    public let volume: Int
    /// `nil` when only a quote without a VWAP answered.
    public let vwap: Double?
    public let previousClose: Double?
    public let change: Double?
    public let changePercent: Double?

    public init(
        tradeDate: TradeDate,
        open: Double,
        high: Double,
        low: Double,
        close: Double,
        volume: Int,
        vwap: Double?,
        previousClose: Double? = nil,
        change: Double? = nil,
        changePercent: Double? = nil
    ) {
        self.tradeDate = tradeDate
        self.open = open
        self.high = max(high, low, open, close)
        self.low = min(high, low, open, close)
        self.close = close
        self.volume = max(0, volume)
        self.vwap = vwap
        self.previousClose = previousClose
        self.change = change
        self.changePercent = changePercent
    }
}

/// 52-week (`252`-trading-day) high and low range computed from daily bars (`PLAN.md` `T26`).
public struct Week52Range: Sendable, Hashable, Codable {
    public let high: Double
    public let low: Double

    public init(high: Double, low: Double) {
        self.high = max(high, low)
        self.low = min(high, low)
    }

    public var span: Double {
        max(0.0, high - low)
    }
}

/// Single price bin in a single-day volume-by-price histogram broken down by `SessionKind` (`PLAN.md` `T26`).
public struct SessionVolumePriceBucket: Sendable, Hashable, Codable {
    public let price: Double
    public let size: Double
    public let volumeBySession: [SessionKind: Double]

    public init(
        price: Double,
        size: Double,
        volumeBySession: [SessionKind: Double] = [:]
    ) {
        self.price = price.isFinite ? price : 0.0
        self.size = size.isFinite ? max(0.0, size) : 0.0
        self.volumeBySession = volumeBySession
    }

    public var bucket: VolumePriceBucket {
        VolumePriceBucket(price: price, size: size)
    }

    public func volume(in session: SessionKind) -> Double {
        volumeBySession[session] ?? 0.0
    }
}

/// Implied-volatility rank and percentile summary computed over a trailing window (default `252` trading days, `PLAN.md` `T26`).
public struct ImpliedVolatilitySummary: Sendable, Hashable, Codable {
    public let current: Double
    public let low: Double
    public let high: Double
    public let ivRank: Int
    public let ivRankBand: IVRankBand
    public let ivPercentile: Int

    public init(
        current: Double,
        low: Double,
        high: Double,
        ivRank: Int,
        ivPercentile: Int
    ) {
        self.current = current
        self.low = min(low, high)
        self.high = max(low, high)
        let clampedRank = min(100, max(0, ivRank))
        self.ivRank = clampedRank
        self.ivRankBand = IVRankBand(ivRank: clampedRank)
        self.ivPercentile = min(100, max(0, ivPercentile))
    }
}

/// Pure bar, quote, sparkline, volume-by-price, and volatility calculations over broker-supplied series (`PLAN.md` `T26`).
public enum BarStatistics: Sendable {

    // MARK: - 1. Trade-Date OHLC, Volume, VWAP, and Change Up to a Moment

    /// Computes OHLC, volume, VWAP, and daily change for `tradeDate` up to `upTo` out of `bars` and, when available, `quote`.
    ///
    /// - With `upTo` only bars that had ended by then count (a daily bar ends with the regular session), so nothing of what came later shows.
    ///   Leave `upTo` out for the running day: then the bar still being built counts too.
    /// - The quote moves the close only while it is newer than the last bar, belongs to the same trade date and, with `regularHoursOnly`,
    ///   comes from the regular session. A quote without a trade time counts only when neither `tradeDate` nor `upTo` is given.
    /// - Returns `nil` when `tradeDate` is not a trading day on `schedule` or when neither matching bars nor a complete quote exist.
    public static func dayStats(
        bars: [Bar],
        tradeDate: TradeDate? = nil,
        upTo: Date? = nil,
        quote: Quote? = nil,
        previousClose: Double? = nil,
        schedule: SessionSchedule = .usEquities,
        regularHoursOnly: Bool = true,
        decimals: Int = 4
    ) -> DayStatistics? {
        let ordered = chronologicalFiniteBars(bars)

        let targetDate: TradeDate
        if let explicitDate = tradeDate {
            guard schedule.isTradingDay(explicitDate) else { return nil }
            targetDate = explicitDate
        } else if let upTo {
            let inferred = schedule.tradeDate(at: upTo)
            guard schedule.isTradingDay(inferred) else { return nil }
            targetDate = inferred
        } else if let lastBar = ordered.last {
            targetDate = barTradeDate(of: lastBar, schedule: schedule)
            guard schedule.isTradingDay(targetDate) else { return nil }
        } else if let qTime = quote?.lastTradeTimestamp {
            let inferred = schedule.tradeDate(at: qTime)
            guard schedule.isTradingDay(inferred) else { return nil }
            targetDate = inferred
        } else {
            return nil
        }

        let dayBars = endedBars(ordered, by: upTo, schedule: schedule).filter { bar in
            guard barTradeDate(of: bar, schedule: schedule) == targetDate else {
                return false
            }
            if regularHoursOnly && bar.interval.isIntraday {
                return (bar.sessionKind ?? schedule.session(at: bar.timestamp)) == .regular
            }
            return true
        }

        let quoteIsOfTargetDate = isQuote(
            quote, of: targetDate, requestedDate: tradeDate, upTo: upTo, schedule: schedule
        )
        let livePrice = quoteIsOfTargetDate
            ? livePrice(of: quote, after: dayBars.last, regularHoursOnly: regularHoursOnly, schedule: schedule)
            : nil

        let resolvedPreviousClose: Double? = {
            if let explicit = previousClose, explicit.isFinite, explicit > 0 {
                return explicit
            }
            let priorDate = schedule.previousTradingDay(before: targetDate)
            let priorBars = ordered.filter { bar in
                guard barTradeDate(of: bar, schedule: schedule) == priorDate else { return false }
                if bar.interval.isIntraday {
                    let sess = bar.sessionKind ?? schedule.session(at: bar.timestamp)
                    return sess == .regular
                }
                return true
            }
            if let lastPrior = priorBars.last, lastPrior.close.isFinite, lastPrior.close > 0 {
                return lastPrior.close
            }
            if quoteIsOfTargetDate, let qPrev = quote?.previousClose, qPrev.isFinite, qPrev > 0 {
                return qPrev
            }
            return nil
        }()

        let open: Double
        let high: Double
        let low: Double
        let close: Double
        let volume: Int
        let vwap: Double?

        if !dayBars.isEmpty {
            let rawOpen = dayBars[0].open
            var rawHigh = dayBars[0].high
            var rawLow = dayBars[0].low
            var rawClose = dayBars[dayBars.count - 1].close
            var volSum = 0
            var pvSum = 0.0

            for bar in dayBars {
                if bar.high > rawHigh { rawHigh = bar.high }
                if bar.low < rawLow { rawLow = bar.low }
                let barVol = max(0, bar.volume)
                volSum += barVol
                let barTypical = bar.vwap ?? ((bar.open + bar.close) * 0.5)
                pvSum += barTypical * Double(barVol)
            }

            let barVolume = volSum
            if let livePrice {
                rawClose = livePrice
                rawHigh = max(rawHigh, livePrice)
                rawLow = min(rawLow, livePrice)
                if !regularHoursOnly, let quoteVolume = quote?.volume, quoteVolume > volSum {
                    volSum = quoteVolume
                }
            }

            open = roundHalfUp(rawOpen, decimals: decimals)
            high = roundHalfUp(rawHigh, decimals: decimals)
            low = roundHalfUp(rawLow, decimals: decimals)
            close = roundHalfUp(rawClose, decimals: decimals)
            volume = volSum

            if dayBars.count == 1, !dayBars[0].interval.isIntraday, let dailyVWAP = dayBars[0].vwap {
                vwap = roundHalfUp(dailyVWAP, decimals: decimals)
            } else if barVolume > 0 {
                vwap = roundHalfUp(pvSum / Double(barVolume), decimals: decimals)
            } else if quoteIsOfTargetDate, let qVWAP = quote?.vwap, qVWAP.isFinite {
                vwap = roundHalfUp(qVWAP, decimals: decimals)
            } else {
                vwap = close
            }
        } else {
            // Without bars only a quote that brings the whole day answers; a missing open, high or low is not made up.
            guard let livePrice, let quote,
                  let quoteOpen = quote.open, let quoteHigh = quote.high, let quoteLow = quote.low else {
                return nil
            }
            close = roundHalfUp(livePrice, decimals: decimals)
            open = roundHalfUp(quoteOpen, decimals: decimals)
            high = roundHalfUp(max(quoteHigh, livePrice), decimals: decimals)
            low = roundHalfUp(min(quoteLow, livePrice), decimals: decimals)
            volume = max(0, quote.volume ?? 0)
            vwap = quote.vwap.map { roundHalfUp($0, decimals: decimals) }
        }

        let change: Double?
        let changePercent: Double?
        if let prev = resolvedPreviousClose, prev > 0 {
            change = roundHalfUp(close - prev, decimals: decimals)
            changePercent = roundHalfUp(((close / prev) - 1.0) * 100.0, decimals: 2)
        } else {
            change = nil
            changePercent = nil
        }

        return DayStatistics(
            tradeDate: targetDate,
            open: open,
            high: high,
            low: low,
            close: close,
            volume: volume,
            vwap: vwap,
            previousClose: resolvedPreviousClose,
            change: change,
            changePercent: changePercent
        )
    }

    /// The last price known at `moment`: the close of the bar that had ended by then, or the open of the bar that had begun since.
    ///
    /// Never looks into a bar that was still running: its close and range came after `moment`. A quote answers when it is newer than that bar and not after `moment`.
    public static func price(
        at moment: Date,
        in bars: [Bar],
        quote: Quote? = nil,
        schedule: SessionSchedule = .usEquities,
        decimals: Int = 4
    ) -> Double? {
        let ordered = chronologicalFiniteBars(bars)
        var price: Double?
        var knownSince: Date?
        for (index, bar) in ordered.enumerated() where startTime(of: bar, schedule: schedule) <= moment {
            let end = endTime(of: bar, next: index + 1 < ordered.count ? ordered[index + 1] : nil, schedule: schedule)
            let start = startTime(of: bar, schedule: schedule)
            if isOver(end, at: moment) {
                price = bar.close
                knownSince = end
            } else if start < moment || knownSince != start {
                price = bar.open
                knownSince = start
            }
        }
        if let quote, let quoteTime = quote.lastTradeTimestamp, quoteTime <= moment,
           quoteTime >= (knownSince ?? .distantPast), let last = quote.last, last.isFinite {
            price = last
        }
        return price.map { roundHalfUp($0, decimals: decimals) }
    }

    // MARK: - 2. 52-Week Range and Average Volume Out of Daily Bars

    /// Computes the 52-week (`252`-trading-day) high and low range from daily bars (and optional live `quote`).
    public static func week52Range(
        dailyBars: [Bar],
        tradingDays: Int = 252,
        quote: Quote? = nil
    ) -> Week52Range? {
        let windowCount = max(1, tradingDays)
        let ordered = chronologicalFiniteBars(dailyBars)
        let slice = ordered.count > windowCount ? Array(ordered.suffix(windowCount)) : ordered

        if slice.isEmpty {
            if let qHigh = quote?.week52High, let qLow = quote?.week52Low, qHigh >= qLow {
                return Week52Range(high: qHigh, low: qLow)
            }
            return nil
        }

        var hi = -Double.greatestFiniteMagnitude
        var lo = Double.greatestFiniteMagnitude
        for bar in slice {
            if bar.high > hi { hi = bar.high }
            if bar.low < lo { lo = bar.low }
        }
        if let q = quote {
            if let qHigh = q.high, qHigh > hi { hi = qHigh }
            if let qLow = q.low, qLow < lo { lo = qLow }
            if let qLast = q.last {
                if qLast > hi { hi = qLast }
                if qLast < lo { lo = qLast }
            }
        }
        guard hi.isFinite, lo.isFinite, hi >= lo else { return nil }
        return Week52Range(high: hi, low: lo)
    }

    /// Computes the trailing average daily share/contract volume out of daily bars (`tradingDays` defaults to `90`, matching IB generic tick `21`).
    ///
    /// Pass `excludingTradeDate` when the final bar in `dailyBars` is an incomplete in-progress session that should not dilute completed-day volume; `nil` when no other day is there.
    public static func averageVolume(
        dailyBars: [Bar],
        tradingDays: Int = 90,
        excludingTradeDate: TradeDate? = nil
    ) -> Int? {
        let windowCount = max(1, tradingDays)
        let ordered = chronologicalFiniteBars(dailyBars)
        let filtered = ordered.filter {
            TradeDate(easternCalendarDateOf: $0.timestamp) != excludingTradeDate
        }
        guard !filtered.isEmpty else { return nil }
        let slice = filtered.count > windowCount ? Array(filtered.suffix(windowCount)) : filtered
        let sum = slice.reduce(0.0) { $0 + Double(max(0, $1.volume)) }
        return Int(jsRound(sum / Double(slice.count)))
    }

    // MARK: - 3. Small-Chart (`n`-Point Sparkline) Series

    /// Resamples a trade date's bars (and optional live `quote`) into `count` evenly spaced points for a small chart (`PLAN.md` `T26`).
    public static func sparkline(
        bars: [Bar],
        count: Int = 40,
        tradeDate: TradeDate? = nil,
        upTo: Date? = nil,
        quote: Quote? = nil,
        schedule: SessionSchedule = .usEquities,
        regularHoursOnly: Bool = true,
        decimals: Int = 4
    ) -> [Double] {
        guard count > 0 else { return [] }
        let selected = selectDayBars(
            from: bars,
            tradeDate: tradeDate,
            upTo: upTo,
            schedule: schedule,
            allowedSessions: regularHoursOnly ? [.regular] : nil
        )
        guard !selected.isEmpty else { return [] }

        var knots: [Double] = []
        knots.reserveCapacity(selected.count + 1)
        knots.append(selected[0].open)
        for bar in selected {
            knots.append(bar.close)
        }

        let shownDate = barTradeDate(of: selected[selected.count - 1], schedule: schedule)
        if isQuote(quote, of: shownDate, requestedDate: tradeDate, upTo: upTo, schedule: schedule),
           let live = livePrice(of: quote, after: selected.last, regularHoursOnly: regularHoursOnly, schedule: schedule) {
            // A price of a later time is a point of its own: the last bar keeps its close (`A91`). The same price again adds none.
            if live != knots[knots.count - 1], let last = selected.last, last.interval.isIntraday,
               let time = quote?.lastTradeTimestamp, time >= endTime(of: last, next: nil, schedule: schedule) {
                knots.append(live)
            } else {
                knots[knots.count - 1] = live
            }
        }

        let segmentCount = knots.count - 1
        if count == 1 || segmentCount <= 0 {
            return [roundHalfUp(knots[0], decimals: decimals)]
        }

        let denom = Double(count - 1)
        var points: [Double] = []
        points.reserveCapacity(count)
        for i in 0..<count {
            let position = (Double(segmentCount) * Double(i)) / denom
            let baseIndex = Int(floor(position))
            let fraction = position - floor(position)
            if fraction == 0.0 || baseIndex >= segmentCount {
                let clampedIdx = min(max(0, baseIndex), segmentCount)
                points.append(roundHalfUp(knots[clampedIdx], decimals: decimals))
            } else {
                let a = knots[baseIndex]
                let b = knots[baseIndex + 1]
                points.append(roundHalfUp(a + (b - a) * fraction, decimals: decimals))
            }
        }
        return points
    }

    // MARK: - 4. Single-Day Volume by Price (`n` Bins, by Session)

    /// Computes a single trade date's volume-by-price histogram in `bins` price levels, filtered to regular hours or any requested set of `SessionKind`s (`PLAN.md` `T26`).
    public static func volumeProfile(
        bars: [Bar],
        tradeDate: TradeDate? = nil,
        bins: Int = 24,
        regularHoursOnly: Bool = true,
        sessions: Set<SessionKind>? = nil,
        upTo: Date? = nil,
        schedule: SessionSchedule = .usEquities,
        decimals: Int = 2
    ) -> [VolumePriceBucket] {
        let effectiveSessions = sessions ?? (regularHoursOnly ? Set([SessionKind.regular]) : nil)
        return volumeProfileBySession(
            bars: bars,
            tradeDate: tradeDate,
            bins: bins,
            sessions: effectiveSessions,
            upTo: upTo,
            schedule: schedule,
            decimals: decimals
        ).map(\.bucket)
    }

    /// Computes a single trade date's volume-by-price histogram in `bins` price levels, preserving each bin's per-session volume breakdown (`PLAN.md` `T26`).
    public static func volumeProfileBySession(
        bars: [Bar],
        tradeDate: TradeDate? = nil,
        bins: Int = 24,
        sessions: Set<SessionKind>? = nil,
        upTo: Date? = nil,
        schedule: SessionSchedule = .usEquities,
        decimals: Int = 2
    ) -> [SessionVolumePriceBucket] {
        guard bins > 0 else { return [] }
        let selected = selectDayBars(
            from: bars,
            tradeDate: tradeDate,
            upTo: upTo,
            schedule: schedule,
            allowedSessions: sessions
        )
        guard !selected.isEmpty else { return [] }

        var minLow = Double.greatestFiniteMagnitude
        var maxHigh = -Double.greatestFiniteMagnitude
        for bar in selected {
            if bar.low < minLow { minLow = bar.low }
            if bar.high > maxHigh { maxHigh = bar.high }
        }
        guard minLow.isFinite, maxHigh.isFinite, maxHigh >= minLow else { return [] }

        let span = maxHigh - minLow
        let width = span > 0.0 ? (span / Double(bins)) : 1.0
        var totalSizes = [Double](repeating: 0.0, count: bins)
        var bySession = [[SessionKind: Double]](repeating: [:], count: bins)

        for bar in selected {
            let mid = (bar.open + bar.close) * 0.5
            let rawIndex = Int(floor((mid - minLow) / width))
            let index = min(max(0, rawIndex), bins - 1)
            let vol = Double(max(0, bar.volume))
            totalSizes[index] += vol
            let sess = bar.sessionKind ?? (bar.interval.isIntraday ? schedule.session(at: bar.timestamp) : .regular)
            bySession[index][sess, default: 0.0] += vol
        }

        return (0..<bins).map { i in
            SessionVolumePriceBucket(
                price: roundHalfUp(minLow + width * (Double(i) + 0.5), decimals: decimals),
                size: totalSizes[i],
                volumeBySession: bySession[i]
            )
        }
    }

    /// Merges fine-grained histogram rows (such as IB's 1-cent 5-day `reqHistogramData` response, `GATEWAY-FACTS.md` §Quotes) into `bins` evenly spaced price buckets.
    public static func mergeVolumeBuckets(
        _ buckets: [VolumePriceBucket],
        bins: Int = 24,
        decimals: Int = 2
    ) -> [VolumePriceBucket] {
        guard bins > 0 else { return [] }
        let valid = buckets.filter { $0.price.isFinite && $0.size.isFinite && $0.size >= 0.0 }
        guard !valid.isEmpty else { return [] }
        if valid.count <= bins {
            return valid.sorted { $0.price < $1.price }
        }

        var minPrice = Double.greatestFiniteMagnitude
        var maxPrice = -Double.greatestFiniteMagnitude
        for b in valid {
            if b.price < minPrice { minPrice = b.price }
            if b.price > maxPrice { maxPrice = b.price }
        }
        guard minPrice.isFinite, maxPrice.isFinite, maxPrice >= minPrice else { return [] }

        let span = maxPrice - minPrice
        let width = span > 0.0 ? (span / Double(bins)) : 1.0
        var sizes = [Double](repeating: 0.0, count: bins)
        for b in valid {
            let idx = min(max(0, Int(floor((b.price - minPrice) / width))), bins - 1)
            sizes[idx] += b.size
        }
        return (0..<bins).map { i in
            VolumePriceBucket(
                price: roundHalfUp(minPrice + width * (Double(i) + 0.5), decimals: decimals),
                size: sizes[i]
            )
        }
    }

    // MARK: - 5. Implied Volatility Rank and Percentile

    /// Computes IV Rank (`0...100`), `IVRankBand`, and IV Percentile (`0...100`) from a series of `VolatilityPoint`s.
    public static func ivSummary(
        points: [VolatilityPoint],
        current: Double? = nil,
        tradingDays: Int = 252
    ) -> ImpliedVolatilitySummary? {
        let ordered = points.sorted { $0.tradeDate < $1.tradeDate }.map(\.value)
        return ivSummary(values: ordered, current: current, tradingDays: tradingDays)
    }

    /// Computes IV Rank (`0...100`), `IVRankBand`, and IV Percentile (`0...100`) from a chronological array of annualized volatility fractions.
    public static func ivSummary(
        values: [Double],
        current: Double? = nil,
        tradingDays: Int = 252
    ) -> ImpliedVolatilitySummary? {
        let windowCount = max(1, tradingDays)
        let finite = values.filter { $0.isFinite && $0 >= 0.0 }
        let slice = finite.count > windowCount ? Array(finite.suffix(windowCount)) : finite
        let resolvedCurrent: Double? = {
            if let current, current.isFinite, current >= 0.0 {
                return current
            }
            return slice.last
        }()
        guard !slice.isEmpty, let cur = resolvedCurrent else {
            return nil
        }

        // Without a range (one point, or a flat series) there is no rank.
        guard let lo = slice.min(), let hi = slice.max(), hi > lo else {
            return nil
        }
        let rank = min(100, max(0, Int(jsRound(((cur - lo) / (hi - lo)) * 100.0))))

        let strictlyBelowCount = slice.reduce(0) { count, sample in
            sample < cur ? (count + 1) : count
        }
        let percentile = min(
            100,
            max(0, Int(jsRound((Double(strictlyBelowCount) / Double(slice.count)) * 100.0)))
        )

        return ImpliedVolatilitySummary(
            current: cur,
            low: lo,
            high: hi,
            ivRank: rank,
            ivPercentile: percentile
        )
    }

    /// Computes 52-week (`252`-day) IV Rank (`0...100`) from `points`.
    public static func ivRank(
        points: [VolatilityPoint],
        current: Double? = nil,
        tradingDays: Int = 252
    ) -> Int? {
        ivSummary(points: points, current: current, tradingDays: tradingDays)?.ivRank
    }

    /// Computes 52-week (`252`-day) IV Rank (`0...100`) from `values`.
    public static func ivRank(
        values: [Double],
        current: Double? = nil,
        tradingDays: Int = 252
    ) -> Int? {
        ivSummary(values: values, current: current, tradingDays: tradingDays)?.ivRank
    }

    /// Computes 52-week (`252`-day) IV Percentile (`0...100`) from `points`.
    public static func ivPercentile(
        points: [VolatilityPoint],
        current: Double? = nil,
        tradingDays: Int = 252
    ) -> Int? {
        ivSummary(points: points, current: current, tradingDays: tradingDays)?.ivPercentile
    }

    /// Computes 52-week (`252`-day) IV Percentile (`0...100`) from `values`.
    public static func ivPercentile(
        values: [Double],
        current: Double? = nil,
        tradingDays: Int = 252
    ) -> Int? {
        ivSummary(values: values, current: current, tradingDays: tradingDays)?.ivPercentile
    }

    // MARK: - Private Helpers

    /// The trade date `bar` belongs to.
    public static func barTradeDate(of bar: Bar, schedule: SessionSchedule) -> TradeDate {
        if bar.interval.isIntraday {
            return schedule.tradeDate(at: bar.timestamp)
        }
        return TradeDate(easternCalendarDateOf: bar.timestamp)
    }

    internal static func startTime(of bar: Bar, schedule: SessionSchedule) -> Date {
        guard bar.interval == .day1 else { return bar.timestamp }
        let date = TradeDate(easternCalendarDateOf: bar.timestamp)
        return schedule.regularOpenMinute(on: date).map { date.easternDate(minuteOfDay: $0) } ?? bar.timestamp
    }

    /// When `bar` was complete: its length after the start, or earlier where the next bar begins (an hour bar cut off by the close); a daily bar with the regular close.
    internal static func endTime(of bar: Bar, next: Bar?, schedule: SessionSchedule) -> Date {
        switch bar.interval {
        case .day1:
            let date = TradeDate(easternCalendarDateOf: bar.timestamp)
            return schedule.regularCloseMinute(on: date).map { date.easternDate(minuteOfDay: $0) }
                ?? bar.timestamp.addingTimeInterval(86_400)
        case .week1:
            return bar.timestamp.addingTimeInterval(7 * 86_400)
        case .month1:
            return bar.timestamp.addingTimeInterval(31 * 86_400)
        case .quarter1:
            return bar.timestamp.addingTimeInterval(92 * 86_400)
        case .year1:
            return bar.timestamp.addingTimeInterval(366 * 86_400)
        default:
            var hourCandles = SessionCandles(bar.interval, schedule: schedule)
            let end = hourCandles?.slot(at: bar.timestamp)?.end
                ?? bar.timestamp.addingTimeInterval(Double(bar.interval.durationSeconds ?? 0))
            guard let next, next.timestamp > bar.timestamp else { return end }
            return min(end, next.timestamp)
        }
    }

    /// How long before 8:00 PM a replayed day ends, so that its last moment is not the first one of the next trade date.
    public static let lastInstant: TimeInterval = 0.001

    /// Whether what ends at `end` is over at `moment`; at the last instant of a replayed day the minute that ends with it is.
    static func isOver(_ end: Date, at moment: Date) -> Bool { end.timeIntervalSince(moment) < lastInstant * 2 }

    /// The bars that were complete at `cutoff`; all of them without one.
    private static func endedBars(_ ordered: [Bar], by cutoff: Date?, schedule: SessionSchedule) -> [Bar] {
        guard let cutoff else { return ordered }
        return ordered.enumerated().filter { index, bar in
            isOver(endTime(of: bar, next: index + 1 < ordered.count ? ordered[index + 1] : nil, schedule: schedule), at: cutoff)
        }.map(\.element)
    }

    /// Whether `quote` belongs to `targetDate` and was known at `upTo`. A quote without a trade time is only taken for "now".
    private static func isQuote(
        _ quote: Quote?,
        of targetDate: TradeDate,
        requestedDate: TradeDate?,
        upTo: Date?,
        schedule: SessionSchedule
    ) -> Bool {
        guard let quote else { return false }
        guard let time = quote.lastTradeTimestamp else { return requestedDate == nil && upTo == nil }
        if let upTo, time > upTo { return false }
        return schedule.tradeDate(at: time) == targetDate
    }

    private static func livePrice(
        of quote: Quote?,
        after lastBar: Bar?,
        regularHoursOnly: Bool,
        schedule: SessionSchedule
    ) -> Double? {
        guard let price = quote?.last ?? quote?.markPrice, price.isFinite else { return nil }
        if let time = quote?.lastTradeTimestamp {
            if let lastBar, time < lastBar.timestamp { return nil }
            if regularHoursOnly && schedule.session(at: time) != .regular { return nil }
        }
        return price
    }

    internal static func chronologicalFiniteBars(_ bars: [Bar]) -> [Bar] {
        let valid = bars.filter {
            $0.open.isFinite && $0.high.isFinite && $0.low.isFinite && $0.close.isFinite
        }
        guard valid.count > 1 else { return valid }
        var isSorted = true
        for idx in 1..<valid.count where valid[idx].timestamp < valid[idx - 1].timestamp {
            isSorted = false
            break
        }
        return isSorted ? valid : valid.sorted { $0.timestamp < $1.timestamp }
    }

    private static func selectDayBars(
        from bars: [Bar],
        tradeDate: TradeDate?,
        upTo: Date?,
        schedule: SessionSchedule,
        allowedSessions: Set<SessionKind>?
    ) -> [Bar] {
        let ordered = chronologicalFiniteBars(bars)
        guard !ordered.isEmpty else { return [] }

        let sessionFiltered = endedBars(ordered, by: upTo, schedule: schedule).filter { bar in
            if let allowedSessions, bar.interval.isIntraday {
                let sess = bar.sessionKind ?? schedule.session(at: bar.timestamp)
                guard allowedSessions.contains(sess) else { return false }
            }
            return true
        }
        guard !sessionFiltered.isEmpty else { return [] }

        let targetDate: TradeDate
        if let requested = tradeDate {
            targetDate = schedule.isTradingDay(requested)
                ? requested
                : schedule.previousTradingDay(before: requested)
        } else if let upTo {
            let atCutoff = schedule.tradeDate(at: upTo)
            targetDate = schedule.isTradingDay(atCutoff)
                ? atCutoff
                : schedule.previousTradingDay(before: atCutoff)
        } else {
            targetDate = barTradeDate(of: sessionFiltered[sessionFiltered.count - 1], schedule: schedule)
        }

        let exactMatches = sessionFiltered.filter {
            barTradeDate(of: $0, schedule: schedule) == targetDate
        }
        if !exactMatches.isEmpty {
            return exactMatches
        }

        // If `bars` only held an earlier trading day prior to `targetDate`, only fall back when `tradeDate` was nil.
        if tradeDate == nil, let lastBar = sessionFiltered.last {
            let latestAvailable = barTradeDate(of: lastBar, schedule: schedule)
            return sessionFiltered.filter {
                barTradeDate(of: $0, schedule: schedule) == latestAvailable
            }
        }
        return []
    }

    @inline(__always)
    internal static func jsRound(_ x: Double) -> Double {
        guard x.isFinite else { return x }
        let f = floor(x)
        return (x - f >= 0.5) ? (f + 1.0) : f
    }

    @inline(__always)
    internal static func roundHalfUp(_ value: Double, decimals: Int) -> Double {
        guard value.isFinite else { return value }
        let clamped = max(0, min(8, decimals))
        var factor = 1.0
        for _ in 0..<clamped {
            factor *= 10.0
        }
        return jsRound(value * factor) / factor
    }
}
