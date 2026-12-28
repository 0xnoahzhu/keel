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
@testable import KeelUI

/// A171: while Keel does not ask before a cancel, over a loopback socket against `MockGateway`, which confirms a cancel after
/// 0, 50, 200 and 550 ms: a double click and a held key send one `CancelOrderRequest`, for the order that was pointed at.
@Suite("A171: cancelling without a question over MockGateway", .serialized, .timeLimit(.minutes(6)))
@MainActor
struct CancelWithoutQuestionMockGatewayA171Tests {
    @MainActor
    private struct App {
        let store: KeelStore
        let controller: MainWindowController
        let gateway: MockGateway
        let window: NSWindow
        var table: PortfolioTableView { controller.portfolioPageViewController.tableView }
        var drawn: [String] { table.portfolioViewModel.ordersTab.workingRows.map(\.orderId) }

        /// Time passes, and the window follows the store.
        func lives(_ milliseconds: Int) async {
            let end = ContinuousClock.now + .milliseconds(milliseconds)
            repeat {
                controller.syncFromStore()
                window.contentView?.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(5))
            } while ContinuousClock.now < end
            controller.syncFromStore()
            window.contentView?.layoutSubtreeIfNeeded()
        }

        func comes(_ what: String, _ isTrue: () -> Bool) async throws {
            let end = ContinuousClock.now + .seconds(60)
            while !isTrue() {
                try #require(ContinuousClock.now < end, "It never came to this: \(what)")
                await lives(10)
            }
        }

        /// The numbers of the orders in every request to cancel that has reached the gateway.
        func requests() async -> [Int] { await gateway.requests(named: "CancelOrderRequest").compactMap { $0.integer("orderId") } }

        func number(of id: String) throws -> Int { try #require(store.liveOpenOrders.first { $0.id == id }?.orderId) }

        private func event(_ type: NSEvent.EventType, at point: CGPoint, clicks: Int) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: type == .leftMouseDown ? 1 : 0
            ))
        }

        func points(at point: CGPoint) throws {
            table.ordersTableView.mouseMoved(with: try event(.mouseMoved, at: point, clicks: 0))
            controller.peekContainerController.commandBarView.mouseMoved(with: try event(.mouseMoved, at: point, clicks: 0))
            window.contentView?.layoutSubtreeIfNeeded()
        }

        func clicks(at point: CGPoint, count: Int, held milliseconds: Int = 0) async throws {
            let hit = try #require(window.contentView?.hitTest(point))
            hit.mouseDown(with: try event(.leftMouseDown, at: point, clicks: count))
            if milliseconds > 0 { await lives(milliseconds) }
            hit.mouseUp(with: try event(.leftMouseUp, at: point, clicks: count))
        }

        func delete(isRepeat: Bool) throws {
            window.sendEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}",
                isARepeat: isRepeat, keyCode: 51
            )))
        }

        /// The middle of `Cancel…` of a drawn order, with the pointer on it.
        func pointsAtCancel(of id: String) throws -> CGPoint {
            let orders = table.ordersTableView, model = table.portfolioViewModel.ordersTab
            let row = try #require(model.workingRows.firstIndex { $0.orderId == id }) + (model.caption != nil ? 1 : 0)
            let rect = orders.rect(ofRow: row)
            try points(at: orders.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil))
            let body = try #require(orders.rowActionsOverlay.bodiesById.first { key, body in
                key.contains("can:") && rect.intersects(orders.convert(body.bounds, from: body))
            }?.value)
            let point = body.convert(CGPoint(x: body.bounds.midX, y: body.bounds.midY), to: nil)
            try points(at: point)
            return point
        }

        /// An order for which nothing is asked, above another one that takes its place. The list moves with the market, and the only stop of
        /// the 600 NVDA stands above the others at times: about that one Keel asks, as it should.
        func nextOrder() throws -> String {
            let own = drawn.filter { id in
                store.liveOpenOrders.first { $0.id == id }.map { $0.clientId == store.gatewayInfo?.clientId && $0.orderType == "LMT" && $0.side == .buy } == true
            }
            return try #require(own.first { $0 != drawn.last }, "\(drawn)")
        }
    }

    /// Orders of the rehearsal day and some more, and no question today.
    private func opensWithoutQuestion(_ work: @MainActor (App) async throws -> Void) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a171-mock")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        let gateway = MockGateway(
            WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41), clock: Rehearsal.clock(from: start), timing: .recorded
        )
        await gateway.startLiving()
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let life = Task { while (try? await Task.sleep(for: .milliseconds(10))) != nil { await gateway.live() } }
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: false)
        )
        let words = [
            "KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port) orders", "KEEL_TEST_CLOCK": Rehearsal.word(for: start)
        ]
        let delegate = AppDelegate(
            isHeadless: true,
            customRootDirectory: root,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                GatewayMarket.broker(
                    place: place, isReadOnly: isReadOnly, isForced: isForced, autoReconnect: autoReconnect, clock: clock, log: log,
                    rehearsal: Rehearsal(environment: words)
                )
            },
            environment: words
        )
        await delegate.bootstrapWorkspace()
        let store = try #require(delegate.store)
        let controller = MainWindowController(store: store, createLiveWindow: true)
        let window = try #require(controller.window)
        window.setFrame(CGRect(x: 40, y: 40, width: 1440, height: 900), display: false)
        let app = App(store: store, controller: controller, gateway: gateway, window: window)

        var failure: (any Error)?
        do {
            store.selectPortfolioTab(.orders)
            try await app.comes("orders are drawn") { app.drawn.count >= 4 && store.areOrdersKnown }
            let stock = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            for index in 0..<16 {
                _ = try await store.placeOrder(BrokerOrderRequest(
                    contract: stock, side: .buy, orderType: "LMT", quantity: 10 + index, limitPrice: 100 + Double(index), tif: .day
                ))
            }
            try await app.comes("the new orders are drawn") { app.drawn.count >= 18 }
            let first = try app.nextOrder()
            #expect(store.askCancelOrder(id: first))
            store.setConfirmationAlertSuppression(true)
            let alert = try #require(store.overlays.confirmationAlert)
            await store.answerConfirmationAlert(id: alert.id, buttonIndex: try #require(alert.buttons.firstIndex { $0.role == .destructive }))
            try await app.comes("the first one is cancelled") { !app.drawn.contains(first) }
            #expect(store.isCancelAlertResting)
            await app.lives(700)
            try await work(app)
        } catch {
            failure = error
        }
        await controller.shutdown()
        window.contentView = nil
        window.close()
        await delegate.performGracefulQuit()
        life.cancel()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }

    private func answers(after milliseconds: Int, _ app: App) async {
        var timing = MockGateway.Timing.recorded
        timing.cancellation = Double(milliseconds) / 1000
        await app.gateway.setTiming(timing)
    }

    private func expectsOne(_ number: Int, since before: [Int], _ id: String, _ words: String, _ app: App) async throws {
        do { try await app.comes("\(words): the order is gone") { !app.drawn.contains(id) } } catch {
            // Which half is missing: the request, or what became of its answer.
            let order = app.store.liveOpenOrders.first { $0.id == id }
            Issue.record("""
            \(words): order \(number) is \(order.map { "\($0.side) \($0.contract.symbol) \($0.orderType), \($0.status)" } ?? "gone from the store"); requests \(await app.requests().dropFirst(before.count)); \
            question \(app.store.overlays.confirmationAlert.map { "\($0)" } ?? "none"); resting \(app.store.isCancelAlertResting); \
            connected \(app.store.connectionState.isConnected); notes \(app.store.toldNotices.suffix(3).map(\.title))
            """)
            throw error
        }
        await app.lives(400)
        #expect(Array(await app.requests().dropFirst(before.count)) == [number], "\(words): the requests to cancel")
        #expect(app.store.overlays.confirmationAlert == nil, "\(words): no question")
    }

    private static let pauses = [0, 50, 200, 550]

    @Test("A double click on a row of Orders: one request, for the order pointed at, whenever the gateway answers")
    func rows() async throws {
        try await opensWithoutQuestion { app in
            var rounds = 0
            for pause in Self.pauses {
                await answers(after: pause, app)
                // Quick, the usual pace, and with the button held down while the answer comes.
                for (between, held) in [(0, 0), (120, 0), (30, 650)] {
                    let id = try app.nextOrder(), number = try app.number(of: id), before = await app.requests()
                    let point = try app.pointsAtCancel(of: id)
                    try await app.clicks(at: point, count: 1)
                    if between > 0 { await app.lives(between) }
                    try await app.clicks(at: point, count: 2, held: held)
                    try await expectsOne(number, since: before, id, "answer after \(pause) ms, \(between) ms between, held \(held) ms", app)
                    await app.lives(700)
                    rounds += 1
                }
            }
            #expect(rounds == 12)
        }
    }

    @Test("A double click on the button of the preview: one request, whenever the gateway answers")
    func preview() async throws {
        try await opensWithoutQuestion { app in
            var rounds = 0
            for pause in Self.pauses {
                await answers(after: pause, app)
                for (between, held) in [(0, 0), (120, 0), (30, 650)] {
                    let id = try app.nextOrder(), number = try app.number(of: id), before = await app.requests()
                    app.store.setSelection(.order(id: id))
                    if !app.store.overlays.isPeekOpen { app.store.toggleQuickLook() }
                    let bar = app.controller.peekContainerController.commandBarView
                    try await app.comes("the preview shows the order") {
                        if case .workingOrder(id, _) = app.controller.peekContainerController.viewModel.target { true } else { false }
                    }
                    await app.lives(700)
                    let rect = try #require(bar.buttonHitRects.first { $0.button.id == "cmd-cancel" }?.rect)
                    let point = bar.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
                    try app.points(at: point)
                    try await app.clicks(at: point, count: 1)
                    if between > 0 { await app.lives(between) }
                    try await app.clicks(at: point, count: 2, held: held)
                    try await expectsOne(number, since: before, id, "preview, answer after \(pause) ms, \(between) ms between, held \(held) ms", app)
                    rounds += 1
                }
            }
            #expect(rounds == 12)
        }
    }

    @Test("Delete held down: one request, whenever the gateway answers")
    func heldKey() async throws {
        try await opensWithoutQuestion { app in
            for pause in Self.pauses {
                await answers(after: pause, app)
                let id = try app.nextOrder(), number = try app.number(of: id), before = await app.requests()
                app.store.setSelection(.order(id: id))
                await app.lives(100)
                app.window.makeFirstResponder(app.table.ordersTableView)
                try app.delete(isRepeat: false)
                for _ in 0..<25 {
                    await app.lives(30)
                    try app.delete(isRepeat: true)
                }
                // Pressed anew, after the row is gone: nothing stands there to cancel.
                try app.delete(isRepeat: false)
                try await expectsOne(number, since: before, id, "Delete, answer after \(pause) ms", app)
            }
        }
    }
}
