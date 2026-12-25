import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A106: what became of an order, as the user reads it in the real window.
@Suite("Using the app: what became of an order")
@MainActor
struct UsingWhatBecameTests {
    /// An order of Keel far from the market, as IBKR's lists show it.
    private func adds(
        _ id: Int, _ symbol: String, side: OrderSide, type: String = "LMT", price: Double, of total: Decimal, filled: Decimal = 0, parent: Int? = nil,
        reference: String? = nil, _ user: AppUser
    ) async throws -> Order {
        let held = try #require(user.store.livePositions.first { $0.contract.symbol == symbol })
        let order = try Order(
            id: "k\(id)", orderId: id, permId: 700_000 + id, clientId: try #require(user.store.gatewayInfo?.clientId), parentId: parent,
            accountId: CanonicalMarket.accountId, contract: held.contract, side: side, orderType: type, totalQuantity: total,
            filledQuantity: filled, limitPrice: type == "LMT" ? price : nil, auxPrice: type == "LMT" ? nil : price, tif: .gtc, orderRef: reference,
            status: .submitted
        )
        await user.broker.addOrder(ofOtherProgram: order)
        #expect(await user.waits { user.store.liveOpenOrders.contains { $0.id == order.id } })
        await user.settle()
        return order
    }

    private func shows(_ part: String, _ user: AppUser) -> Bool {
        user.sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || user.drawnTexts().contains { $0.text.contains(part) }
    }

    @Test("2: the question before an entry is cancelled names its stop and target and what filled; the bell tells what became of them")
    func entryWithParts() async throws {
        try await AppUser.opensKeel(held: ["QQQ": 40]) { user in
            let entry = try await adds(9_200, "QQQ", side: .buy, price: 1, of: 100, filled: 40, user)
            _ = try await adds(9_201, "QQQ", side: .sell, type: "STP", price: 5, of: 100, parent: 9_200, user)
            _ = try await adds(9_202, "QQQ", side: .sell, price: 99_999, of: 100, parent: 9_200, user)
            try await user.click(.named("Orders \(user.store.liveOpenOrders.count { $0.status.isWorking })"))
            #expect(user.store.askCancelOrder(id: entry.id))
            #expect(await user.nowSees(.named("Cancel this order?")))
            let question = try #require(user.store.overlays.confirmationAlert?.message)
            #expect(question.contains("40 of 100 have filled already.") && question.contains("Sell stop 5.00 \u{00D7} 100"), "\(question)")
            try await user.click(.named("Cancel Order", in: KeelConfirmationAlertView.self))
            #expect(await user.waits { user.store.liveCompletedOrders.contains { $0.order.id == entry.id } })
            #expect(await user.waits { user.store.notificationEntries.contains { $0.id == "parts-filled-\(entry.id)" && $0.activeNeedsAction } })
            // The row of the cancelled order says how much of it filled.
            user.store.selectPortfolioTab(.cancelled)
            #expect(await user.waits { shows("40 / 100", user) }, "\(user.drawnTexts().map(\.text).sorted())")
        }
    }

    @Test("4: a closing order that filled in part says so in the note while it waits and when it ends")
    func filledInPart() async throws {
        try await AppUser.opensKeel(held: ["QQQ": 200]) { user in
            let closing = try await adds(9_100, "QQQ", side: .sell, price: 99_999, of: 600, filled: 400, reference: OrderReviewViewModel.closingReference, user)
            user.store.trading.replacedOrders[closing.id] = [try #require(user.store.liveOpenOrders.first { $0.id == closing.id })].compactMap { order in
                try? Order(
                    id: "gone", orderId: 9_099, clientId: order.clientId, accountId: order.accountId, contract: order.contract, side: .sell, orderType: "STP",
                    totalQuantity: 600, auxPrice: 5, tif: .gtc, status: .cancelled
                )
            }
            await user.store.undoStack.postNote(in: KeelStore.orderNotes, text: "Sent to IBKR: Sell 600 QQQ.")
            await user.store.refreshTradingNotes()
            await user.store.startFollowingSentOrder(id: closing.id, sentence: "Sell 600 QQQ")
            #expect(await user.waits { user.store.undoSnapshot.note(for: KeelStore.orderNotes)?.text.contains("400 of 600 filled, 200 still work.") == true })
            #expect(user.store.askCancelOrder(id: closing.id))
            try await user.click(.named("Cancel Order", in: KeelConfirmationAlertView.self))
            #expect(await user.waits { user.store.toldNotices.contains { $0.tone == .error && $0.title.contains("QQQ has no stop") } }, "\(user.store.toldNotices.map(\.spoken))")
            #expect(await user.waits { user.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(closing.id)") && $0.activeNeedsAction } },
                    "\(user.store.notificationEntries.prefix(4).map { ($0.id, $0.isOver, $0.item.body) })")
        }
    }

    @Test("3: the bell names the stop that went for a closing order, and its button leads to the chart, where another one can be written")
    func fromTheBellToTheChart() async throws {
        try await AppUser.opensKeel(held: ["QQQ": 200]) { user in
            let closing = try await adds(9_100, "QQQ", side: .sell, price: 99_999, of: 200, reference: OrderReviewViewModel.closingReference, user)
            user.store.trading.replacedOrders[closing.id] = [try Order(
                id: "gone", orderId: 9_099, clientId: closing.clientId, accountId: closing.accountId, contract: closing.contract, side: .sell,
                orderType: "STP", totalQuantity: 200, auxPrice: 5, tif: .gtc, status: .cancelled
            )]
            try await user.broker.cancelOrder(id: closing.id, in: closing.accountId)
            #expect(await user.waits { user.store.notificationEntries.contains { $0.activeNeedsAction && $0.item.order?.stopsGone != nil } })
            try await user.chooses("View", "Notifications")
            #expect(await user.waits { shows("the position has no stop.", user) && user.sees(.named("Show QQQ Chart", in: NotificationReaderView.self)) })
            try await user.click(.named("Show QQQ Chart", in: NotificationReaderView.self))
            #expect(await user.waits { user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "QQQ" },
                    "\(String(describing: user.window.contentView?.hitTest(user.pointer))) \(user.pointer) \(String(describing: user.store.selection))")
        }
    }

    @Test("4: the row of an order that filled in part has no English in the Chinese app")
    func partInChinese() async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese), held: ["QQQ": 200]) { user in
            _ = try await adds(9_300, "QQQ", side: .sell, price: 99_999, of: 600, filled: 400, user)
            user.store.selectPortfolioTab(.orders)
            // "Partly filled 400 / 600".
            #expect(await user.waits { shows("\u{90E8}\u{5206}\u{6210}\u{4EA4} 400 / 600", user) }, "\(user.drawnTexts().map(\.text).filter { $0.contains("400") })")
            #expect(!shows("Partial", user))
        }
    }

    @Test("5: an order comes while Cancel All asks: the first press cancels nothing and the question names it too")
    func asksAgain() async throws {
        try await AppUser.opensKeel(held: ["QQQ": 100]) { user in
            try await user.click(.named("Orders \(user.store.liveOpenOrders.count { $0.status.isWorking })"))
            let before = user.store.ordersOfCancelAll.count
            try await user.click("Cancel All…")
            #expect(await user.nowSees(.named("Cancel all \(before) working orders?")))
            _ = try await adds(9_400, "QQQ", side: .sell, type: "STP", price: 5, of: 100, user)
            try await user.click(.named("Cancel All Orders", in: KeelConfirmationAlertView.self))
            #expect(await user.nowSees(.named("Cancel all \(before + 1) working orders?")))
            let question = try #require(user.store.overlays.confirmationAlert?.message)
            #expect(question.contains("Sell stop 5.00 \u{00D7} 100 QQQ"), "\(question)")
            #expect(user.store.ordersOfCancelAll.count == before + 1)
            try await user.click(.named("Cancel All Orders", in: KeelConfirmationAlertView.self))
            #expect(await user.waits { !user.notes("\(before + 1) orders cancelled").isEmpty })
        }
    }
}
