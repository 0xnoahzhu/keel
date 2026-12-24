import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain

@Suite("A103: what an alert says when it has sounded")
struct AlertSentenceTests {
    private static let nvda = try! Contract.stock("NVDA")
    private static let tue = TradeDate(year: 2026, month: 12, day: 22)

    private func at(_ hour: Int, _ minute: Int, on day: TradeDate = Self.tue) -> Date { day.easternDate(hour: hour, minute: minute) }

    private func rule(
        _ kind: AlertKindId, _ parameters: AlertParameterValues = [:], subject: AlertSubject = .symbol(Self.nvda),
        repeats: AlertRepeatRule = .onlyOnce, side: Int? = nil, last: Double? = nil, enabled: Bool = true, summary: String? = nil
    ) throws -> AlertRule {
        try AlertRule(
            id: "a", subject: subject, condition: AlertCondition(kind: kind, parameters: parameters), summaryText: summary, repeatRule: repeats, isEnabled: enabled,
            createdAt: Date(timeIntervalSince1970: 0), lastEvaluatedValue: last, lastCrossSide: side
        )
    }

    private func market(
        _ time: Date, _ last: Double, halted: Bool = false, positions: [String: Position] = [:], headlines: [AlertHeadlineEvent] = []
    ) -> AlertMarketSnapshot {
        AlertMarketSnapshot(
            timestamp: time, isAppInForeground: false,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: last, previousClose: 178, isHalted: halted, feedKind: .live)],
            positionsById: positions, headlines: headlines
        )
    }

    /// Plays the steps; the deliveries of all, and the state after them.
    private func play(
        _ rule: AlertRule, _ steps: [AlertMarketSnapshot], leavesOutBalances: Bool = false
    ) -> (told: [AlertNotificationDelivery], state: AlertEngineState) {
        var configuration = AlertEngineConfiguration()
        configuration.redactBalancesInNotifications = leavesOutBalances
        var state = AlertEngineState(rules: [rule], configuration: configuration)
        let told = steps.flatMap { step in
            let result = AlertEvaluator.evaluate(state: state, snapshot: step)
            state = result.state
            return result.deliveries
        }
        return (told, state)
    }

    @Test("C4: a range that the price jumped across was passed through, and one it is in was entered")
    func range() throws {
        let range = try rule(.entersRange, [.low: .number(178), .high: .number(180)])
        let across = play(range, [market(at(11, 0), 182), market(at(11, 1), 174.9)])
        #expect(across.told.map(\.inAppNotification.title) == ["NVDA passed through 178.00 to 180.00"])
        #expect(across.told.first?.inAppNotification.body == "174.90 at 11:01 AM ET. Now off.")
        let inside = play(range, [market(at(11, 0), 182), market(at(11, 1), 179)])
        #expect(inside.told.map(\.inAppNotification.title) == ["NVDA enters 178.00 to 180.00"])
    }

    @Test("C5: a halt is told as a halt, and nothing sounded at a value")
    func halt() throws {
        let played = play(try rule(.haltedOrResumed, repeats: .everyTime), [
            market(at(11, 0), 180), market(at(11, 1), 180, halted: true), market(at(11, 20), 181)
        ])
        #expect(played.told.map { $0.inAppNotification.body.components(separatedBy: ". ").first } == [
            "Trading in NVDA was halted at 11:01 AM ET", "Trading in NVDA resumed at 11:20 AM ET"
        ])
        #expect(played.told.first?.inAppNotification.facts.contains { $0.value == "11:01 AM ET \u{00B7} Halted" } == true)
        let line = AlertEvaluator.statusLine(for: try #require(played.state.rules.first), snapshot: market(at(11, 21), 181))
        #expect(!line.contains(" at "), "\(line)")
    }

    @Test("C14: a reminder names its stock")
    func reminder() throws {
        let reminder = try rule(.reminderAtTime)
        #expect(reminder.summaryText.hasPrefix("NVDA: reminder "), "\(reminder.summaryText)")
    }

    @Test("C16: a sound of another day names the day", arguments: [
        (day: 0, line: "Sounded 10:45 AM at 187.02 \u{00B7} off"), (day: 1, line: "Sounded Tue 10:45 AM at 187.02 \u{00B7} off"),
        (day: 9, line: "Sounded Dec 22 10:45 AM at 187.02 \u{00B7} off")
    ])
    func dayOfTheSound(_ input: (day: Int, line: String)) throws {
        let played = play(try rule(.risesAbove, [.value: .number(187)]), [market(at(10, 44), 186), market(at(10, 45), 187.02)])
        let sounded = try #require(played.state.rules.first)
        let later = market(at(11, 0, on: Self.tue.addingCalendarDays(input.day)), 188)
        #expect(AlertEvaluator.statusLine(for: sounded, snapshot: later) == input.line)
    }

    @Test("C3: with balances left out, macOS still says that the price is near the stop, and keeps quiet about an amount")
    func neutralOnlyForMoney() throws {
        let position = try Position(id: "NVDA", accountId: "DU0000000", contract: Contract.stock("NVDA"), quantity: 10, averagePrice: 170)
        let stopOrder = try Order(
            id: "o1", orderId: 1, accountId: "DU0000000", contract: position.contract, side: .sell, orderType: "STP", totalQuantity: 10,
            auxPrice: 173.29, tif: .gtc, status: .preSubmitted
        )
        let near = try rule(.nearMyStop, [.value: .number(1)], subject: .stockPosition(position), summary: "NVDA within 1.0% of my stop 173.29")
        let amount = try rule(.positionPnLBelow, [.value: .number(-10)], subject: .stockPosition(position))
        func notice(_ rule: AlertRule, _ prices: [Double]) -> NotificationItem? {
            let steps = prices.enumerated().map { index, price in
                AlertMarketSnapshot(
                    timestamp: at(11, index), isAppInForeground: false,
                    quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: price, previousClose: 178, feedKind: .live)],
                    positionsById: [position.id: position], workingOrders: [stopOrder]
                )
            }
            return play(rule, steps, leavesOutBalances: true).told.first?.systemNotification
        }
        let stop = try #require(notice(near, [180, 174]))
        #expect(stop.title.contains("of my stop 173.29") && stop.body.hasPrefix("174.00 at 11:01 AM ET."), "\(stop.title): \(stop.body)")
        let loss = try #require(notice(amount, [180, 160]))
        #expect(loss.title == "Alert on Your NVDA Position" && !loss.body.contains("$"))
        // What was paid is an amount of the person's own: the notice says that it is reached, and neither the cost nor the price.
        let cost = try #require(notice(try rule(.backToMyCost, subject: .stockPosition(position)), [175, 169]))
        #expect(cost.title == "NVDA is back at your cost" && cost.body == "Open Keel to see it.")
    }

    @Test("R15: an alert is watched by the hours of its own contract: an option with an early session from 7:30 AM, one without from 9:30 AM")
    func watchedByItsOwnHours() throws {
        let early = "20261222:0730-20261222:0925;20261222:0930-20261222:1615", regular = "20261222:0930-20261222:1600"
        func watched(_ hours: String, _ hour: Int, _ minute: Int, _ choice: AlertHoursChoice = .preMarketToAfterHours) throws -> Bool {
            let option = try Contract.option(underlying: "SPY", expiry: "20261231", strike: 600, right: .call, tradingHours: hours, liquidHours: regular)
            return choice.isWatched(at: at(hour, minute), subject: .option(contract: option, position: nil), conditionKind: .optionPriceAbove)
        }
        #expect(try watched(early, 8, 0) && watched(early, 10, 0) && !watched(early, 5, 0))
        #expect(try !watched(regular, 8, 0) && watched(regular, 10, 0) && !watched(early, 8, 0, .regularOnly))
        let stock = AlertSubject.symbol(Self.nvda), night = at(22, 0)
        #expect(AlertHoursChoice.allSessions.isWatched(at: night, subject: stock, conditionKind: .risesAbove))
        #expect(!AlertHoursChoice.preMarketToAfterHours.isWatched(at: night, subject: stock, conditionKind: .risesAbove))
        #expect(AlertHoursChoice.regularOnly.isWatched(at: night, subject: stock, conditionKind: .newHeadline))
    }

    @Test("C13: New Alert knows that a condition is true already, and says nothing of one that is not")
    func alreadyTrue() throws {
        let now = market(at(11, 0), 189)
        #expect(AlertEvaluator.alreadyTrueText(for: try rule(.risesAbove, [.value: .number(188.5)]), snapshot: now)
            == "NVDA is above 188.50 now. Sounds after a dip to 188.40 and a new rise.")
        #expect(AlertEvaluator.alreadyTrueText(for: try rule(.fallsBelow, [.value: .number(190)]), snapshot: now)?.hasSuffix(" and a new fall.") == true)
        #expect(AlertEvaluator.alreadyTrueText(for: try rule(.risesAbove, [.value: .number(190)]), snapshot: now) == nil)
        #expect(AlertEvaluator.alreadyTrueText(for: try rule(.upMoreThanPct, [.value: .number(2)]), snapshot: now)?.hasPrefix("True already. Sounds after ") == true)
        #expect(AlertEvaluator.alreadyTrueText(for: try rule(.newHeadline), snapshot: now) == nil)
    }

    @Test("C21: an alert that is off is not judged, and takes its side anew when it is turned on")
    func offIsNotJudged() throws {
        let off = try rule(.risesAbove, [.value: .number(187)], enabled: false)
        let played = play(off, [market(at(11, 0), 186), market(at(11, 1), 188)])
        #expect(played.told.isEmpty && played.state.rules == [off])
        let result = AlertEvaluator.evaluate(state: AlertEngineState(rules: [off]), snapshot: market(at(11, 1), 188))
        #expect(result.outcomes.isEmpty)
        let on = played.state.togglingRule(id: "a", isEnabled: true, snapshot: market(at(11, 2), 188))
        #expect(AlertEvaluator.evaluate(state: on, snapshot: market(at(11, 3), 188.5)).deliveries.isEmpty)
    }

    @Test("C19: a candle of Friday evening is of Friday, not of the trade date of Monday")
    func dayOfTheCandle() {
        let friday = TradeDate(year: 2026, month: 12, day: 18), monday = TradeDate(year: 2026, month: 12, day: 21)
        let mark = AlertPreviewEventMark(
            fiveMinuteBarIndex: 0, displayedOneHourBarIndex: 0, timestamp: friday.easternDate(hour: 22, minute: 0), tradeDate: monday,
            minuteOfDayET: 1_320, price: 1, soundsUnderSelectedRule: true, tooltip: ""
        )
        #expect(mark.calendarDate == friday && mark.shortMomentLabel == "Dec 18 10:00 PM")
    }

    @Test("R14: an order that was cancelled the day before is not of today after midnight, whatever its trade date")
    func cancelledOfToday() throws {
        let order = try Order(
            id: "o1", orderId: 1, accountId: "DU0000000", contract: Contract.stock("NVDA"), side: .buy, orderType: "LMT", totalQuantity: 1,
            limitPrice: 1, tif: .day, status: .cancelled
        )
        let ended = CompletedOrder(order: order, completedAt: at(14, 0)), evening = CompletedOrder(order: order, completedAt: at(22, 55))
        let next = Self.tue.addingCalendarDays(1)
        #expect(ended.hasEnded(onOrAfter: Self.tue) && evening.hasEnded(onOrAfter: Self.tue))
        #expect(!ended.hasEnded(onOrAfter: next) && !evening.hasEnded(onOrAfter: next) && CompletedOrder(order: order).hasEnded(onOrAfter: next))
    }
}
