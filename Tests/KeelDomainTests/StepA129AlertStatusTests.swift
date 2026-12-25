import Foundation
import Testing
@testable import KeelDomain

/// `PLAN.md` A129, point 1: an alert row says what happened when Do Not Disturb kept it silent.
@Suite("A129: silenced alert row status")
struct StepA129AlertStatusTests {
    private static let day = TradeDate(year: 2026, month: 12, day: 22)
    private static let nvda = AlertSubject.symbol(try! Contract.stock("NVDA"))

    private func rule(
        _ kind: AlertKindId = .risesAbove,
        _ parameters: AlertParameterValues = [.value: .number(190)],
        repeats: AlertRepeatRule
    ) throws -> AlertRule {
        try AlertRule(
            id: "a",
            subject: Self.nvda,
            condition: AlertCondition(kind: kind, parameters: parameters),
            repeatRule: repeats,
            hours: .allSessions,
            isArmed: true,
            createdAt: Self.day.easternDate(hour: 9, minute: 0),
            lastEvaluatedValue: 185
        )
    }

    private func market(_ last: Double, at moment: Date, halted: Bool = false) -> AlertMarketSnapshot {
        AlertMarketSnapshot(
            timestamp: moment,
            quotesBySymbol: [
                "NVDA": Quote(symbol: "NVDA", last: last, previousClose: 178, isHalted: halted, feedKind: .live)
            ]
        )
    }

    @Test("Only Once silenced by Do Not Disturb does not say Sounded")
    func silencedOnlyOnce() throws {
        let t1033 = Self.day.easternDate(hour: 10, minute: 33)
        let dnd = AlertDoNotDisturbMode.forOneHour(from: Self.day.easternDate(hour: 10, minute: 0))

        // Price level alert: includes value.
        let priceRule = try rule(repeats: .onlyOnce)
        let priceRes = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [priceRule], doNotDisturb: dnd),
            snapshot: market(191.00, at: t1033)
        )
        let priceStatus = AlertEvaluator.statusLine(for: priceRes.state.rules[0], snapshot: market(191.00, at: t1033))
        #expect(priceStatus == "Silenced 10:33 AM at 191.00 \u{00B7} off", "\(priceStatus)")
        #expect(priceRes.state.rules[0].marks.last?.reason.hasPrefix("Silenced ") == true, "\(priceRes.state.rules[0].marks)")

        // Event alert (halt): no "at <value>" suffix.
        let haltRule = try rule(.haltedOrResumed, [:], repeats: .onlyOnce)
        let t1030 = Self.day.easternDate(hour: 10, minute: 30)
        var haltState = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [haltRule], doNotDisturb: dnd),
            snapshot: market(185.00, at: t1030, halted: false)
        ).state
        haltState = AlertEvaluator.evaluate(
            state: haltState,
            snapshot: market(185.00, at: t1033, halted: true)
        ).state
        let haltStatus = AlertEvaluator.statusLine(for: haltState.rules[0], snapshot: market(185.00, at: t1033, halted: true))
        #expect(haltStatus == "Silenced 10:33 AM \u{00B7} off", "\(haltStatus)")
    }

    @Test("Once a Day silenced by Do Not Disturb says Silenced")
    func silencedOnceADay() throws {
        let t1033 = Self.day.easternDate(hour: 10, minute: 33)
        let dnd = AlertDoNotDisturbMode.forOneHour(from: Self.day.easternDate(hour: 10, minute: 0))
        let res = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [try rule(repeats: .onceADay)], doNotDisturb: dnd),
            snapshot: market(191.00, at: t1033)
        )
        let status = AlertEvaluator.statusLine(for: res.state.rules[0], snapshot: market(191.00, at: t1033))
        #expect(status.hasPrefix("Silenced 10:33 AM \u{00B7} can sound again from "), "\(status)")
    }

    @Test("Every Time distinguishes single silent, all silent, and mixed sounded/silenced")
    func silencedEveryTime() throws {
        let t1033 = Self.day.easternDate(hour: 10, minute: 33)
        let t1035 = Self.day.easternDate(hour: 10, minute: 35)
        let t1040 = Self.day.easternDate(hour: 10, minute: 40)
        let dnd = AlertDoNotDisturbMode.forOneHour(from: Self.day.easternDate(hour: 10, minute: 0))

        // 1. Single silent firing: disarmed, then re-armed inside quiet window, then watching.
        var s = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [try rule(repeats: .everyTime)], doNotDisturb: dnd),
            snapshot: market(191.00, at: t1033)
        ).state
        let disarmed = AlertEvaluator.statusLine(for: s.rules[0], snapshot: market(191.00, at: t1033))
        #expect(disarmed.hasPrefix("Silenced 10:33 AM \u{00B7} again after "), "\(disarmed)")

        s = AlertEvaluator.evaluate(state: s, snapshot: market(185.00, at: t1035)).state
        let quietWin = AlertEvaluator.statusLine(for: s.rules[0], snapshot: market(185.00, at: t1035))
        #expect(quietWin == "Silenced 10:33 AM \u{00B7} watching, quiet until 10:38 AM", "\(quietWin)")

        let watching = AlertEvaluator.statusLine(for: s.rules[0], snapshot: market(185.00, at: t1040))
        #expect(watching == "Silenced 10:33 AM \u{00B7} watching", "\(watching)")

        // 2. Second silent firing: all silent today.
        s = AlertEvaluator.evaluate(state: s, snapshot: market(191.00, at: t1040)).state
        let bothSilent = AlertEvaluator.statusLine(for: s.rules[0], snapshot: market(191.00, at: t1040))
        #expect(bothSilent.hasPrefix("Silenced 2 times today \u{00B7} last 10:40 AM \u{00B7} again after "), "\(bothSilent)")

        // 3. Mixed: first sounded normally, second silenced by Do Not Disturb.
        var mixed = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [try rule(repeats: .everyTime)], doNotDisturb: .off),
            snapshot: market(191.00, at: t1033)
        ).state
        mixed = AlertEvaluator.evaluate(state: mixed, snapshot: market(185.00, at: t1035)).state
        mixed.doNotDisturb = dnd
        mixed = AlertEvaluator.evaluate(state: mixed, snapshot: market(191.00, at: t1040)).state
        let mixedStatus = AlertEvaluator.statusLine(for: mixed.rules[0], snapshot: market(191.00, at: t1040))
        #expect(mixedStatus.hasPrefix("Sounded 1, silenced 1 today \u{00B7} last 10:40 AM \u{00B7} again after "), "\(mixedStatus)")

        mixed = AlertEvaluator.evaluate(state: mixed, snapshot: market(185.00, at: t1040.addingTimeInterval(60))).state
        let mixedQuiet = AlertEvaluator.statusLine(for: mixed.rules[0], snapshot: market(185.00, at: t1040.addingTimeInterval(60)))
        #expect(mixedQuiet == "Sounded 1, silenced 1 today \u{00B7} last 10:40 AM \u{00B7} watching, quiet until 10:45 AM", "\(mixedQuiet)")

        let mixedWatching = AlertEvaluator.statusLine(for: mixed.rules[0], snapshot: market(185.00, at: t1040.addingTimeInterval(400)))
        #expect(mixedWatching == "Sounded 1, silenced 1 today \u{00B7} last 10:40 AM \u{00B7} watching", "\(mixedWatching)")
    }
}
