import Foundation
import Testing
@testable import KeelDomain

/// `A74`, `IN-1` and `IN-X3`: the date of a candle comes from its time, whatever day the broker counted its number from.
@Suite("KeelDomain A74 — The Dates of Candles", .serialized)
struct DatesOfCandlesTests {
    private static let hours = SessionSchedule.usEquities

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> TradeDate { TradeDate(year: year, month: month, day: day) }

    /// A bar as `IBBroker` makes it: its number counts the days from the trade date of the moment of the answer.
    private static func bar(at moment: Date, answeredAt now: Date, interval: BarInterval, price: Double = 100) -> Bar {
        let own = interval.isIntraday ? hours.tradeDate(at: moment) : EasternWallTime(date: moment).calendarDate
        return Bar(
            timestamp: moment, open: price, high: price + 1, low: price - 1, close: price, volume: 1_000, interval: interval,
            session: interval.isIntraday ? hours.session(at: moment).rawValue : SessionKind.regular.rawValue,
            tradeDayOffset: own.calendarDays(from: hours.tradeDate(at: now))
        )
    }

    private static func frame(_ bars: [Bar], labels: [Int: String] = [:]) -> ChartFrame {
        ChartGeometry.frame(
            bars: bars, box: ChartBox(x: 0, y: 0, width: 1_400, height: 400),
            options: ChartFrameOptions(axisWidth: 60, interval: bars.first?.interval, customDayLabels: labels)
        )
    }

    private static func words(_ frame: ChartFrame) -> Set<String> { Set(frame.xTicks.map(\.label)) }

    /// Runs `body` with the Mac in Pacific time, where the owner's stands.
    private static func inPacificTime(_ body: () throws -> Void) rethrows {
        let before = NSTimeZone.default
        if let pacific = TimeZone(identifier: "America/Los_Angeles") { NSTimeZone.default = pacific }
        defer { NSTimeZone.default = before }
        try body()
    }

    @Test("Candles of Dec 22 and 23 from the Gateway are labelled with their dates, not with days counted from the sample day")
    func intradayLabels() throws {
        Self.inPacificTime {
            let now = Self.day(2026, 12, 23).easternDate(hour: 11, minute: 0)
            let start = Self.day(2026, 12, 21).easternDate(hour: 10, minute: 0)
            let bars = stride(from: start, to: now, by: 1_800).compactMap { moment -> Bar? in
                guard Self.hours.session(at: moment) == .regular else { return nil }
                return Self.bar(at: moment, answeredAt: now, interval: .minute30)
            }
            let words = Self.words(Self.frame(bars))
            #expect(words.isSuperset(of: ["Dec 22", "Dec 23"]), "\(words.sorted())")
            #expect(words.isDisjoint(with: ["Dec 2", "Dec 3", "Dec 4"]), "\(words.sorted())")
        }
    }

    @Test("Candles that arrived on both sides of 8 PM New York time stand on two dates with a line between them")
    func overTheRoll() {
        Self.inPacificTime {
            let roll = Self.day(2026, 12, 22).easternDate(hour: 20, minute: 0)
            // A chart that stays open: each candle arrived in its own minute, so each says that it is of today.
            let bars = (-24..<24).map { index -> Bar in
                let moment = roll.addingTimeInterval(Double(index) * 300)
                return Self.bar(at: moment, answeredAt: moment, interval: .minute5)
            }
            #expect(Set(bars.map(\.tradeDayOffset)) == [0])
            let frame = Self.frame(bars)
            #expect(frame.separators.count == 1)
            #expect(Self.words(frame).contains("Dec 23"))
        }
    }

    @Test("The change of the year and both changes of the clock keep the dates")
    func yearAndClock() {
        Self.inPacificTime {
            // Friday, January 1 is a holiday: the evening of December 31 belongs to Monday, January 4. The date of
            // the year before says its year (`PLAN.md` A102, point 1).
            for (from, to, expected) in [
                (Self.day(2026, 12, 30), Self.day(2027, 1, 4), ["Dec 30, 2026", "Dec 31", "Jan 4"]),
                (Self.day(2027, 3, 11), Self.day(2027, 3, 16), ["Mar 12", "Mar 15", "Mar 16"]),
                (Self.day(2027, 11, 4), Self.day(2027, 11, 9), ["Nov 5", "Nov 8", "Nov 9"]),
            ] {
                let now = to.easternDate(hour: 15, minute: 0)
                let bars = stride(from: from.easternDate(hour: 10, minute: 0), to: now, by: 3_600).compactMap { moment -> Bar? in
                    Self.hours.session(at: moment) == .closed ? nil : Self.bar(at: moment, answeredAt: now, interval: .hour1)
                }
                let words = Self.words(Self.frame(bars))
                #expect(words.isSuperset(of: expected), "\(expected): \(words.sorted())")
            }
        }
    }

    @Test("A moment finds the daily, weekly and monthly candle of its own date")
    func daysFoundByTime() throws {
        try Self.inPacificTime {
            let now = Self.day(2026, 12, 23).easternDate(hour: 21, minute: 0)
            var days: [TradeDate] = []
            var next = Self.day(2026, 11, 2)
            while next <= Self.day(2026, 12, 23) {
                days.append(next)
                next = Self.hours.nextTradingDay(after: next)
            }
            let daily = days.map { Self.bar(at: $0.easternDate(minuteOfDay: 570), answeredAt: now, interval: .day1) }
            let found = try #require(ChartGeometry.indexAtTime(bars: daily, at: Self.day(2026, 12, 22).easternDate(hour: 11, minute: 0)))
            #expect(days[found] == Self.day(2026, 12, 22))
            // After 8 PM the trade date is the next one.
            let evening = try #require(ChartGeometry.indexAtTime(bars: daily, at: Self.day(2026, 12, 21).easternDate(hour: 20, minute: 30)))
            #expect(days[evening] == Self.day(2026, 12, 22))

            let mondays = days.filter { $0.weekday == .monday }
            let weekly = mondays.map { Self.bar(at: $0.easternDate(minuteOfDay: 570), answeredAt: now, interval: .week1) }
            let week = try #require(ChartGeometry.indexAtTime(bars: weekly, at: Self.day(2026, 12, 16).easternDate(hour: 11, minute: 0)))
            #expect(mondays[week] == Self.day(2026, 12, 14))

            let firsts = [Self.day(2026, 10, 1), Self.day(2026, 11, 2), Self.day(2026, 12, 1)]
            let monthly = firsts.map { Self.bar(at: $0.easternDate(minuteOfDay: 570), answeredAt: now, interval: .month1) }
            #expect(ChartGeometry.indexAtTime(bars: monthly, at: Self.day(2026, 11, 20).easternDate(hour: 11, minute: 0)) == 1)
        }
    }

    @Test("Names of days that a chart brings along stand under the candles of their date, whenever the candles arrived")
    func namedDays() {
        let roll = Self.day(2026, 12, 22).easternDate(hour: 20, minute: 0)
        let bars = (-24..<24).map { index -> Bar in
            let moment = roll.addingTimeInterval(Double(index) * 300)
            return Self.bar(at: moment, answeredAt: moment, interval: .minute5)
        }
        let names = Dictionary(bars.map { bar in
            (ChartGeometry.dayLabelKey(of: bar), "Day \(BarStatistics.barTradeDate(of: bar, schedule: Self.hours).day)")
        }) { first, _ in first }
        #expect(Set(names.values) == ["Day 22", "Day 23"])
        #expect(Self.words(Self.frame(bars, labels: names)).contains("Day 23"))
    }

    // MARK: - Beta

    @Test("Beta pairs the days by their dates, also when the two series were asked for on both sides of 8 PM")
    func betaPairsDates() throws {
        var day = Self.day(2026, 11, 2)
        var spy: [Bar] = []
        var stock: [Bar] = []
        let afternoon = Self.day(2026, 12, 22).easternDate(hour: 15, minute: 0)
        let evening = Self.day(2026, 12, 22).easternDate(hour: 20, minute: 30)
        for index in 0..<35 {
            let close = 500 + 9 * sin(Double(index) * 1.7) + Double(index)
            spy.append(Self.bar(at: day.easternDate(minuteOfDay: 570), answeredAt: afternoon, interval: .day1, price: close))
            stock.append(Self.bar(at: day.easternDate(minuteOfDay: 570), answeredAt: evening, interval: .day1, price: close))
            day = Self.hours.nextTradingDay(after: day)
        }
        let beta = try #require(PortfolioCalculator.beta(assetBars: stock, benchmarkBars: spy))
        #expect(abs(beta - 1) < 1e-9, "\(beta)")
    }
}
