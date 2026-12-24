import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// A15: numbers are collected, everything else is told at once, and what cannot be seen is left alone.
@Suite("KeelCore A15 — The Pace of the Store, Its Observers, Alerts Between Two Refreshes, One Number per Position")
@MainActor
struct RefreshPaceTests {

    private static let interval = Duration.milliseconds(200)

    /// Counts the calls of one observer and remembers what the store said at that moment.
    private final class Witness {
        var calls = 0
        var lastPrices: [Double?] = []
        var isVisible = true
        var onCall: (() -> Void)?
    }

    private struct Fixture {
        let store: KeelStore
        let broker: SimulatedBroker
        let clock: TestClock
        let sound: SilentSoundOutput
        let rootURL: URL

        @MainActor
        func watch(_ symbol: String = "NVDA") -> Witness {
            let witness = Witness()
            store.addObserver(isVisible: { witness.isVisible }) { [weak store] in
                witness.calls += 1
                witness.lastPrices.append(store?.equityOrIndexQuote(forSymbol: symbol)?.last)
                witness.onCall?()
            }
            return witness
        }

        /// One message after the other, each read by the store before the next: the broker joins quotes that nobody has read.
        @MainActor
        func send(_ events: [BrokerEvent]) async {
            for event in events {
                broker.publishForTests([event])
                await store.flushBrokerEvents(cycles: 3)
            }
        }

        /// Lets the time of the store pass and the refresh that was waiting for it run.
        @MainActor
        func pass(_ duration: Duration) async {
            await store.flushBrokerEvents()
            clock.advance(by: duration)
            await store.flushBrokerEvents()
        }

        @MainActor
        func close() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: rootURL)
        }
    }

    private func makeFixture(pace: Duration = interval, seeds: Bool = false) async throws -> Fixture {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let sound = SilentSoundOutput()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            broker: broker,
            effects: SystemEffects.silent(sound: sound),
            seedCanonicalData: seeds,
            refreshInterval: pace
        )
        try await store.start()
        let fixture = Fixture(store: store, broker: broker, clock: clock, sound: sound, rootURL: rootURL)
        // What the start itself collected is told before a test begins to count.
        await fixture.pass(Self.interval)
        return fixture
    }

    private func quote(_ symbol: String, _ last: Double) -> BrokerEvent {
        .quoteUpdated(
            contractId: "stock:\(symbol)",
            quote: Quote(symbol: symbol, last: last, bid: last - 0.01, ask: last + 0.01, previousClose: 180.0)
        )
    }

    // MARK: - Rule 1: Numbers Are Collected

    @Test("Five hundred quotes inside one interval call an observer once, with the last of them")
    func fiveHundredQuotesOneCall() async throws {
        let f = try await makeFixture()
        let witness = f.watch()

        await f.send((1...500).map { quote("NVDA", 190.0 + Double($0) / 100.0) })
        #expect(witness.calls == 0)
        // The store itself does not wait.
        #expect(f.store.equityOrIndexQuote(forSymbol: "NVDA")?.last == 195.0)

        await f.pass(.milliseconds(199))
        #expect(witness.calls == 0)
        await f.pass(.milliseconds(1))
        #expect(witness.calls == 1)
        #expect(witness.lastPrices == [195.0])

        // Nothing new came, so nothing is told.
        await f.pass(.seconds(2))
        #expect(witness.calls == 1)
        await f.close()
    }

    @Test("A steady stream is told at most five times a second, and its last quote arrives")
    func fiveTimesASecond() async throws {
        let f = try await makeFixture()
        let witness = f.watch()
        for step in 1...100 {
            await f.send([quote("NVDA", 190.0 + Double(step) / 100.0)])
            await f.pass(.milliseconds(10))
        }
        #expect(witness.calls >= 4)
        #expect(witness.calls <= 5)
        await f.pass(Self.interval)
        #expect(witness.lastPrices.last == .some(191.0))
        #expect(witness.calls <= 6)
        await f.close()
    }

    @Test("Depth, prints, bars, greeks, P&L and the data budget are numbers too")
    func everyKindOfNumberIsCollected() async throws {
        let f = try await makeFixture()
        let witness = f.watch()
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let position = try #require(f.store.livePositions.first)
        let account = try #require(f.store.liveAccount)
        let budget = f.store.dataBudget
        let bar = Bar(timestamp: f.clock.now, open: 190, high: 191, low: 189, close: 190.5, volume: 100)
        let option = try #require(f.store.livePositions.first { $0.contract.kind == .option }?.contract)
        await f.send([
            .liveBarUpdated(contract: nvda, interval: .minute1, extendedHours: true, bar: bar),
            .optionGreeksUpdated(
                contract: option,
                greeks: OptionGreeks(impliedVolatility: 0.5, delta: -0.4, gamma: 0.01, theta: -0.1, vega: 0.2, optionPrice: 9, underlyingPrice: 350)
            ),
            .accountUpdated(account),
            .accountPnLUpdated(accountId: .sample, pnl: LiveAccountPnLUpdate(dayPnL: 1, unrealizedPnL: 2, realizedPnL: 3)),
            .positionsUpdated(accountId: .sample, positions: f.store.livePositions),
            .positionPnLUpdated(accountId: .sample, positionId: position.id, marketPrice: 200, dayPnL: 5, unrealizedPnL: 6, realizedPnL: 0),
            .dataBudgetUpdated(budget)
        ])
        #expect(witness.calls == 0)
        #expect(f.store.livePositions.first?.dayPnL == 5)
        await f.pass(Self.interval)
        #expect(witness.calls == 1)
        await f.close()
    }

    @Test("What the market hub learns is collected like the numbers of the messages")
    func hubChangesAreCollected() async throws {
        let f = try await makeFixture()
        let witness = f.watch()
        for _ in 0..<100 { f.store.market.onChange?() }
        #expect(witness.calls == 0)
        await f.pass(Self.interval)
        #expect(witness.calls == 1)
        await f.pass(Self.interval)
        #expect(witness.calls == 1)

        // A notice on depth belongs to the book that the hub keeps.
        await f.send([.brokerNotice(code: 2_152, message: "Need additional market data permissions", timestamp: f.clock.now)])
        #expect(witness.calls == 1)
        await f.pass(Self.interval)
        #expect(witness.calls == 2)
        await f.close()
    }

    @Test("A fill inside the interval is told at once and brings the quotes along")
    func aFillIsToldAtOnce() async throws {
        let f = try await makeFixture()
        let witness = f.watch()
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))

        await f.send((1...50).map { quote("NVDA", 190.0 + Double($0) / 100.0) })
        #expect(witness.calls == 0)
        let fill = try OrderExecution(
            execId: "exec-a15",
            orderId: 9001,
            contract: nvda,
            side: .buy,
            quantity: 10,
            price: 190.5,
            venue: "NASDAQ",
            timestamp: f.clock.now
        )
        await f.send([.executionRecorded(fill)])
        #expect(witness.calls == 1)
        #expect(witness.lastPrices == [190.5])

        // The refresh that was waiting has nothing left to say.
        await f.pass(.seconds(1))
        #expect(witness.calls == 1)
        await f.close()
    }

    @Test("What the user does and a lost connection are told at once")
    func otherChangesAreToldAtOnce() async throws {
        let f = try await makeFixture()
        let witness = f.watch()
        await f.send([quote("NVDA", 191.0)])
        await f.store.navigate(to: .trade)
        #expect(witness.calls == 1)
        #expect(witness.lastPrices == [191.0])

        await f.broker.setConnectionUp(false)
        await f.store.flushBrokerEvents()
        #expect(witness.calls >= 2)
        #expect(f.store.connectionState.isConnected == false)
        await f.close()
    }

    @Test("Without a pace every message is told at once, as tests and pictures expect")
    func withoutAPace() async throws {
        let f = try await makeFixture(pace: .zero)
        let witness = f.watch()
        await f.send((1...3).map { quote("NVDA", 190.0 + Double($0)) })
        #expect(witness.calls == 3)
        await f.close()
    }

    // MARK: - Rule 2: Only What Can Be Seen

    @Test("A surface that cannot be seen is never called, and is called when it becomes visible")
    func hiddenSurfaces() async throws {
        let f = try await makeFixture()
        let hidden = Witness()
        hidden.isVisible = false
        f.store.addObserver(isVisible: { hidden.isVisible }) { [weak store = f.store] in
            hidden.calls += 1
            hidden.lastPrices.append(store?.equityOrIndexQuote(forSymbol: "NVDA")?.last)
        }
        await f.send([quote("NVDA", 191.0)])
        await f.pass(Self.interval)
        await f.store.navigate(to: .trade)
        #expect(hidden.calls == 0)

        hidden.isVisible = true
        f.store.refreshNewlyVisibleObservers()
        #expect(hidden.calls == 1)
        #expect(hidden.lastPrices == [191.0])
        // It knows this state now.
        f.store.refreshNewlyVisibleObservers()
        #expect(hidden.calls == 1)
        await f.close()
    }

    @Test("A surface that goes out of sight is told once, to put its popovers away, and then not again")
    func aSurfaceThatCloses() async throws {
        let f = try await makeFixture()
        let page = Witness()
        f.store.addObserver(isVisible: { [weak store = f.store] in store?.navigation.page == .portfolio }) { page.calls += 1 }
        await f.store.navigate(to: .trade)
        #expect(page.calls == 1)
        await f.send([quote("NVDA", 191.0)])
        await f.pass(Self.interval)
        await f.store.navigate(to: .charts)
        #expect(page.calls == 1)
        await f.store.navigate(to: .portfolio)
        #expect(page.calls == 2)
        await f.close()
    }

    @Test("One refresh calls an observer once, also when another one brings the rest up to date on the way")
    func noObserverTwice() async throws {
        let f = try await makeFixture()
        let first = f.watch()
        first.onCall = { [weak store = f.store] in store?.refreshNewlyVisibleObservers() }
        let second = f.watch()
        await f.send([quote("NVDA", 191.0)])
        await f.pass(Self.interval)
        #expect(first.calls == 1)
        #expect(second.calls == 1)
        await f.close()
    }

    // MARK: - Rule 3: No Work Twice

    @Test("Two views that need the same model in one refresh get the one that was built, also while the clock runs")
    func oneModelForTwoViews() async throws {
        let f = try await makeFixture()
        f.store.openPeek()
        f.store.resetPerformanceCounters()
        let first = f.store.peekPanelViewModel()
        let builds = f.store.viewModelBuildCount
        #expect(builds > 0)
        f.clock.advance(by: .milliseconds(3))
        #expect(f.store.peekPanelViewModel() == first)
        #expect(f.store.viewModelBuildCount == builds)

        await f.send([quote("NVDA", 191.0)])
        _ = f.store.peekPanelViewModel()
        #expect(f.store.viewModelBuildCount > builds)
        await f.close()
    }

    // MARK: - Rule 4: No Alert Is Missed

    @Test("An alert that only one quote in the middle of an interval touches does sound, and at once")
    func anAlertBetweenTwoRefreshes() async throws {
        let f = try await makeFixture()
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        try await f.store.addOrReplaceAlertRule(
            try AlertRule(
                id: "a15-nvda",
                subject: .symbol(nvda),
                condition: .priceAbove(195.0),
                repeatRule: .onlyOnce,
                hours: .allSessions,
                createdAt: f.clock.now
            )
        )
        await f.pass(Self.interval)
        f.sound.reset()
        let witness = f.watch()

        await f.send((1...20).map { quote("NVDA", 190.0 + Double($0) / 100.0) })
        #expect(witness.calls == 0)
        await f.send([quote("NVDA", 195.5)])
        #expect(witness.calls == 1)
        #expect(witness.lastPrices == [195.5])
        await f.send((1...20).map { quote("NVDA", 190.0 + Double($0) / 100.0) })
        #expect(f.sound.playedCues == [.priceAlert])
        #expect(witness.calls == 1)
        await f.close()
    }

    @Test("A price evaluates the alerts on its own symbol only")
    func onlyTheAlertsOfTheSymbol() async throws {
        let f = try await makeFixture()
        for (index, symbol) in ["NVDA", "AAPL", "TSLA"].enumerated() {
            let contract = try #require(CanonicalMarket.contract(for: symbol))
            try await f.store.addOrReplaceAlertRule(
                try AlertRule(
                    id: "a15-\(index)",
                    subject: .symbol(contract),
                    condition: .priceAbove(9_000.0),
                    repeatRule: .everyTime,
                    hours: .allSessions,
                    createdAt: f.clock.now
                )
            )
        }
        f.store.resetPerformanceCounters()
        await f.send((1...10).map { quote("NVDA", 190.0 + Double($0)) })
        #expect(f.store.evaluatedAlertRuleCount == 10)
        await f.send([quote("MSFT", 400.0)])
        #expect(f.store.evaluatedAlertRuleCount == 10)
        await f.close()
    }

    // MARK: - One Number for One Position

    @Test("The numbers of a position are the same in the row, the panel, the ticket and the total, tick after tick")
    func oneNumberForOnePosition() async throws {
        let f = try await makeFixture()
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        for step in 0..<4 {
            if step > 0 {
                await f.broker.stepTick()
                await f.pass(Self.interval)
            }
            // A quote that runs ahead of the P&L message must not give the position a second value.
            await f.send([quote("NVDA", 184.0 + Double(step) * 3.0)])

            let held = try #require(f.store.livePositions.first { $0.contract.id == nvda.id })
            let rows = f.store.currentPortfolioPositionRows()
            let row = try #require(rows.first { $0.contract.id == nvda.id })
            #expect(row.dayPnL == held.dayPnL)
            #expect(row.unrealizedPnL == held.unrealizedPnL)
            #expect(row.valuationPrice == held.marketPrice)
            // Last is the last trade, whatever the position is valued with (A116).
            #expect(row.lastPrice == 184.0 + Double(step) * 3.0)

            let ticket = try #require(f.store.orderTicketEnvironment(for: nvda)?.position)
            #expect(ticket.dayPnL == row.dayPnL)
            #expect(ticket.unrealizedPnL == row.unrealizedPnL)
            #expect(KeelFormat.signed(ticket.marketValue, decimals: 2) == KeelFormat.signed(row.marketValue, decimals: 2))

            let page = await f.store.portfolioViewModel()
            let tableRow = try #require(page.positionsTab.rows.first { $0.positionId == held.id })
            let day = KeelFormat.signed(held.dayPnL, decimals: 2)
            let unrealized = KeelFormat.signed(held.unrealizedPnL, decimals: 2)
            #expect(tableRow.cells.contains { $0.text == day })
            #expect(tableRow.cells.contains { $0.text.hasPrefix(unrealized) }, "\(unrealized) in \(tableRow.cells.map(\.text))")

            f.store.setSelection(.position(id: held.id))
            f.store.openPeek()
            let panel = String(describing: await f.store.settledPeekPanel())
            #expect(panel.contains(day))
            #expect(panel.contains(unrealized))

            let total = rows.reduce(0.0) { $0 + ($1.dayPnL ?? 0.0) }
            let account = f.store.currentEffectiveAccountFigures(positionRows: rows)
            #expect(abs(total - account.dayPnL) < 0.005)
            let totalText = KeelFormat.signed(account.dayPnL, decimals: 2)
            #expect(page.positionsTab.totalFooterRow.cells.contains { $0.text == totalText })
            #expect(page.accountHeader.tiles.contains { String(describing: $0).contains(totalText) })
        }
        await f.close()
    }

    @Test("Closing a part keeps the account equal to its positions plus what was realized, and the row keeps Realized Today")
    func realizedToday() async throws {
        let f = try await makeFixture()
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let held = try #require(f.store.livePositions.first { $0.contract.id == nvda.id })
        _ = try await f.broker.placeOrder(BrokerOrderRequest(contract: nvda, side: .sell, orderType: "MKT", quantity: 10))
        await f.store.flushBrokerEvents()
        for _ in 0..<3 {
            await f.broker.stepTick()
            await f.pass(Self.interval)
        }
        let rows = f.store.currentPortfolioPositionRows()
        let row = try #require(rows.first { $0.contract.id == nvda.id })
        #expect(row.quantity == held.quantity - 10)
        #expect(row.realizedTodayPnL != nil)
        let account = f.store.currentEffectiveAccountFigures(positionRows: rows)
        #expect(abs(rows.reduce(0.0) { $0 + ($1.dayPnL ?? 0.0) } - account.dayPnL) < 0.005)
        await f.close()
    }

    @Test("A replayed position still shows the value of its moment")
    func replayedPositions() async throws {
        let f = try await makeFixture()
        #expect(f.store.enterReplay(dayOffset: 0, relativeMinuteET: 600))
        await f.store.market.settled()
        let rows = f.store.currentPortfolioPositionRows()
        for row in rows where row.contract.kind != .option {
            let last = try #require(f.store.equityOrIndexQuote(forSymbol: row.contract.symbol)?.last)
            #expect(row.lastPrice == last, "\(row.contract.symbol)")
        }
        await f.close()
    }
}
