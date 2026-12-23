import Foundation
import Testing
@testable import KeelDomain

/// New York time and the numbers of a chart are computed with plain arithmetic, because a chart asks for them thousands of times.
/// Foundation, which takes a hundred times as long, says whether they are right.
@Suite("New York time and chart numbers by plain arithmetic")
struct EasternTimeTests {
    /// The same numbers in every run.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64 = 20_261_223
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let changes: [Date] = {
        var found: [Date] = []
        var moment = Date(timeIntervalSince1970: 0)
        while let next = TradeDate.easternTimeZone.nextDaylightSavingTimeTransition(after: moment), next.timeIntervalSince1970 < 3_250_000_000 {
            found.append(next)
            moment = next
        }
        return found
    }()

    @Test("Any moment between 1960 and 2080 has the date and the time that Foundation gives")
    func anyMoment() {
        var dice = Dice()
        for _ in 0..<20_000 {
            let date = Date(timeIntervalSince1970: Double.random(in: -315_000_000..<3_470_000_000, using: &dice))
            #expect(EasternWallTime(date: date) == EasternWallTime(byCalendar: date), "\(date.timeIntervalSince1970)")
        }
    }

    @Test("Around every change of the clocks both agree, to the second")
    func aroundTheChanges() {
        #expect(Self.changes.count > 150)
        for change in Self.changes {
            for step in [-7_200, -3_601, -3_600, -1, 0, 1, 1_800, 3_599, 3_600, 7_200, 86_400] as [Double] {
                for part in [0, 0.5, 0.999] {
                    let date = change.addingTimeInterval(step + part)
                    #expect(EasternWallTime(date: date) == EasternWallTime(byCalendar: date), "\(date.timeIntervalSince1970)")
                }
            }
        }
    }

    @Test("A time on the clock in New York is the moment that Foundation gives, also in the hour that is missing or there twice")
    func fromTheClock() {
        var dice = Dice()
        for change in Self.changes {
            let day = EasternWallTime(byCalendar: change).calendarDate
            for offset in -2...2 {
                for minute in stride(from: 0, to: 1_440, by: 45) {
                    let wall = EasternWallTime(calendarDate: day.addingCalendarDays(offset), minuteOfDay: minute, second: 7)
                    #expect(wall.toDate() == wall.toDateByCalendar(), "\(wall.calendarDate) \(minute)")
                }
            }
        }
        for _ in 0..<5_000 {
            let wall = EasternWallTime(calendarDate: TradeDate(year: 1965 + Int.random(in: 0..<120, using: &dice), month: 1, day: Int.random(in: 1...365, using: &dice)),
                                       minuteOfDay: Int.random(in: 0..<1_440, using: &dice), second: Int.random(in: 0..<60, using: &dice))
            #expect(wall.toDate() == wall.toDateByCalendar(), "\(wall.calendarDate) \(wall.minuteOfDay)")
        }
    }

    @Test("The numbers of a path are written as a format would write them")
    func numbersOfAPath() {
        func byFormat(_ value: Double) -> String {
            let r = ChartGeometry.round1(value)
            return r.rounded() == r && abs(r) < 1e12 ? String(Int(r)) : String(format: "%.1f", r)
        }
        var dice = Dice()
        for _ in 0..<50_000 {
            let value = Double.random(in: -3_000..<3_000, using: &dice)
            #expect(ChartGeometry.svgNumber(value) == byFormat(value), "\(value)")
        }
        for value in [0, -0.0, 0.04, -0.04, 0.05, -0.05, 0.1, -0.1, 0.95, -0.95, 0.949999, 9.95, 99.95, -1, 1e9 + 0.3, -1e9 - 0.3, 1e13 + 0.5, .nan, .infinity] {
            #expect(ChartGeometry.svgNumber(value) == byFormat(value), "\(value)")
        }
    }
}
