import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// `A74`, `DISK-1`, `DISK-2`, `DISK-3` and `DISK-7`: an alert that could not be looked up waits, says so, and is looked up when the
/// history answers; nothing sounds from a guess, and a price that crosses nothing writes no file.
@MainActor
@Suite("KeelCore A74 — Alerts That Could Not Be Looked Up")
struct AlertsNotLookedUpTests {
    private static let start = OtherMarketBroker.referenceNow
    private static let day = OtherMarketBroker.referenceTradeDate
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")
    private static let brmx = OtherMarketBroker.contract(for: "BRMX")
    private static let silence = BrokerError.gatewayError(code: 366, message: "The history did not answer in time")

    @MainActor
    private final class Fixture {
        let clock: TestClock
        let broker: OtherMarketBroker
        let disk: DiskStore
        let root: URL
        var store: KeelStore

        init(_ rules: [AlertRule], at now: Date, watchedUntil: Date?, accountUntil: Date? = nil) async throws {
            clock = TestClock(now: now)
            root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a74-\(UUID().uuidString)", isDirectory: true)
            disk = try DiskStore(rootDirectory: root)
            try await disk.noteMarketsAreApart()
            try await disk.saveAlerts(rules, for: OtherMarketBroker.accountId)
            broker = OtherMarketBroker(clock: clock, mode: .silent)
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
            if let watchedUntil {
                struct Watched: Encodable { let date: Date; let accounts: [AccountNumber: Date]? }
                let accounts = accountUntil.map { [OtherMarketBroker.accountId: $0] }
                try await disk.writeJSON(Watched(date: watchedUntil, accounts: accounts), to: store.watchedFileURL)
            }
        }

        func start() async throws {
            try await store.start()
            // The bell does this in the app.
            store.startAlertClock()
            await settle()
        }

        func settle() async {
            for _ in 0..<40 { await store.flushBrokerEvents() }
        }

        func restart() async throws {
            await store.shutdown()
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
            try await start()
        }

        /// Lets the clock go on in steps of the alert clock.
        func wait(_ seconds: Int) async {
            for _ in 0..<(seconds / 5) {
                clock.advance(by: .seconds(5))
                for _ in 0..<4 { await store.flushBrokerEvents() }
            }
            await settle()
        }

        func price(_ last: Double, of contract: Contract = zzta) async {
            await broker.emit(.quoteUpdated(contractId: contract.id, quote: Quote(
                symbol: contract.symbol, last: last, high: 181, low: 177, previousClose: 178, feedKind: .live, lastTradeTimestamp: clock.now
            )))
            await store.flushBrokerEvents()
        }

        func rule(_ id: String = "a") throws -> AlertRule { try #require(store.alertEngineState.rules.first { $0.id == id }) }

        func missed() async throws -> [String] {
            try await store.notificationStore.allEntries(for: OtherMarketBroker.accountId).map(\.item).filter { $0.id.hasPrefix("missed-") }.map(\.body)
        }

        func close() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func make(
        _ kind: AlertKindId, _ parameters: AlertParameterValues, id: String = "a", subject: AlertSubject = .symbol(zzta),
        repeats: AlertRepeatRule = .onlyOnce
    ) throws -> AlertRule {
        try AlertRule(
            id: id, subject: subject, condition: AlertCondition(kind: kind, parameters: parameters), repeatRule: repeats,
            hours: .allSessions, isEnabled: true, createdAt: Self.start.addingTimeInterval(-30 * 86_400)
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

    // MARK: - DISK-2

    @Test("While the history of one of two symbols does not answer, the other is told, and the missing crossing is told once when it answers")
    func historyOfOneSymbolFails() async throws {
        let closed = Self.start.addingTimeInterval(-3_600)
        let there = bars([186, 188, 191, 189, 187], from: closed.addingTimeInterval(600))
        let f = try await Fixture([
            try make(.risesAbove, [.value: .number(190)]),
            try make(.risesAbove, [.value: .number(190.5)], id: "b", subject: .symbol(Self.brmx)),
        ], at: Self.start, watchedUntil: closed)
        await f.broker.setBars(there, for: "ZZTA", interval: .minute1)
        await f.broker.setBars(there, for: "BRMX", interval: .minute1)
        await f.broker.failBars(for: "BRMX", interval: .minute1, with: Self.silence)
        try await f.start()
        var told = try await f.missed()
        #expect(told.count == 1 && told[0].contains("ZZTA") && !told[0].contains("BRMX"), "\(told)")

        await f.price(180)
        await f.price(180, of: Self.brmx)
        #expect(f.store.alertStatusLines()["b"]?.hasPrefix("Missed alerts not checked yet") == true, "\(f.store.alertStatusLines())")
        #expect(f.store.alertStatusLines()["a"]?.hasPrefix("Missed alerts not checked yet") == false)
        // Keel itself holds the question back (`A100`): it says so, and never that IBKR does not answer.
        let until = f.store.clock.now.addingTimeInterval(300)
        f.store.alertWatch.attention?.waits(until: until)
        #expect(f.store.alertStatusLines()["b"]
            == "Missed alerts not checked yet: Keel asks IBKR for the candles again at about \(EasternWallTime(date: until).timeLabel)")
        f.store.alertWatch.attention?.waits(until: nil)
        #expect(f.store.alertStatusLines()["b"] == KeelStore.notLookedUpStatus)

        // Keel is quit and opened again before the history answers: it still knows what it has not looked up.
        await f.wait(120)
        try await f.restart()
        #expect(try await f.missed().count == 1)

        await f.broker.failBars(for: "BRMX", interval: .minute1, with: nil)
        await f.wait(900)
        told = try await f.missed()
        #expect(told.count == 2 && told.contains { $0.contains("BRMX") && $0.contains("190.5") && !$0.contains("ZZTA") }, "\(told)")
        await f.price(180, of: Self.brmx)
        #expect(f.store.alertStatusLines()["b"]?.hasPrefix("Missed alerts not checked yet") == false)

        await f.wait(900)
        try await f.restart()
        #expect(try await f.missed().count == 2, "It is told once.")
        #expect(f.store.alertEngineState.rules.allSatisfy { $0.sounds.isEmpty })
        await f.close()
    }

    @Test("REH-X7: when the history or the connection is back, what was not looked up is looked up at once, not after the pause", arguments: [true, false])
    func atOnce(isFarm: Bool) async throws {
        let closed = Self.start.addingTimeInterval(-3_600)
        let f = try await Fixture([try make(.risesAbove, [.value: .number(190)])], at: Self.start, watchedUntil: closed)
        await f.broker.setBars(bars([186, 188, 191, 189, 187], from: closed.addingTimeInterval(600)), for: "ZZTA", interval: .minute1)
        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: Self.silence)
        try await f.start()
        // Five questions without an answer: the next one would come after five minutes.
        await f.wait(600)
        #expect(try #require(f.store.alertWatch.nextLook).timeIntervalSince(f.clock.now) > 60)
        #expect(try await f.missed().isEmpty)
        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: nil)
        if isFarm {
            func farm(_ state: BrokerFarmConnectivity) -> BrokerDataFarmStatus {
                BrokerDataFarmStatus(name: "ushmds", connectivity: state, statusCode: state == .broken ? 2_105 : 2_106, detail: "")
            }
            f.store.market.historyFarmChanged([farm(.broken)])
            #expect(try await f.missed().isEmpty)
            f.store.market.historyFarmChanged([farm(.connected)])
        } else {
            f.store.alertWatch.gap = AlertWatching.Gap(start: f.clock.now, isOutage: true)
            f.store.searchForMissedAlerts()
        }
        await f.settle()
        #expect(try await f.missed().count == 1)
        #expect(f.store.alertWatch.nextLook == nil && f.store.alertWatch.notLookedUp.isEmpty)
        await f.close()
    }

    @Test("An alert that was changed or turned off while the history was away is not told for what its former level missed")
    func changedMeanwhile() async throws {
        let closed = Self.start.addingTimeInterval(-3_600)
        let f = try await Fixture([try make(.risesAbove, [.value: .number(195)])], at: Self.start, watchedUntil: closed)
        await f.broker.setBars(bars([186, 188, 191, 189, 187], from: closed.addingTimeInterval(600)), for: "ZZTA", interval: .minute1)
        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: Self.silence)
        try await f.start()
        try await f.store.addOrReplaceAlertRule(try make(.risesAbove, [.value: .number(190)]))
        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: nil)
        await f.wait(900)
        #expect(try await f.missed().isEmpty)
        await f.close()
    }

    @Test("An alert that has sounded since says so, although the stretch before was not looked up")
    func soundedMeanwhile() async throws {
        let closed = Self.start.addingTimeInterval(-3_600)
        let f = try await Fixture(
            [try make(.risesAbove, [.value: .number(190)], repeats: .everyTime)], at: Self.start, watchedUntil: closed
        )
        await f.broker.setBars(bars([186, 188, 191, 189, 187], from: closed.addingTimeInterval(600)), for: "ZZTA", interval: .minute1)
        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: Self.silence)
        try await f.start()
        await f.price(189)
        #expect(f.store.alertStatusLines()["a"]?.hasPrefix("Missed alerts not checked yet") == true, "\(f.store.alertStatusLines())")
        await f.price(191)
        #expect(try f.rule().sounds.count == 1)
        #expect(f.store.alertStatusLines()["a"]?.hasPrefix("Sounded") == true, "\(f.store.alertStatusLines())")
        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: nil)
        await f.wait(900)
        #expect(try await f.missed().isEmpty)
        #expect(f.store.alertWatch.nextLook == nil && f.store.alertWatch.looks == 0, "Nothing is waited for any more.")
        await f.close()
    }

    @Test("When the Mac falls asleep while Keel is still looking back, what happens during the sleep is told too")
    func sleepDuringSearch() async throws {
        let f = try await Fixture([try make(.risesAbove, [.value: .number(190)])], at: Self.start, watchedUntil: Self.start.addingTimeInterval(-60))
        await f.broker.setBars([], for: "ZZTA", interval: .minute1)
        try await f.start()
        await f.price(186)

        f.store.alertWatch.gap = AlertWatching.Gap(start: f.clock.now, isOutage: true)
        f.store.searchForMissedAlerts()
        await f.store.macWillSleep()
        await f.settle()
        #expect(f.store.alertWatch.gap != nil)
        await f.broker.setBars(bars([186, 188, 191, 189, 187], from: Self.start.addingTimeInterval(600)), for: "ZZTA", interval: .minute1)
        f.clock.advance(by: .seconds(3_600))
        f.store.macDidWake()
        await f.settle()
        let told = try await f.missed()
        #expect(told.count == 1 && told[0].contains("ZZTA"), "\(told)")
        await f.close()
    }

    // MARK: - DISK-3

    @Test("While the bars of the day do not come, an alert on today's high waits and does not take the present price for the high")
    func highOfTodayWaits() async throws {
        let early = Self.day.easternDate(hour: 5, minute: 0)
        let f = try await Fixture([try make(.breaksTodayHigh, [:])], at: early, watchedUntil: early.addingTimeInterval(-600))
        await f.broker.setBars(bars([178, 183, 179], from: Self.day.easternDate(hour: 4, minute: 30)), for: "ZZTA", interval: .minute1)
        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: Self.silence)
        try await f.start()
        await f.price(180)
        await f.price(180.01)
        await f.price(181.5)
        #expect(try f.rule().sounds.isEmpty)
        #expect(f.store.alertStatusLines()["a"]?.hasPrefix("Missed alerts not checked yet") == true, "\(f.store.alertStatusLines())")

        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: nil)
        await f.wait(900)
        await f.price(182)
        await f.price(182.9)
        #expect(try f.rule().sounds.isEmpty)
        await f.price(183.2)
        #expect(try f.rule().sounds.count == 1)
        await f.close()
    }

    @Test("A new alert on today's high waits for the bars of the day in the same way")
    func newAlertWaits() async throws {
        let f = try await Fixture([], at: Self.day.easternDate(hour: 5, minute: 0), watchedUntil: nil)
        await f.broker.setBars(bars([178, 183, 179], from: Self.day.easternDate(hour: 4, minute: 30)), for: "ZZTA", interval: .minute1)
        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: Self.silence)
        try await f.start()
        await f.price(180)
        try await f.store.addOrReplaceAlertRule(try make(.breaksTodayHigh, [:]))
        await f.settle()
        await f.price(180.01)
        #expect(try f.rule().sounds.isEmpty)

        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: nil)
        await f.wait(900)
        await f.price(182.5)
        #expect(try f.rule().sounds.isEmpty)
        await f.price(183.5)
        #expect(try f.rule().sounds.count == 1)
        await f.close()
    }

    // MARK: - DISK-7

    @Test("What an alert on a position missed while its account was not signed in is told once when it is back; the other alerts are not told again")
    func accountWasAway() async throws {
        let position = try Position(
            id: Self.zzta.id, accountId: OtherMarketBroker.accountId, contract: Self.zzta, quantity: 400, averagePrice: 178,
            marketPrice: 180, previousClose: 178, dayPnL: 0, unrealizedPnL: 800, realizedPnL: 0
        )
        let f = try await Fixture([
            try make(.positionPnLAbove, [.value: .number(4_000)], id: "position", subject: .stockPosition(position)),
            try make(.risesAbove, [.value: .number(188.5)], id: "common"),
        ], at: Self.start, watchedUntil: Self.start.addingTimeInterval(-1_800), accountUntil: Self.start.addingTimeInterval(-86_400))
        await f.broker.setPositions([position])
        await f.broker.setBars(
            bars([180, 189, 190, 180], from: Self.start.addingTimeInterval(-7_200)) + bars([180, 181], from: Self.start.addingTimeInterval(-900)),
            for: "ZZTA", interval: .minute1
        )
        try await f.start()
        let told = try await f.missed()
        #expect(told.count == 1 && told.first?.hasPrefix("While this account was not signed in") == true, "\(told)")
        #expect(f.store.alertWatch.accountsLeft.isEmpty && f.store.alertWatch.gap == nil)
        #expect(f.store.alertStatusLines()["position"] != "Crossed while Keel was closed", "Keel was not closed then.")
        await f.wait(120)
        try await f.restart()
        #expect(try await f.missed().count == 1)
        await f.close()
    }

    @Test("Keel remembers for each account until when its alerts were watched")
    func accountLeaves() async throws {
        try await TradingStoreFixture.run(login: [CanonicalMarket.accountId, CanonicalMarket.liveAccountId]) { store, clock in
            let paper = try #require(store.shownAccount)
            _ = try await store.saveAlert(
                subject: .symbol(Contract.stock("NVDA")), condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(9_000)]),
                repeatRule: .everyTime, hours: .preMarketToAfterHours, note: "", context: AlertSubjectContext(subject: .symbol(Contract.stock("NVDA")))
            )
            await store.gatewaySignsIn(to: [paper, CanonicalMarket.liveAccountId])
            await store.changeAccount(to: CanonicalMarket.liveAccountId)
            await store.flushBrokerEvents()
            let left = try #require(store.alertWatch.accountsLeft[paper])
            #expect(store.alertWatch.accountsLeft.count == 1)
            await store.saveWatchedUntil()
            let file = try String(contentsOf: store.watchedFileURL, encoding: .utf8)
            #expect(file.contains(paper.text) && file.contains(CanonicalMarket.liveAccountId.text))
            clock.advance(by: .seconds(60))
            #expect(store.alertWatch.accountsLeft[paper] == left)
            await store.changeAccount(to: paper)
            for _ in 0..<60 where store.alertWatch.accountsLeft[paper] != nil { await store.flushBrokerEvents() }
            #expect(store.alertWatch.accountsLeft[paper] == nil && store.alertWatch.accountsLeft.count == 1)
        }
    }

    @Test("When the login changes while Keel is looking back, nothing of the former account is noted for the next, and its time stays")
    func loginChangesDuringSearch() async throws {
        let position = try Position(
            id: Self.zzta.id, accountId: OtherMarketBroker.accountId, contract: Self.zzta, quantity: 400, averagePrice: 178,
            marketPrice: 180, previousClose: 178, dayPnL: 0, unrealizedPnL: 800, realizedPnL: 0
        )
        let f = try await Fixture([
            try make(.positionPnLAbove, [.value: .number(4_000)], id: "position", subject: .stockPosition(position)),
        ], at: Self.start, watchedUntil: Self.start.addingTimeInterval(-60))
        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: nil)
        await f.broker.setBars([], for: "ZZTA", interval: .minute1)
        try await f.start()
        #expect(f.store.alertWatch.gap == nil && f.store.alertWatch.notLookedUp.isEmpty)

        await f.broker.failBars(for: "ZZTA", interval: .minute1, with: Self.silence)
        let asleep = Self.start.addingTimeInterval(-1_800)
        f.store.alertWatch.gap = AlertWatching.Gap(start: asleep, isOutage: false)
        f.store.searchForMissedAlerts()
        f.store.leaveAccount(for: CanonicalMarket.liveAccountId, with: [])
        await f.settle()
        #expect(f.store.alertWatch.notLookedUp.isEmpty, "\(f.store.alertWatch.notLookedUp)")
        #expect(f.store.alertWatch.accountsLeft == [OtherMarketBroker.accountId: asleep])
        #expect(f.store.alertWatch.search == nil && f.store.alertWatch.gap != nil, "It is asked again when the next account is there.")
        await f.close()
    }

    // MARK: - DISK-1

    private func inode(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? Int
    }

    @Test("Prices that cross nothing write the file of the alerts hardly ever; a sound is on the disk at once, and the last values at the end")
    func pricesThatCrossNothing() async throws {
        let f = try await Fixture([try make(.risesAbove, [.value: .number(190)])], at: Self.start, watchedUntil: nil)
        try await f.start()
        let file = f.store.marketDisk.alerts.alertsFileURL
        await f.price(180)
        await f.wait(15)
        var writes = 0
        var last = inode(file)
        for index in 0..<500 {
            await f.price(180 + Double(index % 50) / 100)
            let now = inode(file)
            if now != last { writes += 1 }
            last = now
        }
        #expect(writes <= 1, "\(writes) writes")

        await f.price(191)
        let saved = try await f.disk.loadAlerts(for: OtherMarketBroker.accountId) ?? []
        #expect(saved.first?.sounds.count == 1)
        await f.price(192.25)
        await f.store.shutdown()
        let atTheEnd = try await f.disk.loadAlerts(for: OtherMarketBroker.accountId) ?? []
        #expect(atTheEnd.first?.lastEvaluatedValue == (try f.rule().lastEvaluatedValue))
        try? FileManager.default.removeItem(at: f.root)
    }
}
