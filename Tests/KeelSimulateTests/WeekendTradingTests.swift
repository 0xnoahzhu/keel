import Foundation
import Testing
@testable import KeelDomain
@testable import KeelSimulate

/// Orders of the simulated broker through its first weekend: Friday, December 4, 8:00 PM to Sunday 9:00 PM 2026 (A57).
@Suite("KeelSimulate A57: orders through a weekend")
struct WeekendTradingTests {
    private static let schedule = SessionSchedule.usEquities.applying(weekendTrading: SimulatedWeekend.trading)

    private static func eastern(_ day: Int, _ minute: Int) -> Date { TradeDate(year: 2026, month: 12, day: day).easternDate(minuteOfDay: minute) }

    private static func buy(
        _ hours: TradingHoursChoice, _ tif: TimeInForce, at limit: Double, _ symbol: String = "NVDA", in account: AccountNumber = CanonicalMarket.accountId
    ) throws -> BrokerOrderRequest {
        BrokerOrderRequest(
            accountId: account, contract: try #require(CanonicalMarket.contract(for: symbol)), side: .buy, orderType: "LMT", quantity: 10, limitPrice: limit, tif: tif,
            tradingHours: hours
        )
    }

    private static func isOpen(_ order: Order, _ broker: SimulatedBroker) async -> Bool {
        await broker.openOrders().contains { $0.id == order.id }
    }

    private static func fill(of order: Order, _ broker: SimulatedBroker) async -> OrderExecution? {
        await broker.executions().first { $0.orderId == order.orderId }
    }

    @Test("A 24/7 day order ends on Friday at 8:00 PM; one for longer lives through the weekend and fills in it, on Monday's trade date, in both accounts",
          arguments: [CanonicalMarket.accountId, CanonicalMarket.liveAccountId])
    func throughTheWeekend(account: AccountNumber) async throws {
        let clock = TestClock(now: Self.eastern(4, 1_190))
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()
        try await broker.showAccount(account)
        let day = try await broker.placeOrder(try Self.buy(.always, .day, at: 120, in: account))
        let longer = try await broker.placeOrder(try Self.buy(.always, .gtc, at: 120, in: account))
        clock.setNow(Self.eastern(4, 1_201))
        await broker.stepTick()
        #expect(await !Self.isOpen(day, broker))
        #expect(await Self.isOpen(longer, broker))

        clock.setNow(Self.eastern(5, 720))
        await broker.stepTick()
        let ask = try #require(await broker.quote(for: longer.contract)?.ask)
        _ = try await broker.modifyOrder(id: longer.id, patch: BrokerOrderPatch(limitPrice: (ask + 5).rounded()))
        for _ in 0..<20 where await Self.isOpen(longer, broker) { await broker.stepTick() }
        let fill = try #require(await Self.fill(of: longer, broker))
        #expect(fill.accountId == account && longer.accountId == account)
        #expect(fill.session == SessionKind.weekend.rawValue)
        #expect(Self.schedule.tradeDate(at: fill.timestamp) == TradeDate(year: 2026, month: 12, day: 7))
        await broker.disconnect()
    }

    @Test("Placed on Saturday: a 24/7 day order lives to Monday 8:00 PM, an order for Extended hours waits for Sunday 9:00 PM")
    func placedOnSaturday() async throws {
        let clock = TestClock(now: Self.eastern(5, 720))
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()
        let day = try await broker.placeOrder(try Self.buy(.always, .day, at: 120))
        let waiting = try await broker.placeOrder(try Self.buy(.extended, .day, at: 220))
        for _ in 0..<20 { await broker.stepTick() }
        #expect(await Self.isOpen(waiting, broker), "Nothing of Extended hours fills at the weekend.")
        #expect(await Self.fill(of: waiting, broker) == nil)
        clock.setNow(Self.eastern(6, 1_261))
        for _ in 0..<20 where await Self.isOpen(waiting, broker) { await broker.stepTick() }
        #expect(await Self.fill(of: waiting, broker)?.session == SessionKind.overnight.rawValue)
        clock.setNow(Self.eastern(7, 1_190))
        await broker.stepTick()
        #expect(await Self.isOpen(day, broker))
        clock.setNow(Self.eastern(7, 1_201))
        await broker.stepTick()
        #expect(await !Self.isOpen(day, broker))
        await broker.disconnect()
    }

    @Test("What 24/7 does not take is refused; a stock that is not traded around the clock says so before and after")
    func refused() async throws {
        let broker = SimulatedBroker(clock: TestClock(now: Self.eastern(4, 832)))
        try await broker.connect()
        for tif in [TimeInForce.ioc, .gtd, .fok, .opg] {
            let request = try Self.buy(.always, tif, at: 184)
            await #expect(throws: BrokerError.self, "\(tif)") { _ = try await broker.placeOrder(request) }
        }
        #expect(try await broker.aroundTheClockHours(for: #require(CanonicalMarket.contract(for: "NVDA"))).isTraded)
        #expect(try await broker.aroundTheClockHours(for: #require(CanonicalMarket.contract(for: "PLD"))) == .notTraded)
        for symbol in ["PLD", "BRK B"] {
            let request = try Self.buy(.always, .day, at: 100, symbol)
            await #expect(throws: BrokerError.notTradedAroundTheClock(), "\(symbol)") { _ = try await broker.previewOrder(request) }
        }
        await broker.disconnect()
    }

    @Test("No candle of the simulated past lies in a weekend, and those of its first one are thin and marked")
    func candles() async throws {
        let clock = TestClock(now: Self.eastern(5, 720))
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()
        let nvidia = try #require(CanonicalMarket.contract(for: "NVDA"))
        let bars = try await broker.bars(contract: nvidia, interval: .minute15, query: .latest(count: 600), extendedHours: true, keepUpToDate: false)
        let weekend = bars.filter { $0.session == SessionKind.weekend.rawValue }
        #expect(!weekend.isEmpty && weekend.allSatisfy { $0.timestamp >= Self.eastern(4, 1_200) })
        #expect(bars.allSatisfy { Self.schedule.session(at: $0.timestamp).rawValue == $0.session })
        await broker.disconnect()
    }
}
