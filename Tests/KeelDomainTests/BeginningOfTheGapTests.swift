import Foundation
import Testing
@testable import KeelDomain

/// The minute in which an outage begins (`PLAN.md` A99, `REH-C10`, `REH-X4`): IB gives its candle whole, the alert saw a part of it.
@Suite("A99: an alert missed in the first minute of an outage")
struct BeginningOfTheGapTests {
    private static let day = TradeDate(year: 2026, month: 12, day: 22)
    private static let minute = day.easternDate(hour: 10, minute: 45)
    private static let created = day.easternDate(hour: 9, minute: 0)

    private func rule(
        _ kind: AlertKindId = .risesAbove, _ value: Double = 192, last: Double? = 187, createdAt: Date = created, isArmed: Bool = true,
        sounds: [Date] = []
    ) throws -> AlertRule {
        try AlertRule(
            id: "a", subject: .symbol(try Contract.stock("NVDA")), condition: AlertCondition(kind: kind, parameters: [.value: .number(value)]),
            repeatRule: .everyTime, isArmed: isArmed, createdAt: createdAt, lastEvaluatedValue: last,
            sounds: sounds.map {
                AlertSoundRecord(timestamp: $0, tradeDate: Self.day, minuteOfDayET: 645, value: value, formattedValue: "", occurredDuringOutageGap: false, outageGapLabel: nil)
            }
        )
    }

    /// Candles from 10:43 on: open, high, low, close.
    private func bars(_ rows: [(Double, Double, Double, Double)]) -> [Bar] {
        rows.enumerated().map { index, row in
            Bar(
                timestamp: Self.minute.addingTimeInterval(Double(index - 2) * 60), open: row.0, high: row.1, low: row.2, close: row.3, volume: 100,
                interval: .minute1
            )
        }
    }

    private func scan(
        _ rule: AlertRule, _ rows: [(Double, Double, Double, Double)], from second: Double = 44, lasting: Double = 34, told: [String: Date] = [:]
    ) -> MissedAlertScanResult {
        let lostAt = Self.minute.addingTimeInterval(second)
        return MissedAlertScanner.scanOutageGap(
            rules: [rule.afterOutage(from: lostAt, to: lostAt.addingTimeInterval(lasting))], lostAt: lostAt, restoredAt: lostAt.addingTimeInterval(lasting),
            oneMinuteBarsBySymbol: ["NVDA": bars(rows)], previousCloseBySymbolAndTradeDate: ["NVDA": [Self.day: 180]], toldUntil: told
        )
    }

    private static let calm = (187.0, 187.2, 186.9, 187.0)

    @Test("The price came and went: told once, with the minute, whether the outage ends in that minute or later", arguments: [12.0, 34, 200])
    func cameAndWent(lasting: Double) throws {
        let result = scan(try rule(), [Self.calm, Self.calm, (187, 195.15, 187, 187.1), Self.calm, Self.calm, Self.calm], lasting: lasting)
        #expect(result.crossings.map(\.descriptionClause) == ["NVDA rose above 192.00 at about 10:45 AM"])
    }

    @Test("The whole crossing in the candle after it, when the first one closed high: the first minute is the one that is named")
    func closedHigh() throws {
        let result = scan(try rule(), [Self.calm, Self.calm, (187, 195.15, 187, 195), (195, 195, 187, 187), Self.calm])
        #expect(result.crossings.map(\.minuteOfDayET) == [645])
    }

    @Test("What it sounded for in the same minute before the outage is not told as missed")
    func hasSounded() throws {
        let rows = [Self.calm, Self.calm, (187.0, 195.15, 187.0, 187.1), Self.calm]
        #expect(scan(try rule(sounds: [Self.minute.addingTimeInterval(20)]), rows).crossings.isEmpty)
        #expect(scan(try rule(last: 194), rows).crossings.isEmpty, "It was past its level when the line broke.")
        #expect(scan(try rule(isArmed: false), rows).crossings.isEmpty)
        #expect(scan(try rule(), rows, told: ["a": Self.minute]).crossings.isEmpty, "Another outage of this minute has told it.")
    }

    @Test("An alert that was made in the middle of the minute does not answer for the part before it")
    func madeInTheMinute() throws {
        let rows = [Self.calm, Self.calm, (187.0, 195.15, 187.0, 187.1), Self.calm]
        #expect(scan(try rule(createdAt: Self.minute.addingTimeInterval(30)), rows).crossings.isEmpty)
    }

    @Test("Still past its level at the end: it sounds by itself, is not told as missed, and is counted")
    func soundsNow() throws {
        let result = scan(try rule(), [Self.calm, Self.calm, (187, 195.15, 187, 195), (195, 195.2, 194.8, 195)])
        #expect(result.crossings.isEmpty && result.soundsNow == ["a"])
    }

    @Test("A percent and a fall are found as well, and an old value of an alert without a line is not taken for the price of then")
    func otherKinds() throws {
        let rows = [Self.calm, Self.calm, (187.0, 187.1, 178.0, 187.0), Self.calm]
        #expect(scan(try rule(.fallsBelow, 180), rows).crossings.count == 1)
        // Up 3.9 percent when the line broke; 5 percent is 189.
        #expect(scan(try rule(.upMoreThanPct, 5, last: 3.9), [Self.calm, Self.calm, (187, 190, 187, 187), Self.calm]).crossings.count == 1)
        #expect(scan(try rule(.risesAbove, 150, last: 140), [Self.calm, Self.calm, Self.calm, Self.calm]).crossings.isEmpty)
    }

    @Test("The same for the time while Keel was closed, with and without the value of before")
    func closed() throws {
        let rows = bars([Self.calm, Self.calm, (187, 195.15, 187, 187.1), Self.calm])
        for last in [187.0, nil] {
            let result = MissedAlertScanner.scanClosedGap(
                rules: [try rule(last: last)], closedAt: Self.minute.addingTimeInterval(30), openedAt: Self.minute.addingTimeInterval(100),
                oneMinuteBarsBySymbol: ["NVDA": rows]
            )
            #expect(result.crossings.count == 1)
        }
    }
}
