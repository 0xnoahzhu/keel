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

/// A166: real window over loopback socket against `MockGateway` reproducing the exact safety defect:
/// on Orders, pointer rests on META, META fills, rows move up so the NVDA option takes META's place,
/// and pressing/releasing at the resting pointer must never ask to cancel or touch the NVDA option.
@Suite("A166: row button safety over MockGateway", .serialized, .timeLimit(.minutes(4)))
@MainActor
struct RowButtonSafetyMockGatewayA166Tests {
    private func requireComes(
        _ what: String,
        _ isTrue: () async -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let end = ContinuousClock.now + .seconds(90)
        while await !isTrue() {
            if ContinuousClock.now >= end {
                try #require(Bool(false), "It never came to this: \(what)", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func opensWithWindow(
        _ work: @MainActor (KeelStore, MainWindowController, MockGateway) async throws -> Void
    ) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a166-mock")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        let gateway = MockGateway(
            WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41),
            clock: Rehearsal.clock(from: start),
            timing: .recorded
        )
        await gateway.startLiving()
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let life = Task { while (try? await Task.sleep(for: .milliseconds(100))) != nil { await gateway.live() } }
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: false)
        )
        let words = [
            "KEEL_HAND": "/hand",
            "KEEL_TEST_REHEARSAL": "\(listener.port) orders",
            "KEEL_TEST_CLOCK": Rehearsal.word(for: start)
        ]
        let app = AppDelegate(
            isHeadless: true,
            customRootDirectory: root,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                GatewayMarket.broker(
                    place: place,
                    isReadOnly: isReadOnly,
                    isForced: isForced,
                    autoReconnect: autoReconnect,
                    clock: clock,
                    log: log,
                    rehearsal: Rehearsal(environment: words)
                )
            },
            environment: words
        )
        await app.bootstrapWorkspace()
        let store = try #require(app.store)
        let controller = MainWindowController(store: store, createLiveWindow: true)
        let window = try #require(controller.window)
        window.setFrame(CGRect(x: 40, y: 40, width: 1440, height: 900), display: false)
        window.contentView?.layoutSubtreeIfNeeded()

        var failure: (any Error)?
        do {
            try await work(store, controller, gateway)
        } catch {
            failure = error
        }
        await controller.shutdown()
        window.contentView = nil
        window.close()
        await app.performGracefulQuit()
        life.cancel()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }

    private func mouseEvent(
        _ type: NSEvent.EventType,
        at windowPoint: CGPoint,
        window: NSWindow,
        clicks: Int = 1
    ) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type,
            location: windowPoint,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: type == .mouseMoved ? 0 : clicks,
            pressure: type == .leftMouseDown ? 1 : 0
        ))
    }

    private func findMetaAndFollowingOption(
        store: KeelStore,
        controller: MainWindowController
    ) async throws -> (
        ordersTable: PortfolioCanvasNSTableView,
        metaRowIndex: Int,
        metaOrderId: String,
        optionOrderId: String,
        cancelPointInWindow: CGPoint
    ) {
        let window = try #require(controller.window)
        store.selectPortfolioTab(.orders)
        let tableView = controller.portfolioPageViewController.tableView
        try await requireComes("connected with drawn orders including META and NVDA option") {
            controller.syncFromStore()
            window.contentView?.layoutSubtreeIfNeeded()
            let rows = tableView.portfolioViewModel.ordersTab.workingRows
            guard tableView.portfolioViewModel.activeTab == .orders,
                  let metaIdx = rows.firstIndex(where: { $0.underlyingSymbol == "META" }) else { return false }
            let cap = tableView.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            return rows.indices.contains(metaIdx + 1)
                && rows[metaIdx + 1].underlyingSymbol == "NVDA"
                && rows[metaIdx + 1].instrumentDisplayLabel != "NVDA"
                && tableView.ordersTableView.numberOfRows >= metaIdx + 2 + cap
        }

        let ordersTable = tableView.ordersTableView
        let rows = tableView.portfolioViewModel.ordersTab.workingRows
        let metaWorkingIdx = try #require(rows.firstIndex { $0.underlyingSymbol == "META" })
        let metaOrderId = rows[metaWorkingIdx].orderId
        let optionOrderId = rows[metaWorkingIdx + 1].orderId

        // Find the visual row index of META in ordersTableView (accounting for optional caption row).
        let captionOffset = controller.portfolioPageViewController.viewModel.ordersTab.caption != nil ? 1 : 0
        let metaRowIndex = metaWorkingIdx + captionOffset
        let metaRowRect = ordersTable.rect(ofRow: metaRowIndex)
        let rowCenterInWindow = ordersTable.convert(CGPoint(x: metaRowRect.midX, y: metaRowRect.midY), to: nil)

        // Hover over META so its row buttons appear, then locate META's Cancel button center.
        ordersTable.mouseEntered(with: try mouseEvent(.mouseMoved, at: rowCenterInWindow, window: window))
        ordersTable.mouseMoved(with: try mouseEvent(.mouseMoved, at: rowCenterInWindow, window: window))
        window.contentView?.layoutSubtreeIfNeeded()

        let overlay = ordersTable.rowActionsOverlay
        let cancelBody = try #require(
            overlay.bodiesById.first(where: { key, _ in
                key.contains("can") && key.contains(metaOrderId)
            })?.value ?? overlay.bodiesById.first(where: { key, body in
                let rectInTable = ordersTable.convert(body.bounds, from: body)
                return key.contains("can") && abs(rectInTable.midY - metaRowRect.midY) < 4
            })?.value,
            "Expected Cancel button for META row in overlay: \(Array(overlay.bodiesById.keys))"
        )
        let cancelInTable = ordersTable.convert(cancelBody.bounds, from: cancelBody)
        let cancelPointInWindow = ordersTable.convert(CGPoint(x: cancelInTable.midX, y: cancelInTable.midY), to: nil)

        // Rest pointer directly on META's Cancel button.
        ordersTable.mouseMoved(with: try mouseEvent(.mouseMoved, at: cancelPointInWindow, window: window))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(tableView.hoveredRowKey != nil)

        return (ordersTable, metaRowIndex, metaOrderId, optionOrderId, cancelPointInWindow)
    }

    @Test("META fills under resting pointer on Orders: press and release asks no question and touches no order")
    func metaFillsUnderRestingPointerDoesNotAskToCancelNvdaOption() async throws {
        try await opensWithWindow { store, controller, gateway in
            let window = try #require(controller.window)
            let content = try #require(window.contentView)
            let setup = try await findMetaAndFollowingOption(store: store, controller: controller)
            let cancelsBefore = await gateway.messageCounts.filter(\.isChange).count

            // META fills on the mock gateway; the NVDA option moves up into META's row while pointer stays still.
            let fillReply = await RehearsalCommands.run("fill META 590.5", on: gateway)
            #expect(fillReply.hasPrefix("ok"), "\(fillReply)")

            let tableView = controller.portfolioPageViewController.tableView
            try await requireComes("META left drawn working orders and NVDA option moved into its slot") {
                controller.syncFromStore()
                content.layoutSubtreeIfNeeded()
                let working = tableView.portfolioViewModel.ordersTab.workingRows
                let captionOffset = tableView.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
                let slotIdx = setup.metaRowIndex - captionOffset
                return !working.contains(where: { $0.orderId == setup.metaOrderId })
                    && working.indices.contains(slotIdx)
                    && working[slotIdx].orderId == setup.optionOrderId
                    && setup.ordersTable.numberOfRows >= slotIdx + 1 + captionOffset
            }

            // Pointer has NOT moved. Press and let go at the exact resting spot.
            let hit = content.hitTest(setup.cancelPointInWindow) ?? setup.ordersTable
            hit.mouseDown(with: try mouseEvent(.leftMouseDown, at: setup.cancelPointInWindow, window: window))
            controller.syncFromStore()
            hit.mouseUp(with: try mouseEvent(.leftMouseUp, at: setup.cancelPointInWindow, window: window))
            await store.flushBrokerEvents(cycles: 3)
            controller.syncFromStore()
            content.layoutSubtreeIfNeeded()

            #expect(store.overlays.confirmationAlert == nil, "Must not open Cancel alert for NVDA option after META filled under resting pointer")
            #expect(store.effectiveOpenOrders.contains { $0.id == setup.optionOrderId && $0.status.isWorking })
            #expect(await gateway.messageCounts.filter(\.isChange).count == cancelsBefore)
        }
    }

    @Test("META fills between press and release on Orders: letting go asks no question and touches no order")
    func metaFillsBetweenPressAndReleaseDoesNotAskToCancelNvdaOption() async throws {
        try await opensWithWindow { store, controller, gateway in
            let window = try #require(controller.window)
            let content = try #require(window.contentView)
            let setup = try await findMetaAndFollowingOption(store: store, controller: controller)
            let cancelsBefore = await gateway.messageCounts.filter(\.isChange).count

            // Press mouseDown on META's Cancel button (must NOT act on mouseDown).
            let hit = content.hitTest(setup.cancelPointInWindow) ?? setup.ordersTable
            hit.mouseDown(with: try mouseEvent(.leftMouseDown, at: setup.cancelPointInWindow, window: window))
            controller.syncFromStore()
            #expect(store.overlays.confirmationAlert == nil, "Cancel button must not act on mouseDown")

            // While held, META fills on the mock gateway and the NVDA option takes its slot.
            let fillReply = await RehearsalCommands.run("fill META 590.5", on: gateway)
            #expect(fillReply.hasPrefix("ok"), "\(fillReply)")

            let tableView = controller.portfolioPageViewController.tableView
            try await requireComes("META left drawn working orders and NVDA option took its slot while mouse held") {
                controller.syncFromStore()
                content.layoutSubtreeIfNeeded()
                let working = tableView.portfolioViewModel.ordersTab.workingRows
                let captionOffset = tableView.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
                let slotIdx = setup.metaRowIndex - captionOffset
                return !working.contains(where: { $0.orderId == setup.metaOrderId })
                    && working.indices.contains(slotIdx)
                    && working[slotIdx].orderId == setup.optionOrderId
                    && setup.ordersTable.numberOfRows >= slotIdx + 1 + captionOffset
            }

            // Now let go at the same resting point.
            hit.mouseUp(with: try mouseEvent(.leftMouseUp, at: setup.cancelPointInWindow, window: window))
            await store.flushBrokerEvents(cycles: 3)
            controller.syncFromStore()
            content.layoutSubtreeIfNeeded()

            #expect(store.overlays.confirmationAlert == nil, "Must not open Cancel alert when row filled between press and release")
            #expect(store.effectiveOpenOrders.contains { $0.id == setup.optionOrderId && $0.status.isWorking })
            #expect(await gateway.messageCounts.filter(\.isChange).count == cancelsBefore)
        }
    }
}
