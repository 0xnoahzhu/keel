import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain

/// `PLAN.md` `A121`, points 1 and 2, in the store: alerts are told once and nowhere lost.
@MainActor
@Suite("A121: what the testers found about alerts")
struct WhatTheTestersFoundTests {
    private typealias Fixture = AlertsToldOnceTests.Fixture

    private static let start = OtherMarketBroker.referenceNow
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")

    private func rule(
        _ kind: AlertKindId, _ parameters: AlertParameterValues = [:], id: String = "a", subject: AlertSubject = .symbol(zzta),
        repeats: AlertRepeatRule = .everyTime
    ) throws -> AlertRule {
        try AlertRule(
            id: id, subject: subject, condition: AlertCondition(kind: kind, parameters: parameters), repeatRule: repeats, hours: .allSessions,
            createdAt: Self.start.addingTimeInterval(-86_400)
        )
    }

    private func minutes(_ closes: [Double], from start: Date) -> [Bar] {
        closes.enumerated().map { index, close in
            let open = index == 0 ? close : closes[index - 1]
            return Bar(
                timestamp: start.addingTimeInterval(Double(index) * 60), open: open, high: max(open, close), low: min(open, close), close: close,
                volume: 1_000, interval: .minute1
            )
        }
    }

    private func pass(_ seconds: Int, _ f: Fixture) async {
        for _ in 0..<seconds {
            f.clock.advance(seconds: 1)
            await f.settle()
        }
    }

    @Test("alerts-1: an outage that kept the lines: the crossing is told by its sound or as missed, and never by both", arguments: [true, false])
    func toldOnce(_ comesBack: Bool) async throws {
        let f = try await Fixture([try rule(.risesAbove, [.value: .number(190)])])
        await f.price(185)
        await f.broker.setBars(minutes([185, 185, 191, 191, 191], from: f.clock.now.addingTimeInterval(-60)), for: "ZZTA", interval: .minute1)
        await f.lose()
        f.clock.advance(seconds: 120)
        await f.comeBack()
        // The line was kept: its price comes a moment later, or nothing comes for as long as anybody waits.
        if comesBack { await pass(3, f); await f.price(191) }
        await pass(150, f)
        let told = try f.told()
        #expect(told.sounds + told.missed == 1, "\(told)")
        #expect(!f.store.notificationEntries.contains { $0.item.body.contains("185") })
        await f.close()
    }

    @Test("alerts-2: an alert that is past its level since Keel was closed says what it waits for, and not Watching")
    func pastWhileClosed() async throws {
        let f = try await Fixture([try rule(.upMoreThanPct, [.value: .number(5)])])
        await f.price(180)
        await f.store.shutdown()
        f.clock.advance(seconds: 600)
        try await f.reopen()
        await f.price(191)
        await f.settle()
        let now = try f.rule()
        let status = AlertEvaluator.statusLine(for: now, snapshot: f.store.makeCurrentAlertMarketSnapshot())
        #expect(now.sounds.isEmpty ? status.contains("Sounds after ") : status.contains("Sounded"), "\(status)")
        await f.close()
    }

    @Test("alerts-11: a halt during an outage can be told by nobody: the row and the line above the pages say that it was not checked")
    func notChecked() async throws {
        let f = try await Fixture([try rule(.haltedOrResumed), try rule(.risesAbove, [.value: .number(500)], id: "b")])
        await f.price(185)
        await f.broker.setBars(minutes([185, 185, 185], from: f.clock.now.addingTimeInterval(-60)), for: "ZZTA", interval: .minute1)
        let lostAt = f.clock.now
        await f.lose()
        f.clock.advance(seconds: 60)
        await f.comeBack()
        await f.send(.outageRecovered(BrokerOutageRecoverySummary(
            lostAt: lostAt, restoredAt: f.clock.now, backfilledBarsCount: 0, missedFillsCount: 0, fillsWereRead: true
        )))
        await f.price(185)
        await pass(3, f)
        let status = f.store.notCheckedStatus(try f.rule())
        #expect(status?.hasPrefix("Watching. Not checked ") == true, "\(status ?? "nothing")")
        #expect(f.store.notCheckedStatus(try f.rule("b")) == nil)
        guard case .restored(_, _, _, let body, _)? = f.store.connectionBanner else { Issue.record("no line"); return await f.close() }
        #expect(!body.contains("Nothing was missed"), "\(body)")
        // It is off now. What happened in the outage is not known all the same.
        try await f.store.setAlertEnabled(id: "a", false)
        await f.settle()
        #expect(f.store.notCheckedStatus(try f.rule()) == nil)
        guard case .restored(_, _, _, let later, _)? = f.store.connectionBanner else { Issue.record("no line"); return await f.close() }
        #expect(later == body, "\(later)")
        await f.close()
    }

    @Test("alerts-10: an entry does not say Now off while its alert is on again")
    func nowOffFollowsTheAlert() async throws {
        let f = try await Fixture([try rule(.risesAbove, [.value: .number(190)], repeats: .onlyOnce)])
        await f.price(185)
        await f.price(191)
        await f.settle()
        let entry = try #require(f.store.notificationEntries.first { $0.item.id.hasPrefix("alert-") }).item
        #expect(entry.body.hasSuffix(" Now off.") && f.store.asItIsNow(entry) == entry)
        try await f.store.setAlertEnabled(id: "a", true)
        await f.settle()
        #expect(try f.rule().isEnabled)
        #expect(!f.store.asItIsNow(entry).body.contains("Now off"))
        await f.close()
    }

    @Test("alerts-10: a time that Do Not Disturb has silenced is told as silent, among the facts and in the course of the day")
    func silencedTime() async throws {
        let f = try await Fixture([try rule(.risesAbove, [.value: .number(190)])])
        await f.price(185)
        await f.price(191)
        await f.settle()
        await f.price(185)
        await pass(400, f)
        f.store.setAlertsQuiet(.untilNineAMET(from: f.clock.now))
        await f.settle()
        await f.price(185)
        await f.price(191)
        await f.settle()
        #expect(try f.rule().sounds.map { $0.wasSilenced ?? false } == [false, true])
        let page = NotificationsViewModel(store: f.store)
        let entry = try #require(f.store.notificationEntries.first { $0.item.id.hasPrefix("alert-") })
        page.chooseCategory(.all)
        await page.select(entry.id)
        let reader = try #require(page.reader(width: 600))
        #expect(reader.facts.contains { $0.label == "Sound 1" } && reader.facts.contains { $0.label == "Silent 2" }, "\(reader.facts)")
        #expect(reader.timeline.last?.text == "Silent: Do Not Disturb was on", "\(reader.timeline)")
        let chinese = EngineText(localizer: Localizer(choice: .simplifiedChinese), now: f.clock.now)
        #expect(entry.item.facts.filter { $0.label.hasPrefix("Silent") }.allSatisfy { !chinese.fact($0).label.contains("Silent") })
        await f.close()
    }

    @Test("Candles that come late (2188) make the chart say Delayed, also when its quote is of this moment")
    func lateCandlesOnTheChart() async throws {
        let f = try await Fixture([])
        await f.store.selectSymbol("ZZTA", page: .trade, tradeSubView: .chart)
        await f.price(185)
        #expect(await f.store.tradeChartViewModel().quoteHeader.isDelayed == false)
        f.store.market.noteLateCandles(of: Self.zzta, true)
        #expect(await f.store.tradeChartViewModel().quoteHeader.isDelayed)
        f.store.market.noteLateCandles(of: Self.zzta, false)
        #expect(await f.store.tradeChartViewModel().quoteHeader.isDelayed == false)
        await f.close()
    }

    @Test("alerts-5: before IBKR has sent the positions, nobody says that nothing in them needs a look")
    func positionsAwaited() async throws {
        let f = try await Fixture([])
        let page = NotificationsViewModel(store: f.store)
        await f.send(.positionsUpdated(accountId: OtherMarketBroker.accountId, positions: []))
        #expect(f.store.arePositionsKnown && page.risksEmptyText.hasPrefix("Nothing in your positions") && page.riskCountText == "0")
        await f.lose()
        #expect(!f.store.arePositionsKnown && page.risksEmptyText == f.store.localizer.string("portfolio.positionsAwaited"))
        #expect(page.riskCountText == nil, "Nobody can count them.")
        await f.close()
    }
}
