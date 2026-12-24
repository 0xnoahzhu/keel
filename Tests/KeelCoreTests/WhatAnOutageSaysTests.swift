import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// The line above the pages after an outage, and what the search for missed alerts finds (`PLAN.md` A99, `REH-X9`, `REH-C11`).
@MainActor
@Suite("A99: what is said after an outage")
struct WhatAnOutageSaysTests {
    private static let start = OtherMarketBroker.referenceNow
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")

    @MainActor
    private final class Fixture {
        let clock = TestClock(now: WhatAnOutageSaysTests.start)
        let broker: OtherMarketBroker
        let root: URL
        let store: KeelStore
        let sounds = SilentSoundOutput()

        init(_ rules: [AlertRule] = []) async throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a99-\(UUID().uuidString)", isDirectory: true)
            let disk = try DiskStore(rootDirectory: root)
            try await disk.noteMarketsAreApart()
            try await disk.saveAlerts(rules, for: OtherMarketBroker.accountId)
            broker = OtherMarketBroker(clock: clock, mode: .silent)
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent(sound: sounds))
            try await store.start()
            store.startAlertClock()
            await settle()
        }

        func settle() async { for _ in 0..<40 { await store.flushBrokerEvents() } }

        func price(_ last: Double) async {
            await broker.emit(.quoteUpdated(contractId: zzta.id, quote: Quote(
                symbol: zzta.symbol, last: last, high: 181, low: 177, previousClose: 178, feedKind: .live, lastTradeTimestamp: clock.now
            )))
            await settle()
        }

        func lose(at lostAt: Date) async {
            await broker.emit(.connectionChanged(.reconnecting(lostAt: lostAt, attempt: 1)))
            await settle()
        }

        func comeBack(lostAt: Date, bars: Int = 0, fills: Int = 0, fillsWereRead: Bool = true) async {
            await broker.emit(.connectionChanged(await broker.connectionState()))
            await broker.emit(.outageRecovered(BrokerOutageRecoverySummary(
                lostAt: lostAt, restoredAt: clock.now, backfilledBarsCount: bars, missedFillsCount: fills, fillsWereRead: fillsWereRead
            )))
            await settle()
        }

        var body: String { if case .restored(_, _, _, let body, _)? = store.connectionBanner { body } else { "none" } }

        /// Seconds of the test clock, one by one.
        func pass(_ seconds: Int) async {
            for _ in 0..<seconds {
                clock.advance(seconds: 1)
                await settle()
            }
        }

        func interrupt(for seconds: Int) async {
            let lostAt = clock.now
            await lose(at: lostAt)
            await pass(seconds)
            await comeBack(lostAt: lostAt)
        }

        func entries() async throws -> [NotificationItem] {
            try await store.notificationStore.allEntries(for: OtherMarketBroker.accountId).map(\.item).filter { $0.kind == .connection }
        }

        /// The list of the page has an entry a moment after the disk has it.
        func listed(_ id: String) async {
            for _ in 0..<500 where !store.notificationEntries.contains(where: { $0.id == id }) {
                await settle()
                try? await Task.sleep(for: .milliseconds(5))
            }
        }

        func close() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func above(_ level: Double) throws -> AlertRule {
        try AlertRule(
            id: "a", subject: .symbol(Self.zzta), condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(level)]),
            hours: .allSessions, createdAt: Self.start.addingTimeInterval(-86_400)
        )
    }

    @Test("Only what was missed is named, one is one, and nothing is called complete that is not", arguments: [
        (0, 0, true, "The connection was down for 0:34. Nothing was missed."),
        (0, 1, true, "The connection was down for 0:34. Caught up: 1 fill."),
        (0, 2, true, "The connection was down for 0:34. Caught up: 2 fills."),
        (1, 0, true, "The connection was down for 0:34. Caught up: 1 one-minute bar, no fills while away."),
        (3, 1, true, "The connection was down for 0:34. Caught up: 3 one-minute bars and 1 fill."),
        (0, 0, false, "The connection was down for 0:34. The fills could not be read yet.")
    ])
    func counts(bars: Int, fills: Int, wereRead: Bool, body: String) async throws {
        let f = try await Fixture()
        let lostAt = f.clock.now
        await f.lose(at: lostAt)
        f.clock.advance(seconds: 34)
        await f.comeBack(lostAt: lostAt, bars: bars, fills: fills, fillsWereRead: wereRead)
        #expect(f.body == body)
        await f.close()
    }

    @Test("A price that came and went in the first minute is told, and the line counts it")
    func missed() async throws {
        let f = try await Fixture([try above(192)])
        await f.price(187)
        let minute = Date(timeIntervalSince1970: (f.clock.now.timeIntervalSince1970 / 60).rounded(.down) * 60)
        let lostAt = f.clock.now
        await f.broker.setBars([
            Bar(timestamp: minute.addingTimeInterval(-60), open: 187, high: 187, low: 187, close: 187, volume: 1, interval: .minute1),
            Bar(timestamp: minute, open: 187, high: 195, low: 187, close: 187, volume: 1, interval: .minute1)
        ], for: Self.zzta.symbol, interval: .minute1)
        f.clock.advance(seconds: 15)
        await f.lose(at: lostAt)
        #expect(f.store.lastDisconnectedAt == lostAt && f.store.alertEngineState.disconnectedAt == lostAt)
        f.clock.advance(seconds: 19)
        await f.comeBack(lostAt: lostAt)
        await f.price(187)
        // The line leaves after a minute of the clock: the search gets real time before the clock moves on.
        for _ in 0..<11 where !f.body.contains("came true") {
            f.clock.advance(seconds: 5)
            for _ in 0..<100 where !f.body.contains("came true") {
                await f.settle()
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        #expect(f.body == "The connection was down for 0:34. No fills while away. 1 alert came true meanwhile.")
        let entries = try await f.store.notificationStore.allEntries(for: OtherMarketBroker.accountId).map(\.item)
        #expect(entries.filter { $0.id.hasPrefix("missed-outage") }.count == 1)
        await f.close()
    }

    @Test("A history that does not answer: the line says that the alerts are not looked up")
    func notLookedUp() async throws {
        let f = try await Fixture([try above(192)])
        await f.price(187)
        await f.broker.failBars(for: Self.zzta.symbol, interval: .minute1, with: .gatewayError(code: 366, message: "The history did not answer in time"))
        let lostAt = f.clock.now
        await f.lose(at: lostAt)
        f.clock.advance(seconds: 34)
        await f.comeBack(lostAt: lostAt)
        #expect(f.body.contains("What the alerts missed is not looked up yet") && !f.body.contains("Nothing was missed"))
        await f.close()
    }

    @Test("Reconnect Now shows its try, and then that it did not reach anybody")
    func ownTry() async throws {
        let f = try await Fixture()
        await f.lose(at: f.clock.now)
        @MainActor func line() -> (String, String) {
            if case .lost(_, _, _, _, let said, let button, _)? = f.store.connectionBanner { (said, button) } else { ("", "none") }
        }
        #expect(line() == ("Trying to reconnect: attempt 1.", "Reconnect Now"))
        await f.store.tryToReconnect {
            #expect(line() == ("Keel is connecting to IB Gateway.", ""))
            return false
        }
        #expect(line() == ("Attempt 1 did not reach it. Keel tries again by itself.", "Reconnect Now"))
        await f.broker.emit(.connectionChanged(.reconnecting(lostAt: f.clock.now, attempt: 2)))
        await f.settle()
        #expect(line().0 == "Trying to reconnect: attempt 2.")
        await f.close()
    }

    @Test("The line of a connection that is back leaves after a minute; its entry goes on telling what was found")
    func lineLeaves() async throws {
        let f = try await Fixture()
        await f.interrupt(for: 34)
        await f.pass(55)
        #expect(f.body == "The connection was down for 0:34. Nothing was missed.")
        await f.pass(10)
        #expect(f.store.connectionBanner == nil)
        let model = NotificationsViewModel(store: f.store)
        model.chooseCategory(.all)
        let id = try #require(try await f.entries().first).id
        await f.listed(id)
        await model.select(id)
        #expect(model.reader(width: 1_000)?.timeline.last?.text == "Nothing was missed")

        // The line of the second one is not taken away by the time of the first.
        await f.interrupt(for: 8)
        await f.pass(30)
        await f.interrupt(for: 8)
        await f.pass(40)
        #expect(f.body == "The connection was down for 0:08. Nothing was missed.")
        await f.close()
    }

    @Test("PRF-fates-20: the line waits while the pointer is over the positions, and on no other page")
    func lineWaitsForThePointer() async throws {
        let f = try await Fixture()
        await f.store.navigate(to: .portfolio)
        await f.interrupt(for: 34)
        f.store.setPortfolioPositionsHovered(true)
        await f.pass(80)
        #expect(f.body == "The connection was down for 0:34. Nothing was missed.")
        f.store.setPortfolioPositionsHovered(false)
        await f.pass(10)
        #expect(f.store.connectionBanner == nil)

        // Another page by a key, with the pointer where it was: nothing lies under it that could be hit by mistake.
        f.store.setPortfolioPositionsHovered(true)
        await f.interrupt(for: 34)
        await f.store.navigate(to: .trade)
        await f.pass(70)
        #expect(f.store.connectionBanner == nil)
        await f.close()
    }

    @Test("Interruptions within ten minutes are one entry with their number, and a hiccup is not heard")
    func oneEntry() async throws {
        let f = try await Fixture()
        let first = PhraseBook.easternClockLabel(for: f.clock.now)
        for count in 1...3 {
            await f.interrupt(for: 1)
            #expect(try await f.entries().count == 1, "\(count)")
            await f.pass(20)
        }
        #expect(f.sounds.playedCues.isEmpty)
        let entry = try #require(try await f.entries().first)
        #expect(entry.title == "IB Gateway connection lost 3 times" && entry.isUnread)
        #expect(entry.body == "The first time at \(first). Back since \(PhraseBook.easternClockLabel(for: entry.timestamp)).")
        let chinese = EngineText(localizer: Localizer(language: .simplifiedChinese), now: f.clock.now)
        #expect(!chinese.title(of: entry).contains("lost") && chinese.title(of: entry).contains("3"))
        #expect(!chinese.body(of: entry).contains("time") && chinese.body(of: entry).contains(first))
        let model = NotificationsViewModel(store: f.store)
        model.chooseCategory(.all)
        await f.listed(entry.id)
        await model.select(entry.id)
        #expect(model.reader(width: 1_000)?.timeline.first?.text == "3 interruptions since \(first). The last one:")
        let steps = model.reader(width: 1_000)?.timeline.map(\.text) ?? []
        #expect(steps.contains("The connection to IB Gateway ended") && !steps.contains { $0.contains("1100") || $0.contains("1101") }, "\(steps)")

        // One that lasts is heard, once.
        await f.interrupt(for: 20)
        #expect(f.sounds.playedCues == [.connectionLost])
        #expect(try await f.entries().map(\.title) == ["IB Gateway connection lost 4 times"])

        // Ten minutes later it is another story.
        await f.pass(601)
        await f.interrupt(for: 3)
        #expect(try await f.entries().map(\.title) == ["IB Gateway connection lost for 0:03", "IB Gateway connection lost 4 times"])
        #expect(f.sounds.playedCues.count == 1)
        await f.close()
    }

    @Test("The lock screen's quarters of an hour out of minutes")
    func lockCandles() {
        let quarter = Date(timeIntervalSince1970: 1_796_409_000)
        let minutes = (7..<40).map { minute in
            Bar(timestamp: quarter.addingTimeInterval(Double(minute) * 60), open: Double(minute), high: Double(minute) + 2, low: Double(minute) - 1,
                close: Double(minute) + 1, volume: 10, interval: .minute1)
        }
        let folded = LockCandles.folded(minutes)
        #expect(folded.map(\.timestamp) == [900, 1_800].map { quarter.addingTimeInterval($0) }, "The first one has only its end.")
        #expect(folded[0].open == 15 && folded[0].close == 30 && folded[0].high == 31 && folded[0].low == 14 && folded[0].volume == 150)
    }
}
