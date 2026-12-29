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

    /// What a person does who looks at the review: these runs have no window on a screen, so the review is told that it was drawn (`A188`),
    /// and what has to be ticked is ticked, until Confirm can be pressed.
    private func comesToConfirm(_ session: OrderReviewSession, sourceLocation: SourceLocation = #_sourceLocation) async {
        await comes("Confirm", {
            session.noteDrawn(version: session.contentVersion, isVisible: true)
            for warning in session.review.warnings where warning.mustTick && !warning.isTicked { session.toggleWarning(warning.id) }
            return session.review.footer.isConfirmEnabled
        }, sourceLocation: sourceLocation)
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
            GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: !orders)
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

    @Test("A124: over the mock gateway an order is told as sent, filled and rejected, and the connection as lost and back; nothing is said twice")
    func whatTheBellSays() async throws {
        try await opens(orders: true) { _, store, gateway in
            await comes("may send") { store.tradeGate.isAllowed }
            @MainActor func said() -> String { store.toldNotices.map(\.spoken).joined(separator: " | ") }
            @MainActor func told(_ key: String) -> [Notice] { store.toldNotices.filter { $0.title.hasPrefix(store.localizer.string(key).replacing("%@", with: "").trimmingCharacters(in: .whitespaces)) } }
            await comes("the shares") { store.effectivePositions.contains { $0.contract.id == "stock:MSFT" } }
            let held = try #require(store.livePositions.first { $0.contract.id == "stock:MSFT" })
            await comes("a price") { store.quote(for: held.contract)?.bid != nil }
            let price = try #require(store.quote(for: held.contract)?.bid)
            #expect(await store.openClosingReview(contractId: "stock:MSFT"))
            let session = try #require(store.openedReview())
            await comes("the preview") { session.review.arming.previewPhase == .ready }
            // Nobody has seen this review yet: it cannot be sent (`A188`).
            #expect(!session.review.footer.isConfirmEnabled)
            await session.confirm()
            #expect(await gateway.messageCounts.filter(\.isChange).isEmpty)
            await comesToConfirm(session)
            await session.confirm()
            await comes("sent") { told("notice.order.sent").count == 1 }
            let sent = try #require(told("notice.order.sent").first?.key)
            _ = await RehearsalCommands.run("fill MSFT \(KeelFormat.price(price)) 1", on: gateway)
            _ = await RehearsalCommands.run("fill MSFT \(KeelFormat.price(price))", on: gateway)
            await comes("filled") { store.toldNotices.contains { $0.title == "Sold \(KeelFormat.quantity(held.quantity)) MSFT" } }
            let filled = store.toldNotices.first { $0.title == "Sold \(KeelFormat.quantity(held.quantity)) MSFT" }
            #expect(filled?.key == sent && filled?.text.contains("filled in full") == true && told("notice.order.sent").count == 1, "\(said())")

            #expect(await RehearsalCommands.run("refuse 201 Order rejected - reason: Margin.", on: gateway) == "ok")
            _ = try? await store.placeOrder(BrokerOrderRequest(
                accountId: held.accountId, contract: try .stock("AAPL"), side: .buy, orderType: "LMT", quantity: 2, limitPrice: 100
            ))
            await comes("rejected") { told("notice.order.rejected").count == 1 }
            #expect(store.notificationEntries.contains { $0.item.isUnread && $0.item.kind == .reject }, "\(said())")

            #expect(await RehearsalCommands.run("drop", on: gateway) == "ok")
            await comes("not connected") { store.notice?.stays == true || !told("notice.back.title").isEmpty }
            await comes("back") { store.connectionState.isConnected && told("notice.back.title").count >= 1 }
            #expect(Set(store.toldNotices.compactMap(\.fact)).count == store.toldNotices.compactMap(\.fact).count, "\(said())")
        }
    }

    /// The proof by hand of 24 December: a stock with a stop, `Close Position…`, and a cancel that IBKR confirms after more than five seconds.
    enum Meanwhile: CaseIterable { case nothing, listsOfTenSeconds, anotherOrder }

    /// Until A216 the news of any other order made Keel say `It is still working.` and forget that this stop belonged to a closing order: its
    /// end was then an entry that had been read already, and nothing said that the position had no stop.
    @Test("A109, A216: the cancel of the stop is confirmed after the closing order was given up: sheet, page and bell say that the position has no stop, and Review Again goes on", arguments: Meanwhile.allCases)
    func lateCancelOfTheStop(_ meanwhile: Meanwhile) async throws {
        try await opens(orders: true) { _, store, gateway in
            await comes("may send") { store.tradeGate.isAllowed }
            await comes("the shares") { store.effectivePositions.contains { $0.contract.id == "stock:MSFT" } }
            let msft = try #require(store.livePositions.first { $0.contract.id == "stock:MSFT" })
            let stop = try await store.placeOrder(BrokerOrderRequest(
                accountId: msft.accountId, contract: msft.contract, side: .sell, orderType: "STP", quantity: 120, auxPrice: 11
            ))
            await comes("the stop") { store.liveOpenOrders.contains { $0.id == stop.id && $0.status.isWorking } }
            // 4: trading in it is halted, and the stop would go: that is a line with a box.
            await gateway.halt("MSFT")
            await comes("the halt") { store.isTradingHalted(store.equityOrIndexContract(forSymbol: "MSFT")) }
            #expect(await store.openClosingReview(contractId: "stock:MSFT"))
            let session = try #require(store.openedReview())
            await comes("the line of the halt") { session.review.warnings.contains { $0.id == "halted" && $0.mustTick } }
            await gateway.halt("MSFT", false)
            await comes("trading goes on") { !session.review.warnings.contains { $0.id == "halted" } }

            // Nobody has seen this review yet: it cannot be sent, and the stop stays (`A188`).
            #expect(!session.review.footer.isConfirmEnabled)
            await session.confirm()
            #expect(await gateway.messageCounts.filter(\.isChange).map(\.name) == ["PlaceOrderRequest"], "Only the stop itself went out.")
            #expect(store.liveOpenOrders.contains { $0.id == stop.id && $0.status.isWorking })
            await comesToConfirm(session)
            // The cancel leaves, and its answer comes after Keel gave up.
            await gateway.interruptNext("CancelOrderRequest", .silence)
            let sending = Task { await session.confirm() }
            await comes("given up") { session.review.preview.refusalText?.contains("did not confirm in time") == true }
            await sending.value
            let known = try #require(store.liveOpenOrders.first { $0.id == stop.id }?.permId)
            @MainActor func saysItWorks() -> Bool { store.notificationEntries.contains { $0.item.order?.news == .cancelRefused && $0.item.symbol == "MSFT" } }
            switch meanwhile {
            case .nothing: break
            case .listsOfTenSeconds:
                try await Task.sleep(for: .seconds(10))
                #expect(!saysItWorks(), "Keel reads the lists every 2.5 seconds: that alone is no news.")
            case .anotherOrder:
                _ = try await store.placeOrder(BrokerOrderRequest(
                    accountId: msft.accountId, contract: try .stock("AAPL"), side: .buy, orderType: "LMT", quantity: 2, limitPrice: 100
                ))
                await comes("it still works") { saysItWorks() }
            }
            await gateway.cancelFromOutside(permId: Int64(known))
            await comes("the end is told in the sheet") { session.review.preview.refusalText?.contains("MSFT has no stop") == true }
            #expect(session.outcome == nil && session.review.preview.askAgainTitle == "Review Again")
            await comes("at the bell") { store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(stop.id)-") && $0.item.title == "MSFT has no stop" && $0.item.isUnread && $0.activeNeedsAction } }
            #expect(store.notificationEntries.count { $0.item.title == "MSFT has no stop" } == 1)
            await comes("on the page") { store.undoSnapshot.note(for: KeelStore.orderNotes)?.kind == .warning }
            session.askPreviewAgain()
            await comes("a new preview") { session.review.arming.previewPhase == .ready }
            await comesToConfirm(session)
            #expect(!store.liveOpenOrders.contains { $0.contract.symbol == "MSFT" && $0.totalQuantity == 120 }, "Nothing was sent.")
            session.cancel()
        }
    }

    @Test("A220: the stop of a held stock is cancelled from outside, live: one red entry at the bell, never two")
    func stopCancelledFromOutsideLive() async throws {
        try await opens(orders: true) { _, store, gateway in
            await comes("may send") { store.tradeGate.isAllowed }
            await comes("the shares") { store.effectivePositions.contains { $0.contract.id == "stock:MSFT" } }
            let msft = try #require(store.livePositions.first { $0.contract.id == "stock:MSFT" })
            let stop = try await store.placeOrder(BrokerOrderRequest(
                accountId: msft.accountId, contract: msft.contract, side: .sell, orderType: "STP", quantity: msft.quantity.wholeShares, auxPrice: 11
            ))
            await comes("the stop works with a permId") {
                store.liveOpenOrders.first { $0.id == stop.id && $0.status.isWorking }?.permId != nil
            }
            let permId = try #require(store.liveOpenOrders.first { $0.id == stop.id }?.permId)
            await gateway.cancelFromOutside(permId: Int64(permId))
            await comes("told at the bell") {
                store.notificationEntries.contains {
                    $0.item.title == "MSFT has no stop" && $0.item.isUnread && $0.activeNeedsAction && $0.item.sign == .reject
                }
            }
            // Wait past another poll cycle to confirm no duplicate entry appears.
            try await Task.sleep(for: .seconds(4))
            let forStop = store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(stop.id)-") }
            #expect(forStop.count == 1, "\(forStop.map { ($0.id, $0.item.title) })")
            #expect(store.notificationEntries.count { $0.item.title == "MSFT has no stop" } == 1)
            #expect(forStop.first?.item.body.contains("Cancelled outside Keel.") == true, "\(forStop.first?.item.body ?? "")")
        }
    }

    @Test("A220: the stop of a held stock is cancelled from outside during an outage: one red entry at the bell when back, never two")
    func stopCancelledFromOutsideDuringOutage() async throws {
        try await opens(orders: true) { _, store, gateway in
            await comes("may send") { store.tradeGate.isAllowed }
            await comes("the shares") { store.effectivePositions.contains { $0.contract.id == "stock:MSFT" } }
            let msft = try #require(store.livePositions.first { $0.contract.id == "stock:MSFT" })
            let stop = try await store.placeOrder(BrokerOrderRequest(
                accountId: msft.accountId, contract: msft.contract, side: .sell, orderType: "STP", quantity: msft.quantity.wholeShares, auxPrice: 11
            ))
            await comes("the stop works with a permId") {
                store.liveOpenOrders.first { $0.id == stop.id && $0.status.isWorking }?.permId != nil
            }
            let permId = try #require(store.liveOpenOrders.first { $0.id == stop.id }?.permId)
            await gateway.failConnections(with: .connectionRefused("away"))
            await gateway.dropConnections()
            await comes("socket is gone") { !store.connectionState.isConnected }
            await gateway.cancelFromOutside(permId: Int64(permId))
            await gateway.failConnections(with: nil)
            await comes("connection is back") { store.connectionState.isConnected }
            await comes("told at the bell") {
                store.notificationEntries.contains {
                    $0.item.title == "MSFT has no stop" && $0.item.isUnread && $0.activeNeedsAction && $0.item.sign == .reject
                }
            }
            try await Task.sleep(for: .seconds(4))
            let forStop = store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(stop.id)-") }
            #expect(forStop.count == 1, "\(forStop.map { ($0.id, $0.item.title) })")
            #expect(store.notificationEntries.count { $0.item.title == "MSFT has no stop" } == 1)
            #expect(forStop.first?.item.body.contains("Cancelled outside Keel.") == true, "\(forStop.first?.item.body ?? "")")
        }
    }

    @Test("A220 5a: a GTC stop missing from both IBKR lists over the wire tells once without guessing the reason and never leaks the internal marker")
    func stopMissingFromBothListsOverTheWire() async throws {
        try await opens(orders: true) { _, store, gateway in
            await comes("may send") { store.tradeGate.isAllowed }
            await comes("the shares") { store.effectivePositions.contains { $0.contract.id == "stock:MSFT" } }
            let msft = try #require(store.livePositions.first { $0.contract.id == "stock:MSFT" })
            let stop = try await store.placeOrder(BrokerOrderRequest(
                accountId: msft.accountId, contract: msft.contract, side: .sell, orderType: "STP",
                quantity: msft.quantity.wholeShares, auxPrice: 11, tif: .gtc
            ))
            await comes("the stop works with a permId") {
                store.liveOpenOrders.first { $0.id == stop.id && $0.status.isWorking }?.permId != nil
            }
            // Fresh scenario for the same account without this stop in either open or finished orders.
            let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
            let withoutStop = WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41)
            await gateway.signIn(to: withoutStop)
            await comes("reconnected and swept unseen stop") {
                store.notificationEntries.contains {
                    $0.item.title == "MSFT has no stop" && $0.item.isUnread && $0.activeNeedsAction && $0.item.sign == .reject
                }
            }
            try await Task.sleep(for: .seconds(4))
            let notices = store.notificationEntries.filter { $0.item.title == "MSFT has no stop" }
            #expect(notices.count == 1, "\(notices.map { ($0.id, $0.item.body) })")
            let body = try #require(notices.first?.item.body)
            #expect(!body.contains("Cancelled outside Keel."), "\(body)")
            #expect(!body.contains("Cancelled") && !body.lowercased().contains("expired"), "\(body)")
            #expect(!body.contains(CompletedOrder.endedUnseenText))
            let cancelledRow = await store.portfolioViewModel().cancelledTab.rows.first { $0.orderId == stop.id }
            #expect(cancelledRow?.reasonText == "Cancelled", "\(String(describing: cancelledRow?.reasonText))")
        }
    }

    @Test("A109: the held spread of the rehearsal: sold as one order it closes in the builder, the review and the row; sold without its short leg, the sold calls are named")
    func closingTheHeldSpread() async throws {
        try await opens(orders: true) { _, store, _ in
            await comes("may send") { store.tradeGate.isAllowed }
            @MainActor func calls() -> [Position] { store.livePositions.filter { $0.contract.symbol == "SPY" && $0.contract.option?.right == .call } }
            await comes("both legs") { calls().count == 2 }
            let long = try #require(calls().first { $0.quantity > 0 }), short = try #require(calls().first { $0.quantity < 0 })
            #expect(long.quantity == 5 && short.quantity == -5)

            await store.selectSymbol("SPY", page: .trade, tradeSubView: .optionChain)
            let controller = MainWindowController(store: store, createLiveWindow: true)
            let content = try #require(controller.window?.contentView)
            let page = controller.tradePageViewController.optionChainViewController
            func leg(_ position: Position, _ quantity: Int) throws -> StrategyLeg {
                let option = try #require(position.contract.option)
                return .option(right: option.right, strike: option.strike, quantity: quantity, price: 5, expiryId: option.expiry, symbol: "SPY")
            }
            let expiry = try #require(long.contract.option?.expiry), sold = try leg(long, -1), bought = try leg(short, 1)
            // Without a quote of each leg the builder has no figures.
            await comes("the prices of both legs") {
                controller.syncFromStore()
                content.layoutSubtreeIfNeeded()
                var both = StrategyBuilderViewModel(environment: page.viewModel.environment, expiryId: expiry)
                both.add(sold, quantity: -5)
                both.add(bought, quantity: 5)
                return both.figures.first { $0.id == .net }?.value != "\u{2014}"
            }
            var builder = StrategyBuilderViewModel(environment: page.viewModel.environment, expiryId: expiry)
            builder.add(sold, quantity: -5)
            #expect(builder.warnings.contains { $0.hasPrefix("After this order 3 SPY calls that you have sold") }, "\(builder.warnings)")
            builder.add(bought, quantity: 5)
            #expect(builder.warnings.isEmpty && builder.name == "Bull call spread to close", "\(builder.name): \(builder.warnings)")
            let loss = builder.figures.first { $0.id == .largestLoss }?.value
            #expect(loss == "\u{2014}" && builder.figures.first { $0.id == .buyingPower }?.value == "$0", "\(builder.figures.map(\.value))")
            controller.window?.close()

            // The review of the long call alone.
            #expect(await store.openClosingReview(contractId: long.contract.id))
            let session = try #require(store.openedReview())
            #expect(session.review.warnings.contains { $0.id == "soldCalls" && $0.mustTick && $0.text.contains("3 SPY calls") }, "\(session.review.warnings)")
            session.cancel()

            let order = try await store.placeOrder(BrokerOrderRequest(
                accountId: long.accountId, contract: try #require(store.equityOrIndexContract(forSymbol: "SPY")), comboLegs: [
                    try ComboOrderLeg(conId: long.contract.conId ?? 0, ratio: 1, side: .sell, contract: long.contract),
                    try ComboOrderLeg(conId: short.contract.conId ?? 0, ratio: 1, side: .buy, contract: short.contract)
                ],
                side: .sell, orderType: "LMT", quantity: 5, limitPrice: 9.9
            ))
            await comes("the order") { store.liveOpenOrders.contains { $0.id == order.id } }
            let working = try #require(store.liveOpenOrders.first { $0.id == order.id })
            #expect(working.strategyName(beside: store.effectivePositions) == "Bull call spread to close")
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
        try await disk.saveGatewayChoice(GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: false))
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
        guard case .anotherMac(let title, _, _, _)? = next.connectionBanner else { Issue.record("\(String(describing: next.connectionBanner))"); return }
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
            GatewayChoice(host: SocketListener.host, port: try await SocketListener.freePort())
        )
        for words in [["KEEL_HAND": "/hand"], ["KEEL_TEST_REHEARSAL": "50123"]] {
            let app = app(root: root, words: words.merging(["KEEL_TEST_CLOCK": "2027-03-01T10:30"]) { $1 })
            await app.bootstrapWorkspace()
            #expect(abs(try #require(app.store).clock.now.timeIntervalSinceNow) < 5)
            await app.performGracefulQuit()
        }
    }
}
