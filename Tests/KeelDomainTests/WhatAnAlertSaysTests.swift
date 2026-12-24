import Foundation
import Testing
@testable import KeelDomain

/// `PLAN.md` `A121`, points 1 and 2: what an alert says of itself, and what the entry about a stretch without Keel says of it.
@Suite("A121: what an alert says")
struct WhatAnAlertSaysTests {
    /// A Tuesday.
    private static let day = TradeDate(year: 2026, month: 12, day: 22)
    private static let nvda = AlertSubject.symbol(try! Contract.stock("NVDA"))

    private func rule(
        _ kind: AlertKindId, _ parameters: AlertParameterValues, subject: AlertSubject = nvda, isArmed: Bool = true, last: Double? = 185
    ) throws -> AlertRule {
        try AlertRule(
            id: "a", subject: subject, condition: AlertCondition(kind: kind, parameters: parameters), repeatRule: .everyTime,
            hours: .allSessions, isArmed: isArmed, createdAt: Self.day.easternDate(hour: 9, minute: 0), lastEvaluatedValue: last
        )
    }

    private func market(_ last: Double, at moment: Date, bars: [Bar] = []) -> AlertMarketSnapshot {
        AlertMarketSnapshot(
            timestamp: moment, quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: last, previousClose: 178, feedKind: .live)],
            barsBySeries: bars.isEmpty ? [:] : [AlertBarSeriesKey(symbol: "NVDA", interval: .hour1): bars]
        )
    }

    private func position(cost: Double = 101.2) throws -> Position {
        let contract = try Contract.stock("NVDA")
        return try Position(
            id: contract.id, accountId: "DU0000000", contract: contract, quantity: 100, averagePrice: cost, marketPrice: 185, previousClose: 178,
            dayPnL: 700, unrealizedPnL: (185 - cost) * 100, realizedPnL: 0
        )
    }

    /// One candle a minute, from `start`.
    private func minutes(_ closes: [Double], from start: Date) -> [Bar] {
        closes.enumerated().map { index, close in
            let open = index == 0 ? close : closes[index - 1]
            return Bar(
                timestamp: start.addingTimeInterval(Double(index) * 60), open: open, high: max(open, close), low: min(open, close), close: close,
                volume: 100, interval: .minute1
            )
        }
    }

    private func scan(_ rule: AlertRule, _ bars: [Bar], from closed: Date, to opened: Date) -> MissedAlertScanResult {
        MissedAlertScanner.scanClosedGap(rules: [rule], closedAt: closed, openedAt: opened, oneMinuteBarsBySymbol: ["NVDA": bars])
    }

    // MARK: - alerts-3

    @Test("alerts-3: New Alert knows of an indicator, too, that it is past its value already", arguments: [(70.0, true), (99.9, false)])
    func indicatorIsPast(_ level: Double, _ isPast: Bool) throws {
        // Fifty hours up, with a dip now and then: the RSI stands high.
        let start = Self.day.easternDate(hour: 10, minute: 0).addingTimeInterval(-50 * 3_600)
        let bars = (0..<50).map { index in
            let close = 150 + Double(index) * 0.7 - (index % 9 == 0 ? 1.2 : 0)
            return Bar(timestamp: start.addingTimeInterval(Double(index) * 3_600), open: close, high: close, low: close, close: close, volume: 100, interval: .hour1)
        }
        let rsi = try rule(.rsi, [.direction: .choice("up"), .value: .number(level), .interval: .choice("1h")], last: nil)
        let text = AlertEvaluator.alreadyTrueText(for: rsi, snapshot: market(185, at: Self.day.easternDate(hour: 11, minute: 0), bars: bars))
        #expect((text?.hasPrefix("True already. Sounds after ") == true) == isPast, "\(text ?? "nothing")")
    }

    // MARK: - alerts-4

    @Test("alerts-4: a missed alert on a position is told in its own words, and the price stands behind them")
    func ownWords() throws {
        let closed = Self.day.easternDate(hour: 10, minute: 30), opened = Self.day.easternDate(hour: 11, minute: 0)
        let bars = minutes([185, 186, 188, 192, 192, 192], from: Self.day.easternDate(hour: 10, minute: 36))
        let pnl = try rule(.positionPnLAbove, [.value: .number(9_000)], subject: .stockPosition(try position()))
        let clause = try #require(scan(pnl, bars, from: closed, to: opened).crossings.first).descriptionClause
        #expect(clause == "your NVDA P&L rose above +$9,000 (at 191.20) at about 10:39 AM")
        #expect(try #require(scan(try rule(.risesAbove, [.value: .number(191.2)]), bars, from: closed, to: opened).crossings.first).descriptionClause
            == "NVDA rose above 191.20 at about 10:39 AM")
    }

    // MARK: - alerts-6 and alerts-2

    @Test("alerts-6: that it crossed while Keel was closed stands in the row until the alert can sound again, with what it waits for")
    func crossedWhileClosed() throws {
        let closed = Self.day.easternDate(hour: 10, minute: 30), opened = Self.day.easternDate(hour: 11, minute: 0)
        let found = scan(try rule(.risesAbove, [.value: .number(190)]), minutes([185, 188, 191, 191], from: closed.addingTimeInterval(300)), from: closed, to: opened)
        let crossed = try #require(found.rules.first)
        // As the store does it: nobody has seen the side of an alert of the last run.
        var state = AlertEngineState(rules: [crossed]).forgettingSides()
        state = AlertEvaluator.evaluate(state: state, snapshot: market(191.5, at: opened)).state
        let waits = AlertEvaluator.statusLine(for: state.rules[0], snapshot: market(191.5, at: opened))
        #expect(waits.hasPrefix("Crossed while Keel was closed. Sounds after "), "\(waits)")
        // Back below: it watches again, and the row says how far it is.
        let later = opened.addingTimeInterval(600)
        state = AlertEvaluator.evaluate(state: state, snapshot: market(185, at: later)).state
        let watches = AlertEvaluator.statusLine(for: state.rules[0], snapshot: market(185, at: later))
        #expect(state.rules[0].isArmed && !watches.contains("closed"), "\(watches)")
        #expect(state.forgettingMissed().rules[0].missedWhileClosedSummary == nil)
    }

    @Test("alerts-2: a row does not say Watching while its alert is past its level and cannot sound")
    func pastAndSilent() throws {
        let now = Self.day.easternDate(hour: 11, minute: 0)
        let pct = try rule(.upMoreThanPct, [.value: .number(2)], isArmed: false, last: 3.9)
        #expect(AlertEvaluator.statusLine(for: pct, snapshot: market(185, at: now)).contains("Sounds after "))
        let armed = try rule(.upMoreThanPct, [.value: .number(9)], last: 3.9)
        #expect(!AlertEvaluator.statusLine(for: armed, snapshot: market(185, at: now)).contains("Sounds after "))
    }

    // MARK: - alerts-7

    @Test("alerts-7: what happened on another day is told with that day, and with its date after a week", arguments: [
        (TradeDate(year: 2026, month: 12, day: 22), "NVDA fell below 180.00 at about 2:30 PM"),
        (TradeDate(year: 2026, month: 12, day: 23), "NVDA fell below 180.00 at about Tue 2:30 PM"),
        (TradeDate(year: 2027, month: 1, day: 20), "NVDA fell below 180.00 at about Dec 22 2:30 PM")
    ])
    func withItsDay(_ opened: TradeDate, _ clause: String) throws {
        let bars = minutes([185, 184, 179, 179], from: Self.day.easternDate(hour: 14, minute: 28))
        let found = scan(
            try rule(.fallsBelow, [.value: .number(180)]), bars, from: Self.day.easternDate(hour: 11, minute: 41),
            to: opened.easternDate(hour: 16, minute: 0)
        )
        #expect(found.crossings.map(\.descriptionClause) == [clause])
        let body = try #require(found.silentSummaryNotification?.body)
        #expect(body.contains(opened.calendarDays(from: Self.day) < 7 ? "11:41 AM" : "Dec 22"), "\(body)")
        #expect(found.silentSummaryNotification?.alertedLevel?.tradeDate == Self.day, "alerts-8: the little curve is the one of that day.")
    }

    // MARK: - alerts-11

    @Test("alerts-11: the headlines of an outage are told together, each once, and those the alert knows are left out")
    func headlinesOfAnOutage() throws {
        let lost = Self.day.easternDate(hour: 10, minute: 30), back = lost.addingTimeInterval(600)
        func headline(_ id: String, _ after: TimeInterval) -> AlertHeadlineEvent {
            AlertHeadlineEvent(id: id, symbol: "NVDA", provider: "BRFG", headline: id, timestamp: lost.addingTimeInterval(after))
        }
        let news = try rule(.newHeadline, [:], last: nil)
        let one = try #require(MissedAlertScanner.missedHeadlines([headline("old", -60), headline("a", 120)], of: news, from: lost, to: back))
        #expect(one.crossing.descriptionClause == "NVDA had a new headline at about 10:32 AM" && one.ids == ["a"])
        let two = try #require(MissedAlertScanner.missedHeadlines([headline("b", 240), headline("a", 120)], of: news, from: lost, to: back))
        #expect(two.crossing.descriptionClause == "NVDA had 2 new headlines, the first at about 10:32 AM" && two.ids == ["a", "b"])
        let told = AlertEngineState(rules: [news]).headlinesWereTold(two.ids, of: "a").rules[0]
        #expect(MissedAlertScanner.missedHeadlines([headline("a", 120)], of: told, from: lost, to: back) == nil)
        #expect(MissedAlertScanner.missedHeadlines([headline("a", 120)], of: try rule(.risesAbove, [.value: .number(1)]), from: lost, to: back) == nil)
    }

    @Test("alerts-11: of some kinds the candles cannot tell what happened, and of others the next value does", arguments: [
        (AlertKindId.haltedOrResumed, true), (.risesAbove, false), (.volumeAbove, false), (.positionPnLAbove, false)
    ])
    func leavesOpen(_ kind: AlertKindId, _ isOpen: Bool) throws {
        let start = Self.day.easternDate(hour: 10, minute: 30)
        let subject: AlertSubject = kind == .positionPnLAbove ? .stockPosition(try position()) : Self.nvda
        #expect(MissedAlertScanner.leavesOpen(try rule(kind, [.value: .number(1)], subject: subject), from: start, to: start.addingTimeInterval(600)) == isOpen)
    }
}
