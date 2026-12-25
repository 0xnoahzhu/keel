import Foundation
import KeelDomain
import Synchronization

// MARK: - Day Stats & Volatility Models

/// Regular-session OHLC, volume, VWAP, and daily change for one US trading day (`KD.dayStats`).
public struct CanonicalDayStats: Sendable, Hashable, Codable {
    public let dayOffset: Int
    public let tradeDate: TradeDate
    public let open: Double
    public let high: Double
    public let low: Double
    public let close: Double
    public let volume: Int
    public let vwap: Double
    public let previousClose: Double
    public let changePercent: Double

    public init(
        dayOffset: Int,
        open: Double,
        high: Double,
        low: Double,
        close: Double,
        volume: Int,
        vwap: Double,
        previousClose: Double,
        changePercent: Double
    ) {
        self.dayOffset = dayOffset
        self.tradeDate = TradeDate(mockDayOffset: dayOffset)
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = max(0, volume)
        self.vwap = vwap
        self.previousClose = previousClose
        self.changePercent = changePercent
    }
}

/// Daily implied volatility and 30-day annualized historical volatility sample (`KD.volHistory`).
public struct CanonicalVolatilityPoint: Sendable, Hashable, Codable {
    public let dayOffset: Int
    public let tradeDate: TradeDate
    public let impliedVolatility: Double
    public let historicalVolatility: Double

    public init(
        dayOffset: Int,
        impliedVolatility: Double,
        historicalVolatility: Double
    ) {
        self.dayOffset = dayOffset
        self.tradeDate = TradeDate(mockDayOffset: dayOffset)
        self.impliedVolatility = impliedVolatility
        self.historicalVolatility = historicalVolatility
    }
}

// MARK: - Internal Deterministic Math & Calendar Helpers (`keel-data.js`)

internal enum KDMath {
    private static let pow10: [Double] = [
        1.0, 10.0, 100.0, 1_000.0, 10_000.0, 100_000.0, 1_000_000.0
    ]

    /// Exact JavaScript `Math.round(x)` semantics (`+0.5` rounds toward `+Infinity`, e.g. `-1.5 -> -1.0`).
    @inline(__always)
    static func jsRound(_ x: Double) -> Double {
        guard x.isFinite else { return x }
        let f = floor(x)
        return (x - f >= 0.5) ? (f + 1.0) : f
    }

    @inline(__always)
    static func r2(_ v: Double) -> Double {
        jsRound(v * 100.0) / 100.0
    }

    @inline(__always)
    static func rd(_ v: Double, _ decimals: Int) -> Double {
        let clamped = max(0, min(6, decimals))
        let p = pow10[clamped]
        return jsRound(v * p) / p
    }

    @inline(__always)
    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        v < lo ? lo : (v > hi ? hi : v)
    }

    @inline(__always)
    static func clampInt(_ v: Int, _ lo: Int, _ hi: Int) -> Int {
        v < lo ? lo : (v > hi ? hi : v)
    }

    /// Exact 32-bit FNV-1a seed matching `keel-data.js` `seedOf`.
    @inline(__always)
    static func seedOf(_ text: String) -> Int32 {
        var h: UInt32 = 2_166_136_261
        for unit in text.utf16 {
            h = (h ^ UInt32(unit)) &* 16_777_619
        }
        return Int32(bitPattern: h)
    }

    /// Exact 32-bit integer hash in `[0, 1)` matching `keel-data.js` `hs(a, b)`.
    @inline(__always)
    static func hs(_ a: Int32, _ b: Int32) -> Double {
        let ua = UInt32(bitPattern: a)
        let ub = UInt32(bitPattern: b) &+ 0x632B_E5AB
        var x = (ua &* 0x9E37_79B1) ^ (ub &* 0x85EB_CA6B)
        x ^= x >> 15
        x = x &* 0x2C1B_3C6D
        x ^= x >> 12
        x = x &* 0x297A_2D39
        x ^= x >> 15
        return Double(x) / 4_294_967_296.0
    }

    @inline(__always)
    static func hs(_ a: Int32, _ b: Int) -> Double {
        hs(a, Int32(truncatingIfNeeded: b))
    }

    /// Pseudo-Gaussian noise in `[-3, 3)` matching `keel-data.js` `gz(a, b)`.
    @inline(__always)
    static func gz(_ a: Int32, _ b: Int) -> Double {
        let b32 = Int32(truncatingIfNeeded: b)
        return (hs(a, b32) + hs(a, b32 &+ 7_919) + hs(a, b32 &+ 15_485) - 1.5) * 2.0
    }

    @inline(__always)
    static func vnoise(_ seed: Int32, _ t: Double) -> Double {
        let f = floor(t)
        let u = t - f
        let fi = Int32(truncatingIfNeeded: Int(f))
        let a = hs(seed, fi)
        let raw = (u != 0.0) ? (a + (hs(seed, fi &+ 1) - a) * u) : a
        return raw * 2.0 - 1.0
    }
}

// MARK: - Deterministic Price & Bar Engine (`keel-data.js` + `KD-FIX.md` + `LOCK-SYMBOLS.md`)

/// Deterministic OHLCV candlestick, quote, sparkline, volume-profile, and volatility generator porting `keel-data.js` (`KD-FIX` + 35 `LOCK-SYMBOLS` stocks/ETFs).
public enum BarGenerator: Sendable {
    public static let canonicalNowDayOffset: Int = 0
    public static let canonicalNowMinuteET: Int = 832
    public static let maxHistoricalDailyBars: Int = 400
    internal static let dayMinOffset: Int = -660
    internal static let dayMaxOffset: Int = 130

    private static let wav: [Double] = [390.0, 140.0, 55.0, 21.0, 8.0].map { 6.283185307179586 / $0 }
    private static let amp: [Double] = [0.75, 0.6, 0.45, 0.35, 0.25]

    /// The 12 zero-volume overnight 15-minute bucket indices (counted from Thu 9:00 PM ET) for `PLD` (`lock.html`, `LOCK6-IB.md` Q5).
    public static let pldEmptyOvernight15mIndices: Set<Int> = [
        1, 2, 7, 9, 11, 12, 14, 17, 22, 23, 24, 25
    ]

    // MARK: - Calendar & Session Tables

    private struct CalendarTable: Sendable {
        let tradingFlags: [Bool]
        let holidays: [Int: String]
        let halfDays: Set<Int>
        let tradingDays: [Int] // 404 entries, newest first (TD[0] == 0)
        let tradingDayIndex: [Int: Int]
        let sessionClockBase: [Double]
        let midnightUnixSeconds: [TimeInterval]
        let isConstantOffsetDay: [Bool]
    }

    private static let calendar: CalendarTable = {
        let holidayNames = [
            "New Year\u{2019}s Day",
            "Martin Luther King Jr. Day",
            "Presidents\u{2019} Day",
            "Good Friday",
            "Memorial Day",
            "Juneteenth",
            "Independence Day",
            "Labor Day",
            "Thanksgiving",
            "Christmas"
        ]
        let holidayCodes = [
            "250526", "250619", "250704", "250901", "251127",
            "251225", "260101", "260119", "260216", "260403",
            "260525", "260619", "260703", "260907", "261126",
            "261225", "270101", "270118", "270215", "270326"
        ]
        let halfDayCodes = [
            "250703", "251128", "251224", "260702", "261127", "261224"
        ]

        func offsetFromYYMMDD(_ code: String) -> Int {
            let yy = Int(code.prefix(2)) ?? 26
            let mm = Int(code.dropFirst(2).prefix(2)) ?? 1
            let dd = Int(code.suffix(2)) ?? 1
            return TradeDate(year: 2000 + yy, month: mm, day: dd).mockDayOffset
        }

        var holidays: [Int: String] = [:]
        for (idx, code) in holidayCodes.enumerated() {
            holidays[offsetFromYYMMDD(code)] = holidayNames[(idx + 4) % 10]
        }

        var halfDays = Set<Int>()
        for code in halfDayCodes {
            halfDays.insert(offsetFromYYMMDD(code))
        }

        let span = dayMaxOffset - dayMinOffset + 2
        var flags = [Bool](repeating: false, count: span)
        for d in dayMinOffset...(dayMaxOffset + 1) {
            let w = (((5 + d) % 7) + 7) % 7
            flags[d - dayMinOffset] = (w > 0 && w < 6 && holidays[d] == nil)
        }

        func isTDLocal(_ d: Int) -> Bool {
            d >= dayMinOffset && d <= dayMaxOffset + 1 && flags[d - dayMinOffset]
        }
        func closeLocal(_ d: Int) -> Int {
            halfDays.contains(d) ? 780 : 960
        }
        func eveLocal(_ d: Int) -> Int {
            let w = (((5 + d) % 7) + 7) % 7
            return w != 0 ? 1_200 : 1_080
        }
        func withinLocal(_ d: Int, _ m: Double) -> Double {
            var t = 0.0
            if isTDLocal(d) {
                let c = Double(closeLocal(d))
                t = (9.2 * min(m, 240.0)) / 240.0
                if m > 240.0 {
                    t += 0.15 * (min(m, 570.0) - 240.0)
                }
                if m > 570.0 {
                    t += min(m, c) - 570.0
                }
                if m > c {
                    t += 0.1 * (min(m, c + 240.0) - c)
                }
            }
            let s = Double(eveLocal(d))
            if m > s && isTDLocal(d + 1) {
                let w = 9.6 / ((1_260.0 - s) / 2.0 + 180.0)
                t += (w * (min(m, 1_260.0) - s)) / 2.0 + w * max(0.0, m - 1_260.0)
            }
            return t
        }

        var td: [Int] = []
        td.reserveCapacity(404)
        var cursor = 0
        while td.count < 404 && cursor >= dayMinOffset {
            if isTDLocal(cursor) {
                td.append(cursor)
            }
            cursor -= 1
        }
        var tdIndex: [Int: Int] = [:]
        for (i, day) in td.enumerated() {
            tdIndex[day] = i
        }

        var t0 = [Double](repeating: 0.0, count: span)
        for d in dayMinOffset...dayMaxOffset {
            t0[d - dayMinOffset + 1] = t0[d - dayMinOffset] + withinLocal(d, 1_440.0)
        }

        var midnights = [TimeInterval](repeating: 0, count: span + 1)
        for d in dayMinOffset...(dayMaxOffset + 2) {
            midnights[d - dayMinOffset] = TradeDate(mockDayOffset: d)
                .easternDate(minuteOfDay: 0, second: 0)
                .timeIntervalSince1970
        }
        var constantOffset = [Bool](repeating: false, count: span)
        for d in dayMinOffset...(dayMaxOffset + 1) {
            let idx = d - dayMinOffset
            constantOffset[idx] = abs((midnights[idx + 1] - midnights[idx]) - 86_400.0) < 0.5
        }

        return CalendarTable(
            tradingFlags: flags,
            holidays: holidays,
            halfDays: halfDays,
            tradingDays: td,
            tradingDayIndex: tdIndex,
            sessionClockBase: t0,
            midnightUnixSeconds: midnights,
            isConstantOffsetDay: constantOffset
        )
    }()

    /// The 404 cached NYSE trading-day offsets newest-first (`0, -1, -2, -3, -4, ...`).
    public static var tradingDayOffsets: [Int] {
        calendar.tradingDays
    }

    public static func isTradingDay(dayOffset d: Int) -> Bool {
        d >= dayMinOffset && d <= dayMaxOffset + 1 && calendar.tradingFlags[d - dayMinOffset]
    }

    public static func isHalfDay(dayOffset d: Int) -> Bool {
        calendar.halfDays.contains(d)
    }

    public static func holidayName(dayOffset d: Int) -> String? {
        calendar.holidays[d]
    }

    public static func closeMinuteET(dayOffset d: Int) -> Int {
        calendar.halfDays.contains(d) ? 780 : 960
    }

    public static func previousTradingDay(before dayOffset: Int) -> Int {
        guard dayOffset >= dayMinOffset else { return dayMinOffset }
        var d = min(dayOffset, dayMaxOffset + 2)
        repeat {
            d -= 1
        } while !isTradingDay(dayOffset: d) && d > dayMinOffset
        return d
    }

    public static func nextTradingDay(after dayOffset: Int) -> Int {
        guard dayOffset <= dayMaxOffset else { return dayMaxOffset }
        var d = max(dayOffset, dayMinOffset - 1)
        repeat {
            d += 1
        } while !isTradingDay(dayOffset: d) && d < dayMaxOffset
        return d
    }

    public static func weekdayIndex(dayOffset d: Int) -> Int {
        (((5 + d) % 7) + 7) % 7
    }

    public static func eveningStartMinuteET(dayOffset d: Int) -> Int {
        weekdayIndex(dayOffset: d) != 0 ? 1_200 : 1_080
    }

    public static func normalizeMoment(dayOffset: Int, minuteET: Int) -> (day: Int, minute: Int) {
        var d = dayOffset
        var m = minuteET
        while m < 0 {
            m += 1_440
            d -= 1
        }
        while m >= 1_440 {
            m -= 1_440
            d += 1
        }
        return (d, m)
    }

    internal static func normalizeFractionalMoment(dayOffset: Int, minuteET: Double) -> (day: Int, minute: Double) {
        var d = dayOffset
        var m = minuteET
        while m < 0.0 {
            m += 1_440.0
            d -= 1
        }
        while m >= 1_440.0 {
            m -= 1_440.0
            d += 1
        }
        return (d, m)
    }

    /// Maps an Eastern `(dayOffset, minuteET, second)` instant to an absolute `Date` in `America/New_York`.
    public static func easternTimestamp(dayOffset: Int, minuteET: Int, second: Int = 0) -> Date {
        let totalSeconds = minuteET * 60 + second
        var d = dayOffset + (totalSeconds / 86_400)
        var rem = totalSeconds % 86_400
        if rem < 0 {
            rem += 86_400
            d -= 1
        }
        let idx = d - dayMinOffset
        if idx >= 0 && idx < calendar.isConstantOffsetDay.count && calendar.isConstantOffsetDay[idx] {
            return Date(timeIntervalSince1970: calendar.midnightUnixSeconds[idx] + Double(rem))
        }
        return TradeDate(mockDayOffset: d).easternDate(minuteOfDay: rem / 60, second: rem % 60)
    }

    /// Classifies an Eastern `(dayOffset, minuteET)` moment into its `SessionKind` (`HOURS-SPEC.md` §1).
    public static func session(dayOffset rawDay: Int, minuteET rawMinute: Int) -> SessionKind {
        let (d, m) = normalizeMoment(dayOffset: rawDay, minuteET: rawMinute)
        let monday = tradeDateOffset(dayOffset: d, minuteET: m)
        if let friday = weekendStartDay(beforeTradeDay: monday) {
            if (d, m) < (friday, 1_200) { return .closed }
            if (d, m) < (monday - 1, 1_260) { return .weekend }
        }
        let eve = eveningStartMinuteET(dayOffset: d)
        if m >= eve {
            guard isTradingDay(dayOffset: d + 1) else { return .closed }
            return m < 1_260 ? .early : .overnight
        }
        guard isTradingDay(dayOffset: d) else { return .closed }
        if m < 240 { return .overnight }
        if m < 570 { return .pre }
        let close = closeMinuteET(dayOffset: d)
        if m < close { return .regular }
        if m < close + 240 { return .after }
        return .closed
    }

    /// Maps any Eastern `(dayOffset, minuteET)` moment to the trade-date offset it belongs to (`8:00 PM` ET roll, `HOURS-SPEC.md` §1).
    public static func tradeDateOffset(dayOffset: Int = 0, minuteET: Int = canonicalNowMinuteET) -> Int {
        let (d, m) = normalizeMoment(dayOffset: dayOffset, minuteET: minuteET)
        return (isTradingDay(dayOffset: d) && m < 1_200) ? d : nextTradingDay(after: d)
    }

    internal struct SessionSpan: Sendable {
        let session: SessionKind
        let startDay: Int
        let startMinute: Int
        let endDay: Int
        let endMinute: Int
    }

    internal static func tradeDateSessionSpans(forTradeDay T: Int) -> [SessionSpan] {
        guard isTradingDay(dayOffset: T) else { return [] }
        let prev = T - 1
        let close = closeMinuteET(dayOffset: T)
        let opening = weekendStartDay(beforeTradeDay: T).map {
            SessionSpan(session: .weekend, startDay: $0, startMinute: 1_200, endDay: prev, endMinute: 1_260)
        } ?? SessionSpan(session: .early, startDay: prev, startMinute: eveningStartMinuteET(dayOffset: prev), endDay: prev, endMinute: 1_260)
        var out: [SessionSpan] = [
            opening,
            SessionSpan(session: .overnight, startDay: prev, startMinute: 1_260, endDay: T, endMinute: 240),
            SessionSpan(session: .pre, startDay: T, startMinute: 240, endDay: T, endMinute: 570),
            SessionSpan(session: .regular, startDay: T, startMinute: 570, endDay: T, endMinute: close),
            SessionSpan(session: .after, startDay: T, startMinute: close, endDay: T, endMinute: close + 240)
        ]
        if close + 240 < 1_200 {
            out.append(SessionSpan(session: .closed, startDay: T, startMinute: close + 240, endDay: T, endMinute: 1_200))
        }
        return out
    }

    internal struct CalendarBarSegment: Sendable {
        let calendarDay: Int
        let startMinute: Int
        let endMinute: Int
        let session: SessionKind
    }

    internal static func barSegments(forTradeDay T: Int, extendedHours: Bool) -> [CalendarBarSegment] {
        guard isTradingDay(dayOffset: T) else { return [] }
        guard extendedHours else {
            return [CalendarBarSegment(calendarDay: T, startMinute: 570, endMinute: closeMinuteET(dayOffset: T), session: .regular)]
        }
        var segments: [CalendarBarSegment] = []
        for span in tradeDateSessionSpans(forTradeDay: T) where span.session != .closed {
            for day in span.startDay...span.endDay {
                segments.append(
                    CalendarBarSegment(
                        calendarDay: day,
                        startMinute: day == span.startDay ? span.startMinute : 0,
                        endMinute: day == span.endDay ? span.endMinute : 1_440,
                        session: span.session
                    )
                )
            }
        }
        return segments
    }

    internal static func tau(dayOffset d: Int, minuteET m: Double) -> Double {
        let clampedDay = KDMath.clampInt(d, dayMinOffset, dayMaxOffset)
        var t = 0.0
        if isTradingDay(dayOffset: clampedDay) {
            let c = Double(closeMinuteET(dayOffset: clampedDay))
            t = (9.2 * min(m, 240.0)) / 240.0
            if m > 240.0 {
                t += 0.15 * (min(m, 570.0) - 240.0)
            }
            if m > 570.0 {
                t += min(m, c) - 570.0
            }
            if m > c {
                t += 0.1 * (min(m, c + 240.0) - c)
            }
        }
        let s = Double(eveningStartMinuteET(dayOffset: clampedDay))
        if m > s && isTradingDay(dayOffset: clampedDay + 1) {
            let w = 9.6 / ((1_260.0 - s) / 2.0 + 180.0)
            t += (w * (min(m, 1_260.0) - s)) / 2.0 + w * max(0.0, m - 1_260.0)
        }
        return calendar.sessionClockBase[clampedDay - dayMinOffset] + t
    }

    // MARK: - Story Knots (`ANCH`) & Guard Barriers (`GUARD`)

    private struct GuardBarrier: Sendable {
        let startLinearMinute: Int
        let endLinearMinute: Int
        let level: Double
        let side: Double // 1 below | -1 above
    }

    /// Story knots `[day, minute, price]` including `KD-FIX.md` §4 SPY/QQQ/IWM anchors and lock-only 15m bar anchors.
    private static let anchorsBySymbol: [String: [(day: Int, minute: Int, price: Double)]] = [
        "NVDA": [(-4, 960, 178.95), (-3, 960, 182.2), (-2, 960, 180.6), (0, 570, 180.4), (0, 581, 181.2), (0, 693, 183.12)],
        "AAPL": [(-4, 960, 229.4), (-3, 960, 233.0), (-2, 960, 230.15), (0, 570, 219.6), (0, 575, 218.4), (0, 768, 222.8)],
        "MSFT": [(-4, 960, 443.85), (-3, 960, 451.0), (-2, 960, 451.3), (-1, 912, 448.2)],
        "META": [(-4, 960, 586.1), (-3, 960, 590.3), (-2, 631, 581.4), (-2, 960, 596.2), (0, 570, 606.2)],
        "TSLA": [(-4, 960, 355.9), (-3, 570, 353.4), (-3, 641, 349.9), (-3, 960, 348.6), (-2, 845, 346.6), (-2, 960, 345.6), (0, 570, 345.9)],
        "AMD": [(-4, 958, 131.2), (-4, 960, 131.25), (-3, 960, 135.6), (-2, 960, 138.15), (-1, 80, 136.4), (0, 375, 138.9), (0, 570, 139.3)],
        "SPY": [(-4, 570, 580.33), (-4, 585, 571.3), (-4, 960, 582.31), (-3, 960, 600.51), (-2, 960, 609.43), (0, 570, 612.81)],
        "QQQ": [(-4, 960, 500.89), (-3, 662, 498.0), (-3, 960, 515.68), (-2, 960, 530.26), (0, 570, 535.42)],
        "IWM": [(0, 570, 235.74)],
        // Lock-only US stocks (`lock.js` `SC` open at 1:45 PM & `lock.html` 9:30 AM open):
        "BRK B": [(0, 570, 482.15), (0, 825, 482.70)],
        "LLY": [(0, 570, 927.47), (0, 825, 913.62)],
        "PLD": [(0, 570, 117.12), (0, 825, 117.43)],
        "V": [(0, 570, 340.85), (0, 825, 341.77)],
        "WMT": [(0, 570, 104.60), (0, 825, 104.59)]
    ]

    private static let guardsBySymbol: [String: [GuardBarrier]] = {
        let raw: [String: [(Int, Int, Int, Int, Double, Double)]] = [
            "NVDA": [(-16, 612, 0, 832, 172.9, -1), (-4, 0, 0, 832, 189.4, 1), (-1, 0, 0, 692, 182.8, 1)],
            "AAPL": [(-3, 0, 0, 832, 215.7, -1), (-3, 880, 0, 832, 237.3, 1)],
            "TSLA": [(-4, 960, -3, 640, 350.4, -1), (-2, 0, 0, 832, 341.3, -1)],
            "META": [(0, 0, 0, 621, 591.0, -1), (0, 622, 0, 832, 597.2, -1)],
            "AMD": [(-1, 570, -1, 960, 132.7, -1), (0, 605, 0, 832, 134.7, -1)],
            "SPY": [(-4, 0, -3, 571, 561.0, -1)]
        ]
        var result: [String: [GuardBarrier]] = [:]
        for (sym, entries) in raw {
            result[sym] = entries.map { d0, m0, d1, m1, lv, sd in
                GuardBarrier(
                    startLinearMinute: d0 * 1_440 + m0,
                    endLinearMinute: d1 * 1_440 + m1,
                    level: lv,
                    side: sd
                )
            }
        }
        return result
    }()

    /// Historical daily account P&L curve matching `keel-data.js` `dayPnl(d)`.
    public static func historicalDayPnL(dayOffset d: Int) -> Double? {
        if d == 0 {
            return CanonicalMarket.canonicalDayPnL
        }
        let oldestTD = calendar.tradingDays[maxHistoricalDailyBars]
        if d > 0 || d < oldestTD || !isTradingDay(dayOffset: d) {
            return nil
        }
        let x = Double(d)
        return KDMath.r2(1_900.0 * sin(x * 1.9 + 0.7) + 800.0 * sin(x * 0.37 + 2.0))
    }

    // MARK: - Precomputed Series, Knots, and Thread-Safe Caches

    private struct DayKnots: Sendable {
        let linearMinutes: [Int]
        let taus: [Double]
        let logPrices: [Double]
        let phases: [[Double]]
    }

    private struct SymbolSeries: Sendable {
        let symbol: String
        let seed: Int32
        let decimals: Int
        let minTick: Double
        let averageVolume: Int
        let kind: AssetKind
        let meanReverting: Bool
        let proxySymbol: String?
        let last: Double
        let prevClose: Double
        let vol: Double
        let sd: Double
        let sm: Double
        let n: Int
        let closes: [Double] // length n + 2
        let opens: [Double]  // length n + 1
        let logReturns: [Double] // length n + 1
        let knotsByIndex: [DayKnots] // length n + 1
    }

    private struct GeneratedDayMinutes: Sendable {
        let prices: [Double] // length 1441 (minutes 0...1440)
        let volumes: [Float] // length 1441 (Float32 matching `Float32Array` in `keel-data.js`)
    }

    private static let seriesCache = Mutex<[String: SymbolSeries]>([:])
    private static let dayMinutesCache = Mutex<(order: [String], map: [String: GeneratedDayMinutes])>(([], [:]))
    private static let dayStatsCache = Mutex<[String: (bar: RawComputedBar, vwap: Double)]>([:])
    private static let preOpenVolumeCache = Mutex<[String: Double]>([:])
    private static let week52Cache = Mutex<[String: (high: Double, low: Double)]>([:])
    private static let volHistoryCache = Mutex<[String: [CanonicalVolatilityPoint]]>([:])

    internal struct RawComputedBar: Sendable {
        let day: Int
        let minute: Int
        let open: Double
        let high: Double
        let low: Double
        let close: Double
        let volume: Int
        let session: SessionKind
    }

    @inline(__always)
    private static func isNowOrLater(_ d: Int, _ m: Double) -> Bool {
        d > 0 || (d == 0 && m >= Double(canonicalNowMinuteET))
    }

    @inline(__always)
    private static func endOfDay(_ d: Int) -> Int {
        d == 0 ? canonicalNowMinuteET : closeMinuteET(dayOffset: d)
    }

    @inline(__always)
    private static func roundToTick(minTick: Double, decimals: Int, value: Double) -> Double {
        KDMath.rd(KDMath.jsRound(value / minTick) * minTick, decimals)
    }

    private static func series(for symbol: String) -> SymbolSeries? {
        if let cached = seriesCache.withLock({ $0[symbol] }) {
            return cached
        }
        guard let spec = CanonicalMarket.rawInstrumentSpec(for: symbol) else {
            return nil
        }
        // Build proxy ETF series first outside the lock if this is a scaled index (`SPX`, `NDX`, `RUT`).
        let proxySeries: SymbolSeries? = spec.proxySymbol.flatMap { series(for: $0) }

        let seed = KDMath.seedOf(spec.symbol)
        let sd = (spec.iv / (252.0).squareRoot()) * 0.85
        let td = calendar.tradingDays
        let n = td.count - 2 // 402

        var anchorMap: [Int: [(minute: Int, price: Double)]] = [:]
        if let rawAnchors = anchorsBySymbol[spec.symbol] {
            for entry in rawAnchors {
                anchorMap[entry.day, default: []].append((entry.minute, entry.price))
            }
        }
        func anchorAt(_ d: Int, _ m: Int) -> Double? {
            anchorMap[d]?.first(where: { $0.minute == m })?.price
        }

        let mkt = KDMath.clamp(sd / 0.02, 0.4, 1.3)
        // Note: `keel-data.js` line 281 uses literal `6.283`.
        let f1 = 6.283 * KDMath.hs(seed, 1)
        let f2 = 6.283 * KDMath.hs(seed, 2)
        let f3 = 6.283 * KDMath.hs(seed, 3)
        func wob(_ i: Int) -> Double {
            let di = Double(i)
            return 0.5 * sin(di / 7.0 + f1)
                + 0.35 * sin(di / 23.0 + f2)
                + 0.25 * sin(di / 61.0 + f3)
                + 0.3 * KDMath.gz(seed, i)
        }

        var closes = [Double](repeating: 0.0, count: n + 2)
        closes[0] = spec.last
        closes[1] = spec.prevClose
        for i in 1...n {
            let di = Double(i)
            let r: Double
            if spec.meanReverting {
                r = sd * 3.0 * (wob(i) - wob(i + 1))
            } else {
                let pnl = historicalDayPnL(dayOffset: td[i]) ?? 0.0
                r = mkt * pnl / 98_700.0
                    + sd * (0.03 + 0.6 * KDMath.gz(seed, i) + 0.2 * sin(di / 9.0 + f1) + 0.12 * sin(di / 31.0 + f2))
            }
            let nextTD = td[i + 1]
            if let pinned = anchorAt(nextTD, closeMinuteET(dayOffset: nextTD)) {
                closes[i + 1] = pinned
            } else {
                closes[i + 1] = KDMath.rd(closes[i] * exp(-r), spec.decimals)
            }
        }

        if let proxy = proxySeries {
            let scale = spec.prevClose / proxy.prevClose
            for i in 1...(n + 1) {
                closes[i] = KDMath.rd(proxy.closes[i] * scale, spec.decimals)
            }
        }

        var logReturns = [Double](repeating: 0.0, count: n + 1)
        var opens = [Double](repeating: 0.0, count: n + 1)
        for i in 0...n {
            logReturns[i] = log(closes[i] / closes[i + 1])
            if let pinnedOpen = anchorAt(td[i], 570) {
                opens[i] = pinnedOpen
            } else {
                let weight = (i != 0) ? 0.3 : 0.45
                opens[i] = KDMath.rd(
                    closes[i + 1] * exp(weight * logReturns[i] + 0.25 * sd * KDMath.gz(seed &+ 77, i)),
                    spec.decimals
                )
            }
        }

        var knotsByIndex: [DayKnots] = []
        knotsByIndex.reserveCapacity(n + 1)
        for i in 0...n {
            let d = td[i]
            let p = td[i + 1]
            let e = endOfDay(d)
            let pClose = closeMinuteET(dayOffset: p)

            var pts: [(day: Int, minute: Int, price: Double)] = [(p, pClose, closes[i + 1])]
            if let pAnchors = anchorMap[p] {
                for a in pAnchors where a.minute > pClose {
                    pts.append((p, a.minute, a.price))
                }
            }
            if let dAnchors = anchorMap[d] {
                for a in dAnchors where a.minute < 570 {
                    pts.append((d, a.minute, a.price))
                }
            }
            pts.append((d, 570, opens[i]))
            if let dAnchors = anchorMap[d] {
                for a in dAnchors where a.minute > 570 && a.minute < e {
                    pts.append((d, a.minute, a.price))
                }
            }
            pts.append((d, e, closes[i]))

            let linearMinutes = pts.map { $0.day * 1_440 + $0.minute }
            let taus = pts.map { tau(dayOffset: $0.day, minuteET: Double($0.minute)) }
            let logPrices = pts.map { log($0.price) }
            // Note: `keel-data.js` line 300 uses literal `6.283`.
            let phases: [[Double]] = pts.enumerated().map { j, k in
                let key = k.day * 1_440 + k.minute + j
                return (0..<amp.count).map { w in
                    6.283 * KDMath.hs(seed &+ Int32(w), key)
                }
            }
            knotsByIndex.append(
                DayKnots(
                    linearMinutes: linearMinutes,
                    taus: taus,
                    logPrices: logPrices,
                    phases: phases
                )
            )
        }

        let built = SymbolSeries(
            symbol: spec.symbol,
            seed: seed,
            decimals: spec.decimals,
            minTick: spec.minTick,
            averageVolume: spec.averageVolume,
            kind: spec.kind,
            meanReverting: spec.meanReverting,
            proxySymbol: spec.proxySymbol,
            last: spec.last,
            prevClose: spec.prevClose,
            vol: spec.iv,
            sd: sd,
            sm: sd / (390.0).squareRoot(),
            n: n,
            closes: closes,
            opens: opens,
            logReturns: logReturns,
            knotsByIndex: knotsByIndex
        )
        seriesCache.withLock { $0[symbol] = built }
        return built
    }

    private static func pval(_ S: SymbolSeries, _ d: Int, _ m: Int) -> Double {
        if isNowOrLater(d, Double(m)) {
            return S.closes[0]
        }
        let targetTD = (isTradingDay(dayOffset: d) && m <= endOfDay(d)) ? d : nextTradingDay(after: d)
        guard let i = calendar.tradingDayIndex[targetTD], i <= S.n else {
            return S.closes[S.n + 1]
        }
        let c = S.knotsByIndex[i]
        let a = d * 1_440 + m
        let last = c.linearMinutes.count - 2
        var k = 0
        while k < last && a >= c.linearMinutes[k + 1] {
            k += 1
        }
        let t1 = c.taus[k]
        let dt = c.taus[k + 1] - t1
        if dt <= 0.0 {
            return exp(a < c.linearMinutes[k + 1] ? c.logPrices[k] : c.logPrices[k + 1])
        }
        let t = tau(dayOffset: d, minuteET: Double(m))
        let x = (t - t1) / dt
        if x <= 0.0 { return exp(c.logPrices[k]) }
        if x >= 1.0 { return exp(c.logPrices[k + 1]) }

        let ph = c.phases[k]
        var g = 0.2 * KDMath.vnoise(S.seed &+ 5, t / 5.0) + 0.12 * KDMath.vnoise(S.seed &+ 1, t)
        for w in 0..<5 {
            g += amp[w] * sin(t * wav[w] + ph[w])
        }
        return exp(c.logPrices[k] + (c.logPrices[k + 1] - c.logPrices[k]) * x + S.sm * (dt * x * (1.0 - x)).squareRoot() * g)
    }

    private static func pview(_ S: SymbolSeries, _ rawDay: Int, _ rawMinute: Int) -> Double {
        var d = rawDay
        var m = rawMinute
        if S.kind == .index && !isNowOrLater(d, Double(m)) {
            if !isTradingDay(dayOffset: d) || m < 570 {
                d = previousTradingDay(before: d)
                m = closeMinuteET(dayOffset: d)
            } else {
                m = min(m, closeMinuteET(dayOffset: d))
            }
        }
        if let proxySym = S.proxySymbol, let proxySeries = series(for: proxySym) {
            let k = S.prevClose / proxySeries.prevClose
            let a = tau(dayOffset: -1, minuteET: 960.0)
            let x: Double
            if d < 0 {
                x = 0.0
            } else {
                let denom = tau(dayOffset: 0, minuteET: Double(canonicalNowMinuteET)) - a
                x = denom > 0 ? KDMath.clamp((tau(dayOffset: d, minuteET: Double(m)) - a) / denom, 0.0, 1.0) : 0.0
            }
            let drift = pow((S.last / proxySeries.last) / k, x)
            return KDMath.rd(pview(proxySeries, d, m) * k * drift, S.decimals)
        }

        var v = pval(S, d, m)
        let a = d * 1_440 + m
        if let guards = guardsBySymbol[S.symbol] {
            for barrier in guards {
                if a >= barrier.startLinearMinute && a <= barrier.endLinearMinute && (v - barrier.level) * barrier.side > 0.0 {
                    v = 2.0 * barrier.level - v
                }
            }
        }
        return KDMath.rd(v, S.decimals)
    }

    @inline(__always)
    private static func uShape(_ minute: Int, closeMinute: Int) -> Double {
        let m = Double(minute)
        let c = Double(closeMinute)
        return (0.55 + 2.2 * exp(-(m - 570.0) / 22.0) + 1.6 * exp(-(c - m) / 18.0)) / 0.748
    }

    private static func dayVolumeFactor(_ S: SymbolSeries, _ d: Int) -> Double {
        let logRet: Double
        if let idx = calendar.tradingDayIndex[d], idx <= S.n {
            logRet = S.logReturns[idx]
        } else {
            logRet = 0.0
        }
        return 0.75 + 0.5 * KDMath.hs(S.seed &+ 3, d) + min(1.2, 9.0 * abs(logRet))
    }

    internal static func minuteVolumeWeight(session: SessionKind, minute: Int, closeMinute: Int, dayFactor f: Double) -> Double {
        switch session {
        case .regular:
            return f * uShape(minute, closeMinute: closeMinute)
        case .pre:
            return 0.012 * f * (0.3 + (1.7 * Double(minute - 240)) / 330.0)
        case .after:
            return f * (0.004 + 0.035 * exp(-Double(minute - closeMinute) / 50.0))
        case .early, .weekend:
            return 0.00012
        case .overnight:
            return 0.0012
        case .closed:
            return 0.0
        }
    }

    private static func isPLDEmptyOvernightMinute(symbol: String, dayOffset d: Int, minute m: Int) -> Bool {
        guard symbol == "PLD" else { return false }
        // Overnight 15-minute buckets from Thu 9:00 PM (-1, 1260..1439 -> idx 0..11) and Fri 00:00..03:59 (0, 0..239 -> idx 12..27).
        if d == -1 && m >= 1_260 && m < 1_440 {
            let bucket = (m - 1_260) / 15
            return pldEmptyOvernight15mIndices.contains(bucket)
        }
        if d == 0 && m >= 0 && m < 240 {
            let bucket = 12 + (m / 15)
            return pldEmptyOvernight15mIndices.contains(bucket)
        }
        return false
    }

    private static func minuteVolume(_ S: SymbolSeries, dayOffset d: Int, minute m: Int, dayFactor f: Double) -> Float {
        guard S.averageVolume > 0 else { return 0 }
        let sess = session(dayOffset: d, minuteET: m)
        guard sess != .closed else { return 0 }
        if isPLDEmptyOvernightMinute(symbol: S.symbol, dayOffset: d, minute: m) {
            return 0
        }
        let noise = 0.6 + 0.8 * KDMath.hs(S.seed &+ 9, d * 1_440 + m)
        let weight = minuteVolumeWeight(session: sess, minute: m, closeMinute: closeMinuteET(dayOffset: d), dayFactor: f)
        let v = KDMath.jsRound((Double(S.averageVolume) / 390.0) * noise * weight)
        return Float(v)
    }

    private static func generateMinutes(_ S: SymbolSeries, dayOffset d: Int, from m0: Int, to m1: Int) -> (prices: [Double], volumes: [Float], m0: Int) {
        let count = m1 - m0
        var prices = [Double](repeating: 0.0, count: count + 1)
        var volumes = [Float](repeating: 0.0, count: count + 1)
        let factorTD = isTradingDay(dayOffset: d) ? d : nextTradingDay(after: d)
        let f = dayVolumeFactor(S, factorTD)
        let stop = d > 0 ? -1 : (d == 0 ? canonicalNowMinuteET : 1_000_000_000)

        for j in 0...count {
            let m = m0 + j
            prices[j] = pview(S, d, m)
            volumes[j] = (m < stop) ? minuteVolume(S, dayOffset: d, minute: m, dayFactor: f) : 0
        }

        // Flatten empty PLD overnight 15m buckets so open == high == low == close with 0 volume (`LOCK6-IB.md` Q5).
        if S.symbol == "PLD" && m0 == 0 && m1 == 1_440 && (d == -1 || d == 0) {
            for bucket in pldEmptyOvernight15mIndices.sorted() {
                let bDay = bucket < 12 ? -1 : 0
                guard bDay == d else { continue }
                let startMin = bucket < 12 ? (1_260 + bucket * 15) : ((bucket - 12) * 15)
                let flatPx = prices[startMin]
                for m in startMin...(startMin + 15) where m <= 1_440 {
                    prices[m] = flatPx
                }
            }
        }
        return (prices, volumes, m0)
    }

    private static func fullDayMinutes(_ S: SymbolSeries, dayOffset d: Int) -> GeneratedDayMinutes {
        let key = "\(S.symbol)|\(d)"
        if let cached = dayMinutesCache.withLock({ $0.map[key] }) {
            return cached
        }
        let generated = generateMinutes(S, dayOffset: d, from: 0, to: 1_440)
        let entry = GeneratedDayMinutes(prices: generated.prices, volumes: generated.volumes)
        dayMinutesCache.withLock { state in
            if state.map[key] == nil {
                if state.order.count >= 320 {
                    let evicted = state.order.removeFirst()
                    state.map.removeValue(forKey: evicted)
                }
                state.order.append(key)
                state.map[key] = entry
            }
        }
        return entry
    }

    private static func makeRawBar(
        _ S: SymbolSeries,
        prices: [Double],
        volumes: [Float],
        m0: Int,
        day d: Int,
        start s: Int,
        end e: Int,
        session: SessionKind
    ) -> RawComputedBar {
        let wk = S.sm * (session == .regular ? 0.6 : 0.25)
        var hi = -1e99
        var lo = 1e99
        var volSum = 0.0
        for j in (s - m0)..<(e - m0) {
            let a = prices[j]
            let b = prices[j + 1]
            let vol = Double(volumes[j])
            if S.symbol == "PLD" && vol == 0.0 && a == b && isPLDEmptyOvernightMinute(symbol: S.symbol, dayOffset: d, minute: m0 + j) {
                hi = max(hi, a)
                lo = min(lo, a)
                continue
            }
            let k = d * 1_440 + m0 + j
            let u = KDMath.hs(S.seed &+ 21, k)
            let w = KDMath.hs(S.seed &+ 22, k)
            let candHi = max(a, b) * (1.0 + wk * u * u)
            let candLo = min(a, b) * (1.0 - wk * w * w)
            if candHi > hi { hi = candHi }
            if candLo < lo { lo = candLo }
            volSum += vol
        }
        return RawComputedBar(
            day: d,
            minute: s,
            open: prices[s - m0],
            high: roundToTick(minTick: S.minTick, decimals: S.decimals, value: hi),
            low: roundToTick(minTick: S.minTick, decimals: S.decimals, value: lo),
            close: prices[e - m0],
            volume: S.kind == .index ? 0 : Int(volSum.rounded()),
            session: session
        )
    }

    private static func computedRegularStats(_ S: SymbolSeries, dayOffset d: Int, until: Int? = nil) -> (bar: RawComputedBar, vwap: Double) {
        let e = min(until ?? 1_000_000_000, endOfDay(d))
        let key = "\(S.symbol)|\(d)|\(e)"
        if let cached = dayStatsCache.withLock({ $0[key] }) {
            return cached
        }
        let gen = generateMinutes(S, dayOffset: d, from: 570, to: e)
        let bar = makeRawBar(S, prices: gen.prices, volumes: gen.volumes, m0: 570, day: d, start: 570, end: e, session: .regular)
        var pv = 0.0
        for j in 0..<(e - 570) {
            pv += Double(gen.volumes[j]) * (gen.prices[j] + gen.prices[j + 1]) * 0.5
        }
        let vwap = bar.volume > 0 ? KDMath.rd(pv / Double(bar.volume), S.decimals) : bar.close
        let entry = (bar, vwap)
        dayStatsCache.withLock { cache in
            if cache.count >= 16_000 {
                cache.removeAll(keepingCapacity: true)
            }
            cache[key] = entry
        }
        return entry
    }

    /// Share of a usual trading day's total volume completed by canonical `1:52 PM` ET (`0.6777`, `keel-data.js` `USUAL`).
    public static let usualVolumeShareByCanonicalNow: Double = {
        var totalWeight = 0.0
        for seg in barSegments(forTradeDay: 0, extendedHours: true) {
            let cap = min(seg.endMinute, seg.calendarDay < 0 ? 1_440 : canonicalNowMinuteET)
            let close = closeMinuteET(dayOffset: seg.calendarDay)
            if seg.startMinute < cap {
                for m in seg.startMinute..<cap {
                    totalWeight += minuteVolumeWeight(session: seg.session, minute: m, closeMinute: close, dayFactor: 1.0)
                }
            }
        }
        return totalWeight / 390.0
    }()

    private static func preOpenTradeDateVolume(_ S: SymbolSeries) -> Double {
        if let cached = preOpenVolumeCache.withLock({ $0[S.symbol] }) {
            return cached
        }
        var total = 0.0
        for seg in barSegments(forTradeDay: 0, extendedHours: true) where seg.calendarDay < 0 || seg.startMinute < 570 {
            let end = seg.calendarDay < 0 ? seg.endMinute : min(seg.endMinute, 570)
            let D = fullDayMinutes(S, dayOffset: seg.calendarDay)
            for m in seg.startMinute..<end {
                total += Double(D.volumes[m])
            }
        }
        preOpenVolumeCache.withLock { $0[S.symbol] = total }
        return total
    }

    // MARK: - Public Price, Quote, Bar, Volume Profile, Sparkline, and Volatility APIs

    /// Mid price at any historical or fractional intraday moment (`KD.px`).
    ///
    /// At `(0, 832)` returns `last`, and at `(-1, 960)` returns `previousClose` for every symbol.
    public static func price(
        symbol rawSymbol: String,
        dayOffset: Int = 0,
        minuteET: Double = Double(canonicalNowMinuteET)
    ) -> Double? {
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let S = series(for: normalized) else {
            return nil
        }
        let (d, m) = normalizeFractionalMoment(dayOffset: dayOffset, minuteET: minuteET)
        if isNowOrLater(d, m) {
            return S.last
        }
        let oldestTD = calendar.tradingDays[maxHistoricalDailyBars]
        if d < oldestTD {
            return price(symbol: normalized, dayOffset: oldestTD, minuteET: 960.0)
        }
        let f = floor(m)
        let fi = Int(f)
        if f == m {
            return pview(S, d, fi)
        }
        let a = pview(S, d, fi)
        let b = pview(S, d, fi + 1)
        return KDMath.rd(a + (b - a) * (m - f), S.decimals)
    }

    /// Integer-minute overload of `price(symbol:dayOffset:minuteET:)`.
    public static func price(symbol: String, dayOffset: Int, minuteET: Int) -> Double? {
        price(symbol: symbol, dayOffset: dayOffset, minuteET: Double(minuteET))
    }

    /// Live price at simulation `tick` (`tick == 0` returns canonical `last`; `tick > 0` oscillates deterministically within `±0.25%`, `KD.lastAt`).
    public static func lastPrice(symbol rawSymbol: String, tick rawTick: Int = 0) -> Double? {
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let S = series(for: normalized) else {
            return nil
        }
        return lastAt(S, tick: max(0, rawTick))
    }

    private static func lastAt(_ S: SymbolSeries, tick k: Int) -> Double {
        guard k > 0 else { return S.last }
        // Note: `keel-data.js` line 346 uses literal `6.283`.
        let s = 6.283 * KDMath.hs(S.seed, 99)
        let A = min(0.0025, S.sd * 0.11)
        let dk = Double(k)
        let delta = (A * (0.6 * (sin(dk * 1.31 + s) - sin(s)) + 0.4 * (sin(dk * 0.43 + 2.0 * s) - sin(2.0 * s)))) / 2.0
        return roundToTick(minTick: S.minTick, decimals: S.decimals, value: S.last * (1.0 + delta))
    }

    private static func topBookQuote(_ S: SymbolSeries, tick k: Int) -> (last: Double, bid: Double, ask: Double, up: Bool) {
        let last = lastAt(S, tick: k)
        if S.kind == .index {
            return (last, last, last, false)
        }
        let sp = S.kind == .stock ? Int(KDMath.clamp(KDMath.jsRound(last * 0.004), 1.0, 3.0)) : 1
        let up = KDMath.hs(S.seed &+ 31, k) < 0.5
        let t = S.minTick
        let bid = KDMath.rd(up ? last - Double(sp) * t : last, S.decimals)
        let ask = KDMath.rd(up ? last : last + Double(sp) * t, S.decimals)
        return (last, bid, ask, up)
    }

    internal static func lastTradeSize(seed: Int32, kind: AssetKind, tick k: Int) -> Int {
        guard kind != .index else { return 0 }
        return 100 * (1 + Int(floor(KDMath.hs(seed &+ 51, k) * 5.0)))
    }

    /// Prices that the regular session of a past or current trading day cannot leave, from the day's knots and the largest
    /// value of the noise in `pval`. Today and days with barriers are not bounded.
    private static func regularDayBounds(_ S: SymbolSeries, dayOffset d: Int) -> (high: Double, low: Double) {
        let unbounded = (high: Double.infinity, low: -Double.infinity)
        let hasBarrier = (guardsBySymbol[S.symbol] ?? []).contains {
            $0.endLinearMinute >= d * 1_440 && $0.startLinearMinute < (d + 1) * 1_440
        }
        guard d < 0, !hasBarrier else { return unbounded }
        let wick = S.sm * 0.6
        let step = S.minTick + pow(10.0, -Double(S.decimals))
        if let proxySymbol = S.proxySymbol {
            guard let proxy = series(for: proxySymbol) else { return unbounded }
            // The index follows its fund at a fixed scale, with wicks of its own.
            let scale = S.prevClose / proxy.prevClose
            let base = regularDayBounds(proxy, dayOffset: d)
            return (base.high * scale * (1.0 + wick) + step, base.low * scale * (1.0 - wick) - step)
        }
        guard let i = calendar.tradingDayIndex[d], i <= S.n else { return unbounded }
        let knots = S.knotsByIndex[i]
        let largestNoise = 0.32 + amp.reduce(0.0, +)
        var high = -Double.infinity
        var low = Double.infinity
        for k in 0..<(knots.linearMinutes.count - 1) where knots.linearMinutes[k + 1] > d * 1_440 + 570 {
            // `sqrt(dt * x * (1 - x))` is largest in the middle of the segment.
            let swing = S.sm * max(0.0, knots.taus[k + 1] - knots.taus[k]).squareRoot() * 0.5 * largestNoise
            high = max(high, max(knots.logPrices[k], knots.logPrices[k + 1]) + swing)
            low = min(low, min(knots.logPrices[k], knots.logPrices[k + 1]) - swing)
        }
        return (exp(high) * (1.0 + wick) + step, exp(low) * (1.0 - wick) - step)
    }

    /// 52-week (`252`-trading-day) high and low computed from regular-session daily bars (`KD.w52`).
    public static func week52Range(symbol rawSymbol: String) -> (high: Double, low: Double)? {
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let S = series(for: normalized) else {
            return nil
        }
        if let cached = week52Cache.withLock({ $0[normalized] }) {
            return cached
        }
        // A day costs 390 minutes to draw, and a year of them for every symbol is what made the first page wait. A day whose
        // bounds lie inside the range found so far cannot widen it: only the days near the extremes are drawn.
        let bounds = (0..<252).map { regularDayBounds(S, dayOffset: calendar.tradingDays[$0]) }
        var hi = -1.0
        var lo = 1e99
        func take(_ i: Int) {
            let st = computedRegularStats(S, dayOffset: calendar.tradingDays[i]).bar
            if st.high > hi { hi = st.high }
            if st.low < lo { lo = st.low }
        }
        for i in bounds.indices.sorted(by: { bounds[$0].high > bounds[$1].high }) {
            if bounds[i].high <= hi { break }
            take(i)
        }
        for i in bounds.indices.sorted(by: { bounds[$0].low < bounds[$1].low }) {
            if bounds[i].low >= lo { break }
            take(i)
        }
        let pair = (hi, lo)
        week52Cache.withLock { $0[normalized] = pair }
        return pair
    }

    /// Daily implied and 30-day annualized historical volatility series, oldest first (`KD.volHistory`).
    public static func volatilityHistory(symbol rawSymbol: String, days n: Int = 60) -> [CanonicalVolatilityPoint] {
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let S = series(for: normalized) else {
            return []
        }
        let clampedCount = max(0, min(n, maxHistoricalDailyBars - 40))
        guard clampedCount > 0 else { return [] }
        let cacheKey = "\(normalized)|\(clampedCount)"
        if let cached = volHistoryCache.withLock({ $0[cacheKey] }) {
            return cached
        }
        let seed = S.seed &+ 61
        let mod7 = Double(Int(seed) % 7)
        let mod5 = Double(Int(seed) % 5)
        func w(_ i: Int) -> Double {
            let di = Double(i)
            return 0.5 * sin(di / 13.0 + mod7) + 0.3 * sin(di / 41.0 + mod5) + 0.25 * KDMath.gz(seed, i)
        }
        let w0 = w(0)
        var out: [CanonicalVolatilityPoint] = []
        out.reserveCapacity(clampedCount)
        for i in stride(from: clampedCount - 1, through: 0, by: -1) {
            var q = 0.0
            for j in i..<(i + 30) {
                q += S.logReturns[j] * S.logReturns[j]
            }
            let iv = KDMath.rd(S.vol * exp(0.16 * (w(i) - w0)), 4)
            let hv = KDMath.rd(((q / 30.0) * 252.0).squareRoot(), 4)
            out.append(
                CanonicalVolatilityPoint(
                    dayOffset: calendar.tradingDays[i],
                    impliedVolatility: iv,
                    historicalVolatility: hv
                )
            )
        }
        volHistoryCache.withLock { cache in
            if cache.count >= 128 {
                cache.removeAll(keepingCapacity: true)
            }
            cache[cacheKey] = out
        }
        return out
    }

    /// The quotes of the present moment and of the last steps of the market: every caller of one step gets the same answer.
    private struct QuoteCacheState: Sendable {
        var tickZero: [String: Quote] = [:]
        var recentTicks: [Int: [String: Quote]] = [:]
        var recentTickOrder: [Int] = []
    }

    private static let quoteCache = Mutex(QuoteCacheState())

    /// Options traded today, calls and puts together, and on an average day (`optVol` in `options.js`): more on a day that moves far.
    private static func optionVolume(averageShares: Int, changePercent: Double, tick: Int) -> (today: Int, average: Int)? {
        guard averageShares > 0, changePercent.isFinite else { return nil }
        let raw = Double(averageShares) * 0.000_767
        let unit = raw >= 1_000 ? 1_000.0 : 10.0
        let average = max(unit, KDMath.jsRound(raw / unit) * unit)
        let today = KDMath.jsRound(average * (1 + abs(changePercent) * 0.09) / unit) * unit
        return (Int(today + average / 15_600 * Double(tick)), Int(average))
    }

    /// Live or delayed `Quote` snapshot at `tick` (`tick == 0` is canonical `1:52 PM` ET), matching `KD.quote` + `KD.SY` extras.
    public static func quote(symbol rawSymbol: String, tick rawTick: Int = 0) -> Quote? {
        let normalizedOpt: String? = Contract.isAlreadyNormalizedUSSymbol(rawSymbol)
            ? rawSymbol
            : (try? Contract.normalizeUSSymbol(rawSymbol))
        guard let normalized = normalizedOpt else {
            return nil
        }
        let k = max(0, rawTick)
        if let cached = quoteCache.withLock({ state -> Quote? in
            if k == 0 {
                return state.tickZero[normalized]
            }
            return state.recentTicks[k]?[normalized]
        }) {
            return cached
        }
        guard let S = series(for: normalized),
              let spec = CanonicalMarket.rawInstrumentSpec(for: normalized) else {
            return nil
        }
        let reg = computedRegularStats(S, dayOffset: 0)
        let B = topBookQuote(S, tick: k)
        let last = B.last
        let bidSize = ChainAndBookGenerator.topOfBookSize(symbol: normalized, tick: k, isAsk: false)
        let askSize = ChainAndBookGenerator.topOfBookSize(symbol: normalized, tick: k, isAsk: true)
        let volume: Int
        if S.averageVolume > 0 {
            let tickVol = volumeSinceNow(averageVolume: S.averageVolume, tick: k)
            volume = Int(KDMath.jsRound(Double(reg.bar.volume) + preOpenTradeDateVolume(S) + tickVol))
        } else {
            volume = 0
        }
        let dir: Int
        if k > 0 {
            let prev = lastAt(S, tick: k - 1)
            dir = last > prev ? 1 : (last < prev ? -1 : 0)
        } else {
            dir = 0
        }
        let w52 = week52Range(symbol: normalized)
        let hv = volatilityHistory(symbol: normalized, days: 1).last?.historicalVolatility
        let indicativeNAV = (S.kind == .etf) ? KDMath.r2(last / 1.0004) : nil
        let timestamp = easternTimestamp(
            dayOffset: 0,
            minuteET: canonicalNowMinuteET,
            second: Int(KDMath.jsRound(Double(k) * 1.5))
        )

        // IB sends the option volume with live data only, and an index has none.
        let optionVolume = S.kind == .index || spec.feedKind.isDelayed
            ? nil
            : optionVolume(averageShares: S.averageVolume, changePercent: (spec.last / S.prevClose - 1) * 100, tick: k)
        let builtQuote = Quote(
            symbol: normalized,
            last: last,
            lastSize: lastTradeSize(seed: S.seed, kind: S.kind, tick: k),
            bid: B.bid,
            ask: B.ask,
            bidSize: bidSize,
            askSize: askSize,
            open: reg.bar.open,
            high: max(reg.bar.high, last),
            low: min(reg.bar.low, last),
            previousClose: S.prevClose,
            regularClose: S.prevClose,
            markPrice: last,
            vwap: reg.vwap,
            volume: volume,
            averageVolume: S.averageVolume > 0 ? S.averageVolume : nil,
            week52High: w52?.high,
            week52Low: w52?.low,
            historicalVolatility: hv,
            optionImpliedVolatility: S.kind == .index ? nil : spec.iv,
            shortableShares: spec.shortableShares,
            shortableLevel: spec.shortableLevel,
            borrowFeeRate: spec.feeRate,
            indicativeNAV: indicativeNAV,
            isHalted: false,
            tickDirection: dir,
            feedKind: spec.feedKind,
            lastTradeTimestamp: timestamp,
            optionVolumeToday: optionVolume?.today,
            optionVolumeAverage: optionVolume?.average
        ).with(QuoteExtras(
            venues: S.kind == .index ? nil : ChainAndBookGenerator.venues(symbol: normalized, tick: k),
            statistics: SimulatedStatistics.statistics(
                of: normalized, kind: S.kind, last: last, week52: w52.map { ($0.low, $0.high) }, volume: volume,
                averageVolume: S.averageVolume > 0 ? S.averageVolume : nil, optionVolume: optionVolume?.today, nav: indicativeNAV
            )
        ))
        return quoteCache.withLock { state in
            if k == 0 {
                if let existing = state.tickZero[normalized] {
                    return existing
                }
                state.tickZero[normalized] = builtQuote
                return builtQuote
            }
            if let existing = state.recentTicks[k]?[normalized] {
                return existing
            }
            if state.recentTicks[k] == nil {
                state.recentTicks[k] = [normalized: builtQuote]
                state.recentTickOrder.append(k)
                if state.recentTickOrder.count > 8 {
                    let evicted = state.recentTickOrder.removeFirst()
                    state.recentTicks.removeValue(forKey: evicted)
                }
            } else {
                state.recentTicks[k]?[normalized] = builtQuote
            }
            return builtQuote
        }
    }

    /// Canonical `KD.quote` percentage change (`rd(((last / I.last) * (1 + I.chg / 100) - 1) * 100, 2)`).
    public static func quoteChangePercent(symbol rawSymbol: String, tick rawTick: Int = 0) -> Double? {
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let S = series(for: normalized),
              let spec = CanonicalMarket.rawInstrumentSpec(for: normalized) else {
            return nil
        }
        let last = lastAt(S, tick: max(0, rawTick))
        return KDMath.rd(((last / S.last) * (1.0 + spec.chgPercent / 100.0) - 1.0) * 100.0, 2)
    }

    /// Regular-session daily OHLC, volume, VWAP, and percentage change (`KD.dayStats`, `nil` on weekends/holidays).
    public static func dayStats(symbol rawSymbol: String, dayOffset: Int = 0) -> CanonicalDayStats? {
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let S = series(for: normalized),
              let spec = CanonicalMarket.rawInstrumentSpec(for: normalized) else {
            return nil
        }
        let oldestTD = calendar.tradingDays[maxHistoricalDailyBars]
        guard isTradingDay(dayOffset: dayOffset), dayOffset <= 0, dayOffset >= oldestTD else {
            return nil
        }
        let st = computedRegularStats(S, dayOffset: dayOffset)
        let prevDay = previousTradingDay(before: dayOffset)
        let prevClose = (dayOffset != 0)
            ? (price(symbol: normalized, dayOffset: prevDay, minuteET: closeMinuteET(dayOffset: prevDay)) ?? S.prevClose)
            : S.prevClose
        let chgPct = (dayOffset != 0)
            ? KDMath.rd((st.bar.close / prevClose - 1.0) * 100.0, 2)
            : spec.chgPercent
        return CanonicalDayStats(
            dayOffset: dayOffset,
            open: st.bar.open,
            high: st.bar.high,
            low: st.bar.low,
            close: st.bar.close,
            volume: st.bar.volume,
            vwap: st.vwap,
            previousClose: prevClose,
            changePercent: chgPct
        )
    }

    internal static func regularRange(symbol: String, dayOffset: Int, untilMinuteET: Int) -> (low: Double, high: Double, volume: Int)? {
        guard let S = series(for: symbol) else { return nil }
        let st = computedRegularStats(S, dayOffset: dayOffset, until: untilMinuteET)
        return (st.bar.low, st.bar.high, st.bar.volume)
    }

    /// The trading day whose data answers for `dayOffset`: a closed day shows the one before it, and there is nothing before the oldest bar or after today.
    private static func dayWithData(_ dayOffset: Int) -> Int {
        let day = KDMath.clampInt(dayOffset, calendar.tradingDays[maxHistoricalDailyBars], 0)
        return isTradingDay(dayOffset: day) ? day : previousTradingDay(before: day)
    }

    /// Regular-session `n`-point sparkline series (`KD.spark`).
    public static func sparkline(symbol rawSymbol: String, count n: Int = 40, dayOffset: Int = 0) -> [Double] {
        guard n > 0,
              let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              series(for: normalized) != nil else {
            return []
        }
        let d = dayWithData(dayOffset)
        let e = Double(endOfDay(d))
        let denom = Double(max(1, n - 1))
        return (0..<n).compactMap { i in
            price(symbol: normalized, dayOffset: d, minuteET: 570.0 + ((e - 570.0) * Double(i)) / denom)
        }
    }

    /// Volume-at-price histogram across `bins` levels (`KD.volumeProfile`).
    public static func volumeProfile(
        symbol rawSymbol: String,
        dayOffset: Int = 0,
        bins: Int = 24,
        regularHoursOnly: Bool = true
    ) -> [VolumePriceBucket] {
        guard bins > 0,
              let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let S = series(for: normalized) else {
            return []
        }
        let d = dayWithData(dayOffset)
        if regularHoursOnly || S.kind == .index {
            let D = fullDayMinutes(S, dayOffset: d)
            let e = endOfDay(d)
            let st = computedRegularStats(S, dayOffset: d).bar
            let span = st.high - st.low
            let w = span > 0 ? (span / Double(bins)) : 1.0
            var sizes = [Double](repeating: 0.0, count: bins)
            for m in 570..<e {
                let mid = (D.prices[m] + D.prices[m + 1]) / 2.0
                let idx = KDMath.clampInt(Int(floor((mid - st.low) / w)), 0, bins - 1)
                sizes[idx] += Double(D.volumes[m])
            }
            return (0..<bins).map { i in
                VolumePriceBucket(
                    price: KDMath.rd(st.low + w * (Double(i) + 0.5), S.decimals),
                    size: sizes[i]
                )
            }
        } else {
            let intraday = bars(symbol: normalized, interval: .minute1, dayOffset: d, extendedHours: true)
            return volumeProfile(of: intraday, bins: bins, decimals: S.decimals)
        }
    }

    /// Contract-aware overload of `volumeProfile(…)`: the levels of an option are its own prices, not those of the shares behind it.
    public static func volumeProfile(
        contract: Contract,
        dayOffset: Int = 0,
        bins: Int = 24,
        regularHoursOnly: Bool = true
    ) -> [VolumePriceBucket] {
        guard contract.kind == .option else {
            return volumeProfile(symbol: contract.symbol, dayOffset: dayOffset, bins: bins, regularHoursOnly: regularHoursOnly)
        }
        guard bins > 0 else { return [] }
        let intraday = bars(
            contract: contract,
            interval: .minute1,
            query: .mockDayOffset(dayWithData(dayOffset)),
            extendedHours: !regularHoursOnly
        )
        return volumeProfile(of: intraday, bins: bins, decimals: 2)
    }

    private static func volumeProfile(of intraday: [Bar], bins: Int, decimals: Int) -> [VolumePriceBucket] {
        guard let minLow = intraday.map(\.low).min(),
              let maxHigh = intraday.map(\.high).max() else {
            return []
        }
        let span = maxHigh - minLow
        let w = span > 0 ? (span / Double(bins)) : 1.0
        var sizes = [Double](repeating: 0.0, count: bins)
        for bar in intraday {
            let mid = (bar.open + bar.close) / 2.0
            let idx = KDMath.clampInt(Int(floor((mid - minLow) / w)), 0, bins - 1)
            sizes[idx] += Double(bar.volume)
        }
        return (0..<bins).map { i in
            VolumePriceBucket(
                price: KDMath.rd(minLow + w * (Double(i) + 0.5), decimals),
                size: sizes[i]
            )
        }
    }

    /// Generates non-overlapping 5-session intraday (`1s..4h`) or daily/weekly/monthly (`1D`, `1W`, `1M`) bars matching `KD.bars`.
    public static func bars(
        symbol rawSymbol: String,
        interval: BarInterval = .minute5,
        dayOffset rawDay: Int? = nil,
        untilMinuteET rawUntil: Int? = nil,
        count rawCount: Int? = nil,
        extendedHours: Bool = true
    ) -> [Bar] {
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let S = series(for: normalized) else {
            return []
        }
        let oldestTD = calendar.tradingDays[maxHistoricalDailyBars]
        var day = min(0, rawDay ?? 0)
        var until: Int
        if let rawUntil {
            until = KDMath.clampInt(rawUntil, -360, 1_440)
        } else {
            until = (day == 0) ? canonicalNowMinuteET : 1_200
        }
        if day == 0 {
            until = min(until, canonicalNowMinuteET)
        }
        if day < oldestTD {
            day = oldestTD
        }
        let ext = extendedHours && S.kind != .index
        let count = rawCount.map { max(1, $0) } ?? 0

        if let stepMinutes = intradayMinutes(for: interval) {
            var rawBars: [(raw: RawComputedBar, tradeDay: Int)] = []
            var d = day
            while d >= oldestTD && d > day - 90 {
                let dayPart = makeTradeDayIntradayBars(
                    S,
                    stepMinutes: stepMinutes,
                    tradeDay: d,
                    until: (d == day) ? until : 1_440,
                    extendedHours: ext
                )
                if !dayPart.isEmpty {
                    rawBars = dayPart + rawBars
                }
                if count == 0 || rawBars.count >= count {
                    break
                }
                d -= 1
            }
            let sliced = (count > 0 && rawBars.count > count)
                ? Array(rawBars.suffix(count))
                : rawBars
            return sliced.map { item in
                Bar(
                    timestamp: easternTimestamp(dayOffset: item.raw.day, minuteET: item.raw.minute),
                    open: item.raw.open,
                    high: item.raw.high,
                    low: item.raw.low,
                    close: item.raw.close,
                    volume: item.raw.volume,
                    interval: interval,
                    session: item.raw.session.rawValue,
                    tradeDayOffset: item.tradeDay
                )
            }
        }

        if let stepSeconds = interval.durationSeconds, stepSeconds < 60 {
            return makeSubMinuteBars(
                S,
                interval: interval,
                stepSeconds: stepSeconds,
                tradeDay: day,
                untilMinuteET: until,
                count: count,
                extendedHours: ext
            )
        }

        // Daily (`1D`), Weekly (`1W`), or Monthly (`1M`) aggregation (`keel-data.js` lines 376–386).
        let startLookupTD = isTradingDay(dayOffset: day) ? day : previousTradingDay(before: day)
        guard var idx = calendar.tradingDayIndex[startLookupTD] else {
            return []
        }
        if isTradingDay(dayOffset: day) && until <= 570 {
            idx += 1
        }
        let defaultWant: Int
        switch interval {
        case .week1: defaultWant = 104
        case .month1: defaultWant = 24
        default: defaultWant = 250
        }
        let want = count > 0 ? count : defaultWant

        func bucketKey(_ d: Int) -> Int {
            switch interval {
            case .week1:
                let w = weekdayIndex(dayOffset: d)
                return d - ((w + 6) % 7)
            case .month1:
                let td = TradeDate(mockDayOffset: d)
                return td.year * 12 + (td.month - 1)
            default:
                return d
            }
        }

        struct AggregatedDayBar {
            var day: Int
            var open: Double
            var high: Double
            var low: Double
            var close: Double
            var volume: Int
            var vwap: Double?
            let groupKey: Int
        }

        var accumulated: [AggregatedDayBar] = []
        accumulated.reserveCapacity(want + 1)
        while idx <= maxHistoricalDailyBars && accumulated.count <= want {
            let d = calendar.tradingDays[idx]
            let st = computedRegularStats(S, dayOffset: d, until: (d == day) ? until : nil)
            let g = bucketKey(d)
            if !accumulated.isEmpty && accumulated[0].groupKey == g {
                accumulated[0].day = d
                accumulated[0].open = st.bar.open
                accumulated[0].high = max(accumulated[0].high, st.bar.high)
                accumulated[0].low = min(accumulated[0].low, st.bar.low)
                accumulated[0].volume += st.bar.volume
                accumulated[0].vwap = nil
            } else {
                accumulated.insert(
                    AggregatedDayBar(
                        day: d,
                        open: st.bar.open,
                        high: st.bar.high,
                        low: st.bar.low,
                        close: st.bar.close,
                        volume: st.bar.volume,
                        vwap: (interval == .day1) ? st.vwap : nil,
                        groupKey: g
                    ),
                    at: 0
                )
            }
            idx += 1
        }

        let sliced = accumulated.count > want ? Array(accumulated.suffix(want)) : accumulated
        return sliced.map { b in
            Bar(
                timestamp: easternTimestamp(dayOffset: b.day, minuteET: 570),
                open: b.open,
                high: b.high,
                low: b.low,
                close: b.close,
                volume: b.volume,
                vwap: b.vwap,
                interval: interval,
                session: SessionKind.regular.rawValue,
                tradeDayOffset: b.day
            )
        }
    }

    /// Contract-aware overload of `bars(...)` matching `KeelBroker.bars(contract:interval:query:extendedHours:keepUpToDate:)`.
    public static func bars(
        contract: Contract,
        interval: BarInterval,
        query: BarQuery = .latest(),
        extendedHours: Bool = true
    ) -> [Bar] {
        let resolvedDayOffset: Int?
        let resolvedUntil: Int?
        if let endTimestamp = query.endTimestamp {
            let wall = EasternWallTime(date: endTimestamp)
            let calOffset = wall.calendarDate.mockDayOffset
            let tdOffset = tradeDateOffset(dayOffset: calOffset, minuteET: wall.minuteOfDay)
            // Counted from midnight of the trade date, a weekend or a holiday can lie between. Before the trade date's first
            // session begins (8:00 PM the evening before, on a Sunday without a weekend before it 6:00 PM) the newest bars are those of the day before it.
            let minute = (calOffset - tdOffset) * 1_440 + wall.minuteOfDay
            if tdOffset > 0 {
                resolvedDayOffset = 0
                resolvedUntil = nil
            } else if minute <= eveningStartMinuteET(dayOffset: tdOffset - 1) - 1_440 {
                resolvedDayOffset = previousTradingDay(before: tdOffset)
                resolvedUntil = 1_200
            } else {
                resolvedDayOffset = tdOffset
                resolvedUntil = minute
            }
        } else {
            resolvedDayOffset = query.tradeDate?.mockDayOffset
            resolvedUntil = query.untilMinuteET
        }

        var resolvedCount = query.maxCount
        if let days = query.durationTradingDays {
            if interval.isIntraday {
                let isSubMinute = intradayMinutes(for: interval) == nil
                let series = barsOfLastTradeDays(
                    days,
                    contract: contract,
                    interval: isSubMinute ? .minute1 : interval,
                    endingOn: resolvedDayOffset,
                    untilMinuteET: resolvedUntil,
                    extendedHours: extendedHours
                )
                guard isSubMinute, !series.isEmpty else {
                    return resolvedCount.map { Array(series.suffix($0)) } ?? series
                }
                // Bars of seconds are cut from the minutes of these days.
                resolvedCount = min(resolvedCount ?? .max, series.count * 60 / max(1, interval.durationSeconds ?? 60))
            } else if resolvedCount == nil {
                resolvedCount = days
            }
        }

        if contract.kind == .option, let opt = contract.option {
            return makeOptionBars(
                contract: contract,
                underlying: contract.symbol,
                option: opt,
                interval: interval,
                rawDay: resolvedDayOffset,
                rawUntil: resolvedUntil,
                rawCount: resolvedCount,
                extendedHours: extendedHours
            )
        }

        return bars(
            symbol: contract.symbol,
            interval: interval,
            dayOffset: resolvedDayOffset,
            untilMinuteET: resolvedUntil,
            count: resolvedCount,
            extendedHours: extendedHours
        )
    }

    /// Every bar of the last `days` trade days that have any, the last one up to its minute (`reqHistoricalData`, duration `"N D"`).
    private static func barsOfLastTradeDays(
        _ days: Int,
        contract: Contract,
        interval: BarInterval,
        endingOn lastDay: Int?,
        untilMinuteET: Int?,
        extendedHours: Bool
    ) -> [Bar] {
        var parts: [[Bar]] = []
        var day = min(0, lastDay ?? 0)
        var until = untilMinuteET
        while parts.count < days, day >= calendar.tradingDays[maxHistoricalDailyBars] {
            let part = bars(
                contract: contract,
                interval: interval,
                query: .mockDayOffset(day, untilMinuteET: until),
                extendedHours: extendedHours
            )
            if !part.isEmpty {
                parts.append(part)
            }
            day = previousTradingDay(before: day)
            until = nil
        }
        return parts.reversed().flatMap { $0 }
    }

    /// SMART `15m` lock-screen candle series starting at `9:00 PM` ET the evening before (`LOCK6-IB.md` Q5, `68` buckets at canonical `1:52 PM` ET).
    public static func lockScreenBars(symbol rawSymbol: String, dayOffset: Int = 0) -> [Bar] {
        bars(symbol: rawSymbol, interval: .minute15, dayOffset: dayOffset, extendedHours: true)
            .filter { $0.session != SessionKind.early.rawValue && $0.session != SessionKind.weekend.rawValue }
    }

    // MARK: - Private Intraday, Sub-Minute, and Option Bar Helpers

    private static func intradayMinutes(for interval: BarInterval) -> Int? {
        guard let seconds = interval.durationSeconds, seconds >= 60 else { return nil }
        return seconds / 60
    }

    private static func makeTradeDayIntradayBars(
        _ S: SymbolSeries,
        stepMinutes k: Int,
        tradeDay T: Int,
        until: Int,
        extendedHours: Bool
    ) -> [(raw: RawComputedBar, tradeDay: Int)] {
        let segs = barSegments(forTradeDay: T, extendedHours: extendedHours)
        guard !segs.isEmpty else { return [] }
        var out: [(raw: RawComputedBar, tradeDay: Int)] = []
        if k == 60 {
            // Real IB Gateway 1h candles run on full NY hours across adjacent sessions (`9:00–10:00` extended; `9:30–10:00`, `10:00–11:00` regular; A156).
            var idx = 0
            while idx < segs.count {
                let day = segs[idx].calendarDay
                var endIdx = idx
                while endIdx + 1 < segs.count,
                      segs[endIdx + 1].calendarDay == day,
                      segs[endIdx + 1].startMinute == segs[endIdx].endMinute {
                    endIdx += 1
                }
                let stretchStart = segs[idx].startMinute
                let stretchEnd = segs[endIdx].endMinute
                let D = fullDayMinutes(S, dayOffset: day)
                let u = (day < T) ? min(1_440, until + (T - day) * 1_440) : until
                var s = stretchStart
                while s < stretchEnd && s < u {
                    let nextHour = s + (60 - s % 60)
                    let e = min(nextHour, stretchEnd, u)
                    let session = segs[idx...endIdx].first { $0.startMinute <= s && s < $0.endMinute }?.session ?? segs[idx].session
                    let bar = makeRawBar(
                        S,
                        prices: D.prices,
                        volumes: D.volumes,
                        m0: 0,
                        day: day,
                        start: s,
                        end: e,
                        session: session
                    )
                    out.append((bar, T))
                    s = nextHour
                }
                idx = endIdx + 1
            }
            return out
        }
        for seg in segs {
            let D = fullDayMinutes(S, dayOffset: seg.calendarDay)
            let u = (seg.calendarDay < T) ? min(1_440, until + (T - seg.calendarDay) * 1_440) : until
            var s = seg.startMinute
            while s < seg.endMinute && s < u {
                let e = min(s + k, seg.endMinute, u)
                let bar = makeRawBar(
                    S,
                    prices: D.prices,
                    volumes: D.volumes,
                    m0: 0,
                    day: seg.calendarDay,
                    start: s,
                    end: e,
                    session: seg.session
                )
                out.append((bar, T))
                s += k
            }
        }
        return out
    }

    private static func makeSubMinuteBars(
        _ S: SymbolSeries,
        interval: BarInterval,
        stepSeconds: Int,
        tradeDay T: Int,
        untilMinuteET: Int,
        count: Int,
        extendedHours: Bool
    ) -> [Bar] {
        let minuteBars = bars(
            symbol: S.symbol,
            interval: .minute1,
            dayOffset: T,
            untilMinuteET: untilMinuteET,
            count: count > 0 ? max(1, (count * stepSeconds + 59) / 60 + 2) : 60,
            extendedHours: extendedHours
        )
        let bucketsPerMinute = max(1, 60 / max(1, stepSeconds))
        var out: [Bar] = []
        out.reserveCapacity(minuteBars.count * bucketsPerMinute)
        for mBar in minuteBars {
            let wall = EasternWallTime(date: mBar.timestamp)
            let d = wall.calendarDate.mockDayOffset
            let m = wall.minuteOfDay
            let (share, rest) = mBar.volume.quotientAndRemainder(dividingBy: bucketsPerMinute)
            // A minute without a trade is one flat line, and so are its pieces.
            let isFlat = mBar.volume == 0 && mBar.high == mBar.low
            for b in 0..<bucketsPerMinute {
                let sec0 = b * stepSeconds
                let sec1 = min(60, sec0 + stepSeconds)
                let o = price(symbol: S.symbol, dayOffset: d, minuteET: Double(m) + Double(sec0) / 60.0) ?? mBar.open
                let c = price(symbol: S.symbol, dayOffset: d, minuteET: Double(m) + Double(sec1) / 60.0) ?? mBar.close
                let key = (d * 1_440 + m) * 60 + sec0
                let wig = isFlat ? 0 : S.sm * 0.18
                let hi = roundToTick(
                    minTick: S.minTick,
                    decimals: S.decimals,
                    value: max(o, c) * (1.0 + wig * KDMath.hs(S.seed &+ 81, key))
                )
                let lo = roundToTick(
                    minTick: S.minTick,
                    decimals: S.decimals,
                    value: min(o, c) * (1.0 - wig * KDMath.hs(S.seed &+ 83, key))
                )
                out.append(
                    Bar(
                        timestamp: mBar.timestamp.addingTimeInterval(Double(sec0)),
                        open: o,
                        high: hi,
                        low: lo,
                        close: c,
                        volume: share + (b < rest ? 1 : 0),
                        interval: interval,
                        session: mBar.session,
                        tradeDayOffset: mBar.tradeDayOffset
                    )
                )
            }
        }
        return (count > 0 && out.count > count) ? Array(out.suffix(count)) : out
    }

    /// Time an option that expires on `expiryDay` has left at a moment of the simulation, in years. One that has expired already ended at the close of its last day, 1:00 PM on a half day.
    internal static func yearsToExpiry(expiryDay: Int, dayOffset d: Int, minuteET m: Double) -> Double {
        guard expiryDay < 0 else {
            return BlackScholes.timeToExpiryYears(dte: expiryDay, currentMinuteET: canonicalNowMinuteET) + (Double(-d * 1_440 + canonicalNowMinuteET) - m) / 525_600.0
        }
        return (Double((expiryDay - d) * 1_440 + closeMinuteET(dayOffset: expiryDay)) - m) / 525_600.0
    }

    /// The last trade of an option: the end of its own regular session on its expiration day (4:15 PM for options on SPY, `GATEWAY-FACTS.md` §Hours).
    internal static func lastTrade(expiry: TradeDate, schedule: SessionSchedule) -> EasternWallTime {
        EasternWallTime(
            calendarDate: expiry,
            minuteOfDay: schedule.regularCloseMinute(on: expiry) ?? closeMinuteET(dayOffset: expiry.mockDayOffset)
        )
    }

    private static func makeOptionBars(
        contract: Contract,
        underlying: String,
        option: OptionSpec,
        interval: BarInterval,
        rawDay: Int?,
        rawUntil: Int?,
        rawCount: Int?,
        extendedHours: Bool
    ) -> [Bar] {
        // IB Gateway provides intraday option bars across the option contract's own sessions (no daily/weekly/monthly EOD option bars, `GATEWAY-FACTS.md` §Hours).
        guard interval.isIntraday,
              let normalized = try? Contract.normalizeUSSymbol(underlying),
              let S = series(for: normalized),
              let expiryDate = TradeDate(yyyymmdd: option.expiry) else {
            return []
        }

        let optSchedule = sessionSchedule(for: contract)
        let oldestTD = calendar.tradingDays[maxHistoricalDailyBars]
        var day = min(0, rawDay ?? 0)
        var until = rawUntil.map { KDMath.clampInt($0, 0, 1_440) }
            ?? ((day == 0) ? canonicalNowMinuteET : 1_200)
        if day == 0 {
            until = min(until, canonicalNowMinuteET)
        }
        if day < oldestTD {
            day = oldestTD
        }
        let wantCount = rawCount.map { max(1, $0) } ?? 0

        let expiryDay = expiryDate.mockDayOffset
        let lastMinute = lastTrade(expiry: expiryDate, schedule: optSchedule).minuteOfDay
        let solvedIV = ChainAndBookGenerator.optionImpliedVolatility(
            underlying: normalized,
            expiryId: option.expiry,
            strike: option.strike,
            right: option.right
        )

        func priceOption(spot: Double, dayOffset d: Int, minuteET m: Double) -> Double {
            let tYears = max(
                1e-6,
                yearsToExpiry(expiryDay: expiryDay, dayOffset: d, minuteET: m)
            )
            return max(
                0.01,
                KDMath.r2(
                    BlackScholes.evaluate(
                        spot: spot,
                        strike: option.strike,
                        timeToExpiryYears: tYears,
                        volatility: solvedIV,
                        right: option.right
                    ).price
                )
            )
        }

        func optionSegments(forTradeDay T: Int) -> [CalendarBarSegment] {
            let td = TradeDate(mockDayOffset: T)
            return optSchedule.segments(for: td).compactMap { seg -> CalendarBarSegment? in
                guard seg.kind != .closed else { return nil }
                if !extendedHours && seg.kind != .regular {
                    return nil
                }
                let end = T < expiryDay ? seg.end.minuteOfDay : min(seg.end.minuteOfDay, lastMinute)
                guard T <= expiryDay, seg.start.minuteOfDay < end else { return nil }
                return CalendarBarSegment(
                    calendarDay: T,
                    startMinute: seg.start.minuteOfDay,
                    endMinute: end,
                    session: seg.kind
                )
            }
        }

        if let stepSeconds = interval.durationSeconds, stepSeconds < 60 {
            let minuteCount = wantCount > 0 ? max(1, (wantCount * stepSeconds + 59) / 60 + 2) : 60
            let oneMinBars = makeOptionBars(
                contract: contract,
                underlying: normalized,
                option: option,
                interval: .minute1,
                rawDay: day,
                rawUntil: until,
                rawCount: minuteCount,
                extendedHours: extendedHours
            )
            let bucketsPerMinute = max(1, 60 / max(1, stepSeconds))
            var out: [Bar] = []
            out.reserveCapacity(oneMinBars.count * bucketsPerMinute)
            for mBar in oneMinBars {
                let wall = EasternWallTime(date: mBar.timestamp)
                let d = wall.calendarDate.mockDayOffset
                let m = wall.minuteOfDay
                let (share, rest) = mBar.volume.quotientAndRemainder(dividingBy: bucketsPerMinute)
                for b in 0..<bucketsPerMinute {
                    let sec0 = b * stepSeconds
                    let sec1 = min(60, sec0 + stepSeconds)
                    let m0 = Double(m) + Double(sec0) / 60.0
                    let m1 = Double(m) + Double(sec1) / 60.0
                    let s0 = price(symbol: normalized, dayOffset: d, minuteET: m0) ?? S.last
                    let s1 = price(symbol: normalized, dayOffset: d, minuteET: m1) ?? s0
                    let o = priceOption(spot: s0, dayOffset: d, minuteET: m0)
                    let c = priceOption(spot: s1, dayOffset: d, minuteET: m0)
                    let hi = max(o, c)
                    let lo = max(0.01, min(o, c))
                    out.append(
                        Bar(
                            timestamp: mBar.timestamp.addingTimeInterval(Double(sec0)),
                            open: o,
                            high: hi,
                            low: lo,
                            close: c,
                            volume: share + (b < rest ? 1 : 0),
                            interval: interval,
                            session: mBar.session,
                            tradeDayOffset: mBar.tradeDayOffset
                        )
                    )
                }
            }
            return (wantCount > 0 && out.count > wantCount) ? Array(out.suffix(wantCount)) : out
        }

        let stepMinutes = intradayMinutes(for: interval) ?? 5
        var rawUnderlyingBars: [(raw: RawComputedBar, tradeDay: Int)] = []
        var d = day
        while d >= oldestTD && d > day - 90 {
            let segs = optionSegments(forTradeDay: d)
            if !segs.isEmpty {
                let D = fullDayMinutes(S, dayOffset: d)
                let u = (d == day) ? until : 1_440
                var dayPart: [(raw: RawComputedBar, tradeDay: Int)] = []
                if stepMinutes == 60 {
                    var idx = 0
                    while idx < segs.count {
                        var endIdx = idx
                        while endIdx + 1 < segs.count, segs[endIdx + 1].startMinute == segs[endIdx].endMinute {
                            endIdx += 1
                        }
                        let stretchStart = segs[idx].startMinute
                        let stretchEnd = segs[endIdx].endMinute
                        var s = stretchStart
                        while s < stretchEnd && s < u {
                            let nextHour = s + (60 - s % 60)
                            let e = min(nextHour, stretchEnd, u)
                            let session = segs[idx...endIdx].first { $0.startMinute <= s && s < $0.endMinute }?.session ?? segs[idx].session
                            let rawBar = makeRawBar(
                                S,
                                prices: D.prices,
                                volumes: D.volumes,
                                m0: 0,
                                day: d,
                                start: s,
                                end: e,
                                session: session
                            )
                            dayPart.append((rawBar, d))
                            s = nextHour
                        }
                        idx = endIdx + 1
                    }
                } else {
                    for seg in segs {
                        var s = seg.startMinute
                        while s < seg.endMinute && s < u {
                            let e = min(s + stepMinutes, seg.endMinute, u)
                            let rawBar = makeRawBar(
                                S,
                                prices: D.prices,
                                volumes: D.volumes,
                                m0: 0,
                                day: d,
                                start: s,
                                end: e,
                                session: seg.session
                            )
                            dayPart.append((rawBar, d))
                            s += stepMinutes
                        }
                    }
                }
                if !dayPart.isEmpty {
                    rawUnderlyingBars = dayPart + rawUnderlyingBars
                }
            }
            if wantCount == 0 || rawUnderlyingBars.count >= wantCount {
                break
            }
            d -= 1
        }

        let sliced = (wantCount > 0 && rawUnderlyingBars.count > wantCount)
            ? Array(rawUnderlyingBars.suffix(wantCount))
            : rawUnderlyingBars

        return sliced.map { item in
            let uBar = item.raw
            let m = Double(uBar.minute)
            let o = priceOption(spot: uBar.open, dayOffset: uBar.day, minuteET: m)
            let c = priceOption(spot: uBar.close, dayOffset: uBar.day, minuteET: m)
            let pAtHigh = priceOption(spot: uBar.high, dayOffset: uBar.day, minuteET: m)
            let pAtLow = priceOption(spot: uBar.low, dayOffset: uBar.day, minuteET: m)
            let hi = max(o, c, pAtHigh, pAtLow)
            let lo = max(0.01, min(o, c, pAtHigh, pAtLow))
            return Bar(
                timestamp: easternTimestamp(dayOffset: uBar.day, minuteET: uBar.minute),
                open: o,
                high: hi,
                low: lo,
                close: c,
                volume: max(1, uBar.volume / 2_500),
                interval: interval,
                session: uBar.session.rawValue,
                tradeDayOffset: item.tradeDay
            )
        }
    }

    // MARK: - Historical Session Schedules Backed by `BarGenerator` Calendar (`PLAN.md` `T21` §4 & `T22` §7)

    /// Earliest trading date in `BarGenerator`'s 400+ daily-bar calendar.
    public static var earliestCalendarTradeDate: TradeDate {
        TradeDate(mockDayOffset: calendar.tradingDays.last ?? -580)
    }

    /// Latest calendar date in `BarGenerator`'s forward schedule table.
    public static var latestCalendarTradeDate: TradeDate {
        TradeDate(mockDayOffset: dayMaxOffset)
    }

    private static let cachedEquitiesSchedule: SessionSchedule = buildHistoricalSessionSchedule(
        base: SessionSchedule.usEquities.applying(weekendTrading: SimulatedWeekend.trading),
        fullDayRegularCloseMinute: 960
    )

    private static let cachedExtendedStockOptionsSchedule: SessionSchedule = buildHistoricalSessionSchedule(
        base: SessionSchedule(
            profile: .extendedOptions,
            hasEarlySession: false,
            defaultPreMarketOpenMinute: 450,
            defaultPreMarketCloseMinute: 565,
            defaultRegularOpenMinute: 570,
            defaultRegularCloseMinute: 960,
            defaultExtendedCloseMinute: 975
        ),
        fullDayRegularCloseMinute: 960
    )

    private static let cachedExtendedETFOptionsSchedule: SessionSchedule = buildHistoricalSessionSchedule(
        base: SessionSchedule(
            profile: .extendedOptions,
            hasEarlySession: false,
            defaultPreMarketOpenMinute: 450,
            defaultPreMarketCloseMinute: 565,
            defaultRegularOpenMinute: 570,
            defaultRegularCloseMinute: 975,
            defaultExtendedCloseMinute: 975
        ),
        fullDayRegularCloseMinute: 975
    )

    private static let cachedRegular415OnlyOptionsSchedule: SessionSchedule = buildHistoricalSessionSchedule(
        base: SessionSchedule(
            profile: .regularHoursOnly,
            hasEarlySession: false,
            defaultRegularOpenMinute: 570,
            defaultRegularCloseMinute: 975
        ),
        fullDayRegularCloseMinute: 975
    )

    private static let cachedRegularOnlyOptionsSchedule: SessionSchedule = buildHistoricalSessionSchedule(
        base: .usOptions,
        fullDayRegularCloseMinute: 960
    )

    private static let cachedIndicesSchedule: SessionSchedule = buildHistoricalSessionSchedule(
        base: .usIndices,
        fullDayRegularCloseMinute: 960
    )

    private static func buildHistoricalSessionSchedule(
        base: SessionSchedule,
        fullDayRegularCloseMinute: Int
    ) -> SessionSchedule {
        let startOffset = calendar.tradingDays.last ?? -580
        let endOffset = dayMaxOffset
        let startDate = TradeDate(mockDayOffset: startOffset)
        let endDate = TradeDate(mockDayOffset: endOffset)

        var holidayMap: [TradeDate: String] = [:]
        for (offset, name) in calendar.holidays where offset >= startOffset && offset <= endOffset {
            holidayMap[TradeDate(mockDayOffset: offset)] = name
        }

        var activeDays: [HistoricalDaySchedule] = []
        activeDays.reserveCapacity(endOffset - startOffset + 1)

        for d in startOffset...endOffset where isTradingDay(dayOffset: d) {
            let td = TradeDate(mockDayOffset: d)
            let isHalf = isHalfDay(dayOffset: d)
            let regOpen = 570
            let regClose = isHalf ? 780 : fullDayRegularCloseMinute
            let regStart = EasternWallTime(calendarDate: td, minuteOfDay: regOpen)
            let regEnd = EasternWallTime(calendarDate: td, minuteOfDay: regClose)
            let liquid = (try? HoursInterval(start: regStart, end: regEnd)).map { [$0] } ?? []

            if base.profile == .usEquities {
                let prevDay = td.addingCalendarDays(-1)
                let overnightStart = EasternWallTime(calendarDate: prevDay, minuteOfDay: 1_260)
                let extCloseMinute = isHalf ? 1_020 : 1_200
                let extEnd = EasternWallTime(calendarDate: td, minuteOfDay: extCloseMinute)
                let trading = (try? HoursInterval(start: overnightStart, end: extEnd)).map { [$0] } ?? []
                activeDays.append(
                    HistoricalDaySchedule(
                        tradeDate: td,
                        tradingIntervals: trading,
                        liquidIntervals: liquid,
                        regularOpenMinute: regOpen,
                        regularCloseMinute: regClose,
                        extendedCloseMinute: extCloseMinute,
                        includesEarlyInTradingHours: false,
                        hasEarlyPauseGap: true
                    )
                )
            } else if base.profile == .extendedOptions {
                let preStart = EasternWallTime(calendarDate: td, minuteOfDay: 450)
                let preEnd = EasternWallTime(calendarDate: td, minuteOfDay: 565)
                let extCloseMinute = isHalf ? 795 : 975
                let extEnd = EasternWallTime(calendarDate: td, minuteOfDay: extCloseMinute)
                var trading: [HoursInterval] = []
                if let preIv = try? HoursInterval(start: preStart, end: preEnd) {
                    trading.append(preIv)
                }
                if let mainIv = try? HoursInterval(start: regStart, end: extEnd) {
                    trading.append(mainIv)
                }
                activeDays.append(
                    HistoricalDaySchedule(
                        tradeDate: td,
                        tradingIntervals: trading,
                        liquidIntervals: liquid,
                        regularOpenMinute: regOpen,
                        regularCloseMinute: regClose,
                        extendedCloseMinute: extCloseMinute,
                        includesEarlyInTradingHours: false,
                        hasEarlyPauseGap: false
                    )
                )
            } else {
                activeDays.append(
                    HistoricalDaySchedule(
                        tradeDate: td,
                        tradingIntervals: liquid,
                        liquidIntervals: liquid,
                        regularOpenMinute: regOpen,
                        regularCloseMinute: regClose,
                        extendedCloseMinute: regClose,
                        includesEarlyInTradingHours: false,
                        hasEarlyPauseGap: false
                    )
                )
            }
        }

        return base.applyingHistoricalSchedule(
            days: activeDays,
            coveredRange: startDate...endDate,
            holidays: holidayMap
        )
    }

    /// Returns up to `lastDays` active historical trading-day schedule records for `contract` ending on or before `endTradeDate` (oldest first, omitting holidays, matching `KeelBroker.tradingSchedule`, `PLAN.md` `T26` §1).
    public static func historicalDaySchedules(
        for contract: Contract,
        endingOn endTradeDate: TradeDate = .canonicalMockToday,
        lastDays: Int
    ) -> [HistoricalDaySchedule] {
        guard lastDays > 0 else { return [] }
        let profile: SessionSchedule.Profile
        let fullDayRegularCloseMinute: Int
        switch contract.kind {
        case .stock, .etf:
            profile = .usEquities
            fullDayRegularCloseMinute = 960
        case .option:
            switch CanonicalMarket.optionSessionGroup(underlying: contract.symbol) {
            case .extendedRegular400:
                profile = .extendedOptions
                fullDayRegularCloseMinute = 960
            case .extendedRegular415:
                profile = .extendedOptions
                fullDayRegularCloseMinute = 975
            case .regularOnly415:
                profile = .regularHoursOnly
                fullDayRegularCloseMinute = 975
            case .regularOnly400:
                profile = .regularHoursOnly
                fullDayRegularCloseMinute = 960
            }
        case .index:
            profile = .regularHoursOnly
            fullDayRegularCloseMinute = 960
        }

        let startOffset = calendar.tradingDays.last ?? -580
        var cursorOffset = min(dayMaxOffset, endTradeDate.mockDayOffset)
        var collectedReversed: [HistoricalDaySchedule] = []
        collectedReversed.reserveCapacity(lastDays)

        while cursorOffset >= startOffset && collectedReversed.count < lastDays {
            if isTradingDay(dayOffset: cursorOffset) {
                let td = TradeDate(mockDayOffset: cursorOffset)
                let isHalf = isHalfDay(dayOffset: cursorOffset)
                let regOpen = 570
                let regClose = isHalf ? 780 : fullDayRegularCloseMinute
                let regStart = EasternWallTime(calendarDate: td, minuteOfDay: regOpen)
                let regEnd = EasternWallTime(calendarDate: td, minuteOfDay: regClose)
                let liquid = (try? HoursInterval(start: regStart, end: regEnd)).map { [$0] } ?? []

                switch profile {
                case .usEquities:
                    let prevDay = td.addingCalendarDays(-1)
                    let overnightStart = EasternWallTime(calendarDate: prevDay, minuteOfDay: 1_260)
                    let extCloseMinute = isHalf ? 1_020 : 1_200
                    let extEnd = EasternWallTime(calendarDate: td, minuteOfDay: extCloseMinute)
                    let trading = (try? HoursInterval(start: overnightStart, end: extEnd)).map { [$0] } ?? []
                    collectedReversed.append(
                        HistoricalDaySchedule(
                            tradeDate: td,
                            tradingIntervals: trading,
                            liquidIntervals: liquid,
                            regularOpenMinute: regOpen,
                            regularCloseMinute: regClose,
                            extendedCloseMinute: extCloseMinute,
                            includesEarlyInTradingHours: false,
                            hasEarlyPauseGap: true
                        )
                    )
                case .extendedOptions:
                    let preStart = EasternWallTime(calendarDate: td, minuteOfDay: 450)
                    let preEnd = EasternWallTime(calendarDate: td, minuteOfDay: 565)
                    let extCloseMinute = isHalf ? 795 : 975
                    let extEnd = EasternWallTime(calendarDate: td, minuteOfDay: extCloseMinute)
                    var trading: [HoursInterval] = []
                    if let preIv = try? HoursInterval(start: preStart, end: preEnd) {
                        trading.append(preIv)
                    }
                    if let mainIv = try? HoursInterval(start: regStart, end: extEnd) {
                        trading.append(mainIv)
                    }
                    collectedReversed.append(
                        HistoricalDaySchedule(
                            tradeDate: td,
                            tradingIntervals: trading,
                            liquidIntervals: liquid,
                            regularOpenMinute: regOpen,
                            regularCloseMinute: regClose,
                            extendedCloseMinute: extCloseMinute,
                            includesEarlyInTradingHours: false,
                            hasEarlyPauseGap: false
                        )
                    )
                case .regularHoursOnly:
                    collectedReversed.append(
                        HistoricalDaySchedule(
                            tradeDate: td,
                            tradingIntervals: liquid,
                            liquidIntervals: liquid,
                            regularOpenMinute: regOpen,
                            regularCloseMinute: regClose,
                            extendedCloseMinute: regClose,
                            includesEarlyInTradingHours: false,
                            hasEarlyPauseGap: false
                        )
                    )
                }
            }
            cursorOffset -= 1
        }

        return collectedReversed.reversed()
    }

    /// Returns up to `lastDays` daily `VolatilityPoint` observations (oldest first) for `rawSymbol` and `kind` ending on or before `endTradeDate` (`PLAN.md` `T26` §2).
    public static func volatilityPoints(
        symbol rawSymbol: String,
        kind: VolatilityKind,
        endingOn endTradeDate: TradeDate = .canonicalMockToday,
        lastDays: Int = 60
    ) -> [VolatilityPoint] {
        guard lastDays > 0 else { return [] }
        let maxAvailable = maxHistoricalDailyBars - 40
        let fetchCount = (endTradeDate >= .canonicalMockToday)
            ? min(lastDays, maxAvailable)
            : maxAvailable
        let fullSeries = volatilityHistory(symbol: rawSymbol, days: fetchCount)
        let filtered = (endTradeDate >= .canonicalMockToday)
            ? fullSeries
            : fullSeries.filter { $0.tradeDate <= endTradeDate }
        let sliced = filtered.count > lastDays ? Array(filtered.suffix(lastDays)) : filtered
        return sliced.map { pt in
            let v = (kind == .implied) ? pt.impliedVolatility : pt.historicalVolatility
            return VolatilityPoint(tradeDate: pt.tradeDate, value: v)
        }
    }

    /// Returns a `SessionSchedule` backed by `BarGenerator`'s full historical and forward NYSE calendar
    /// (as far back as all 400 daily bars reach, plus any explicit IB `tradingHours`/`liquidHours` on `contract`).
    public static func sessionSchedule(
        for contract: Contract,
        timeZoneId: String = "America/New_York"
    ) -> SessionSchedule {
        let base: SessionSchedule
        switch contract.kind {
        case .stock, .etf:
            base = cachedEquitiesSchedule
        case .option:
            switch CanonicalMarket.optionSessionGroup(underlying: contract.symbol) {
            case .extendedRegular400:
                base = cachedExtendedStockOptionsSchedule
            case .extendedRegular415:
                base = cachedExtendedETFOptionsSchedule
            case .regularOnly415:
                base = cachedRegular415OnlyOptionsSchedule
            case .regularOnly400:
                base = cachedRegularOnlyOptionsSchedule
            }
        case .index:
            base = cachedIndicesSchedule
        }

        if (contract.tradingHours != nil || contract.liquidHours != nil),
           let parsed = try? HoursParser.parse(
               tradingHours: contract.tradingHours,
               liquidHours: contract.liquidHours,
               timeZoneId: timeZoneId
           ) {
            return base.applying(
                parsedHours: parsed,
                allowExtendedUpgrade: contract.kind != .index
            )
        }
        return base
    }
}
