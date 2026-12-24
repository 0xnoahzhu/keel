import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain

/// `PLAN.md` `A119`: the place of a chart, as the state on the disk keeps it.
@Suite("Place of the chart")
struct PlaceOfTheChartTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let subject = ChartViewedPart.Subject(symbol: "NVDA", intervalId: "5m", showsExtendedHours: true, replayedDay: nil)

    private func bars(_ range: Range<Int>) -> [Bar] {
        range.map { Bar(timestamp: start.addingTimeInterval(Double($0) * 300), open: 1, high: 2, low: 1, close: 2, volume: 1, interval: .minute5) }
    }

    @Test("What an older version wrote is read: its first candle and its number of them")
    func olderVersions() throws {
        func read(followsNewest: Bool) throws -> ChartViewedPart {
            let text = """
            {"subject": {"symbol": "NVDA", "intervalId": "5m", "showsExtendedHours": true}, "firstBar": 800030000, "barCount": 60, "followsNewest": \(followsNewest)}
            """
            return try JSONDecoder().decode(ChartViewedPart.self, from: Data(text.utf8))
        }
        #expect(try read(followsNewest: false).part(in: bars(0..<400)) == ChartPart(left: 100, count: 63))
        #expect(try read(followsNewest: false).part(in: bars(-50..<400)) == ChartPart(left: 150, count: 63))
        #expect(try read(followsNewest: true).part(in: bars(0..<400)) == ChartPart(left: 340, count: 63))
    }

    @Test("The place is kept to the fraction, on the disk and among other candles, with the prices set by hand")
    func fractions() throws {
        let part = ChartPart(left: 100.37, count: 62.6, prices: 1...7.5)
        let kept = try JSONDecoder().decode(ChartViewedPart.self, from: JSONEncoder().encode(ChartViewedPart(subject: subject, part: part, of: bars(0..<400))))
        #expect(!kept.followsNewest && kept.pricesAreSet)
        let again = try #require(kept.part(in: bars(-80..<403)))
        #expect(abs(again.left - 180.37) < 1e-9 && again.count == 62.6 && again.prices == 1...7.5)

        // With the newest candle in sight it goes along, room behind it and all.
        let newest = ChartViewedPart(subject: subject, part: ChartPart(left: 370.2, count: 40), of: bars(0..<400))
        #expect(newest.followsNewest)
        #expect(abs(try #require(newest.part(in: bars(0..<402))).left - 372.2) < 1e-9)
    }
}
