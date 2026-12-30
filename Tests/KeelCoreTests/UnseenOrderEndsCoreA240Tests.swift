import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Step A240 (KeelCore): unseen-end wording across note, capsule, bell, Peek preview, and `OrdersAtClosing` / `WatchedStops`.
@Suite("A240: KeelCore unseen order ends, wording, and watched stops", .timeLimit(.minutes(2)))
@MainActor
struct UnseenOrderEndsCoreA240Tests {
    private func makeStore() async throws -> (store: KeelStore, broker: SimulatedBroker, clock: TestClock, sounds: SilentSoundOutput, root: URL) {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let sounds = SilentSoundOutput()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a240-core")
        let (store, _) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, rootDirectory: root, effects: .silent(sound: sounds)
        )
        await store.open()
        await store.connect()
        await store.flushBrokerEvents()
        return (store, broker, clock, sounds, root)
    }

    @Test("P2: an unseen non-stop end uses endedUnseen words on note, capsule, bell, and Peek in EN and ZH while Cancelled tab stays A220")
    func unseenEndWordingAcrossAllSurfaces() async throws {
        let (store, broker, clock, _, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
        let order = try Order(
            id: "unseen-aapl-1", orderId: 901, permId: 88_901, accountId: CanonicalMarket.accountId,
            contract: aapl, side: .buy, orderType: "LMT", totalQuantity: 100, filledQuantity: 25,
            limitPrice: 200, averageFillPrice: 200, tif: .day, status: .cancelled
        )
        let unseen = CompletedOrder(
            order: order, completedAt: clock.now, outcome: .cancelled, statusText: CompletedOrder.endedUnseenText
        )
        await broker.say([
            .ordersSnapshot(accountId: order.accountId, open: store.liveOpenOrders, completed: [unseen] + store.liveCompletedOrders)
        ])
        await store.flushBrokerEvents()
        await store.notifyEndOfOrder(id: order.id)

        // 1. Notification entry (the note)
        let entry = try #require(store.notificationEntries.first { $0.id.hasPrefix("ord-end-\(order.id)-") })
        #expect(entry.item.order?.news == .endedUnseen)
        #expect(entry.item.title == "Buy limit 200.00 \u{00D7} 100 AAPL no longer works")
        #expect(entry.item.body.contains("25 of 100 had filled."))
        #expect(entry.item.body.contains("It ended while Keel was not connected, and IBKR\u{2019}s lists do not tell how."))
        #expect(!entry.item.title.lowercased().contains("cancelled"))

        // 2. Capsule at the bell
        let capsule = try #require(store.toldNotices.last { $0.key == "order-\(order.id)" })
        #expect(capsule.title == "No longer works")

        // 3. Bell popover & Notifications page in English and Simplified Chinese
        let bellRowsEn = NotificationsViewModel(store: store).popoverGroups.flatMap(\.rows)
        let rowEn = try #require(bellRowsEn.first { $0.id == entry.id })
        #expect(rowEn.title.contains("no longer works") && !rowEn.title.lowercased().contains("cancelled"))
        try await store.setLanguage(.simplifiedChinese)
        let bellRowsZh = NotificationsViewModel(store: store).popoverGroups.flatMap(\.rows)
        let rowZh = try #require(bellRowsZh.first { $0.id == entry.id })
        // Simplified Chinese for "No longer works"
        #expect(rowZh.title.contains("\u{4E0D}\u{518D}\u{6709}\u{6548}"))
        // Simplified Chinese for "It ended while Keel was not connected"
        #expect(store.engineText.body(of: entry.item).contains("\u{5B83}\u{5728} Keel \u{672A}\u{8FDE}\u{63A5}\u{65F6}\u{7ED3}\u{675F}"))

        // 4. Peek preview of the note (EN and ZH)
        let peekZh = PeekNoticeWords(entry.item, engine: store.engineText)
        // Simplified Chinese for "Order has ended"
        #expect(peekZh.shortTitle == "\u{8BA2}\u{5355}\u{5DF2}\u{7ED3}\u{675F}")
        #expect(peekZh.markKey == "peek.notice.mark.endedUnseen")
        try await store.setLanguage(.english)
        let peekEn = PeekNoticeWords(entry.item, engine: store.engineText)
        #expect(peekEn.shortTitle == "Order has ended")
        #expect(peekEn.title.contains("no longer works") && !peekEn.title.lowercased().contains("cancelled"))

        // 5. Cancelled tab row stays as A220 decided
        let cancelledRow = try #require((await store.portfolioViewModel()).cancelledTab.rows.first { $0.orderId == order.id })
        #expect(cancelledRow.reasonText == "Cancelled \u{00B7} 25 of 100 had filled.")
        #expect(cancelledRow.quantityText == "25 / 100")
        await store.shutdown()
    }

    @Test("P4: a stop parked in stopsOfFailedClose as endedUnseen drops with no warning when late fills upgrade it to filled during the 2 s wait")
    func parkedUnseenStopUpgradedToFilledDuringPositionWait() async throws {
        let (store, broker, clock, _, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let stop = try #require(store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder })
        let unseenOrder = try Order(
            id: stop.id, orderId: stop.orderId, permId: stop.permId, accountId: stop.accountId, contract: stop.contract,
            side: stop.side, orderType: stop.orderType, totalQuantity: stop.totalQuantity, auxPrice: stop.auxPrice,
            tif: stop.tif, status: .cancelled
        )
        let unseen = CompletedOrder(order: unseenOrder, completedAt: clock.now, outcome: .cancelled, statusText: CompletedOrder.endedUnseenText)
        await broker.say([
            .ordersSnapshot(
                accountId: stop.accountId,
                open: store.liveOpenOrders.filter { $0.id != stop.id },
                completed: [unseen] + store.liveCompletedOrders
            )
        ])
        await store.flushBrokerEvents()
        #expect(store.trading.stopsOfFailedClose[stop.id]?.end != nil)

        // Late fills upgrade the stop to `.filled` within the 2 s settle wait.
        let filledOrder = try Order(
            id: stop.id, orderId: stop.orderId, permId: stop.permId, accountId: stop.accountId, contract: stop.contract,
            side: stop.side, orderType: stop.orderType, totalQuantity: stop.totalQuantity, filledQuantity: stop.totalQuantity,
            auxPrice: stop.auxPrice, averageFillPrice: 172.00, tif: stop.tif, status: .filled
        )
        let filled = CompletedOrder(
            order: filledOrder, completedAt: clock.now, outcome: .filled, statusText: "Filled Size: 600"
        )
        await broker.say([
            .ordersSnapshot(
                accountId: stop.accountId,
                open: store.liveOpenOrders,
                completed: [filled] + store.liveCompletedOrders.filter { $0.order.id != stop.id }
            )
        ])
        await store.flushBrokerEvents()
        clock.advance(seconds: StopOfAFailedClose.secondsForThePosition + 1.0)
        for _ in 0..<100 { await Task.yield() }
        await store.flushBrokerEvents()

        #expect(store.trading.stopsOfFailedClose[stop.id] == nil)
        #expect(store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }.isEmpty)
        #expect(store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(stop.id)-") }.isEmpty)
        await store.shutdown()
    }

    @Test("P2/P4: a stop parked in stopsOfFailedClose as endedUnseen whose position closes during the 2 s wait is told as endedUnseen, never cancelled")
    func parkedUnseenStopWhosePositionClosesTellsEndedUnseen() async throws {
        let (store, broker, clock, _, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let stop = try #require(store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder })
        let unseenOrder = try Order(
            id: stop.id, orderId: stop.orderId, permId: stop.permId, accountId: stop.accountId, contract: stop.contract,
            side: stop.side, orderType: stop.orderType, totalQuantity: stop.totalQuantity, auxPrice: stop.auxPrice,
            tif: stop.tif, status: .cancelled
        )
        let unseen = CompletedOrder(order: unseenOrder, completedAt: clock.now, outcome: .cancelled, statusText: CompletedOrder.endedUnseenText)
        await broker.say([
            .ordersSnapshot(
                accountId: stop.accountId,
                open: store.liveOpenOrders.filter { $0.id != stop.id },
                completed: [unseen] + store.liveCompletedOrders
            )
        ])
        await store.flushBrokerEvents()
        #expect(store.trading.stopsOfFailedClose[stop.id]?.end != nil)

        // Position closes during the 2 s wait (still no fills or completed orders).
        await broker.say([
            .positionsUpdated(accountId: stop.accountId, positions: store.livePositions.filter { $0.contract.symbol != "NVDA" })
        ])
        await store.flushBrokerEvents()
        clock.advance(seconds: StopOfAFailedClose.secondsForThePosition + 1.0)
        for _ in 0..<100 { await Task.yield() }
        await store.flushBrokerEvents()

        #expect(store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }.isEmpty)
        let entry = try #require(store.notificationEntries.first { $0.id.hasPrefix("ord-end-\(stop.id)-") })
        #expect(entry.item.order?.news == .endedUnseen)
        #expect(entry.item.title.contains("no longer works") && !entry.item.title.lowercased().contains("cancelled"))
        #expect(entry.item.body.contains("do not tell how"))
        #expect(store.toldNotices.contains { $0.title == "No longer works" })
        await store.shutdown()
    }
}
