import Foundation
import Testing
@testable import KeelDomain

/// A214: the shading of a chart changes where the session changes, also inside a candle, by the share of time that has gone by there.
/// The starts and the cuts below are written by hand. A place is counted in candles: 3.625 lies five eighths into the fourth one.
@Suite("A214: the shading is cut where the session changes")
struct SessionBandCutsA214Tests {
    struct Shade: CustomStringConvertible {
        let session: SessionKind
        let from: Double
        let to: Double
        init(_ session: SessionKind, _ from: Double, _ to: Double) { (self.session, self.from, self.to) = (session, from, to) }
        var description: String { "\(session.rawValue) \(from)-\(to)" }
    }

    struct Case: CustomTestStringConvertible, Sendable {
        let name: String
        let interval: BarInterval
        /// Trade day and wall time of each start; `-1` is the evening before.
        let starts: [(TradeDate, Double)]
        let shades: [Shade]
        var schedule = SessionSchedule.usEquities
        var extended = true
        var testDescription: String { name }
    }

    private static func bars(_ item: Case) -> [Bar] {
        item.starts.enumerated().map { index, start in
            let moment = start.0.easternDate(minuteOfDay: Int(start.1 * 60)), price = 180 + Double(index % 7)
            return Bar(
                timestamp: moment, open: price, high: price + 1, low: price - 1, close: price + 0.5, volume: 1_000,
                interval: item.interval, session: item.schedule.session(at: moment).rawValue
            )
        }
    }

    private static func frame(_ bars: [Bar], _ item: Case, part: ChartPart? = nil, width: Double = 1_200) -> ChartFrame {
        var options = ChartFrameOptions(gapRight: 3, interval: item.interval, schedule: item.schedule)
        options.part = part
        options.extendedHours = item.extended
        options.namesTimesToCome = true
        return ChartGeometry.frame(bars: bars, box: ChartBox(width: width, height: 400), options: options)
    }

    private static func shades(_ frame: ChartFrame) -> [Shade] {
        let zero = frame.x(forBarAt: frame.fromIndex) - frame.step / 2 - Double(frame.fromIndex) * frame.step
        return frame.bands.map { Shade($0.session, ($0.x - zero) / frame.step, ($0.x + $0.width - zero) / frame.step) }
    }

    private static func expect(_ found: [Shade], _ wanted: [Shade], step: Double, _ name: String) {
        #expect(found.map(\.session) == wanted.map(\.session), "\(name): \(found)")
        // Edges are rounded to a tenth of a point.
        let slack = 0.21 / step
        for (one, other) in zip(found, wanted) {
            #expect(abs(one.from - other.from) <= slack && abs(one.to - other.to) <= slack, "\(name): \(one), not \(other)")
        }
    }

    private static let tuesday = TradeDate(year: 2026, month: 12, day: 8)
    private static let monday = tuesday.addingCalendarDays(-1)

    static let cases: [Case] = {
        let summer = TradeDate(year: 2026, month: 7, day: 14), summerEve = summer.addingCalendarDays(-1)
        let half = TradeDate(year: 2026, month: 11, day: 27)
        let friday = TradeDate(year: 2027, month: 3, day: 12), sunday = friday.addingCalendarDays(2), changed = friday.addingCalendarDays(3)
        let weekend = TradeDate(year: 2026, month: 12, day: 20), after = weekend.addingCalendarDays(1)
        return [
            Case(name: "1h", interval: .hour1, starts: (20..<24).map { (monday, Double($0)) } + (0..<20).map { (tuesday, Double($0)) },
                 shades: [Shade(.early, 0, 1), Shade(.overnight, 1, 8), Shade(.pre, 8, 13.5), Shade(.after, 20, 24)]),
            Case(name: "2h", interval: .hour2,
                 starts: [20, 21, 23].map { (monday, $0) } + [1, 3, 5, 7, 9, 11, 13, 15, 17, 19].map { (tuesday, $0) },
                 shades: [Shade(.early, 0, 1), Shade(.overnight, 1, 4.5), Shade(.pre, 4.5, 7.25), Shade(.after, 10.5, 13)]),
            Case(name: "3h", interval: .hour3, starts: [20, 22].map { (monday, $0) } + [1, 4, 7, 10, 13, 16, 19].map { (tuesday, $0) },
                 shades: [Shade(.early, 0, 0.5), Shade(.overnight, 0.5, 3), Shade(.pre, 3, 4 + 2.5 / 3), Shade(.after, 7, 9)]),
            Case(name: "4h", interval: .hour4, starts: [20, 23].map { (monday, $0) } + [3, 7, 11, 15, 19].map { (tuesday, $0) },
                 shades: [Shade(.early, 0, 1 / 3.0), Shade(.overnight, 1 / 3.0, 2.25), Shade(.pre, 2.25, 3.625), Shade(.after, 5.25, 7)]),
            Case(name: "8h, two cuts in one candle", interval: .hour8, starts: [(monday, 20)] + [3, 11, 19].map { (tuesday, $0) },
                 shades: [Shade(.early, 0, 1 / 7.0), Shade(.overnight, 1 / 7.0, 1.125), Shade(.pre, 1.125, 1.8125), Shade(.after, 2.625, 4)]),
            Case(name: "4h in summer", interval: .hour4, starts: [(summerEve, 20)] + [0, 4, 8, 12, 16].map { (summer, $0) },
                 shades: [Shade(.early, 0, 0.25), Shade(.overnight, 0.25, 2), Shade(.pre, 2, 3.375), Shade(.after, 5, 6)]),
            Case(name: "4h on a half day", interval: .hour4, starts: [3, 7, 11, 15].map { (half, $0) },
                 shades: [Shade(.overnight, 0, 0.25), Shade(.pre, 0.25, 1.625), Shade(.after, 2.5, 4)]),
            Case(name: "2h on a half day", interval: .hour2, starts: [9, 11, 13, 15].map { (half, $0) },
                 shades: [Shade(.pre, 0, 0.25), Shade(.after, 2, 4)]),
            Case(name: "4h over the change to summer time", interval: .hour4,
                 starts: [3, 7, 11, 15, 19].map { (friday, $0) } + [(sunday, 21)] + [0, 4, 8, 12, 16].map { (changed, $0) },
                 shades: [Shade(.overnight, 0, 0.25), Shade(.pre, 0.25, 1.625), Shade(.after, 3.25, 5),
                          Shade(.overnight, 5, 7), Shade(.pre, 7, 8.375), Shade(.after, 10, 11)]),
            Case(name: "4h, a weekend ends at 9 PM", interval: .hour4, starts: [15, 19, 23].map { (weekend, $0) } + [3, 7].map { (after, $0) },
                 shades: [Shade(.weekend, 0, 1.5), Shade(.overnight, 1.5, 3.25), Shade(.pre, 3.25, 4.625)]),
            Case(name: "4h, regular hours only", interval: .hour4, starts: [9.5, 11, 15].map { (tuesday, $0) }, shades: [], extended: false),
            Case(name: "1h, regular hours only", interval: .hour1, starts: [9.5, 10, 11, 12, 13, 14, 15].map { (tuesday, $0) }, shades: [], extended: false),
            Case(name: "1h of an option with its own hours", interval: .hour1, starts: [7.5, 8, 9, 9.5, 10, 11, 12, 13, 14, 15, 16].map { (tuesday, $0) },
                 shades: [Shade(.pre, 0, 3), Shade(.after, 10, 11)], schedule: SessionSchedule(profile: .extendedOptions, hasEarlySession: false)),
            Case(name: "4h of an option in regular hours", interval: .hour4, starts: [9.5, 11, 15].map { (tuesday, $0) }, shades: [],
                 schedule: .usOptions, extended: false),
        ]
    }()

    @Test("Each session is shaded from the minute it begins to the minute it ends", arguments: cases)
    func cuts(item: Case) {
        let frame = Self.frame(Self.bars(item), item)
        Self.expect(Self.shades(frame), item.shades, step: frame.step, item.name)
    }

    @Test("The running candle is cut by its whole planned length: nothing moves while it runs, nor when the next one comes")
    func running() throws {
        let item = try #require(Self.cases.first { $0.name == "4h" })
        let all = Self.bars(item)
        // The candle from 7:00 AM to 11:00 AM is the newest one.
        var running = Array(all.prefix(4))
        let shades = [Shade(.early, 0, 1 / 3.0), Shade(.overnight, 1 / 3.0, 2.25), Shade(.pre, 2.25, 3.625)]
        let first = Self.frame(running, item)
        Self.expect(Self.shades(first), shades, step: first.step, "just begun")
        running[3] = Bar(timestamp: running[3].timestamp, open: 1, high: 300, low: 1, close: 250, volume: 9, interval: .hour4, session: "pre")
        let later = Self.frame(running, item)
        #expect(later.bands == first.bands)
        let next = Self.frame(Array(all.prefix(5)), item)
        Self.expect(Self.shades(next), shades, step: next.step, "the next one is there")
    }

    @Test("At the edge of the plot a cut candle is shaded as far as it is in sight, and never beyond", arguments: [1, 3, 5])
    func edges(first: Int) throws {
        let item = try #require(Self.cases.first { $0.name == "4h" }), all = Self.bars(item)
        for share in [0.1, 0.25, 0.3, 0.5, 0.625, 0.7, 0.9] {
            let left = Double(first) + share, asked = ChartPart(left: left, count: 1.5)
            let frame = Self.frame(all, item, part: asked), part = frame.part
            let wanted = item.shades.compactMap { shade -> Shade? in
                let from = max(shade.from, part.left), to = min(shade.to, part.right)
                return to - from > 0.001 ? Shade(shade.session, from, to) : nil
            }
            Self.expect(Self.shades(frame), wanted, step: frame.step, "from \(left)")
            #expect(frame.bands.allSatisfy { $0.width > 0 && $0.x >= frame.plot.minX && $0.x + $0.width <= frame.plot.maxX + 0.05 })
        }
    }

    @Test("Up to 30 minutes every candle lies in one session, and its shading ends with it as before", arguments: [
        BarInterval.minute1, .minute2, .minute5, .minute15, .minute30,
    ])
    func shortOnes(interval: BarInterval) {
        let seconds = interval.durationSeconds ?? 60, begin = Self.monday.easternDate(minuteOfDay: 1_200), end = Self.tuesday.easternDate(minuteOfDay: 1_200)
        let bars = stride(from: begin, to: end, by: Double(seconds)).map { moment in
            Bar(timestamp: moment, open: 10, high: 11, low: 9, close: 10, volume: 1, interval: interval, session: SessionSchedule.usEquities.session(at: moment).rawValue)
        }
        let item = Case(name: interval.rawValue, interval: interval, starts: [], shades: [])
        let frame = Self.frame(bars, item, part: ChartPart(left: 0, count: Double(bars.count) + 3), width: 3_000)
        let perHour = 3_600 / Double(seconds)
        let wanted = [Shade(.early, 0, perHour), Shade(.overnight, perHour, 8 * perHour), Shade(.pre, 8 * perHour, 13.5 * perHour), Shade(.after, 20 * perHour, 24 * perHour)]
        Self.expect(Self.shades(frame), wanted, step: frame.step, interval.rawValue)
    }
}
