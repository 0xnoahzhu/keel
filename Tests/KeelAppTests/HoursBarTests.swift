import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// The labels under the bar of trading hours (A51).
@Suite("KeelApp A51: the bar of trading hours")
@MainActor
struct HoursBarTests {
    private static let schedule = SessionSchedule.usEquities.applying(
        weekendTrading: WeekendTrading(firstFriday: .canonicalMockToday, sundayEarlyStartMinute: 1_080)
    )

    private func bar(_ day: Int, _ localizer: Localizer) -> TicketCoverageBar {
        let date = TradeDate(year: 2026, month: 12, day: day)
        return TradingPhrases(localizer: localizer, today: date)
            .coverageBar(Self.schedule.coverage(for: .always, tif: .gtc, tradeDate: date, now: date.easternDate(minuteOfDay: 832)))
    }

    private func labels(_ day: Int, width: CGFloat, size: CGFloat = 9.5, _ localizer: Localizer = .english) -> [OrderCoverageBarRenderer.PlacedTick] {
        let bar = bar(day, localizer)
        return OrderCoverageBarRenderer.placedTicks(
            bar.ticks, over: bar.segments.map(\.kind), width: width, font: KeelTypography.systemFont(ofSize: size, weight: .regular, tabularDigits: true)
        )
    }

    @Test("No two labels touch, at any width and size of text, in both languages; both ends of the bar keep theirs")
    func labelsNeverTouch() throws {
        for localizer in [Localizer.english, Localizer(language: .simplifiedChinese)] {
            for day in [4, 7, 8] {
                let all = bar(day, localizer).ticks.map(\.label)
                for size in [9.5, 12, 15] as [CGFloat] {
                    for width in stride(from: 150 as CGFloat, through: 700, by: 25) {
                        let placed = labels(day, width: width, size: size, localizer)
                        for (left, right) in zip(placed, placed.dropFirst()) {
                            #expect(left.x + left.width + 4 <= right.x, "\(left.label) and \(right.label) at \(width)")
                        }
                        #expect(placed.first?.label == all.first && placed.last?.label == all.last)
                        #expect(try #require(placed.first).x >= 0)
                        #expect(try #require(placed.last).x + (try #require(placed.last)).width <= width + 0.01)
                    }
                }
            }
        }
    }

    @Test("A Friday ends with Sun 9 PM and a Monday begins with Fri 8 PM; the regular session keeps its labels longest")
    func labelsOfTheWeekend() {
        #expect(labels(4, width: 700).map(\.label) == ["8 PM", "4 AM", "9:30", "4 PM", "8 PM", "Sun 9 PM"])
        #expect(labels(7, width: 700).map(\.label) == ["Fri 8 PM", "9 PM", "4 AM", "9:30", "4 PM", "8 PM"])
        let narrow = labels(4, width: 180).map(\.label)
        #expect(narrow.contains("9:30") && !narrow.contains("9 PM"))
    }
}
