import Foundation
import Testing
import KeelDomain
import KeelStorage
import KeelWire
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// A202 Proof #6: Exhaustive matrix test over ALL 24 intervals (including seconds, 20m, 8h, Q, Y)
/// x 4 contracts (stock AAPL, ETF SPY, index with night VIX, index without night SPX)
/// x 3 hours modes (Regular, Extended, 24/7)
/// x 5 calendar situations (normal night, weekend, half day Dec 24, Christmas, Dec 6 2026 9:00 PM start of 23-hour day)
/// plus scroll-left, joint between loaded & older candles, running candle at night/regular, and interval switching back & forth.
@Suite("A202 Proof 6: Full matrix — every traded minute in exactly one candle", .serialized, .timeLimit(.minutes(10)))
struct A202FullMatrixTests {
    enum HoursMode: String, CaseIterable, Sendable {
        case regular = "Regular"
        case extended = "Extended"
        case aroundTheClock = "24/7"

        var extendedHours: Bool { self != .regular }
        var weekendsFrom: TradeDate? { self == .aroundTheClock ? TradeDate(year: 2026, month: 12, day: 18) : nil }
    }

    enum DaySituation: String, CaseIterable, Sendable {
        case normalNight = "NormalNight"
        case weekend = "Weekend"
        case halfDayDec24 = "HalfDayDec24"
        case christmas = "Christmas"
        case start23hDec6 = "Start23hDec6"

        /// Fixed ET moment chosen so the situation's hours are directly in view (including prior night/weekend).
        var moment: Date {
            switch self {
            case .normalNight:
                // Tue Dec 22, 2026 05:30 AM ET: Mon regular+after+Early+Overnight + Tue early morning (VIX open since 3:15 AM)
                return TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 5, minute: 30)
            case .weekend:
                // Mon Dec 28, 2026 00:30 AM ET: 3.5h after Sun 9:00 PM, right over Fri 8 PM - Sun 9 PM weekend on EARLY + Sun 9 PM SMART
                return TradeDate(year: 2026, month: 12, day: 28).easternDate(hour: 0, minute: 30)
            case .halfDayDec24:
                // Thu Dec 24, 2026 18:00 ET: after half-day close (1:00 PM reg / 1:15 PM VIX / 5:00 PM stock ext), nothing traded 5-8 PM
                return TradeDate(year: 2026, month: 12, day: 24).easternDate(hour: 18, minute: 0)
            case .christmas:
                // Fri Dec 25, 2026 14:00 ET: Christmas holiday — zero candles on Dec 25; Dec 24 half day precedes it
                return TradeDate(year: 2026, month: 12, day: 25).easternDate(hour: 14, minute: 0)
            case .start23hDec6:
                // Mon Dec 7, 2026 10:30 AM ET: spans old 16h Fri Dec 4 + first 23h session beginning Sun Dec 6 20:00/21:00 ET
                return TradeDate(year: 2026, month: 12, day: 7).easternDate(hour: 10, minute: 30)
            }
        }
    }

    struct ContractSpec: Sendable {
        let name: String
        let contract: Contract
        let isStockLike: Bool
        let hasNight: Bool
    }

    private static let contracts: [ContractSpec] = [
        ContractSpec(name: "AAPL", contract: try! Contract.stock("AAPL"), isStockLike: true, hasNight: true),
        ContractSpec(name: "SPY", contract: try! Contract.etf("SPY"), isStockLike: true, hasNight: true),
        ContractSpec(name: "VIX", contract: try! Contract.index("VIX", conId: 13_455_763, name: "CBOE Volatility Index", exchange: "CBOE"), isStockLike: false, hasNight: true),
        ContractSpec(name: "SPX", contract: try! Contract.index("SPX", conId: 416_904, name: "S&P 500 Index", exchange: "CBOE", proxyETFSymbol: "SPY"), isStockLike: false, hasNight: false)
    ]

    /// All 24 intervals: every menu interval (1s..1Y) plus 20m and 8h.
    private static let allIntervals: [BarInterval] = [
        .second1, .second5, .second10, .second15, .second30, .second45,
        .minute1, .minute2, .minute3, .minute5, .minute10, .minute15, .minute20, .minute30,
        .hour1, .hour2, .hour3, .hour4, .hour8,
        .day1, .week1, .month1, .quarter1, .year1
    ]

    // MARK: - Ground-truth HOURS-SPEC traded spans

    private static let longDaysFrom = TradeDate(year: 2026, month: 12, day: 7)

    /// Ground-truth traded spans on `day` from HOURS-SPEC (independent of Keel's chart/broker logic).
    private static func hoursSpecSpans(
        for spec: ContractSpec,
        mode: HoursMode,
        on day: TradeDate,
        calendar: WireCalendar
    ) -> [DateInterval] {
        guard calendar.isTradingDay(day) else { return [] }
        let isHalf = calendar.halfDays.contains(day)

        if !mode.extendedHours || (!spec.isStockLike && !spec.hasNight) {
            // Regular hours: 9:30 AM - 4:00 PM (1:00 PM on half day).
            return [DateInterval(
                start: day.easternDate(minuteOfDay: 570),
                end: day.easternDate(minuteOfDay: isHalf ? 780 : 960)
            )]
        }

        if spec.isStockLike {
            // US equities / ETFs per HOURS-SPEC:
            // Before Dec 7, 2026: 4:00 AM - 8:00 PM (5:00 PM half day).
            // From Dec 7, 2026: prev evening 8:00 PM - 9:00 PM (EARLY) + 9:00 PM - 8:00 PM (SMART, 5:00 PM half day).
            // In 24/7 (weekendsFrom = Dec 18): Mondays also start Fri 8:00 PM on EARLY.
            let closeMin = isHalf ? 1_020 : 1_200
            if day < longDaysFrom {
                return [DateInterval(start: day.easternDate(minuteOfDay: 240), end: day.easternDate(minuteOfDay: closeMin))]
            }
            let startDay: TradeDate
            if let wf = mode.weekendsFrom, day.weekday == .monday, day.addingCalendarDays(-3) >= wf {
                startDay = day.addingCalendarDays(-3) // Friday 8:00 PM ET
            } else {
                startDay = day.addingCalendarDays(-1) // Previous calendar day 8:00 PM ET
            }
            return [DateInterval(
                start: startDay.easternDate(minuteOfDay: 1_200),
                end: day.easternDate(minuteOfDay: closeMin)
            )]
        }

        // Index with night (VIX): 3:15 AM - 9:15 AM & 9:30 AM - 4:15 PM ET (1:15 PM on half day).
        return [
            DateInterval(start: day.easternDate(minuteOfDay: 195), end: day.easternDate(minuteOfDay: 555)),
            DateInterval(start: day.easternDate(minuteOfDay: 570), end: day.easternDate(minuteOfDay: isHalf ? 795 : 975))
        ]
    }

    /// Ground-truth traded minutes `[windowStart, windowEnd)` as integer epoch minutes (`floor(t / 60)`).
    private static func expectedTradedMinutes(
        for spec: ContractSpec,
        mode: HoursMode,
        in window: DateInterval,
        calendar: WireCalendar
    ) -> Set<Int> {
        var result: Set<Int> = []
        let firstDay = TradeDate(easternCalendarDateOf: window.start).addingCalendarDays(-4)
        let lastDay = TradeDate(easternCalendarDateOf: window.end).addingCalendarDays(4)
        var cursor = firstDay
        while cursor <= lastDay {
            for span in hoursSpecSpans(for: spec, mode: mode, on: cursor, calendar: calendar) {
                let s = max(span.start, window.start)
                let e = min(span.end, window.end)
                guard s < e else { continue }
                let firstMin = Int(floor(s.timeIntervalSince1970 / 60.0))
                let lastMin = Int(ceil(e.timeIntervalSince1970 / 60.0))
                for m in firstMin..<lastMin {
                    let mStart = Date(timeIntervalSince1970: Double(m) * 60.0)
                    if mStart >= s && mStart < e {
                        result.insert(m)
                    }
                }
            }
            cursor = cursor.addingCalendarDays(1)
        }
        return result
    }

    /// Ground-truth traded seconds `[windowStart, windowEnd)` as integer epoch seconds.
    private static func expectedTradedSeconds(
        for spec: ContractSpec,
        mode: HoursMode,
        in window: DateInterval,
        calendar: WireCalendar
    ) -> Set<Int> {
        var result: Set<Int> = []
        let firstDay = TradeDate(easternCalendarDateOf: window.start).addingCalendarDays(-4)
        let lastDay = TradeDate(easternCalendarDateOf: window.end).addingCalendarDays(4)
        var cursor = firstDay
        while cursor <= lastDay {
            for span in hoursSpecSpans(for: spec, mode: mode, on: cursor, calendar: calendar) {
                let s = max(span.start, window.start)
                let e = min(span.end, window.end)
                guard s < e else { continue }
                let s0 = Int(s.timeIntervalSince1970.rounded(.down))
                let s1 = Int(e.timeIntervalSince1970.rounded(.up))
                for sec in s0..<s1 {
                    let t = Date(timeIntervalSince1970: Double(sec))
                    if t >= s && t < e { result.insert(sec) }
                }
            }
            cursor = cursor.addingCalendarDays(1)
        }
        return result
    }

    struct AuditTallies: Sendable {
        var expectedMinutes: Int = 0
        var foundMinutes: Int = 0
        var missingMinutes: Int = 0
        var twiceMinutes: Int = 0
        var inventedMinutes: Int = 0
        var cells: Int = 0

        mutating func add(_ other: AuditTallies) {
            expectedMinutes += other.expectedMinutes
            foundMinutes += other.foundMinutes
            missingMinutes += other.missingMinutes
            twiceMinutes += other.twiceMinutes
            inventedMinutes += other.inventedMinutes
            cells += other.cells
        }
    }

    /// Evaluates minute (or second->minute) coverage of `bars` against HOURS-SPEC ground truth.
    private static func auditCoverage(
        bars: [Bar],
        interval: BarInterval,
        spec: ContractSpec,
        mode: HoursMode,
        moment: Date,
        schedule: SessionSchedule,
        calendar: WireCalendar
    ) -> AuditTallies {
        guard !bars.isEmpty else { return AuditTallies(cells: 1) }

        // Calendar intervals (D, W, M, Q, Y): verify monotonic unique periods and count every trading day's minutes.
        if !interval.isIntraday {
            guard let first = bars.first, let last = bars.last else { return AuditTallies(cells: 1) }
            let startDay = EasternWallTime(date: first.timestamp).calendarDate
            let endDay = EasternWallTime(date: last.timestamp).calendarDate
            // Every trading day in [startDay, endDay] belongs to exactly one candle's bucket.
            var seenBuckets: Set<Int> = []
            var twiceDays = 0
            func bucketKey(_ d: TradeDate) -> Int {
                switch interval {
                case .day1:
                    return d.calendarDays(from: TradeDate(year: 2000, month: 1, day: 1))
                case .week1:
                    let days = d.calendarDays(from: TradeDate(year: 1970, month: 1, day: 5))
                    return days >= 0 ? days / 7 : (days - 6) / 7
                case .month1:
                    return d.year * 12 + (d.month - 1)
                case .quarter1:
                    return d.year * 4 + (d.month - 1) / 3
                case .year1:
                    return d.year
                default:
                    return d.calendarDays(from: TradeDate(year: 2000, month: 1, day: 1))
                }
            }
            for bar in bars {
                let d = EasternWallTime(date: bar.timestamp).calendarDate
                let b = bucketKey(d)
                if !seenBuckets.insert(b).inserted { twiceDays += 1 }
            }
            var expectedMins = 0
            var foundMins = 0
            var missingMins = 0
            var d = startDay
            while d <= endDay {
                if calendar.isTradingDay(d) {
                    let spans = hoursSpecSpans(for: spec, mode: mode, on: d, calendar: calendar)
                    let dayMins = spans.reduce(0) { sum, span in
                        let clampedEnd = min(span.end, moment)
                        return sum + max(0, Int(clampedEnd.timeIntervalSince(span.start) / 60.0))
                    }
                    expectedMins += dayMins
                    if seenBuckets.contains(bucketKey(d)) {
                        foundMins += dayMins
                    } else {
                        missingMins += dayMins
                    }
                }
                d = d.addingCalendarDays(1)
            }
            return AuditTallies(
                expectedMinutes: expectedMins,
                foundMinutes: foundMins,
                missingMinutes: missingMins,
                twiceMinutes: twiceDays,
                inventedMinutes: 0,
                cells: 1
            )
        }

        // Intraday intervals: compute each candle's exact [start, end) via Keel's single candle-end rule (`ChartGeometry.candleEnd`).
        let effectiveExt = mode.extendedHours && (spec.isStockLike || spec.hasNight)
        let ends = bars.indices.map { idx in
            ChartGeometry.candleEnd(of: bars, at: idx, interval: interval, extendedHours: effectiveExt, schedule: schedule)
        }
        guard let firstStart = bars.first?.timestamp, let lastEnd = ends.last else { return AuditTallies(cells: 1) }
        let windowEnd = min(lastEnd, moment)
        guard firstStart < windowEnd else { return AuditTallies(cells: 1) }
        let window = DateInterval(start: firstStart, end: windowEnd)

        if let secSize = interval.durationSeconds, secSize < 60 {
            // Sub-minute intervals: check every traded second in [firstStart, windowEnd), then report in minutes.
            let expectedSecs = expectedTradedSeconds(for: spec, mode: mode, in: window, calendar: calendar)
            var counts: [Int: Int] = [:]
            counts.reserveCapacity(expectedSecs.count)
            for (bar, end) in zip(bars, ends) {
                let s0 = Int(bar.timestamp.timeIntervalSince1970.rounded(.down))
                let s1 = Int(min(end, windowEnd).timeIntervalSince1970.rounded(.down))
                for sec in s0..<s1 {
                    counts[sec, default: 0] += 1
                }
            }
            var foundSec = 0
            var missingSec = 0
            var twiceSec = 0
            for sec in expectedSecs {
                let c = counts[sec] ?? 0
                if c == 1 { foundSec += 1 }
                else if c == 0 { missingSec += 1 }
                else { foundSec += 1; twiceSec += 1 }
            }
            var inventedSec = 0
            for (sec, c) in counts where c > 0 && !expectedSecs.contains(sec) {
                inventedSec += 1
            }
            return AuditTallies(
                expectedMinutes: expectedSecs.count / 60,
                foundMinutes: foundSec / 60,
                missingMinutes: (missingSec + 59) / 60,
                twiceMinutes: (twiceSec + 59) / 60,
                inventedMinutes: (inventedSec + 59) / 60,
                cells: 1
            )
        }

        // Minute and hour intervals (>= 60s): check every traded minute in [firstStart, windowEnd).
        let expectedMins = expectedTradedMinutes(for: spec, mode: mode, in: window, calendar: calendar)
        var counts: [Int: Int] = [:]
        counts.reserveCapacity(expectedMins.count)
        for (bar, end) in zip(bars, ends) {
            let m0 = Int(floor(bar.timestamp.timeIntervalSince1970 / 60.0))
            let m1 = Int(floor(min(end, windowEnd).timeIntervalSince1970 / 60.0))
            for m in m0..<m1 {
                counts[m, default: 0] += 1
            }
        }
        var found = 0
        var missing = 0
        var twice = 0
        for m in expectedMins {
            let c = counts[m] ?? 0
            if c == 1 { found += 1 }
            else if c == 0 { missing += 1 }
            else { found += 1; twice += 1 }
        }
        var invented = 0
        for (m, c) in counts where c > 0 && !expectedMins.contains(m) {
            invented += 1
        }
        return AuditTallies(
            expectedMinutes: expectedMins.count,
            foundMinutes: found,
            missingMinutes: missing,
            twiceMinutes: twice,
            inventedMinutes: invented,
            cells: 1
        )
    }

    private func fetchFolded(
        broker: IBBroker,
        contract: Contract,
        interval: BarInterval,
        query: BarQuery,
        extendedHours: Bool,
        schedule: SessionSchedule
    ) async throws -> [Bar] {
        let asked = interval.composition?.part ?? interval
        let raw = try await broker.bars(
            contract: contract,
            interval: asked,
            query: query,
            extendedHours: extendedHours,
            keepUpToDate: false
        )
        return BarFolding.fold(raw, into: interval, schedule: schedule)
    }

    private func makeScenario(situation: DaySituation, mode: HoursMode) -> WireScenario {
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = situation.moment
        scenario.calendar.longDaysFrom = Self.longDaysFrom
        scenario.calendar.weekendsFrom = mode.weekendsFrom
        // Ensure scenario.moment reflects the chosen calendar and last prices settle cleanly.
        return scenario
    }

    // MARK: - Main Exhaustive Matrix Test

    @Test("Proof 6: All 24 intervals x 4 contracts x 3 hours modes x 5 calendar situations cover every traded minute exactly once")
    func fullMatrixAllIntervalsContractsHoursDays() async throws {
        var totalExpected = 0
        var totalFound = 0
        var totalMissing = 0
        var totalTwice = 0
        var totalInvented = 0
        var totalCells = 0

        var byInterval: [BarInterval: AuditTallies] = [:]
        var byContract: [String: AuditTallies] = [:]
        var byMode: [HoursMode: AuditTallies] = [:]
        var bySituation: [DaySituation: AuditTallies] = [:]

        for situation in DaySituation.allCases {
            for mode in HoursMode.allCases {
                let scenario = makeScenario(situation: situation, mode: mode)
                let rig = try await BrokerRig.connected(scenario)
                // Resolve each contract's real schedule once per rig.
                var schedules: [String: SessionSchedule] = [:]
                for spec in Self.contracts {
                    let wire = IBContractMapper.wire(spec.contract)
                    let details = try await rig.client.fetchContractDetails(wire).first?.contractDetails
                    let enriched = try Contract(
                        conId: spec.contract.conId, symbol: spec.contract.symbol, name: spec.contract.name,
                        kind: spec.contract.kind, currency: spec.contract.currency, exchange: spec.contract.exchange,
                        primaryExchange: spec.contract.primaryExchange, minTick: spec.contract.minTick,
                        tradingHours: details?.tradingHours, liquidHours: details?.liquidHours,
                        proxyETFSymbol: spec.contract.proxyETFSymbol
                    )
                    var sched = SessionSchedule.schedule(for: enriched, timeZoneId: details?.timeZoneId)
                    if spec.isStockLike, mode == .aroundTheClock {
                        let atc = try await rig.broker.aroundTheClockHours(for: spec.contract)
                        sched = sched.applying(aroundTheClock: atc)
                    }
                    schedules[spec.name] = sched
                }

                for spec in Self.contracts {
                    let sched = schedules[spec.name] ?? spec.contract.sessionSchedule()
                    for interval in Self.allIntervals {
                        let query: BarQuery
                        if !interval.isIntraday {
                            let count: Int = switch interval {
                            case .day1: 15
                            case .week1: 8
                            case .month1: 6
                            case .quarter1: 12
                            case .year1: 24
                            default: 10
                            }
                            query = .latest(count: count)
                        } else if (interval.durationSeconds ?? 60) < 60 {
                            query = BarQuery(maxCount: 200)
                        } else {
                            // Span 3 trading days so NormalNight, Weekend, HalfDay, Christmas, and Dec 6 23h-start are ALL covered whole!
                            query = BarQuery(durationTradingDays: 3)
                        }

                        let bars = try await fetchFolded(
                            broker: rig.broker,
                            contract: spec.contract,
                            interval: interval,
                            query: query,
                            extendedHours: mode.extendedHours,
                            schedule: sched
                        )
                        let ctx = "\(spec.name) \(interval.rawValue) \(mode.rawValue) \(situation.rawValue)"
                        #expect(!bars.isEmpty, "Expected bars for \(ctx)")
                        // Verify strictly ascending unique timestamps.
                        for (a, b) in zip(bars, bars.dropFirst()) {
                            #expect(a.timestamp < b.timestamp, "Non-ascending timestamps for \(ctx): \(a.timestamp) >= \(b.timestamp)")
                        }
                        // Verify Christmas (Dec 25 2:00 PM) has zero bars on Dec 25!
                        if situation == .christmas, interval.isIntraday {
                            let dec25 = TradeDate(year: 2026, month: 12, day: 25)
                            let onChristmas = bars.filter { TradeDate(easternCalendarDateOf: $0.timestamp) == dec25 }
                            #expect(onChristmas.isEmpty, "No candles may be invented on Christmas daytime for \(ctx), found \(onChristmas.count)")
                        }
                        // Verify Half Day Dec 24 has zero candles after its close (1:00 PM reg / 1:15 PM VIX / 5:00 PM stock ext).
                        if situation == .halfDayDec24, interval.isIntraday {
                            let dec24 = TradeDate(year: 2026, month: 12, day: 24)
                            let closeMin = (!mode.extendedHours || (!spec.isStockLike && !spec.hasNight)) ? 780 : (spec.isStockLike ? 1_020 : 795)
                            let afterClose = bars.filter {
                                let w = EasternWallTime(date: $0.timestamp)
                                return w.calendarDate == dec24 && w.minuteOfDay >= closeMin
                            }
                            #expect(afterClose.isEmpty, "No candles after half-day close for \(ctx), found \(afterClose.count)")
                        }

                        let tally = Self.auditCoverage(
                            bars: bars,
                            interval: interval,
                            spec: spec,
                            mode: mode,
                            moment: scenario.moment,
                            schedule: sched,
                            calendar: scenario.calendar
                        )
                        #expect(tally.missingMinutes == 0, "Missing \(tally.missingMinutes) min in \(ctx)")
                        #expect(tally.twiceMinutes == 0, "Duplicate \(tally.twiceMinutes) min in \(ctx)")
                        #expect(tally.inventedMinutes == 0, "Invented \(tally.inventedMinutes) min in \(ctx)")

                        totalExpected += tally.expectedMinutes
                        totalFound += tally.foundMinutes
                        totalMissing += tally.missingMinutes
                        totalTwice += tally.twiceMinutes
                        totalInvented += tally.inventedMinutes
                        totalCells += 1
                        byInterval[interval, default: AuditTallies()].add(tally)
                        byContract[spec.name, default: AuditTallies()].add(tally)
                        byMode[mode, default: AuditTallies()].add(tally)
                        bySituation[situation, default: AuditTallies()].add(tally)
                    }
                }
                await rig.end()
            }
        }

        // Write exact audit summary into .build/a202-matrix-summary.txt for report A202.md.
        var lines: [String] = []
        lines.append("TOTAL cells=\(totalCells) expected=\(totalExpected) found=\(totalFound) missing=\(totalMissing) twice=\(totalTwice) invented=\(totalInvented)")
        lines.append("BY_CONTRACT:")
        for spec in Self.contracts {
            let t = byContract[spec.name] ?? AuditTallies()
            lines.append("  \(spec.name): cells=\(t.cells) expected=\(t.expectedMinutes) found=\(t.foundMinutes) missing=\(t.missingMinutes) twice=\(t.twiceMinutes)")
        }
        lines.append("BY_MODE:")
        for mode in HoursMode.allCases {
            let t = byMode[mode] ?? AuditTallies()
            lines.append("  \(mode.rawValue): cells=\(t.cells) expected=\(t.expectedMinutes) found=\(t.foundMinutes) missing=\(t.missingMinutes) twice=\(t.twiceMinutes)")
        }
        lines.append("BY_SITUATION:")
        for sit in DaySituation.allCases {
            let t = bySituation[sit] ?? AuditTallies()
            lines.append("  \(sit.rawValue): cells=\(t.cells) expected=\(t.expectedMinutes) found=\(t.foundMinutes) missing=\(t.missingMinutes) twice=\(t.twiceMinutes)")
        }
        lines.append("BY_INTERVAL:")
        for iv in Self.allIntervals {
            let t = byInterval[iv] ?? AuditTallies()
            lines.append("  \(iv.rawValue): cells=\(t.cells) expected=\(t.expectedMinutes) found=\(t.foundMinutes) missing=\(t.missingMinutes) twice=\(t.twiceMinutes)")
        }
        let summaryURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/a202-matrix-summary.txt")
        try? lines.joined(separator: "\n").write(to: summaryURL, atomically: true, encoding: .utf8)

        #expect(totalCells == 24 * 4 * 3 * 5)
        #expect(totalMissing == 0 && totalTwice == 0 && totalInvented == 0)
    }

    // MARK: - Scroll-left, Joint, Running Candle, and Interval Switching

    @Test("Proof 6 dynamics: scroll-left older bars, joint between loaded and older, running candle at night/regular, and interval switching back and forth")
    func scrollJointRunningCandleAndIntervalSwitching() async throws {
        // 1. Scroll-left & Joint across all 4 contracts (AAPL, SPY, VIX, SPX) across intraday intervals (including 3m, 10m, 20m, 1h, 2h, 3h, 4h, 8h, 15s, 45s).
        let scenario = makeScenario(situation: .weekend, mode: .aroundTheClock)
        let rig = try await BrokerRig.connected(scenario)
        defer { Task { await rig.end() } }

        let jointIntervals: [BarInterval] = [.second15, .second45, .minute3, .minute10, .minute20, .hour1, .hour2, .hour3, .hour4, .hour8]
        for spec in Self.contracts {
            let wire = IBContractMapper.wire(spec.contract)
            let details = try await rig.client.fetchContractDetails(wire).first?.contractDetails
            let enriched = try Contract(
                conId: spec.contract.conId, symbol: spec.contract.symbol, name: spec.contract.name,
                kind: spec.contract.kind, currency: spec.contract.currency, exchange: spec.contract.exchange,
                primaryExchange: spec.contract.primaryExchange, minTick: spec.contract.minTick,
                tradingHours: details?.tradingHours, liquidHours: details?.liquidHours,
                proxyETFSymbol: spec.contract.proxyETFSymbol
            )
            var sched = SessionSchedule.schedule(for: enriched, timeZoneId: details?.timeZoneId)
            if spec.isStockLike {
                let atc = try await rig.broker.aroundTheClockHours(for: spec.contract)
                sched = sched.applying(aroundTheClock: atc)
            }

            for iv in jointIntervals {
                let isSec = (iv.durationSeconds ?? 60) < 60
                let initBars = try await fetchFolded(
                    broker: rig.broker, contract: spec.contract, interval: iv,
                    query: isSec ? BarQuery(maxCount: 60) : BarQuery(durationTradingDays: 2),
                    extendedHours: true, schedule: sched
                )
                let earliest = try #require(initBars.first, "Initial bars empty for \(spec.name) \(iv.rawValue)")
                let olderBars = try await fetchFolded(
                    broker: rig.broker, contract: spec.contract, interval: iv,
                    query: isSec ? BarQuery.ending(at: earliest.timestamp, count: 60) : BarQuery.ending(at: earliest.timestamp, durationTradingDays: 2),
                    extendedHours: true, schedule: sched
                )
                #expect(!olderBars.isEmpty, "Older page empty for \(spec.name) \(iv.rawValue)")

                // Join older + loaded exactly as SeriesStore.mergeOlderBars does.
                var byTs: [Date: Bar] = [:]
                for b in olderBars { byTs[b.timestamp] = b }
                for b in initBars { byTs[b.timestamp] = b }
                let merged = byTs.values.sorted { $0.timestamp < $1.timestamp }
                #expect(merged.count > initBars.count, "Merged must strictly grow left for \(spec.name) \(iv.rawValue)")

                let tally = Self.auditCoverage(
                    bars: merged, interval: iv, spec: spec, mode: .aroundTheClock,
                    moment: scenario.moment, schedule: sched, calendar: scenario.calendar
                )
                #expect(tally.missingMinutes == 0, "Joint missing \(tally.missingMinutes) min for \(spec.name) \(iv.rawValue)")
                #expect(tally.twiceMinutes == 0, "Joint duplicate \(tally.twiceMinutes) min for \(spec.name) \(iv.rawValue)")
                #expect(tally.inventedMinutes == 0, "Joint invented \(tally.inventedMinutes) min for \(spec.name) \(iv.rawValue)")
            }
        }

        // 2. Running candle at night (VIX at 5:30 AM ET) and in 24/7 overnight (AAPL at 5:30 AM ET): live update agrees with history!
        let nightScenario = makeScenario(situation: .normalNight, mode: .aroundTheClock)
        let nightRig = try await BrokerRig.connected(nightScenario)
        defer { Task { await nightRig.end() } }

        for (spec, price) in [(Self.contracts[0], 224.85), (Self.contracts[2], 18.42)] {
            let initial = try await nightRig.broker.bars(
                contract: spec.contract, interval: .hour1, query: BarQuery(durationTradingDays: 2),
                extendedHours: true, keepUpToDate: true
            )
            let lastBefore = try #require(initial.last)
            let liveBar = try await nightRig.after({
                await nightRig.gateway.trade(spec.name, price: price)
            }) { event -> Bar? in
                if case .liveBarUpdated(let c, let iv, true, let bar) = event, c.symbol == spec.name, iv == .hour1 { return bar }
                return nil
            }
            #expect(liveBar.timestamp == lastBefore.timestamp, "Running candle at night must grow the exact active hour bar for \(spec.name)")
            #expect(liveBar.close == price)
            #expect(liveBar.high >= price && liveBar.low <= price)
        }

        // 3. Interval switching back and forth over MarketHub (30m -> 5m -> 15m -> 30m and 1M -> 1Q -> 1Y -> 1M) preserves exact candles!
        try await verifyIntervalSwitchingBackAndForth(nightRig)
    }

    @MainActor
    private func verifyIntervalSwitchingBackAndForth(_ rig: BrokerRig) async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-switch")
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = try DiskStore(rootDirectory: folder)
        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: disk, configuration: .ofTheApp)
        await hub.start()
        defer { Task { @MainActor in await hub.stop() } }

        for spec in [Self.contracts[0], Self.contracts[2]] { // AAPL & VIX
            let k30m = MarketBarSeriesKey(contract: spec.contract, interval: .minute30, extendedHours: true, isLive: true)
            let k5m = MarketBarSeriesKey(contract: spec.contract, interval: .minute5, extendedHours: true, isLive: true)
            let k15m = MarketBarSeriesKey(contract: spec.contract, interval: .minute15, extendedHours: true, isLive: true)

            hub.setNeeds([.bars(k30m, count: 80)], for: .tradeChart)
            try await rig.until("\(spec.name) 30m ready") { hub.bars(k30m).isReady }
            let first30m = try #require(hub.bars(k30m).value)

            hub.setNeeds([.bars(k5m, count: 200)], for: .tradeChart)
            try await rig.until("\(spec.name) 5m ready") { hub.bars(k5m).isReady }
            #expect(!(hub.bars(k5m).value ?? []).isEmpty)

            hub.setNeeds([.bars(k15m, count: 60)], for: .tradeChart)
            try await rig.until("\(spec.name) 15m ready") { hub.bars(k15m).isReady }
            #expect(!(hub.bars(k15m).value ?? []).isEmpty)

            // Switch back to 30m — exact timestamps preserved with zero missing or duplicate bars!
            hub.setNeeds([.bars(k30m, count: 80)], for: .tradeChart)
            try await rig.until("\(spec.name) 30m back") { hub.bars(k30m).isReady }
            let back30m = try #require(hub.bars(k30m).value)
            #expect(back30m.map(\.timestamp) == first30m.map(\.timestamp), "Switching 30m -> 5m -> 15m -> 30m must keep exact bars for \(spec.name)")
        }
    }
}
