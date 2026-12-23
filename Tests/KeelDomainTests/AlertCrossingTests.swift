import Foundation
import Testing
@testable import KeelDomain
import KeelTestSupport

/// An alert sounds when its sentence says, and only then (`PLAN.md` A37). The names carry the findings of `CODE-1.md`.
@Suite("KeelDomain A37 — An Alert Sounds When Its Sentence Says, and Only Then")
struct AlertCrossingTests {
    static let thu = TradeDate(year: 2026, month: 12, day: 3)
    static let fri = TradeDate.canonicalMockToday
    static let nvda = try! Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp", primaryExchange: "NASDAQ")

    private func rule(
        _ kind: AlertKindId, _ parameters: AlertParameterValues = [:], id: String = "a", subject: AlertSubject? = nil,
        repeats: AlertRepeatRule = .onlyOnce, hours: AlertHoursChoice = .preMarketToAfterHours, createdAt: Date = Date(timeIntervalSince1970: 0),
        captured: Double? = nil, side: Int? = nil, last: Double? = nil, lastDay: TradeDate? = nil
    ) throws -> AlertRule {
        try AlertRule(
            id: id, subject: subject ?? .symbol(Self.nvda),
            condition: AlertCondition(kind: kind, parameters: parameters, capturedReferencePrice: captured),
            repeatRule: repeats, hours: hours, createdAt: createdAt, lastEvaluatedValue: last, lastCrossSide: side, lastEvaluatedTradeDate: lastDay
        )
    }

    private func quote(
        _ last: Double, high: Double? = nil, low: Double? = nil, close: Double? = 178.39, halted: Bool = false,
        feed: MarketDataFeedKind = .live
    ) -> Quote {
        Quote(symbol: "NVDA", last: last, high: high, low: low, previousClose: close, isHalted: halted, feedKind: feed)
    }

    private func market(
        _ time: Date, _ quote: Quote? = nil, connected: Bool = true, position: Position? = nil, account: AccountFigures? = nil,
        bars: [AlertBarSeriesKey: [Bar]] = [:], closed: Set<String> = []
    ) -> AlertMarketSnapshot {
        AlertMarketSnapshot(
            timestamp: time, isConnected: connected, quotesBySymbol: quote.map { ["NVDA": $0] } ?? [:],
            positionsById: position.map { [$0.id: $0] } ?? [:], account: account, barsBySeries: bars, closedPositionIds: closed
        )
    }

    /// Plays the steps and returns the alerts that sounded in each.
    private func play(_ rules: [AlertRule], _ steps: [AlertMarketSnapshot]) -> (sounds: [[String]], state: AlertEngineState) {
        var state = AlertEngineState(rules: rules)
        let sounds = steps.map { step in
            let result = AlertEvaluator.evaluate(state: state, snapshot: step)
            state = result.state
            return result.deliveries.compactMap(\.alertId)
        }
        return (sounds, state)
    }

    private func account(_ dayPnL: Double) throws -> AccountFigures {
        try AccountFigures(
            accountId: "DU0000000", netLiquidation: 240_000, dayPnL: dayPnL, unrealizedPnL: 0, realizedPnL: 0, excessLiquidity: 100_000,
            buyingPower: 300_000, initialMargin: 140_000, maintenanceMargin: 120_000, cash: -100_000, stockMarketValue: 340_000,
            optionMarketValue: 0, equityWithLoan: 240_000, availableFunds: 90_000, leverage: 1.4, cushion: 0.41, dayTradesRemaining: 3
        )
    }

    // MARK: - A Bar Has Closed When Its Time Is Over (keeping-4)

    /// Eighteen calm bars, and a last one that lifts RSI above 70.
    private func barsWithSurge(lastStart: Date, step: Double, interval: BarInterval, session: SessionKind = .regular) -> [Bar] {
        (0...18).map { index in
            let close = index == 18 ? 111.5 : 100 + (index.isMultiple(of: 2) ? 0.3 : -0.3)
            return Bar(
                timestamp: lastStart.addingTimeInterval(Double(index - 18) * step), open: 100, high: max(100, close) + 0.2,
                low: min(100, close) - 0.2, close: close, volume: 100_000, interval: interval,
                session: index == 18 ? session.rawValue : SessionKind.regular.rawValue
            )
        }
    }

    @Test("An RSI alert on closed bars waits for the end of the bar (keeping-4)")
    func barThatIsStillForming() throws {
        let rsi = try rule(.rsi, [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")], hours: .allSessions)
        let start = Self.fri.easternDate(hour: 10, minute: 0)
        let series = [AlertBarSeriesKey(symbol: "NVDA", interval: .hour1): barsWithSurge(lastStart: start, step: 3_600, interval: .hour1)]
        let played = play([rsi], [
            market(start.addingTimeInterval(1_200), quote(111.5), bars: series),
            market(start.addingTimeInterval(3_600), quote(111.5), bars: series)
        ])
        #expect(played.sounds == [[], ["a"]])
    }

    @Test("Only bars of the hours an alert asked for count (keeping-4)")
    func barsOfItsHours() throws {
        let rsi = try rule(.rsi, [.direction: .choice("up"), .value: .number(70), .interval: .choice("5m")], hours: .regularOnly)
        let start = Self.fri.easternDate(hour: 9, minute: 25)
        let series = [AlertBarSeriesKey(symbol: "NVDA", interval: .minute5): barsWithSurge(
            lastStart: start, step: 300, interval: .minute5, session: .pre
        )]
        #expect(play([rsi], [market(start.addingTimeInterval(301), quote(111.5), bars: series)]).sounds == [[]])
    }

    // MARK: - The Outage (keeping-5)

    @Test("The words of an outage stay with an alert until its first value after it (keeping-5)")
    func outageWords() throws {
        let down = Self.fri.easternDate(hour: 13, minute: 40)
        let level = try rule(.risesAbove, [.value: .number(185)], last: 180)
        let played = play([level], [
            market(down, connected: false),
            market(down.addingTimeInterval(720)),
            market(down.addingTimeInterval(721), quote(185.40))
        ])
        #expect(played.sounds == [[], [], ["a"]])
        let body = try #require(played.state.notifications.first?.body)
        #expect(body.contains("while the connection was down (1:40 to 1:52 PM)"), "\(body)")
    }

    // MARK: - The Level Belongs to the Crossing (keeping-8)

    @Test("A previous close that changes is not a crossing of it (keeping-8)")
    func previousCloseChanges() throws {
        let cross = try rule(.crossesPreviousClose, side: 1)
        let played = play([cross], [
            market(Self.thu.easternDate(hour: 15, minute: 0), quote(105, close: 100)),
            market(Self.fri.easternDate(hour: 9, minute: 0), quote(105.50, close: 106)),
            market(Self.fri.easternDate(hour: 9, minute: 5), quote(106.20, close: 106))
        ])
        #expect(played.sounds == [[], [], ["a"]])
    }

    @Test("A cost that changes because shares were bought is not a way back to it (keeping-8)")
    func averagePriceChanges() throws {
        func held(_ quantity: Int, _ average: Double) throws -> Position {
            try Position(accountId: "DU0000000", contract: Self.nvda, quantity: Decimal(quantity), averagePrice: average)
        }
        let first = try held(100, 100)
        let cost = try rule(.backToMyCost, subject: .stockPosition(first))
        let noon = Self.fri.easternDate(hour: 12, minute: 0)
        let played = play([cost], [
            market(noon, quote(105), position: first),
            // 100 more at 112: the average is 106, above the price that has not moved.
            market(noon.addingTimeInterval(60), quote(105), position: try held(200, 106)),
            market(noon.addingTimeInterval(120), quote(106.10), position: try held(200, 106))
        ])
        #expect(played.sounds == [[], [], ["a"]])
    }

    // MARK: - Positions (keeping-9, keeping-10)

    @Test("An alert on a position is never measured on the copy inside the alert (keeping-9)")
    func positionThatIsNotThere() throws {
        let old = try Position(accountId: "DU0000000", contract: Self.nvda, quantity: 600, averagePrice: 176.20)
        let loss = try rule(.positionPnLBelow, [.value: .number(-2_000)], subject: .stockPosition(old), repeats: .everyTime, last: 0)
        #expect(play([loss], [market(Self.fri.easternDate(hour: 12, minute: 0), quote(172))]).sounds == [[]])
    }

    @Test("The loss of the day is IB's number of the position, also for shares bought today (keeping-10)")
    func lossOfTheDay() throws {
        func sounds(average: Double, last: Double, day: Double?) throws -> Bool {
            let position = try Position(accountId: "DU0000000", contract: Self.nvda, quantity: 1_000, averagePrice: average, dayPnL: day)
            let loses = try rule(.losesMoreThanToday, [.value: .number(1_500)], subject: .stockPosition(position), last: 0)
            let noon = Self.fri.easternDate(hour: 12, minute: 0)
            return play([loses], [market(noon, quote(last, close: 100), position: position)]).sounds == [["a"]]
        }
        #expect(try sounds(average: 110, last: 108, day: -2_000))
        #expect(try !sounds(average: 90, last: 95, day: 5_000))
        #expect(try sounds(average: 90, last: 95, day: nil), "without IB's number the previous close is all there is")
    }

    @Test("An alert on the profit of a position counts the part of a share (A48)")
    func profitWithAPartOfAShare() throws {
        func sounds(_ quantity: String) throws -> Bool {
            let position = try Position(
                accountId: "DU0000000", contract: Self.nvda, quantity: try #require(Decimal(string: quantity)), averagePrice: 100
            )
            // 10 shares have gained 100.00 at 110, 10.0371 have gained 100.37.
            let gain = try rule(.positionPnLAbove, [.value: .number(100.20)], subject: .stockPosition(position), last: 0)
            let noon = Self.fri.easternDate(hour: 12, minute: 0)
            return play([gain], [market(noon, quote(110), position: position)]).sounds == [["a"]]
        }
        #expect(try sounds("10.0371"))
        #expect(try !sounds("10"))
    }

    // MARK: - The High and Low of This Day (keeping-12)

    @Test("Yesterday's high does not count for today (keeping-12)")
    func highOfYesterday() throws {
        let high = try rule(.breaksTodayHigh, captured: 189, last: 188, lastDay: Self.thu)
        let pull = try rule(.pullbackFromHigh, [.value: .number(2)], id: "p", last: 188, lastDay: Self.thu)
        let played = play([high, pull], [
            market(Self.fri.easternDate(hour: 7, minute: 0), quote(180, high: 190, low: 179)),
            market(Self.fri.easternDate(hour: 9, minute: 31), quote(181, high: 190, low: 179)),
            market(Self.fri.easternDate(hour: 10, minute: 0), quote(186, high: 186, low: 180)),
            market(Self.fri.easternDate(hour: 10, minute: 30), quote(182, high: 186, low: 180))
        ])
        #expect(played.sounds[0].isEmpty)
        #expect(played.sounds[1] == ["a"], "181 is a new high of this day")
        #expect(played.sounds[3] == ["p"], "2 % under 186")
    }

    // MARK: - Eight in the Evening (keeping-13)

    @Test("The number of the old day does not sound again at 8:00 PM (keeping-13)")
    func numberOfTheOldDay() throws {
        for repeats in [AlertRepeatRule.onceADay, .everyTime] {
            let loss = try rule(.accountDayPnLBelow, [.value: .number(-2_500)], subject: .account, repeats: repeats, last: 0)
            let evening = Self.thu.easternDate(hour: 20, minute: 0, second: 5)
            let played = play([loss], [
                market(Self.thu.easternDate(hour: 11, minute: 0), account: try account(-3_000)),
                market(evening, account: try account(-3_000)),
                market(evening.addingTimeInterval(7_200), account: try account(0)),
                market(Self.fri.easternDate(hour: 10, minute: 0), account: try account(-2_600))
            ])
            #expect(played.sounds == [["a"], [], [], ["a"]])
        }
    }

    // MARK: - Fast Moves (keeping-14)

    @Test("Silence of a live line is an unchanged price (keeping-14)")
    func quietStock() throws {
        let start = Self.fri.easternDate(hour: 7, minute: 30)
        var window = FastMoveWindow()
        for second in 0...300 {
            window.record(price: 20, timestamp: start.addingTimeInterval(Double(second)))
        }
        window.record(price: 21, timestamp: start.addingTimeInterval(340))
        guard case .ready(let reference, let current, let change) = window.evaluate(windowMinutes: 5, now: start.addingTimeInterval(340)) else {
            Issue.record("the window started over")
            return
        }
        #expect(reference == 20 && current == 21)
        #expect(abs(change - 5) < 1e-9)
    }

    // MARK: - Reminders (keeping-15)

    @Test("A reminder is for its time: hours later it does not sound, and it is still on (keeping-15)")
    func missedReminder() throws {
        let created = TradeDate(year: 2026, month: 12, day: 2).easternDate(hour: 12, minute: 0)
        let reminder = try rule(.reminderAtTime, [.value: .choice("close15")], createdAt: created)
        let played = play([reminder], [market(Self.fri.easternDate(hour: 18, minute: 0), quote(180))])
        #expect(played.sounds == [[]])
        #expect(played.state.rules[0].isEnabled)
        let monday = TradeDate(year: 2026, month: 12, day: 7)
        let next = AlertEvaluator.evaluate(state: played.state, snapshot: market(monday.easternDate(hour: 15, minute: 45, second: 2)))
        #expect(next.deliveries.count == 1)
    }

    // MARK: - Two Small Ones (point 7)

    @Test("An implied volatility above 300 percent is a fraction like any other (A37, 7)")
    func highVolatility() throws {
        let option = try Contract.option(underlying: "NVDA", expiry: "20261204", strike: 185, right: .call)
        let volatile = try rule(.impliedVolAbove, [.value: .number(350)], subject: .option(contract: option, position: nil), last: 200)
        let quote = Quote(symbol: "NVDA", bid: 1, ask: 1.1, greeks: OptionGreeks(impliedVolatility: 3.6, delta: 0.5))
        let step = AlertMarketSnapshot(timestamp: Self.fri.easternDate(hour: 12, minute: 0), quotesByContractId: [option.id: quote])
        #expect(play([volatile], [step]).sounds == [["a"]])
    }

    @Test("Resumed needs a halt that was seen (A37, 7)")
    func resumedAfterAnOutage() throws {
        let halt = try rule(.haltedOrResumed, repeats: .everyTime)
        let noon = Self.fri.easternDate(hour: 12, minute: 0)
        let played = play([halt], [
            market(noon, quote(180)),
            market(noon.addingTimeInterval(60), quote(180, halted: true)),
            market(noon.addingTimeInterval(600), connected: false),
            // The first quote of a line that was opened again does not say yet whether trading is halted.
            market(noon.addingTimeInterval(1_200), quote(180)),
            market(noon.addingTimeInterval(2_400), quote(180, halted: true)),
            market(noon.addingTimeInterval(3_600), quote(181))
        ])
        #expect(played.sounds == [[], ["a"], [], [], ["a"], ["a"]])
    }

    @Test("The search for missed alerts does not take a percent for a price")
    func missedPercent() throws {
        // It was up 2.5 percent before the outage, and stayed there.
        let up = try rule(.upMoreThanPct, [.value: .number(2)], last: 2.5)
        let start = Self.fri.easternDate(hour: 11, minute: 0)
        let bars = (1..<5).map { minute in
            Bar(timestamp: start.addingTimeInterval(Double(minute) * 60), open: 183, high: 183, low: 183, close: 183, volume: 1, interval: .minute1)
        }
        let result = MissedAlertScanner.scanOutageGap(
            rules: [up], lostAt: start, restoredAt: start.addingTimeInterval(600), oneMinuteBarsBySymbol: ["NVDA": bars],
            previousCloseBySymbolAndTradeDate: ["NVDA": [Self.fri: 178.39]]
        )
        #expect(result.crossings.isEmpty)
    }
}
