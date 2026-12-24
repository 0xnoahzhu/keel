import AppKit
import Foundation
import KeelDomain
import KeelGateway
import KeelRehearsalKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelMock
@testable import KeelStorage

/// The whole app over a socket of this Mac and the market of a rehearsal, at the pace of a real clock: what `open.sh mock-1 rehearse`
/// opens, but for the window (`PLAN.md` A77).
@Suite("A77: the app over a socket", .serialized)
@MainActor
struct RehearsalAppTests {
    private func comes(_ what: String, _ isTrue: () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        let end = ContinuousClock.now + .seconds(90)
        while await !isTrue() {
            guard ContinuousClock.now < end else {
                Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The delegate with the words of open.sh. The market is made as in the app, only that a run without a window has to be handed it.
    private func app(root: URL, words: [String: String]) -> AppDelegate {
        AppDelegate(
            isHeadless: true, customRootDirectory: root,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                GatewayMarket.broker(
                    place: place, isReadOnly: isReadOnly, isForced: isForced, autoReconnect: autoReconnect, clock: clock, log: log,
                    rehearsal: Rehearsal(environment: words)
                )
            },
            environment: words
        )
    }

    private func opens(
        orders: Bool, _ work: (AppDelegate, KeelStore, MockGateway) async throws -> Void
    ) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a77-app")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        // The whole day and IB's limits, as in the program.
        let gateway = MockGateway(
            WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41), clock: Rehearsal.clock(from: start), timing: .recorded
        )
        await gateway.startLiving()
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let life = Task { while (try? await Task.sleep(for: .milliseconds(100))) != nil { await gateway.live() } }
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(market: .gateway, host: SocketListener.host, port: listener.port, isReadOnly: !orders)
        )
        var words = ["KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port)\(orders ? " orders" : "")", "KEEL_TEST_CLOCK": Rehearsal.word(for: start)]
        if !orders { words["KEEL_READ_ONLY"] = "1" }
        let app = app(root: root, words: words)
        await app.bootstrapWorkspace()
        var failure: (any Error)?
        do { try await work(app, try #require(app.store), gateway) } catch { failure = error }
        await app.performGracefulQuit()
        life.cancel()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }

    @Test("Reading only: positions, orders and a chart at 10:30 of the day, and nothing that changes anything went out")
    func reads() async throws {
        try await opens(orders: false) { _, store, gateway in
            await comes("connected") { store.connectionState.isConnected }
            #expect(abs(store.clock.now.timeIntervalSince(gateway.clock.now)) < 1, "Both have the same time.")
            await comes("positions") { store.effectivePositions.count == 12 }
            await comes("orders, the one of another program included") { store.effectiveOpenOrders.count == 6 }
            await store.selectSymbol("NVDA", page: .trade)
            // The window itself, which nobody puts on a screen, and what its page draws.
            let controller = MainWindowController(store: store, createLiveWindow: true)
            let content = try #require(controller.window?.contentView)
            @MainActor func candles() -> [Bar] {
                controller.tradePageViewController.view.needsLayout = true
                content.layoutSubtreeIfNeeded()
                return controller.tradePageViewController.currentChartViewModel?.bars ?? []
            }
            await comes("a chart") { candles().count > 20 }
            let last = candles().last
            await comes("a chart that goes on") { candles().last != last }
            controller.window?.close()
            if last == nil { Issue.record("\(await RehearsalCommands.run("messages", on: gateway))") }
            #expect(store.readOnlyReasons.contains(.forced) && !store.tradeGate.isAllowed)
            #expect(await gateway.messageCounts.filter(\.isChange).isEmpty)
        }
    }

    @Test("A82: the whole paper day with a chart under IB's limits: nothing is refused, and no more than 45 messages in a second")
    func paperDayUnderTheLimits() async throws {
        try await opens(orders: false) { _, store, gateway in
            await comes("connected") { store.connectionState.isConnected }
            await comes("positions") { store.effectivePositions.count == 12 }
            await store.selectSymbol("NVDA", page: .trade)
            let controller = MainWindowController(store: store, createLiveWindow: true)
            let content = try #require(controller.window?.contentView)
            await comes("a chart") {
                controller.tradePageViewController.view.needsLayout = true
                content.layoutSubtreeIfNeeded()
                return (controller.tradePageViewController.currentChartViewModel?.bars.count ?? 0) > 20
            }
            controller.window?.close()
            #expect(await gateway.brokenRules == [])
            #expect(await gateway.mostMessagesInASecond <= 45)
        }
    }

    @Test("With orders Keel may send, and the order arrives")
    func sends() async throws {
        try await opens(orders: true) { _, store, gateway in
            await comes("connected") { store.connectionState.isConnected }
            await comes("may send") { store.tradeGate.isAllowed }
            let account = try #require(store.shownAccount)
            let order = BrokerOrderRequest(
                accountId: account, contract: try .stock("AAPL"), side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100
            )
            _ = try await store.broker.placeOrder(order)
            #expect(await gateway.messageCounts.filter(\.isChange).map(\.name) == ["PlaceOrderRequest"])
            #expect(await gateway.workingOrder(of: "AAPL")?.clientId == 41)
        }
    }

    @Test("The word for the clock alone does nothing")
    func clockAlone() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a77-clock")
        defer { try? FileManager.default.removeItem(at: root) }
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(market: .gateway, host: SocketListener.host, port: try await SocketListener.freePort())
        )
        for words in [["KEEL_HAND": "/hand"], ["KEEL_TEST_REHEARSAL": "50123"]] {
            let app = app(root: root, words: words.merging(["KEEL_TEST_CLOCK": "2027-03-01T10:30"]) { $1 })
            await app.bootstrapWorkspace()
            #expect(abs(try #require(app.store).clock.now.timeIntervalSinceNow) < 5)
            await app.performGracefulQuit()
        }
    }
}
