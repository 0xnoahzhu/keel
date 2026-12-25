import AppKit
import Foundation
import KeelDomain
import KeelGateway
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock
@testable import KeelStorage

/// The whole app over the mock gateway of the rehearsal, with the clock of a test: what a walk through the pages and a row of short
/// outages cost in questions for history (`PLAN.md` `A100`).
@Suite("A100: candles are asked for once", .serialized, .timeLimit(.minutes(15)))
@MainActor
struct AskedOnceTests {
    @MainActor private final class Desk {
        let clock: TestClock
        let gateway: MockGateway
        let store: KeelStore
        let controller: MainWindowController
        private let root: URL
        private var ticks = 0

        init(at moment: String = "2026-12-22T10:30") async throws {
            let start = try #require(Rehearsal.start(from: moment)).shown
            clock = TestClock(now: start)
            gateway = MockGateway(WireScenarioBuilder.rehearsalDay(at: start, clientId: 41), clock: clock, timing: .immediate)
            let gateway = gateway
            await gateway.startLiving()
            var session = IBClientConfiguration()
            session.clientId = 41
            let client = IBClient(transportFactory: { try await gateway.openTransport() }, configuration: session, clock: clock)
            let broker = IBBroker(client: client, configuration: IBBrokerConfiguration(host: "gateway.test", port: 9))
            (store, root) = try await KeelStore.makeIsolated(
                broker: broker,
                clock: clock,
                refreshInterval: .milliseconds(200)
            )
            controller = MainWindowController(store: store, createLiveWindow: true)
            let opening = Task { [store] in try await store.start() }
            try await comes("connected", within: 60) { self.store.connectionState.isConnected }
            try await opening.value
            try await comes("positions", within: 60) { !self.store.effectivePositions.isEmpty }
            // Nine tiles on Charts, as in the walk that found it.
            let list = try await store.watchlistStore.createList(name: "Nine")
            for symbol in ["AAPL", "MSFT", "NVDA", "AMD", "META", "TSLA", "SPY", "QQQ", "TSM"] {
                _ = try await store.watchlistStore.addSymbol(symbol, toListId: list.id)
            }
            await store.refreshT16UndoAndWatchlists()
            store.selectChartsGridSet(id: list.id)
        }

        /// Time goes on by tenths of a second, as fast as the machine gets on.
        func pass(_ seconds: Double) async {
            for _ in 0..<Int((seconds * 10).rounded()) { await tick() }
        }

        private func tick(_ pause: Duration = .milliseconds(4)) async {
            clock.advance(by: .milliseconds(100))
            ticks += 1
            if ticks % 5 == 0 {
                await gateway.live()
            }
            // Nine tiles are laid out in every fifth of these: that is what takes the time.
            if ticks % 25 == 0 { controller.window?.contentView?.layoutSubtreeIfNeeded() }
            try? await Task.sleep(for: pause)
        }

        /// How many seconds of the clock it took. The clock does not run ahead of a busy machine here.
        @discardableResult
        func comes(_ what: String, within seconds: Double, _ isTrue: () -> Bool) async throws -> TimeInterval {
            let start = clock.now
            while !isTrue() {
                let elapsed = clock.now.timeIntervalSince(start)
                guard elapsed < seconds else {
                    Issue.record("It never came to this: \(what)")
                    throw CancellationError()
                }
                // Keep simulated time at or below wall time while near the wait limit so CPU contention never inflates it.
                await tick(elapsed < 12 ? .milliseconds(100) : .milliseconds(40))
            }
            return clock.now.timeIntervalSince(start)
        }

        var questions: Int {
            get async { await gateway.requests(named: "HistoricalDataRequest").count }
        }

        func symbolsAsked(from start: Int) async -> [String] {
            await gateway.requests(named: "HistoricalDataRequest").dropFirst(start).map { request in
                let contract = request.group("contract")
                return [
                    contract?.text("symbol") ?? "?", contract?.text("exchange") ?? "?", request.text("barSizeSetting"), request.text("duration"),
                    request.text("whatToShow"), request.flag("keepUpToDate") ? "runs" : "once",
                ].joined(separator: " ")
            }
        }

        var candles: Int {
            controller.tradePageViewController.view.needsLayout = true
            return controller.tradePageViewController.currentChartViewModel?.bars.count ?? 0
        }

        func end() async {
            controller.window?.close()
            await store.shutdown()
            await gateway.shutDown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test("Ten rounds through Charts, Trade and Portfolio within three minutes ask for nothing twice, and a new chart stands at once")
    func rounds() async throws {
        let desk = try await Desk()
        await desk.store.navigate(to: .charts)
        await desk.pass(10)
        await desk.store.navigate(to: .trade)
        await desk.pass(10)
        await desk.store.navigate(to: .portfolio)
        await desk.pass(5)
        let first = await desk.questions
        for _ in 0..<9 {
            await desk.store.navigate(to: .charts)
            await desk.pass(6)
            await desk.store.navigate(to: .trade)
            await desk.pass(6)
            await desk.store.navigate(to: .portfolio)
            await desk.pass(5)
        }
        let all = await desk.questions
        print("A100 rounds: \(first) questions in the first round, \(all - first) in the nine after it")
        for line in Dictionary(grouping: await desk.symbolsAsked(from: first), by: { $0 }).map({ "\($0.value.count) x \($0.key)" }).sorted().prefix(60) { print("A100 again:", line) }
        await desk.store.selectSymbol("INTC", page: .trade)
        let wait = try await desk.comes("the chart of INTC", within: 700) { desk.store.navigation.activeSymbol == "INTC" && desk.candles > 20 }
        print("A100 rounds: a new chart after \(wait) s")
        #expect(all - first <= 30)
        // A busy machine takes some seconds to draw it. What stands behind IBKR's limits for history waits for minutes.
        #expect(wait <= 10)
        await desk.end()
    }

    @Test("Ten short outages within five minutes ask for the gap only, and a new chart stands at once")
    func outages() async throws {
        let desk = try await Desk()
        await desk.store.navigate(to: .charts)
        await desk.pass(15)
        let first = await desk.questions
        var counts: [Int] = []
        for _ in 0..<10 {
            let before = await desk.questions
            await desk.gateway.dropConnections()
            for _ in 0..<5 {
                await desk.pass(5)
                // The clock runs far ahead of the machine: what was told is taken in before it goes on.
                await desk.store.flushBrokerEvents(cycles: 2)
            }
            counts.append(await desk.questions - before)
        }
        print("A100 outages: \(first) questions before, then \(counts)")
        for line in Dictionary(grouping: await desk.symbolsAsked(from: first), by: { $0 }).map({ "\($0.value.count) x \($0.key)" }).sorted().prefix(60) { print("A100 again:", line) }
        #expect(desk.store.connectionState.isConnected && counts.allSatisfy { $0 > 0 }, "Each outage was taken in.")
        await desk.store.selectSymbol("INTC", page: .trade)
        let wait = try await desk.comes("the chart of INTC", within: 700) { desk.store.navigation.activeSymbol == "INTC" && desk.candles > 20 }
        print("A100 outages: a new chart after \(wait) s")
        #expect(counts.reduce(0, +) <= 160)
        #expect(wait <= 10)
        await desk.end()
    }
}
