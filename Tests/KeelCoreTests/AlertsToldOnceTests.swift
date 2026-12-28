import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain

/// `A107`, point 1 and 6: whatever lies between two prices, an alert that crossed its level is told once, by its sound or as missed.
@MainActor
@Suite("KeelCore A107 — An Alert Is Told Exactly Once")
struct AlertsToldOnceTests {
    private static let start = OtherMarketBroker.referenceNow
    private static let day = OtherMarketBroker.referenceTradeDate
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")
    private static let own = OtherMarketBroker.accountId
    private static let other: AccountNumber = "DU0000099"

    @MainActor
    final class Fixture {
        let clock: TestClock
        let broker: OtherMarketBroker
        let disk: DiskStore
        let root: URL
        var store: KeelStore

        init(_ rules: [AlertRule], at now: Date = AlertsToldOnceTests.start, positions: [Position]? = nil) async throws {
            clock = TestClock(now: now)
            root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a107-\(UUID().uuidString)", isDirectory: true)
            disk = try DiskStore(rootDirectory: root)
            try await disk.noteMarketsAreApart()
            try await disk.saveAlerts(rules, for: own)
            broker = OtherMarketBroker(clock: clock, mode: .silent)
            if let positions { await broker.setPositions(positions) }
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
            try await begin()
        }

        func begin() async throws {
            try await store.start()
            store.startAlertClock()
            await settle()
        }

        func settle() async { for _ in 0..<40 { await store.flushBrokerEvents() } }

        func send(_ event: BrokerEvent) async {
            await broker.emit(event)
            await store.flushBrokerEvents()
        }

        func price(_ last: Double, close: Double = 178) async {
            await send(.quoteUpdated(contractId: zzta.id, quote: Quote(
                symbol: "ZZTA", last: last, high: 220, low: 150, previousClose: close, feedKind: .live, lastTradeTimestamp: clock.now
            )))
        }

        func lose() async { await send(.connectionChanged(.reconnecting(lostAt: clock.now, attempt: 1))) }

        func comeBack() async {
            await send(.connectionChanged(.connected(accountId: own, mode: .paper, serverVersion: 228, readOnly: false, farms: [])))
            await settle()
        }

        func reopen() async throws {
            await store.shutdown()
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
            try await begin()
        }

        func rule(_ id: String = "a") throws -> AlertRule { try #require(store.alertEngineState.rules.first { $0.id == id }) }

        /// How often the alert was told, and by what.
        func told(_ id: String = "a") throws -> (sounds: Int, missed: Int) {
            let entries = store.notificationEntries.filter { $0.item.id.hasPrefix("missed-") }
            return (try rule(id).sounds.count, entries.count)
        }

        func close() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func make(
        _ kind: AlertKindId = .risesAbove, _ value: Double = 190, id: String = "a", hours: AlertHoursChoice = .allSessions,
        subject: AlertSubject = .symbol(zzta), repeats: AlertRepeatRule = .everyTime
    ) throws -> AlertRule {
        try AlertRule(
            id: id, subject: subject, condition: AlertCondition(kind: kind, parameters: [.value: .number(value)]), repeatRule: repeats,
            hours: hours, createdAt: Self.start.addingTimeInterval(-60 * 86_400)
        )
    }

    /// One candle a minute with these closes.
    private func bars(_ closes: [Double], from start: Date) -> [Bar] {
        closes.enumerated().map { index, close in
            let open = index == 0 ? close : closes[index - 1]
            return Bar(
                timestamp: start.addingTimeInterval(Double(index) * 60), open: open, high: max(open, close), low: min(open, close), close: close,
                volume: 1_000, interval: .minute1
            )
        }
    }

    // MARK: - The Table

    enum Between: String, CaseIterable, Sendable {
        case loss, sleep, sleepThenLoss, lossThenSleep, lossInSleep, anotherAccount, twoLosses

        /// Whether the alert still knows its side at the first price after it: only then that price can sound.
        var keepsSide: Bool { self == .loss || self == .twoLosses }
    }

    enum Way: String, CaseIterable, Sendable {
        /// It crossed and is still past its level.
        case stays
        /// It crossed and is back.
        case returns
        /// It is past its level in the last candle, and the first price is below it.
        case turnsAtTheEnd

        var closes: [Double] {
            switch self {
            case .stays, .turnsAtTheEnd: [183, 184, 188, 191, 191] + Array(repeating: 191.5, count: 26)
            case .returns: [183, 184, 191, 188, 187] + Array(repeating: 187, count: 26)
            }
        }

        var firstPrice: Double { self == .stays ? 191.5 : 187 }
    }

    /// Half an hour passes in which nobody watches.
    private func pass(_ between: Between, _ f: Fixture, _ way: Way, _ rules: [AlertRule]) async throws {
        let clock = f.clock
        switch between {
        case .loss:
            await f.lose()
            clock.advance(by: .seconds(1_800))
            await f.comeBack()
        case .sleep:
            await f.store.macWillSleep()
            clock.advance(by: .seconds(1_800))
            f.store.macDidWake()
            await f.settle()
        case .sleepThenLoss:
            await f.store.macWillSleep()
            clock.advance(by: .seconds(1_790))
            f.store.macDidWake()
            await f.lose()
            clock.advance(by: .seconds(10))
            await f.comeBack()
        case .lossThenSleep:
            await f.lose()
            clock.advance(by: .seconds(60))
            await f.store.macWillSleep()
            clock.advance(by: .seconds(1_730))
            f.store.macDidWake()
            clock.advance(by: .seconds(10))
            await f.comeBack()
        case .lossInSleep:
            await f.store.macWillSleep()
            await f.lose()
            clock.advance(by: .seconds(1_800))
            f.store.macDidWake()
            await f.comeBack()
        case .anotherAccount:
            await f.lose()
            f.store.leaveAccount(for: Self.other, with: [])
            clock.advance(by: .seconds(1_800))
            f.store.leaveAccount(for: Self.own, with: rules)
            await f.comeBack()
            await f.send(.positionsUpdated(accountId: Self.own, positions: [try position(at: way.firstPrice)]))
        case .twoLosses:
            await f.lose()
            clock.advance(by: .seconds(1_700))
            await f.comeBack()
            clock.advance(by: .seconds(1))
            await f.lose()
            clock.advance(by: .seconds(99))
            await f.comeBack()
        }
        await f.settle()
    }

    private func position(at price: Double = 183) throws -> Position {
        try Position(
            id: Self.zzta.id, accountId: Self.own, contract: Self.zzta, quantity: 100, averagePrice: 178, marketPrice: price, previousClose: 178,
            dayPnL: 0, unrealizedPnL: (price - 178) * 100, realizedPnL: 0
        )
    }

    @Test("Asleep, a loss, both in either order, another account in between: told once, and nothing sounds that nobody has seen cross",
          arguments: Between.allCases, Way.allCases)
    func table(_ between: Between, _ way: Way) async throws {
        // An alert on a position goes with its account: 1,200 dollars are at 190.
        let isOfAccount = between == .anotherAccount
        let rule = isOfAccount ? try make(.positionPnLAbove, 1_200, subject: .stockPosition(try position())) : try make()
        let f = try await Fixture([rule], positions: isOfAccount ? [try position()] : nil)
        await f.price(183)
        await f.broker.setBars(bars(way.closes, from: f.clock.now.addingTimeInterval(-60)), for: "ZZTA", interval: .minute1)
        try await pass(between, f, way, f.store.alertEngineState.rules)
        for _ in 0..<3 {
            f.clock.advance(by: .seconds(1))
            await f.price(way.firstPrice)
            await f.settle()
        }
        let told = try f.told()
        #expect(told.sounds + told.missed == 1, "\(between) \(way): \(told)")
        if !between.keepsSide || way != .stays { #expect(told.sounds == 0, "\(between) \(way)") }
        // What comes afterwards is a crossing of its own.
        await f.price(185)
        f.clock.advance(by: .seconds(900))
        await f.price(192)
        #expect(try f.told().sounds == told.sounds + 1, "\(between) \(way)")
        await f.close()
    }

    @Test("The outage ends outside the hours of the alert: the first price cannot sound, so the entry says it")
    func outsideItsHours() async throws {
        let f = try await Fixture([try make(hours: .regularOnly)], at: Self.day.easternDate(hour: 15, minute: 50))
        await f.price(183)
        await f.broker.setBars(bars([183, 184, 186, 188, 191, 191] + Array(repeating: 191.5, count: 12), from: f.clock.now), for: "ZZTA", interval: .minute1)
        await f.lose()
        f.clock.advance(by: .seconds(900))
        await f.comeBack()
        await f.price(191.5)
        #expect(try f.told() == (0, 1))
        #expect(f.store.notificationEntries.first { $0.item.id.hasPrefix("missed-") }?.item.body.contains("3:54 PM") == true)
        // The next morning it is still past its level: that was told.
        f.clock.setNow(Self.day.addingCalendarDays(1).easternDate(hour: 9, minute: 31))
        await f.price(191.6)
        #expect(try f.told() == (0, 1))
        await f.close()
    }

    @Test("The hours end between the end of the outage and the first price")
    func hoursEndBeforeTheFirstPrice() async throws {
        let f = try await Fixture([try make(hours: .regularOnly)], at: Self.day.easternDate(hour: 15, minute: 50))
        await f.price(183)
        await f.broker.setBars(bars([183, 184, 186, 188, 191] + Array(repeating: 191.5, count: 6), from: f.clock.now), for: "ZZTA", interval: .minute1)
        await f.lose()
        f.clock.advance(by: .seconds(595))
        await f.comeBack()
        #expect(try f.told() == (0, 0), "It can still sound.")
        f.clock.advance(by: .seconds(10))
        await f.price(191.5)
        await f.settle()
        #expect(try f.told() == (0, 1))
        await f.close()
    }

    @Test("An outage over 8:00 PM: a level of the day before is another one in the morning, so what crossed it in the evening is told")
    func overTheEndOfTheDay() async throws {
        let f = try await Fixture([try make(.upMoreThanPct, 5)], at: Self.day.easternDate(hour: 18, minute: 0))
        await f.price(183)
        let next = Self.day.addingCalendarDays(1)
        let evening = bars([183, 184, 186, 188, 189, 189], from: f.clock.now)
        let morning = bars(Array(repeating: 199.0, count: 10), from: next.easternDate(hour: 8, minute: 50))
        await f.broker.setBars(evening + morning, for: "ZZTA", interval: .minute1)
        await f.broker.setBars([(-1, 178.0), (0, 185.0)].map { offset, close in
            Bar(timestamp: Self.day.addingCalendarDays(offset).easternDate(hour: 0, minute: 0), open: close, high: close, low: close, close: close, volume: 1, interval: .day1)
        }, for: "ZZTA", interval: .day1)
        await f.lose()
        f.clock.setNow(next.easternDate(hour: 9, minute: 0))
        await f.comeBack()
        await f.price(199, close: 185)
        await f.settle()
        #expect(try f.told() == (0, 1))
        await f.close()
    }

    @Test("Keel is closed before the first price came: the next start tells it")
    func closedBeforeTheFirstPrice() async throws {
        let f = try await Fixture([try make()])
        await f.price(183)
        await f.broker.setBars(bars(Way.stays.closes, from: f.clock.now), for: "ZZTA", interval: .minute1)
        await f.lose()
        f.clock.advance(by: .seconds(1_500))
        await f.comeBack()
        #expect(try f.told() == (0, 0))
        try await f.reopen()
        await f.price(191.5)
        await f.settle()
        #expect(try f.told() == (0, 1))
        await f.close()
    }

    @Test("The login returns as another account and the history is faster than the rest: told once (JN3-A-X4)")
    func searchBeforeTheEngineKnows() async throws {
        let f = try await Fixture([try make()])
        await f.price(183)
        await f.broker.setBars(bars(Way.stays.closes, from: f.clock.now), for: "ZZTA", interval: .minute1)
        await f.lose()
        f.clock.advance(by: .seconds(1_500))
        // `settleAccount` reads the account and starts the search before the store has handled the return.
        await f.broker.emit(.connectionChanged(.connected(accountId: Self.own, mode: .paper, serverVersion: 228, readOnly: false, farms: [])))
        await f.store.readAccount()
        f.store.alertsOfAccountCame()
        for _ in 0..<200 { await Task.yield() }
        await f.settle()
        await f.price(191.5)
        await f.settle()
        let told = try f.told()
        #expect(told.sounds + told.missed == 1, "\(told)")
        await f.close()
    }

    // MARK: - What Was Not Looked Up

    @Test("The exchange of the night does not answer: the alert whose hours reach there stays open and is told later, the other one is done (JN3-A6)")
    func nightNotAnswered() async throws {
        // The first weekend in which IBKR trades.
        let saturday = TradeDate(year: 2026, month: 12, day: 19).easternDate(hour: 12, minute: 0)
        let f = try await Fixture([try make(), try make(id: "day", hours: .preMarketToAfterHours)], at: saturday.addingTimeInterval(-20 * 3_600))
        await f.price(183)
        await f.store.shutdown()
        f.clock.setNow(saturday.addingTimeInterval(26 * 3_600))
        await f.broker.setBars(bars([183, 183], from: saturday.addingTimeInterval(-20 * 3_600)), for: "ZZTA", interval: .minute1)
        await f.broker.setMissesEarlyHour(true)
        try await f.reopen()
        let (night, day) = (try f.rule(), try f.rule("day"))
        #expect(f.store.isNotLookedUp(night) && !f.store.isNotLookedUp(day))
        await f.broker.setMissesEarlyHour(false)
        await f.broker.setBars(bars([183, 183], from: saturday.addingTimeInterval(-20 * 3_600)) + bars([183, 191, 187, 187], from: saturday), for: "ZZTA", interval: .minute1)
        for _ in 0..<80 where f.store.isNotLookedUp(try f.rule()) {
            f.clock.advance(by: .seconds(5))
            await f.settle()
        }
        // The alert counts as looked up a moment before its entry is written.
        for _ in 0..<300 where try f.told().missed == 0 { try await Task.sleep(for: .milliseconds(10)) }
        await f.settle()
        #expect(try f.told() == (0, 1))
        await f.close()
    }

    @Test("Three weeks closed: what crossed in the first week is told with its day (JN3-A-X3)")
    func threeWeeksClosed() async throws {
        let f = try await Fixture([try make()])
        await f.price(183)
        await f.store.shutdown()
        var days = [Self.day]
        while days.count < 16 { days.append(SessionSchedule.usEquities.nextTradingDay(after: days[days.count - 1])) }
        let closes = [183.0, 185, 191] + Array(repeating: 195.0, count: 13)
        await f.broker.setBars(zip(days, closes).enumerated().map { index, day in
            let open = index == 0 ? 183 : closes[index - 1]
            return Bar(timestamp: day.0.easternDate(hour: 0, minute: 0), open: open, high: max(open, day.1), low: min(open, day.1), close: day.1, volume: 1, interval: .day1)
        }, for: "ZZTA", interval: .day1)
        await f.broker.setBars(days.suffix(10).flatMap { bars([195, 195], from: $0.easternDate(hour: 10, minute: 0)) }, for: "ZZTA", interval: .minute1)
        f.clock.setNow(days[15].easternDate(hour: 11, minute: 0))
        try await f.reopen()
        await f.price(195)
        #expect(try f.told() == (0, 1))
        let body = f.store.notificationEntries.first { $0.item.id.hasPrefix("missed-") }?.item.body ?? ""
        #expect(body.contains("rose above 190.00 on \(days[2].shortLabel)"), "\(body)")
        await f.close()
    }

    @Test("That IBKR has no history for this login is forgotten with the login (JN3-A7), and the distance is shown as soon as there is a price (JN3-A8)")
    func withoutHistory() async throws {
        let f = try await Fixture([try make()])
        f.store.alertWatch.withoutHistory = ["ZZTA"]
        #expect(f.store.alertStatusLines()["a"] == KeelStore.noHistoryStatus)
        await f.price(183)
        let line = f.store.alertStatusLines()["a"] ?? ""
        #expect(line.contains("the market"), "\(line)")
        #expect(f.store.hasNoHistory(try f.rule()))
        f.store.leaveAccount(for: Self.other, with: [])
        #expect(!f.store.hasNoHistory(try f.rule()))
        await f.close()
    }

    @Test("After an outage an alert on the price of an option itself says that nobody can look it up, also in Chinese")
    func priceOfAnOption() async throws {
        let call = try Contract.option(underlying: "ZZTA", expiry: "20270618", strike: 200, right: .call)
        let f = try await Fixture([try make(.optionPriceAbove, 5, subject: .option(contract: call, position: nil))])
        #expect(f.store.alertRemark(try f.rule()) == nil)
        await f.lose()
        f.clock.advance(by: .seconds(600))
        await f.comeBack()
        let remark = try #require(f.store.alertRemark(try f.rule()))
        #expect(remark.hasPrefix("Watching. Not checked ") && remark.hasSuffix(": IBKR has no history of an option\u{2019}s price"), "\(remark)")
        #expect(f.store.alertStatusLines()["a"] == remark)
        await f.send(.quoteUpdated(contractId: call.id, quote: Quote(symbol: "ZZTA", last: 3.1, bid: 3, ask: 3.2, feedKind: .live, lastTradeTimestamp: f.clock.now)))
        await f.settle()
        #expect(f.store.alertStatusLines()["a"] == remark)
        let chinese = EngineText(localizer: Localizer(language: .simplifiedChinese), now: f.clock.now).alertStatus(remark)
        // "not checked"
        #expect(chinese.contains("\u{672A}\u{68C0}\u{67E5}") && !chinese.contains("history"), "\(chinese)")
        await f.close()
    }
}
