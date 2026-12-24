import Foundation
import KeelDomain

/// One bar before it is written into a message.
public struct WireBar: Sendable, Hashable {
    public var start: Date
    public var open: Double
    public var high: Double
    public var low: Double
    public var close: Double
    public var volume: Double
    public var average: Double
    public var trades: Int

    public init(
        start: Date, open: Double, high: Double, low: Double, close: Double, volume: Double, average: Double, trades: Int
    ) {
        self.start = start
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
        self.average = average
        self.trades = trades
    }

    /// A bar of a single price.
    init(start: Date, price: Double, volume: Double = 0, trades: Int = 0) {
        self.init(start: start, open: price, high: price, low: price, close: price, volume: volume, average: price, trades: trades)
    }

    mutating func add(_ other: WireBar) {
        let total = volume + other.volume
        average = total > 0 ? (average * volume + other.average * other.volume) / total : (average + other.average) / 2
        high = max(high, other.high)
        low = min(low, other.low)
        close = other.close
        volume = total
        trades += other.trades
    }
}

/// The made-up price path of one instrument: the same symbol, day and minute always give the same price.
///
/// Each trade date runs from the close before to its own close at the end of the regular session, with a wave that is zero at
/// both ends, and drifts around that close until the evening, so days join without a jump. The day of the scenario runs to the
/// scenario's last price at the scenario's moment and ends there; what comes after it is only what a test trades.
struct WirePath: Sendable {
    /// One trade date of the path.
    struct Day: Sendable {
        let date: TradeDate
        let before: Double
        let close: Double
        let start: Date
        /// When `close` is reached.
        let settled: Date
        let end: Date
        let waves: [Double]
        let swing: Double

        func price(at instant: Date) -> Double {
            if instant <= settled {
                let t = min(1, max(0, instant.timeIntervalSince(start) / max(1, settled.timeIntervalSince(start))))
                let wave = waves.enumerated().reduce(0) { $0 + $1.element * sin(Double.pi * Double($1.offset + 1) * t) }
                return before + (close - before) * t + swing * wave
            }
            let t = min(1, instant.timeIntervalSince(settled) / max(1, end.timeIntervalSince(settled)))
            return close + swing * 0.3 * (waves.first ?? 0) * sin(Double.pi * t)
        }
    }

    let seed: UInt64
    /// Last price and the close before it.
    let last: Double
    let previousClose: Double
    /// Volatility of a year as a fraction.
    let volatility: Double
    let averageVolume: Double
    let step: Double
    /// The moment of the scenario and its trade date.
    let moment: Date
    let calendar: WireCalendar
    let hours: WireHours

    /// A number from 0 to 1 that depends only on its inputs.
    static func noise(_ values: UInt64...) -> Double {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for value in values {
            state = (state ^ value) &* 0xBF58_476D_1CE4_E5B9
            state ^= state >> 29
            state = state &* 0x94D0_49BB_1331_11EB
            state ^= state >> 32
        }
        return Double(state >> 11) / Double(UInt64(1) << 53)
    }

    static func seed(of text: String) -> UInt64 {
        text.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
    }

    private static func key(_ day: TradeDate) -> UInt64 { UInt64(bitPattern: Int64(day.mockDayOffset)) }

    func rounded(_ price: Double) -> Double {
        WireNumber.rounded(max(step, (price / step).rounded() * step), 4)
    }

    /// The last `count` trade dates with close and the close before, oldest first; the last one is the scenario's own.
    func days(_ count: Int) -> [Day] {
        let today = calendar.tradeDate(at: moment)
        var close = last
        var result: [Day] = []
        for date in calendar.tradingDays(max(1, count), upTo: today).reversed() {
            let before: Double
            if date == today {
                before = previousClose
            } else {
                let turn = (Self.noise(seed, Self.key(date), 7) - 0.48) * 2.6 * volatility / 15.9
                before = rounded(close / (1 + turn))
            }
            result.append(day(date, before: before, close: close, isToday: date == today))
            close = before
        }
        return result.reversed()
    }

    private func day(_ date: TradeDate, before: Double, close: Double, isToday: Bool) -> Day {
        let whole = calendar.sessions(of: hours, on: date) + calendar.sessions(of: hours, on: date, venue: "EARLY")
        let start = whole.map(\.start).min() ?? date.easternDate(minuteOfDay: 570)
        let end = whole.map(\.end).max() ?? date.easternDate(minuteOfDay: 960)
        let regularEnd = calendar.sessions(of: hours, on: date, regularOnly: true).first?.end ?? end
        return Day(
            date: date, before: before, close: close, start: start, settled: isToday ? moment : regularEnd, end: isToday ? moment : end,
            waves: (1...7).map { (Self.noise(seed, Self.key(date), UInt64($0)) - 0.5) / Double($0).squareRoot() },
            swing: before * volatility / 15.9 * 0.7
        )
    }

    // MARK: - Bars

    /// A stretch of a day with its figures. Every bar is cut from the same stretches: the day's parts are cut into five minutes,
    /// those into single minutes, those into five seconds and into seconds. A cut keeps the high, the low, the volume and the
    /// number of trades of what it cuts, so bars of all sizes tell the same story.
    private struct Stretch {
        var bar: WireBar
        let end: Date
    }

    /// The parts of a trade date: the Early hour, before, during and after the regular session.
    private func parts(of day: Day) -> [Stretch] {
        let regular = calendar.sessions(of: hours, on: day.date, regularOnly: true)
        let bells = regular.flatMap { [$0.start, $0.end] }
        // Of everything else the calendar gives the same hours for this venue as for SMART: each would be there twice.
        var spans = hours == .stock ? calendar.sessions(of: hours, on: day.date, venue: "EARLY") : []
        for span in calendar.sessions(of: hours, on: day.date) {
            var from = span.start
            for cut in bells.filter({ span.start < $0 && $0 < span.end }) + [span.end] {
                spans.append(DateInterval(start: from, end: cut))
                from = cut
            }
        }
        return spans.filter { $0.start < day.end }.map { span in
            let end = min(span.end, day.end)
            let length = end.timeIntervalSince(span.start)
            let key = [seed, Self.key(day.date), offset(span.start, in: day)]
            let samples = (0...16).map { day.price(at: span.start.addingTimeInterval(length * Double($0) / 16)) }
            let margin = day.before * volatility / 15.9 * 0.06
            let (opened, closed) = (rounded(samples[0]), rounded(samples[16]))
            let isRegular = regular.contains { $0.start <= span.start && span.start < $0.end }
            let share = length / (isRegular ? 23_400 : 59_400) * (isRegular ? 0.94 : 0.06)
            let volume = (averageVolume * share * (0.7 + 0.6 * Self.noise(key[0], key[1], key[2], 5))).rounded()
            return Stretch(bar: WireBar(
                start: span.start, open: opened,
                high: max(opened, closed, rounded((samples.max() ?? opened) + margin * Self.noise(key[0], key[1], key[2], 3))),
                low: min(opened, closed, rounded((samples.min() ?? opened) - margin * Self.noise(key[0], key[1], key[2], 4))),
                close: closed, volume: volume, average: WireNumber.rounded(samples.reduce(0, +) / 17, 3),
                trades: averageVolume > 0 ? Int(volume / 85) + 1 : 0
            ), end: end)
        }
    }

    private func offset(_ instant: Date, in day: Day) -> UInt64 {
        UInt64(max(0, instant.timeIntervalSince(day.start)))
    }

    /// Cuts a stretch at the whole multiples of `seconds`.
    private func cut(_ stretch: Stretch, into seconds: Int, of day: Day) -> [Stretch] {
        let whole = stretch.bar
        let size = Double(seconds)
        var edges = [whole.start]
        while let from = edges.last, from < stretch.end {
            edges.append(min(stretch.end, Date(timeIntervalSince1970: (floor(from.timeIntervalSince1970 / size) + 1) * size)))
        }
        let count = edges.count - 1
        guard count > 1 else { return [stretch] }
        let key = Self.key(day.date)
        // A piece that has only begun has the shares of its part (`A102`).
        let weights = (0..<count).map {
            (0.6 + 0.8 * Self.noise(seed, key, offset(edges[$0], in: day), UInt64(seconds), 5)) * edges[$0 + 1].timeIntervalSince(edges[$0]) / size
        }
        let sum = weights.reduce(0, +)
        var (volume, trades, opened) = (whole.volume, whole.trades, whole.open)
        var result: [Stretch] = []
        for place in 0..<count {
            let isLast = place == count - 1
            let closed = isLast ? whole.close : min(whole.high, max(whole.low, rounded(day.price(at: edges[place + 1]))))
            func wick(_ salt: UInt64) -> Double {
                let part = (whole.high - whole.low) * 0.06 * Self.noise(seed, key, offset(edges[place], in: day), UInt64(seconds), salt)
                return WireNumber.rounded((part / step).rounded() * step, 4)
            }
            let own = isLast ? volume : min(volume, (whole.volume * weights[place] / sum).rounded(.down))
            let ownTrades = isLast ? trades : min(trades, Int(Double(whole.trades) * weights[place] / sum))
            volume -= own
            trades -= ownTrades
            let (high, low) = (max(opened, closed), min(opened, closed))
            result.append(Stretch(bar: WireBar(
                start: edges[place], open: opened, high: min(whole.high, WireNumber.rounded(high + wick(8), 4)),
                low: max(whole.low, WireNumber.rounded(low - wick(9), 4)), close: closed, volume: own,
                average: WireNumber.rounded((opened + closed) / 2, 3), trades: ownTrades
            ), end: edges[place + 1]))
            opened = closed
        }
        // The high and the low of the whole lie where the price came closest to them.
        if let top = result.indices.max(by: { result[$0].bar.high < result[$1].bar.high }) { result[top].bar.high = whole.high }
        if let bottom = result.indices.min(by: { result[$0].bar.low < result[$1].bar.low }) { result[bottom].bar.low = whole.low }
        return result
    }

    /// Bars of `seconds` over some spans of a day. They begin on whole multiples of their size; the first one of a span may be
    /// shorter. `pricing` turns the price of the path into the price of an option; a stock has none.
    func bars(of day: Day, spans: [DateInterval], seconds: Int, pricing: ((Double, Date) -> Double)? = nil) -> [WireBar] {
        guard seconds > 0 else { return [] }
        var stretches = parts(of: day).filter { part in spans.contains { $0.start < part.end && part.bar.start < $0.end } }
        for size in [300, 60, 5, 1] {
            stretches = stretches.flatMap { cut($0, into: size, of: day) }.filter { piece in
                spans.contains { $0.start <= piece.bar.start && piece.end <= $0.end }
            }
            if seconds % size == 0 { break }
        }
        if let pricing {
            for place in stretches.indices {
                let (bar, end) = (stretches[place].bar, stretches[place].end)
                let (opened, closed) = (rounded(pricing(bar.open, bar.start)), rounded(pricing(bar.close, end)))
                // A put is highest where its stock is lowest.
                let ends = [rounded(pricing(bar.high, bar.start)), rounded(pricing(bar.low, bar.start)), opened, closed]
                stretches[place].bar.open = opened
                stretches[place].bar.close = closed
                stretches[place].bar.high = ends.max() ?? opened
                stretches[place].bar.low = ends.min() ?? opened
                stretches[place].bar.average = WireNumber.rounded((opened + closed) / 2, 3)
            }
        }
        var result: [WireBar] = []
        var (group, end) = (0.0, Date.distantPast)
        for stretch in stretches {
            let next = floor(stretch.bar.start.timeIntervalSince1970 / Double(seconds))
            if next == group, end == stretch.bar.start, var last = result.popLast() {
                last.add(stretch.bar)
                result.append(last)
            } else {
                result.append(stretch.bar)
            }
            (group, end) = (next, stretch.end)
        }
        return result
    }

    /// The parts of a day that lie in `spans` as one bar.
    func whole(of day: Day, spans: [DateInterval]) -> WireBar? {
        let inside = parts(of: day).filter { part in spans.contains { $0.start <= part.bar.start && part.end <= $0.end } }
        guard var result = inside.first?.bar else { return nil }
        for part in inside.dropFirst() { result.add(part.bar) }
        return result
    }
}

/// Prices of options after Black and Scholes, without interest and dividends: enough for figures that agree with each other.
public enum WireOptionMath {
    public struct Figures: Sendable, Hashable {
        public var price: Double
        public var delta: Double
        public var gamma: Double
        /// For one day.
        public var theta: Double
        /// For one point of volatility.
        public var vega: Double
    }

    private static func normal(_ x: Double) -> Double { 0.5 * erfc(-x / 2.0.squareRoot()) }

    /// `years` until the last trade, `volatility` as a fraction of a year.
    public static func figures(spot: Double, strike: Double, isCall: Bool, years: Double, volatility: Double) -> Figures {
        let inner = max(0, isCall ? spot - strike : strike - spot)
        guard years > 0, volatility > 0, spot > 0, strike > 0 else {
            let delta = inner > 0 ? (isCall ? 1.0 : -1.0) : 0
            return Figures(price: inner, delta: delta, gamma: 0, theta: 0, vega: 0)
        }
        let spread = volatility * years.squareRoot()
        let d1 = (log(spot / strike) + 0.5 * volatility * volatility * years) / spread
        let d2 = d1 - spread
        let density = exp(-0.5 * d1 * d1) / (2 * Double.pi).squareRoot()
        let call = spot * normal(d1) - strike * normal(d2)
        return Figures(
            price: max(inner, isCall ? call : call - spot + strike),
            delta: isCall ? normal(d1) : normal(d1) - 1,
            gamma: density / (spot * spread),
            theta: -spot * density * volatility / (2 * years.squareRoot()) / 365,
            vega: spot * density * years.squareRoot() / 100
        )
    }

    /// The volatility at which an option costs `price`, or `nil` when none between 1 % and 500 % does.
    public static func volatility(price: Double, spot: Double, strike: Double, isCall: Bool, years: Double) -> Double? {
        func cost(_ volatility: Double) -> Double {
            figures(spot: spot, strike: strike, isCall: isCall, years: years, volatility: volatility).price
        }
        var (low, high) = (0.01, 5.0)
        guard years > 0, cost(low) <= price, price <= cost(high) else { return nil }
        for _ in 0..<60 {
            let middle = (low + high) / 2
            if cost(middle) < price { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }
}
