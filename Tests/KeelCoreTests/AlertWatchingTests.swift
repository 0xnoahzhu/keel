import Foundation
import Testing
import KeelDomain
import KeelStorage
import KeelTestSupport
@testable import KeelCore

/// The store gives the alert engine only what is true now, and tells what was missed (`PLAN.md` A37). The names carry the findings of
/// `CODE-1.md`. The broker is silent: every number comes from the test.
@MainActor
@Suite("KeelCore A37 — What the Store Tells the Alert Engine")
struct AlertWatchingTests {
    private static let start = OtherMarketBroker.referenceNow
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")
    private static let brmx = OtherMarketBroker.contract(for: "BRMX")

    private struct Fixture {
        let clock: TestClock
        let broker: OtherMarketBroker
        let store: KeelStore
        let view: NotificationsViewModel
        let root: URL

        @MainActor func send(_ events: BrokerEvent...) async {
            for event in events { await broker.emit(event) }
            await store.flushBrokerEvents()
        }

        @MainActor func price(_ last: Double, of contract: Contract = zzta, close: Double = 178) async {
            await send(.quoteUpdated(contractId: contract.id, quote: Quote(
                symbol: contract.symbol, last: last, high: 181, low: 177, previousClose: close, feedKind: .live, lastTradeTimestamp: clock.now
            )))
        }

        @MainActor func rule(_ id: String = "a") throws -> AlertRule {
            try #require(store.alertEngineState.rules.first { $0.id == id })
        }

        var connected: BrokerConnectionState {
            .connected(accountId: OtherMarketBroker.accountId, mode: .paper, serverVersion: 228, readOnly: false, farms: [])
        }

        /// The entries that tell what was missed.
        @MainActor var missed: [StoredNotificationEntry] {
            store.notificationEntries.filter { $0.item.id.hasPrefix("missed-") }
        }

        @MainActor func close() async {
            view.stop()
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    /// A store that was closed at `closed`, if given, and has `rules` in its file.
    private func open(
        _ rules: [AlertRule] = [], at now: Date = start, closed: Date? = nil, bars: [Bar] = [], daily: [Bar] = [], settings: KeelSettings? = nil,
        positions: [Position]? = nil
    ) async throws -> Fixture {
        let clock = TestClock(now: closed ?? now)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a37-\(UUID().uuidString)", isDirectory: true)
        let disk = try DiskStore(rootDirectory: root)
        if let settings { try await disk.writeJSON(settings, to: disk.settingsFileURL) }
        // The alerts are those of the Gateway already (H03).
        try await disk.noteMarketsAreApart()
        try await disk.saveAlerts(rules, for: OtherMarketBroker.accountId)
        let broker = OtherMarketBroker(clock: clock, mode: .silent)
        await broker.setBars(bars, for: "ZZTA", interval: .minute1)
        await broker.setBars(daily, for: "ZZTA", interval: .day1)
        if let positions { await broker.setPositions(positions) }
        func makeStore() throws -> KeelStore {
            try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
        }
        if closed != nil {
            let before = try makeStore()
            try await before.start()
            await before.shutdown()
            clock.setNow(now)
        }
        let store = try makeStore()
        try await store.start()
        let view = NotificationsViewModel(store: store)
        view.start()
        let fixture = Fixture(clock: clock, broker: broker, store: store, view: view, root: root)
        await settle(fixture)
        return fixture
    }

    private func settle(_ f: Fixture) async {
        for _ in 0..<40 { await f.store.flushBrokerEvents() }
    }

    private func make(
        _ kind: AlertKindId, _ parameters: AlertParameterValues, id: String = "a", subject: AlertSubject = .symbol(zzta),
        repeats: AlertRepeatRule = .onlyOnce, isEnabled: Bool = true
    ) throws -> AlertRule {
        try AlertRule(
            id: id, subject: subject, condition: AlertCondition(kind: kind, parameters: parameters), repeatRule: repeats,
            hours: .allSessions, isEnabled: isEnabled, createdAt: Self.start.addingTimeInterval(-30 * 86_400)
        )
    }

    private func bars(_ closes: [Double], from start: Date) -> [Bar] {
        closes.enumerated().map { index, close in
            let open = index == 0 ? close : closes[index - 1]
            return Bar(
                timestamp: start.addingTimeInterval(Double(index) * 60), open: open, high: max(open, close), low: min(open, close),
                close: close, volume: 1_000, interval: .minute1
            )
        }
    }

    // MARK: - keeping-5

    private func loseConnection(_ f: Fixture, minutes: Double) async {
        await f.send(.connectionChanged(.reconnecting(lostAt: f.clock.now, attempt: 1)))
        f.clock.advance(by: .seconds(minutes * 60))
        await f.send(.connectionChanged(f.connected))
        await settle(f)
    }

    @Test("After an outage an alert is measured on new prices and says what happened (keeping-5)")
    func outage() async throws {
        let f = try await open([
            try make(.risesAbove, [.value: .number(185)]),
            try make(.fastRise, [.value: .number(1.5), .windowMinutes: .number(5)], id: "fast", repeats: .everyTime)
        ])
        await f.price(180)
        await loseConnection(f, minutes: 12)
        #expect(f.store.alertEngineState.rules.allSatisfy { $0.sounds.isEmpty })
        f.clock.advance(by: .seconds(1))
        await f.price(185.4)
        for step in 0..<35 {
            f.clock.advance(by: .seconds(step == 0 ? 9 : 10))
            await f.price(185.4)
        }
        #expect(try f.rule().sounds.count == 1)
        #expect(f.store.alertEngineState.notifications.contains { $0.body.contains("while the connection was down") })
        #expect(try f.rule("fast").sounds.isEmpty)
        await f.close()
    }

    // MARK: - keeping-6

    @Test("An alert that is turned on before its symbol has a quote waits for the next crossing (keeping-6)")
    func turnedOnWithoutQuote() async throws {
        let f = try await open([try make(.risesAbove, [.value: .number(50)], isEnabled: false)])
        try await f.store.setAlertEnabled(id: "a", true)
        await settle(f)
        await f.price(52)
        #expect(try f.rule().sounds.isEmpty)
        await f.price(49.5)
        await f.price(50.1)
        await f.price(50.2)
        #expect(try f.rule().sounds.count == 1)
        await f.close()
    }

    // MARK: - keeping-7

    @Test("Undo of a changed note keeps the sound and the record (keeping-7)")
    func undoOfNote() async throws {
        let f = try await open([try make(.risesAbove, [.value: .number(185)])])
        await f.price(183)
        let old = try f.rule()
        _ = try await f.store.saveAlert(
            editing: "a", subject: old.subject, condition: old.condition, repeatRule: old.repeatRule, hours: old.hours, note: "Look",
            context: AlertSubjectContext(subject: old.subject, currentTradeDate: SessionSchedule.usEquities.tradeDate(at: f.clock.now))
        )
        await f.price(185.02)
        let heard = try f.rule().sounds
        let told = f.store.alertEngineState.notifications.count
        #expect(heard.count == 1)
        await f.price(186)
        _ = try await f.store.undoStack.undo()
        #expect(try f.rule().note.isEmpty)
        await f.price(186.1)
        #expect(try f.rule().sounds == heard)
        #expect(f.store.alertEngineState.notifications.count == told)
        #expect(try f.rule().isEnabled == false)
        await f.close()
    }

    @Test("A deleted alert that Undo brings back past its level does not sound (keeping-7)")
    func undoOfDelete() async throws {
        let f = try await open([try make(.risesAbove, [.value: .number(185)])])
        await f.price(183)
        try await f.store.deleteAlert(id: "a")
        await f.price(186)
        _ = try await f.store.undoStack.undo()
        await f.price(186.1)
        #expect(try f.rule().sounds.isEmpty)
        #expect(try f.rule().isEnabled)
        await f.close()
    }

    // MARK: - keeping-9

    private func position(_ price: Double, quantity: Int = 400) throws -> Position {
        try Position(
            id: Self.zzta.id, accountId: OtherMarketBroker.accountId, contract: Self.zzta, quantity: Decimal(quantity), averagePrice: 178,
            marketPrice: price, previousClose: 178, dayPnL: 0, unrealizedPnL: Double(quantity) * (price - 178), realizedPnL: 0
        )
    }

    @Test("The alerts of a closed position end (keeping-9)")
    func closedPosition() async throws {
        let f = try await open([
            try make(.positionPnLBelow, [.value: .number(-2_000)], subject: .stockPosition(try position(178))),
            try make(.fallsBelow, [.value: .number(175)], id: "price")
        ])
        await f.broker.setPositions([try position(178)])
        await f.price(178)
        await f.broker.setPositions([])
        await f.store.flushBrokerEvents()
        await f.price(172)
        #expect(try f.rule().sounds.isEmpty)
        #expect(try f.rule().isEnabled == false)
        #expect(try f.rule().offReason == AlertOffReason.positionClosed)
        #expect(try f.rule("price").sounds.count == 1)
        await f.close()
    }

    @Test("A slow Gateway that names no position at the start does not end the alerts on them")
    func positionNotYetNamed() async throws {
        let f = try await open([try make(.positionPnLBelow, [.value: .number(-2_000)], subject: .stockPosition(try position(178)))], positions: [])
        await f.price(178)
        #expect(try f.rule().isEnabled)
        await f.close()
    }

    // MARK: - keeping-11

    @Test("What was crossed while Keel was closed is told once and silently (keeping-11)")
    func closedGap() async throws {
        let closed = Self.start.addingTimeInterval(-3_600)
        let there = bars([186, 188, 191, 189, 187], from: closed.addingTimeInterval(600))
        let f = try await open([try make(.risesAbove, [.value: .number(190)])], closed: closed, bars: there)
        #expect(f.missed.count == 1)
        #expect(f.missed.first?.item.body.hasPrefix("While Keel was closed") == true)
        #expect(f.missed.first?.item.body.contains("190") == true)
        #expect(try f.rule().sounds.isEmpty)
        #expect(try f.rule().isEnabled)
        #expect(try f.rule().missedWhileClosedSummary != nil)
        await f.close()

        var settings = KeelSettings()
        settings.alertConfiguration.scanMissedWhileClosed = false
        let off = try await open([try make(.risesAbove, [.value: .number(190)])], closed: closed, bars: there, settings: settings)
        #expect(off.missed.isEmpty)
        await off.close()
    }

    @Test("What came and went while the connection was down is told, and what sounds afterwards is not told twice (keeping-11)")
    func outageGap() async throws {
        let f = try await open([
            try make(.risesAbove, [.value: .number(185)]),
            try make(.risesAbove, [.value: .number(190)], id: "there")
        ])
        await f.price(180)
        await f.broker.setBars(bars([181, 183, 191, 188, 186], from: f.clock.now.addingTimeInterval(60)), for: "ZZTA", interval: .minute1)
        await loseConnection(f, minutes: 12)
        await f.price(186)
        #expect(try f.rule().sounds.count == 1)
        #expect(try f.rule("there").sounds.isEmpty)
        #expect(f.missed.count == 1)
        #expect(f.missed.first?.item.body.hasPrefix("While the connection was down") == true)
        #expect(f.missed.first?.item.body.contains("190") == true)
        #expect(f.missed.first?.item.body.contains("185") == false)
        await f.close()
    }

    // MARK: - keeping-15

    @Test("A reminder sounds at its time without a message of the broker, and a missed one is told (keeping-15)")
    func reminder() async throws {
        let rule = try make(.reminderAtTime, [.value: .choice("close15")], repeats: .onceADay)
        let day = TradeDate(easternCalendarDateOf: Self.start)
        let onTime = try await open([rule], at: day.easternDate(hour: 15, minute: 44))
        for _ in 0..<14 {
            onTime.clock.advance(by: .seconds(5))
            await settle(onTime)
        }
        #expect(try onTime.rule().sounds.count == 1)
        await onTime.close()

        let late = try await open([rule], at: day.easternDate(hour: 18, minute: 0), closed: day.easternDate(hour: 14, minute: 0))
        await late.price(180)
        #expect(try late.rule().sounds.isEmpty)
        #expect(try late.rule().isEnabled)
        #expect(late.missed.count == 1)
        #expect(late.missed.first?.item.body.contains("3:45 PM") == true)
        await late.close()
    }

    // MARK: - Found on the Way

    @Test("A headline sounds for every symbol it names")
    func headlineOfSecondSymbol() async throws {
        let f = try await open([try make(.newHeadline, [:])])
        await f.price(180)
        await f.send(.headlineReceived(NewsHeadline(
            id: "h1", providerCode: "BRFG", providerName: "Briefing", timestamp: f.clock.now, dayOffset: 0, minuteET: 800, timeLabel: "1:20 PM",
            headline: "Two Companies Merge", relatedSymbols: ["BRMX", "ZZTA"]
        )))
        #expect(try f.rule().sounds.count == 1)
        await f.close()
    }

    @Test("The bars of a chart of the regular session do not reach the alerts")
    func barsOfOtherHours() async throws {
        let f = try await open()
        let bar = bars([180], from: Self.start)[0]
        let key = AlertBarSeriesKey(symbol: "ZZTA", interval: .minute5)
        await f.send(.liveBarUpdated(contract: Self.zzta, interval: .minute5, extendedHours: false, bar: bar))
        #expect(f.store.liveBarsBySeries[key] == nil)
        await f.send(.liveBarUpdated(contract: Self.zzta, interval: .minute5, extendedHours: true, bar: bar))
        #expect(f.store.liveBarsBySeries[key]?.count == 1)
        await f.close()
    }

    @Test("After an outage in which IB kept the lines, a new alert hears the first new price")
    func keptLines() async throws {
        let f = try await open([try make(.risesAbove, [.value: .number(190)])])
        await f.price(183)
        let lost = f.clock.now
        await loseConnection(f, minutes: 2)
        await f.send(.outageRecovered(BrokerOutageRecoverySummary(
            lostAt: lost, restoredAt: f.clock.now, retryAttempts: 1, backfilledBarsCount: 0, missedFillsCount: 0,
            subscriptionsPreservedByGateway: true
        )))
        try await f.store.addOrReplaceAlertRule(try make(.risesAbove, [.value: .number(185)], id: "new"))
        await f.price(185.4)
        #expect(try f.rule("new").sounds.count == 1)
        #expect(try f.rule().sounds.isEmpty)
        await f.close()
    }

    @Test("Nothing is measured on a price whose line is gone; what was crossed meanwhile sounds with the first new price")
    func lostLine() async throws {
        let f = try await open([try make(.risesAbove, [.value: .number(185)])])
        await f.price(180)
        #expect(f.store.makeCurrentAlertMarketSnapshot().quotesBySymbol["ZZTA"]?.last == 180)
        for hasLine in [false, true] {
            await f.broker.emitLine(.quote, of: Self.zzta, hasLine: hasLine)
            await settle(f)
            #expect(f.store.makeCurrentAlertMarketSnapshot().quotesBySymbol["ZZTA"] == nil)
        }
        #expect(try f.rule().sounds.isEmpty)
        await f.price(185.4)
        #expect(try f.rule().sounds.count == 1)
        await f.close()
    }

    @Test("What was crossed while the Mac slept is told, and nothing sounds when it wakes")
    func sleepOfTheMac() async throws {
        let f = try await open([try make(.risesAbove, [.value: .number(190)]), try make(.risesAbove, [.value: .number(185)], id: "low")])
        await f.price(183)
        await f.broker.setBars(bars([183, 188, 191, 187, 187], from: f.clock.now.addingTimeInterval(60)), for: "ZZTA", interval: .minute1)
        await f.store.macWillSleep()
        f.clock.advance(by: .seconds(1_800))
        f.store.macDidWake()
        await settle(f)
        await f.price(187)
        #expect(f.store.alertEngineState.rules.allSatisfy { $0.sounds.isEmpty })
        #expect(f.missed.count == 1)
        #expect(f.missed.first?.item.body.contains("190") == true)
        #expect(f.missed.first?.item.body.contains("185") == true)
        await f.price(190.5)
        #expect(try f.rule().sounds.count == 1)
        await f.close()
    }

    @Test("Before the open an alert on today's high knows the bars of today, not the high that IB still names")
    func highBeforeTheOpen() async throws {
        let day = TradeDate(easternCalendarDateOf: Self.start)
        let f = try await open(at: day.easternDate(hour: 8, minute: 0), bars: bars([178, 180, 179], from: day.easternDate(hour: 7, minute: 0)))
        await f.price(178)
        try await f.store.addOrReplaceAlertRule(try make(.breaksTodayHigh, [:]))
        await settle(f)
        await f.price(179.5)
        #expect(try f.rule().sounds.isEmpty)
        // IB still names 181, the high of the day before.
        await f.price(180.2)
        #expect(try f.rule().sounds.count == 1)
        await f.close()
    }
}
