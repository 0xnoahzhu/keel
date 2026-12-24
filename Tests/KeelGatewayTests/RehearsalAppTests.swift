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
        orders: Bool, hasPrices: Bool = true, at moment: String = "2026-12-22T10:30",
        _ work: (AppDelegate, KeelStore, MockGateway) async throws -> Void
    ) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a77-app")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: moment))
        // The whole day and IB's limits, as in the program.
        var day = WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41)
        if !hasPrices { for id in day.instruments.keys { day.instruments[id]?.access = .none } }
        let gateway = MockGateway(
            day, clock: Rehearsal.clock(from: start), timing: .recorded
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
            #expect(store.marketConfiguration.symbolPauseSeconds > 0, "Whoever runs through a list asks for the last symbol only (`A100`).")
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

    @Test("REH-V13: without any price the chain opens at the last close, which comes from the daily candles")
    func chainWithoutPrices() async throws {
        try await opens(orders: false, hasPrices: false) { _, store, _ in
            await comes("connected") { store.connectionState.isConnected }
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            let controller = MainWindowController(store: store, createLiveWindow: true)
            let content = try #require(controller.window?.contentView)
            let page = controller.tradePageViewController.optionChainViewController
            @MainActor func lays() {
                controller.syncFromStore()
                content.layoutSubtreeIfNeeded()
            }
            await comes("a chain and the last close") {
                lays()
                return page.viewModel.chain != nil && page.viewModel.environment.lastClose != nil
            }
            let close = try #require(page.viewModel.environment.lastClose)
            let rows = page.viewModel.rows(width: 900)
            #expect(rows.spotIndex == nil && rows.openingIndex != nil)
            await comes("the strikes at the last close in the middle") {
                lays()
                let shown = page.chainTableView.visibleStrikes
                return shown.min().map { $0 < close } == true && shown.max().map { $0 > close } == true
                    && shown.min() != rows.strikes.first
            }
            let reasons = Set(page.viewModel.builder.templates.map(\.disabledReason))
            #expect(reasons.count == 1 && reasons.first??.contains("strikes shown") == false, "\(reasons)")
            controller.window?.close()
        }
    }

    @Test("A101: live after the evening of a half day the close of that day stands over the chart, and its hours are named")
    func afterAHalfDay() async throws {
        try await opens(orders: false, at: "2026-12-24T17:10") { _, store, _ in
            await comes("connected") { store.connectionState.isConnected }
            await comes("positions") { store.effectivePositions.count == 12 }
            await store.selectSymbol("AAPL", page: .trade)
            let controller = MainWindowController(store: store, createLiveWindow: true)
            let content = try #require(controller.window?.contentView)
            let page = controller.tradePageViewController
            @MainActor func line() -> String? {
                page.view.needsLayout = true
                content.layoutSubtreeIfNeeded()
                return page.quoteHeaderView.displayModel?.extendedCloseComparisonLine
            }
            await comes("the close of 1:00 PM") { line()?.contains("Close 1:00 PM") == true }
            await comes("a chart") { (page.currentChartViewModel?.bars.count ?? 0) > 20 }
            let regular = page.currentChartViewModel?.bars.last { $0.session == "regular" }
            let close = try #require(regular?.close)
            #expect(line()?.contains(KeelFormat.price(close)) == true, "\(line() ?? "") \(close)")
            controller.window?.close()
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

    /// The most dangerous case of all: the order is at IBKR, its answer is lost, and Keel ends hard between Confirm and the answer.
    @Test("A95: the order arrived, its answer is lost, Keel ends and is opened again: it is found by its number, and nothing is sent twice", arguments: [true, false])
    func foundAfterARestart(_ arrives: Bool) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a95-app")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        let gateway = MockGateway(WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41), clock: Rehearsal.clock(from: start), timing: .recorded)
        await gateway.startLiving()
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let life = Task { while (try? await Task.sleep(for: .milliseconds(100))) != nil { await gateway.live() } }
        let disk = try DiskStore(rootDirectory: root)
        try await disk.saveGatewayChoice(GatewayChoice(market: .gateway, host: SocketListener.host, port: listener.port, isReadOnly: false))
        let words = ["KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port) orders", "KEEL_TEST_CLOCK": Rehearsal.word(for: start)]

        let first = app(root: root, words: words)
        await first.bootstrapWorkspace()
        let store = try #require(first.store)
        await comes("may send") { store.tradeGate.isAllowed }
        let account = try #require(store.shownAccount)
        let order = BrokerOrderRequest(accountId: account, contract: try .stock("AAPL"), side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100)
        let told = OrderDraft(contract: try .stock("AAPL"), side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100)
        let sent = { await gateway.requests(named: "PlaceOrderRequest").count }
        let ofBefore = await sent()
        if arrives { await gateway.loseNextAnswer() } else { await gateway.interruptNext("PlaceOrderRequest", .silence) }
        let sending = Task { try? await store.placeOrder(order, draft: told, told: told) }
        await comes("the order has left") { await sent() == ofBefore + 1 }
        // What the disk holds at this moment is all that the next run has: the first one gets no further word of the market.
        let kept = try await disk.orderQuestions(of: account)
        #expect(kept.count == 1 && kept.first?.told?.contract.symbol == "AAPL" && kept.first?.clientId == 41)
        let file = root.appendingPathComponent("config/unanswered-orders.json")
        let asItWas = try Data(contentsOf: file)
        await gateway.dropConnections()
        await store.shutdown()
        _ = await sending.result
        try asItWas.write(to: file)

        let second = app(root: root, words: words)
        await second.bootstrapWorkspace()
        let next = try #require(second.store)
        await comes("the banner names the order") { !next.trading.found.isEmpty }
        guard case .anotherMac(let title, _, _, _, _)? = next.connectionBanner else { Issue.record("\(String(describing: next.connectionBanner))"); return }
        #expect(title.hasPrefix(arrives ? "Working at IBKR:" : "Did not reach IBKR:") && title.contains("AAPL"), "\(title)")
        #expect(next.liveOpenOrders.contains { $0.contract.symbol == "AAPL" && $0.limitPrice == 100 } == arrives)
        await comes("it is struck out") { ((try? await disk.orderQuestions(of: account)) ?? kept).isEmpty }
        #expect(await sent() == ofBefore + 1, "Nothing goes twice.")
        #expect(second.applicationShouldTerminate(NSApplication.shared) != .terminateCancel, "Nothing is on its way.")
        await second.performGracefulQuit()
        life.cancel()
        await listener.end()
        await gateway.shutDown()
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
