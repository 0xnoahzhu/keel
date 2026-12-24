import Foundation
import Testing
import KeelDomain
import KeelStorage
import KeelTestSupport
@testable import KeelCore

/// One alert of every kind through a whole trade date, from the evening before to 8:00 PM (`PLAN.md` A37, 8).
///
/// The day has a night with a spike nobody asked to hear, a stock that does not trade for hours, an outage in which the price falls and
/// comes back, and two changes of the day at which IB's old numbers stay for a few seconds. Everything the broker says is written here,
/// and so is the list of the sounds: it was worked out from the sentences of the alerts, not from a run.
@MainActor
@Suite("KeelCore A37 — A Whole Day of Alerts")
struct AlertWholeDayTests {
    private static let thursday = TradeDate(year: 2026, month: 12, day: 3)
    private static let friday = TradeDate(year: 2026, month: 12, day: 4)
    private static let stock = OtherMarketBroker.contract(for: "ZZTA")
    private static let schedule = SessionSchedule.usEquities

    /// The sounds, by the minute in which they are heard.
    private static let heard: [String: Set<AlertKindId>] = [
        // Seven days before December 11. The hours of an option begin with the regular session.
        "09:30": [.daysBeforeExpiry],
        // 100.00 to 102.40 after half an hour without a trade.
        "10:00": [
            .risesAbove, .bidRisesAbove, .entersRange, .upMoreThanPct, .breaksTodayHigh, .fastRise, .bounceFromLow, .usualFiveMinVolume,
            .movingAverage, .exponentialMovingAverage, .backToMyCost, .positionPnLAbove
        ],
        // The five-minute bar with the jump has closed.
        "10:05": [.macd, .bollinger, .kdj],
        // The hour with the jump has closed: like those of the preview, hours go from half to half.
        "10:30": [.rsi, .optionPriceAbove, .impliedVolAbove, .deltaBeyond],
        "10:45": [.haltedOrResumed],
        "10:50": [.haltedOrResumed],
        // No line from 11:20 to 11:32, and 104.00 as the first price after it: within 1 percent of the strike of 105.
        "11:32": [.stockNearStrike],
        "12:00": [.newHeadline],
        // 104.00 to 100.50, over the whole range from 102 to 103 and past the cost of 101.
        "13:00": [.fastFall, .pullbackFromHigh, .askFallsBelow, .entersRange, .backToMyCost],
        // 98.90, and the numbers of the option, the book and the account.
        "14:00": [
            .fallsBelow, .downMoreThanPct, .breaksTodayLow, .crossesPreviousClose, .fastFall, .positionPnLBelow, .losesMoreThanToday,
            .nearMyStop, .volumeAbove, .turnoverAbove, .bidSizeAbove, .askSizeAbove, .optionPriceBelow, .impliedVolBelow,
            .accountDayPnLBelow, .marginCushionBelow
        ],
        // 106.50: everything above is true again after it had clearly gone back.
        "15:00": [
            .risesAbove, .bidRisesAbove, .entersRange, .upMoreThanPct, .breaksTodayHigh, .fastRise, .bounceFromLow, .crossesPreviousClose,
            .movingAverage, .exponentialMovingAverage, .backToMyCost, .positionPnLAbove, .stockCrossesBreakeven, .accountDayPnLAbove
        ],
        "15:45": [.reminderAtTime]
    ]

    /// What the broker says at the moment.
    private struct Market {
        var price = 100.0
        var close = 98.0
        var high: Double? = 104
        var low: Double? = 97
        var volume = 50_000_000
        var size = 300
        var isHalted = false
        var stockDayPnL = -300.0
        var accountDayPnL = -3_000.0
        var excess = 100_000.0
        var option = (price: 1.0, volatility: 0.45, delta: 0.30)
    }

    private func option() throws -> Contract {
        try .option(underlying: "ZZTA", expiry: "20261211", strike: 105, right: .call, conId: 990_105)
    }

    private func rules(held: Position, option: Position) throws -> [AlertRule] {
        let stock = AlertSubject.symbol(Self.stock), position = AlertSubject.stockPosition(held)
        let call = AlertSubject.option(contract: option.contract, position: option)
        let five = AlertParameterValue.choice("5m")
        let table: [(AlertKindId, AlertSubject, AlertParameterValues, AlertRepeatRule)] = [
            (.risesAbove, stock, [.value: .number(101)], .everyTime),
            (.fallsBelow, stock, [.value: .number(99.5)], .everyTime),
            (.entersRange, stock, [.low: .number(102), .high: .number(103)], .everyTime),
            (.upMoreThanPct, stock, [.value: .number(2)], .everyTime),
            (.downMoreThanPct, stock, [.value: .number(1)], .everyTime),
            (.breaksTodayHigh, stock, [:], .everyTime),
            (.breaksTodayLow, stock, [:], .everyTime),
            (.crossesPreviousClose, stock, [:], .everyTime),
            (.bidRisesAbove, stock, [.value: .number(101)], .everyTime),
            (.askFallsBelow, stock, [.value: .number(101)], .everyTime),
            (.fastRise, stock, [.value: .number(1.5), .windowMinutes: .choice("5")], .everyTime),
            (.fastFall, stock, [.value: .number(1.5), .windowMinutes: .choice("5")], .everyTime),
            (.pullbackFromHigh, stock, [.value: .number(2)], .everyTime),
            (.bounceFromLow, stock, [.value: .number(2)], .everyTime),
            (.volumeAbove, stock, [.value: .number(40_000_000)], .onceADay),
            (.usualFiveMinVolume, stock, [.value: .number(2)], .everyTime),
            (.turnoverAbove, stock, [.value: .number(4_000_000_000)], .onceADay),
            (.bidSizeAbove, stock, [.value: .number(10_000)], .everyTime),
            (.askSizeAbove, stock, [.value: .number(10_000)], .everyTime),
            (.movingAverage, stock, [.direction: .choice("up"), .period: .number(20)], .everyTime),
            (.exponentialMovingAverage, stock, [.direction: .choice("up"), .period: .number(20)], .everyTime),
            (.rsi, stock, [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")], .onceADay),
            (.macd, stock, [.direction: .choice("up"), .interval: five], .onceADay),
            (.bollinger, stock, [.direction: .choice("up"), .interval: five], .onceADay),
            (.kdj, stock, [.direction: .choice("up"), .interval: five], .onceADay),
            (.backToMyCost, position, [:], .everyTime),
            (.positionPnLAbove, position, [.value: .number(100)], .everyTime),
            (.positionPnLBelow, position, [.value: .number(-200)], .everyTime),
            (.nearMyStop, position, [.value: .number(1)], .everyTime),
            (.losesMoreThanToday, position, [.value: .number(100)], .everyTime),
            (.stockNearStrike, call, [.value: .number(1)], .everyTime),
            (.stockCrossesBreakeven, call, [:], .everyTime),
            (.deltaBeyond, call, [.value: .number(0.5)], .everyTime),
            (.impliedVolAbove, call, [.value: .number(60)], .everyTime),
            (.impliedVolBelow, call, [.value: .number(30)], .everyTime),
            (.daysBeforeExpiry, call, [.value: .number(7)], .onceADay),
            (.optionPriceAbove, call, [.value: .number(2)], .everyTime),
            (.optionPriceBelow, call, [.value: .number(0.5)], .everyTime),
            (.accountDayPnLAbove, .account, [.value: .number(2_500)], .everyTime),
            (.accountDayPnLBelow, .account, [.value: .number(-2_500)], .everyTime),
            (.marginCushionBelow, .account, [.value: .number(20)], .everyTime),
            (.haltedOrResumed, stock, [:], .everyTime),
            (.newHeadline, stock, [:], .everyTime),
            (.reminderAtTime, stock, [.value: .choice("close15")], .onceADay)
        ]
        #expect(Set(table.map(\.0)) == Set(AlertKindId.allCases))
        return try table.map { kind, subject, parameters, repeats in
            try AlertRule(
                id: kind.rawValue, subject: subject, condition: AlertCondition(kind: kind, parameters: parameters), repeatRule: repeats,
                hours: .preMarketToAfterHours, createdAt: Self.thursday.addingCalendarDays(-10).easternDate(hour: 12, minute: 0)
            )
        }
    }

    // MARK: - What the Broker Says

    private func account(_ market: Market) throws -> AccountFigures {
        try AccountFigures(
            accountId: OtherMarketBroker.accountId, netLiquidation: 200_000, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0,
            excessLiquidity: market.excess, buyingPower: 300_000, initialMargin: 100_000, maintenanceMargin: 100_000, cash: 100_000,
            stockMarketValue: 100_000, optionMarketValue: 0, equityWithLoan: 200_000, availableFunds: 100_000, leverage: 0.5, cushion: nil,
            dayTradesRemaining: 3
        )
    }

    private func held(_ market: Market) throws -> Position {
        try Position(
            id: Self.stock.id, accountId: OtherMarketBroker.accountId, contract: Self.stock, quantity: 100, averagePrice: 101,
            marketPrice: market.price, previousClose: market.close, dayPnL: market.stockDayPnL,
            unrealizedPnL: 100 * (market.price - 101), realizedPnL: 0
        )
    }

    private func heldOption(_ market: Market) throws -> Position {
        let contract = try option()
        return try Position(
            id: contract.id, accountId: OtherMarketBroker.accountId, contract: contract, quantity: 1, averagePrice: 1,
            marketPrice: market.option.price, previousClose: 1, dayPnL: 0, unrealizedPnL: 100 * (market.option.price - 1), realizedPnL: 0
        )
    }

    private func say(_ market: Market, at now: Date, to broker: OtherMarketBroker) async throws {
        await broker.emit(.quoteUpdated(contractId: Self.stock.id, quote: Quote(
            symbol: "ZZTA", last: market.price, bid: market.price - 0.01, ask: market.price + 0.01, bidSize: market.size, askSize: market.size,
            high: market.high, low: market.low, previousClose: market.close, volume: market.volume, isHalted: market.isHalted,
            feedKind: .live, lastTradeTimestamp: now
        )))
        let contract = try option()
        await broker.emit(.quoteUpdated(contractId: contract.id, quote: Quote(
            symbol: "ZZTA", last: market.option.price, bid: market.option.price - 0.01, ask: market.option.price + 0.01,
            greeks: OptionGreeks(impliedVolatility: market.option.volatility, delta: market.option.delta), feedKind: .live
        )))
        await broker.setPositions([try held(market), try heldOption(market)])
        await broker.emit(.accountUpdated(try account(market)))
        await broker.emit(.accountPnLUpdated(accountId: OtherMarketBroker.accountId, pnl: LiveAccountPnLUpdate(dayPnL: market.accountDayPnL)))
    }

    // MARK: - Bars

    /// A little lower with every bar, and faster: no indicator turns by itself.
    private static func drift(_ index: Int) -> Double { 1e-7 * Double(index * index) }

    private static func fiveMinuteBars(before end: Date) -> [Bar] {
        var starts: [Date] = []
        var time = thursday.addingCalendarDays(-14).easternDate(hour: 4, minute: 0)
        while time < end {
            if [.pre, .regular, .after].contains(schedule.session(at: time)) { starts.append(time) }
            time.addTimeInterval(300)
        }
        let last = drift(starts.count - 1)
        return starts.enumerated().map { index, start in
            let (open, close) = (100 + last - drift(max(0, index - 1)), 100 + last - drift(index))
            return Bar(timestamp: start, open: open, high: open, low: close, close: close, volume: 1_000, interval: .minute5)
        }
    }

    private static let dailyBars: [Bar] = {
        var (days, day): ([Bar], TradeDate) = ([], thursday)
        while days.count < 120 {
            if schedule.isTradingDay(day) {
                days.append(Bar(timestamp: day.easternDate(hour: 0, minute: 0), open: 101, high: 101, low: 101, close: 101, volume: 1_000, interval: .day1))
            }
            day = day.addingCalendarDays(-1)
        }
        return days.reversed()
    }()

    private func outageBars(from start: Date) -> [Bar] {
        let closes = [102.4, 101.5, 99, 99.2, 100.5, 102.5]
        return closes.enumerated().map { index, close in
            let open = index == 0 ? close : closes[index - 1]
            return Bar(
                timestamp: start.addingTimeInterval(Double(index + 1) * 60), open: open, high: max(open, close), low: min(open, close),
                close: close, volume: 1_000, interval: .minute1
            )
        }
    }

    // MARK: - The Day

    @Test("One alert of every kind, from the evening before to 8:00 PM: every sound is on the list, and no other")
    func wholeDay() async throws {
        let begin = Self.thursday.easternDate(hour: 19, minute: 50)
        let clock = TestClock(now: begin)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a37-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root)
        let broker = OtherMarketBroker(clock: clock, mode: .silent)
        var market = Market()
        // The alerts are those of the Gateway already (H03).
        try await disk.noteMarketsAreApart()
        try await disk.saveAlerts(try rules(held: try held(market), option: try heldOption(market)), for: OtherMarketBroker.accountId)
        let history = Self.fiveMinuteBars(before: begin)
        await broker.setBars(history, for: "ZZTA", interval: .minute5)
        await broker.setBars(Self.dailyBars, for: "ZZTA", interval: .day1)
        await broker.setBars([], for: "ZZTA", interval: .minute1)
        await broker.setPositions([try held(market), try heldOption(market)])
        await broker.setAccount(try account(market))
        let store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
        try await store.start()
        let view = NotificationsViewModel(store: store)
        view.start()
        func settle() async { for _ in 0..<12 { await store.flushBrokerEvents() } }
        await broker.emit(.ordersSnapshot(accountId: OtherMarketBroker.accountId, open: [try Order(
            id: "stop", orderId: 7, permId: 7, clientId: 7, accountId: OtherMarketBroker.accountId, contract: Self.stock, side: .sell,
            orderType: "STP", totalQuantity: 100, auxPrice: 98, tif: .gtc, status: .submitted
        )], completed: []))
        await settle()

        var sounds: [String: [AlertKindId: Int]] = [:]
        var counted: [String: Int] = [:]
        func listen() async {
            await settle()
            let wall = EasternWallTime(date: clock.now)
            let minute = String(format: "%02d:%02d", wall.minuteOfDay / 60, wall.minuteOfDay % 60)
            for rule in store.alertEngineState.rules where rule.sounds.count != counted[rule.id, default: 0] {
                sounds[minute, default: [:]][rule.condition.kind, default: 0] += rule.sounds.count - counted[rule.id, default: 0]
                counted[rule.id] = rule.sounds.count
            }
        }
        func at(_ day: TradeDate, _ hour: Int, _ minute: Int, _ second: Int = 0) async {
            clock.setNow(day.easternDate(minuteOfDay: hour * 60 + minute, second: second))
            await listen()
        }
        func say() async throws {
            try await self.say(market, at: clock.now, to: broker)
            await listen()
        }

        // The last ten minutes of Thursday: much is already true, and no alert knows how long.
        try await say()
        await at(Self.thursday, 19, 55)
        try await say()

        // 8:00 PM: the numbers of Thursday are still there for some seconds, then IB starts afresh.
        await at(Self.thursday, 20, 0, 5)
        try await say()
        await at(Self.thursday, 20, 0, 20)
        (market.close, market.high, market.low, market.volume) = (100, nil, nil, 0)
        (market.stockDayPnL, market.accountDayPnL) = (0, 0)
        try await say()

        // At night the price is over 101 for five minutes.
        await at(Self.thursday, 22, 0)
        market.price = 101.5
        try await say()
        await at(Self.thursday, 22, 5)
        market.price = 100
        try await say()

        var number = history.count
        for minute in stride(from: 4 * 60, to: 20 * 60, by: 5) {
            await at(Self.friday, minute / 60, minute % 60)
            var isNews = true
            switch minute {
            case 9 * 60 + 30: (market.high, market.low, market.volume) = (100.4, 100.0, 1_000_000)
            case 10 * 60: (market.price, market.high, market.stockDayPnL) = (102.4, 102.4, 240)
            case 10 * 60 + 30: market.option = (2.1, 0.62, 0.55)
            case 10 * 60 + 45: market.isHalted = true
            case 10 * 60 + 50: market.isHalted = false
            case 11 * 60 + 20:
                await broker.setBars(outageBars(from: clock.now), for: "ZZTA", interval: .minute1)
                await broker.emit(.connectionChanged(.reconnecting(lostAt: clock.now, attempt: 1)))
                await at(Self.friday, 11, 32)
                await broker.emit(.connectionChanged(await broker.connectionState()))
                await listen()
                await at(Self.friday, 11, 32, 5)
                (market.price, market.high, market.low, market.stockDayPnL) = (104, 104, 99, 400)
            case 11 * 60 + 25, 11 * 60 + 30: continue
            case 12 * 60:
                await broker.emit(.headlineReceived(NewsHeadline(
                    id: "n", providerCode: "BRFG", providerName: "Briefing", timestamp: clock.now, dayOffset: 0, minuteET: 720,
                    timeLabel: "12:00 PM", headline: "Zeta Turbine Opens a Plant", relatedSymbols: ["ZZTA"]
                )))
                await listen()
                isNews = false
            case 13 * 60: (market.price, market.stockDayPnL) = (100.5, 50)
            case 14 * 60:
                (market.price, market.low, market.volume, market.size, market.stockDayPnL) = (98.9, 98.9, 45_000_000, 20_000, -110)
                (market.option, market.accountDayPnL, market.excess) = ((0.45, 0.28, 0.10), -2_600, 36_000)
            case 15 * 60:
                (market.price, market.high, market.stockDayPnL, market.accountDayPnL) = (106.5, 106.5, 650, 2_600)
            default: isNews = false
            }
            // Between two trades the line says nothing at all: that is an unchanged price.
            if isNews { try await say() }
            let isJump = minute == 10 * 60
            let close = market.price - Self.drift(number) + Self.drift(history.count - 1)
            let open = isJump ? 100 : close
            await broker.emit(.liveBarUpdated(contract: Self.stock, interval: .minute5, extendedHours: true, bar: Bar(
                timestamp: Self.friday.easternDate(minuteOfDay: minute), open: open, high: max(open, close), low: min(open, close),
                close: close, volume: isJump ? 50_000 : 1_000, interval: .minute5
            )))
            number += 1
            await listen()
        }

        // 8:00 PM again: Friday's numbers for some seconds, then those of the new day.
        await at(Self.friday, 20, 0, 5)
        try await say()
        await at(Self.friday, 20, 0, 20)
        (market.close, market.high, market.low, market.volume, market.stockDayPnL, market.accountDayPnL) = (106.5, nil, nil, 0, 0, 0)
        try await say()

        for minute in Set(sounds.keys).union(Self.heard.keys).sorted() {
            let found = sounds[minute] ?? [:]
            let wanted = Self.heard[minute] ?? []
            #expect(Set(found.keys) == wanted, """
                \(minute): too many \(Set(found.keys).subtracting(wanted).map(\.rawValue).sorted()), \
                missing \(wanted.subtracting(found.keys).map(\.rawValue).sorted())
                """)
            #expect(found.values.allSatisfy { $0 == 1 }, "\(minute): twice")
        }
        // The fall to 99.00 during the outage is in one entry, without a sound.
        let missed = store.notificationEntries.filter { $0.item.id.hasPrefix("missed-") }
        // What it meant for the position is of the account, and stands in an entry of its own.
        #expect(missed.count == 2 && missed.allSatisfy { $0.item.body.hasPrefix("While the connection was down") }, "\(missed.map(\.item.body))")
        #expect(missed.first { $0.owner == .everyone }?.item.body.contains("99.50") == true)
        #expect(missed.first { $0.owner == .account(OtherMarketBroker.accountId) }?.item.body.contains("99.50") == false)
        #expect(store.alertEngineState.rules.filter { !$0.isEnabled }.isEmpty)
        view.stop()
        await store.shutdown()
    }
}
