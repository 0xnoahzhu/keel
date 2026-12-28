import Foundation
import Testing
@testable import KeelDomain

/// Bars that IB does not have, the clock of short bars, and the close of a half day (findings T6, T16 and T19 of `docs/dev/reviews/WALK-1.md`).
@Suite("Bars of a length that IB does not have")
struct BarFoldingTests {
    private func moment(_ year: Int, _ month: Int, _ day: Int, minute: Int = 0, second: Int = 0) -> Date {
        EasternWallTime(calendarDate: TradeDate(year: year, month: month, day: day), minuteOfDay: minute, second: second).toDate()
    }

    private func bar(_ date: Date, _ close: Double, _ interval: BarInterval, session: String? = "regular") -> Bar {
        Bar(timestamp: date, open: close - 1, high: close + 2, low: close - 3, close: close, volume: 10, interval: interval, session: session)
    }

    @Test("T6: 45 seconds are three bars of 15 seconds, begin with the clock and never span two sessions")
    func fortyFiveSeconds() {
        let parts = (0..<7).map { bar(moment(2026, 12, 4, minute: 570, second: $0 * 15), Double($0), .second15) }
            + [bar(moment(2026, 12, 4, minute: 571, second: 45), 7, .second15, session: "after")]
        let folded = BarFolding.fold(parts, into: .second45)
        #expect(folded.map(\.volume) == [30, 30, 10, 10])
        #expect(folded.map(\.close) == [2, 5, 6, 7])
        #expect(folded[0].open == -1 && folded[0].high == 4 && folded[0].low == -3)
        #expect(folded.allSatisfy { $0.interval == .second45 })
        #expect(folded.map(\.timestamp) == [parts[0], parts[3], parts[6], parts[7]].map(\.timestamp))
    }

    @Test("T6: quarters and years follow the calendar")
    func quartersAndYears() {
        let months = (0..<14).map { bar(moment(2025 + ($0 + 10) / 12, ($0 + 10) % 12 + 1, 1), Double($0), .month1, session: nil) }
        #expect(BarFolding.fold(months, into: .quarter1).map(\.volume) == [20, 30, 30, 30, 30])
        #expect(BarFolding.fold(months, into: .year1).map(\.volume) == [20, 120])
    }

    @Test("T6: what IB has stays as it is")
    func ownSizesStay() {
        let bars = [bar(moment(2026, 12, 4, minute: 570), 1, .minute2), bar(moment(2026, 12, 4, minute: 572), 2, .minute2)]
        #expect(BarFolding.fold(bars, into: .minute2) == bars)
        #expect(BarInterval.allCases.filter { $0.composition != nil } == [.second45, .hour1, .hour2, .hour3, .hour4, .hour8, .quarter1, .year1])
    }

    @Test("T19: the clock of a bar shorter than a minute tells the seconds, that of a longer one does not")
    func clockWithSeconds() {
        let wall = EasternWallTime(calendarDate: TradeDate(year: 2026, month: 12, day: 4), minuteOfDay: 832, second: 45)
        #expect(ChartGeometry.clockLabel(wall, interval: .second1).contains("1:52:45"))
        #expect(!ChartGeometry.clockLabel(wall, interval: .minute1).contains("45"))
    }

    @Test("T16: the last close is the one of the half day after a half day, and of the day before in the morning")
    func lastClose() {
        let schedule = SessionSchedule.usEquities
        func last(_ day: Int, _ month: Int, _ minute: Int) -> Int {
            schedule.lastRegularCloseMinute(before: EasternWallTime(calendarDate: TradeDate(year: 2026, month: month, day: day), minuteOfDay: minute))
        }
        #expect(last(27, 11, 800) == 780)
        #expect(last(28, 11, 600) == 780)
        #expect(last(30, 11, 500) == 780)
        #expect(last(30, 11, 960) == 960)
        #expect(last(27, 11, 700) == 960)
    }
}
