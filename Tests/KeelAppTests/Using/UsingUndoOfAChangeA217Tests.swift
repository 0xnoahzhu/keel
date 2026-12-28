import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A217 through the real window: the change of a working order that the person drops comes back with ⌘Z, as every other draft does.
/// Nothing here is sent: every test compares the orders at the broker before and after.
@Suite("Using the app: ⌘Z right after the change of a working order was dropped (A217)", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct UsingUndoOfAChangeA217Tests {
    nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func say(_ key: String, _ user: AppUser) -> String { user.store.localizer.string(key) }

    private func menuTitle(_ id: CommandId, _ user: AppUser) throws -> (title: String, isLit: Bool) {
        for menu in user.menuController.mainMenu.items.compactMap(\.submenu) {
            guard let item = menu.items.first(where: { $0.action == id.standardAction }) else { continue }
            menu.update()
            return (item.title, item.isEnabled)
        }
        throw AppUserCannot.choose(id.rawValue, "it is in no menu")
    }

    private func spot(_ rect: CGRect, in view: NSView) -> Spot {
        let place = user(rect, of: view)
        return .at(place.midX, place.midY)
    }

    private func user(_ rect: CGRect, of view: NSView) -> CGRect {
        let frame = view.convert(rect, to: nil)
        return CGRect(x: frame.minX, y: (view.window?.frame.height ?? 0) - frame.maxY, width: frame.width, height: frame.height)
    }

    private func parked(_ id: String, _ user: AppUser) -> BrokerOrderPatch? {
        user.store.portfolioState.pendingModificationsByOrderId[id]?.patch
    }

    /// Clicks the × of the chart when its tag is there.
    private func drops(in canvas: ChartCanvasView, _ user: AppUser) async throws {
        #expect(await user.waits { canvas.placedTags.contains { $0.dropButtonFrame != nil } })
        let cross = try #require(canvas.placedTags.compactMap(\.dropButtonFrame).first)
        try await user.click(spot(cross, in: canvas))
        #expect(await user.waits { !canvas.placedTags.contains { $0.dropButtonFrame != nil } })
    }

    /// Drags the line of the first working order on the chart of Trade. Returns the order.
    private func dragsALine(_ user: AppUser) async throws -> Order {
        await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        let canvas = user.controller.tradePageViewController.chartCanvasView
        #expect(await user.waits { canvas.placedTags.contains { $0.lineId?.hasPrefix("o:") == true } })
        await user.settle()
        let line = try #require(canvas.model.lines.first { $0.isDraggable && $0.id.hasPrefix("o:") })
        let tag = try #require(canvas.placedTags.first { $0.lineId == line.id })
        try await user.holdMouse(on: spot(tag.frame, in: canvas))
        await user.dragPointer(by: CGVector(dx: 0, dy: -16))
        await user.letGo()
        let id = String(line.id.dropFirst(2))
        #expect(await user.waits { parked(id, user) != nil })
        return try #require(user.store.liveOpenOrders.first { $0.id == id })
    }

    // MARK: - On Trade

    @Test("× on the chart of Trade, then ⌘Z: the change is on its line again, ⇧⌘Z drops it again, and nothing is sent", arguments: languages)
    func onTrade(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let orders = await user.broker.openOrders()
            let id = try await dragsALine(user).id
            let canvas = user.controller.tradePageViewController.chartCanvasView
            let change = try #require(parked(id, user)), price = canvas.model.lines.first { $0.id == "o:\(id)" }?.price
            try await drops(in: canvas, user)
            #expect(parked(id, user) == nil)
            #expect(try menuTitle(.undo, user) == (say("menu.item.undo", user) + " " + say("ticket.action.discardChange", user), true)
                || menuTitle(.undo, user).title.contains(say("ticket.action.discardChange", user)))
            await user.press("z", .command)
            #expect(await user.waits { parked(id, user) == change })
            #expect(await user.waits { canvas.model.lines.first { $0.id == "o:\(id)" }?.price == price })
            #expect(canvas.placedTags.contains { $0.dropButtonFrame != nil })
            #expect(user.store.overlays.sheet == nil && user.store.trading.review == nil)

            #expect(await user.store.performRedo())
            #expect(parked(id, user) == nil)
            #expect(await user.broker.openOrders() == orders)
        }
    }

    // MARK: - In the Order Window

    private func field(_ key: String, _ user: AppUser) throws -> NSTextField {
        let label = say(key, user)
        return try #require(
            user.sight.views(of: NSTextField.self, in: user.controller.orderWindowSheetController.view).compactMap { $0 as? NSTextField }
                .first { $0.accessibilityLabel() == label || $0.cell?.accessibilityLabel() == label }, "\(label)"
        )
    }

    private func set(_ key: String, to value: String, _ user: AppUser) async throws {
        try await user.click(.view(try field(key, user)))
        await user.press("a", .command)
        await user.type(value)
    }

    /// Opens the change of the AAPL order at a limit, with another price and another quantity.
    private func writesAChange(_ user: AppUser) async throws -> (order: Order, patch: BrokerOrderPatch) {
        let order = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == "AAPL" && $0.limitPrice != nil && $0.status.isWorking })
        #expect(await user.store.openOrderChange(id: order.id))
        #expect(await user.nowSees(.kind(OrderFormView.self)))
        await user.settle()
        let limit = try #require(order.limitPrice)
        try await set("ticket.change.limitPrice", to: KeelFormat.price(limit + 1), user)
        try await set("ticket.size.quantity", to: "37", user)
        await user.settle()
        let patch = try #require(parked(order.id, user))
        #expect(patch.limitPrice == limit + 1 && patch.quantity == 37)
        return (order, patch)
    }

    @Test("× on the chart of the order window, then ⌘Z: price and quantity are in their fields again, and the window stays", arguments: languages)
    func inTheOrderWindow(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let orders = await user.broker.openOrders()
            let (order, patch) = try await writesAChange(user)
            let window = user.controller.orderWindowSheetController
            try await drops(in: window.leftColumnView.chartCanvasView, user)
            #expect(parked(order.id, user) == nil && window.currentTicketViewModel?.patch.isEmpty == true)
            #expect(try field("ticket.size.quantity", user).stringValue != "37")
            #expect(try menuTitle(.undo, user).isLit && menuTitle(.undo, user).title.contains(say("ticket.action.discardChange", user)))
            await user.press("z", .command)
            #expect(await user.waits { window.currentTicketViewModel?.patch == patch })
            #expect(parked(order.id, user) == patch)
            #expect(try field("ticket.size.quantity", user).stringValue == "37")
            #expect(try field("ticket.change.limitPrice", user).stringValue == patch.limitPrice.map { KeelFormat.price($0) })
            #expect(user.sees(.kind(OrderFormView.self)) && !user.store.isOrderReviewOpen && user.store.trading.review == nil)
            #expect(await user.broker.openOrders() == orders)
        }
    }

    @Test("Discard Change closes the window; ⌘Z puts the change back on the row of its order")
    func discardChange() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let orders = await user.broker.openOrders()
            let (order, patch) = try await writesAChange(user)
            try await user.click(user.button("Discard Change"))
            #expect(await user.nowMisses(.kind(OrderFormView.self)))
            #expect(parked(order.id, user) == nil)
            await user.press("z", .command)
            #expect(await user.waits { parked(order.id, user) == patch })
            #expect(!user.sees(.kind(OrderFormView.self)))
            #expect(await user.broker.openOrders() == orders)
        }
    }

    // MARK: - The Order Is Not What It Was

    /// What happened to the order between × and ⌘Z.
    enum Meanwhile: String, CaseIterable, Sendable { case cancelled, changed }

    @Test("The order ended or was changed meanwhile: no change comes back, and Keel says why", arguments: Meanwhile.allCases, languages)
    func notWhatItWas(meanwhile: Meanwhile, language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let order = try await dragsALine(user), canvas = user.controller.tradePageViewController.chartCanvasView
            try await drops(in: canvas, user)
            switch meanwhile {
            case .cancelled:
                try await user.broker.cancelOrder(id: order.id)
                #expect(await user.waits { !user.store.liveOpenOrders.contains { $0.id == order.id && $0.status.isWorking } })
            case .changed:
                var patch = BrokerOrderPatch()
                patch.quantity = order.totalQuantity.wholeShares + 1
                _ = try await user.broker.modifyOrder(id: order.id, patch: patch)
                #expect(await user.waits { user.store.liveOpenOrders.first { $0.id == order.id }?.totalQuantity != order.totalQuantity })
            }
            await user.settle()
            let orders = await user.broker.openOrders()
            await user.press("z", .command)
            await user.settle()
            #expect(parked(order.id, user) == nil)
            #expect(user.store.portfolioState.pendingModificationsByOrderId.isEmpty)
            let words = KeelStore.withoutStop(say(meanwhile == .cancelled ? "review.stale.order" : "ticket.change.notBack", user))
            let told = user.store.toldNotices.last
            #expect(told.map { $0.title + $0.text }?.lowercased().filter(\.isLetter) == words.lowercased().filter(\.isLetter), "\(String(describing: told?.spoken))")
            #expect(await user.broker.openOrders() == orders)
        }
    }

    @Test("A newer change of the same order stands there: ⌘Z brings the old one, ⇧⌘Z the newer one")
    func newerChange() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let id = try await dragsALine(user).id, old = try #require(parked(id, user))
            try await drops(in: user.controller.tradePageViewController.chartCanvasView, user)
            _ = try await dragsALine(user)
            var newer = try #require(user.store.portfolioState.pendingModificationsByOrderId[id])
            var patch = newer.patch
            patch.quantity = 7
            newer = try #require(PortfolioPendingOrderModification.make(orderId: id, patch: patch))
            user.store.portfolioState.pendingModificationsByOrderId[id] = newer
            #expect(await user.store.performUndo())
            #expect(parked(id, user) == old)
            #expect(await user.store.performRedo())
            #expect(parked(id, user) == newer.patch)
        }
    }

    @Test("× beside the changed price in the row of Orders is taken back as well")
    func inTheRow() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let orders = await user.broker.openOrders()
            let order = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == "AAPL" && $0.limitPrice != nil && $0.status.isWorking })
            var patch = BrokerOrderPatch()
            patch.limitPrice = try #require(order.limitPrice) + 1
            user.store.portfolioState.pendingModificationsByOrderId[order.id] = PortfolioPendingOrderModification.make(orderId: order.id, patch: patch)
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            user.controller.portfolioPageViewController.tableView.onDropPendingOrderModification?(order.id)
            #expect(await user.waits { parked(order.id, user) == nil })
            await user.press("z", .command)
            #expect(await user.waits { parked(order.id, user) == patch })
            #expect(await user.broker.openOrders() == orders)
        }
    }

    // MARK: - Pictures

    @Test("Pictures: the change that came back in the order window, and the words about an order that has changed", arguments: [
        (AppLanguageChoice.english, AppearanceThemeChoice.dark), (.simplifiedChinese, .light)
    ])
    func pictures(language: AppLanguageChoice, theme: AppearanceThemeChoice) async throws {
        guard let place = ProcessInfo.processInfo.environment["KEEL_A217_PICTURES"] else { return }
        try await AppUser.opensKeel(width: 1280, settings: KeelSettings(theme: theme, language: language)) { user in
            user.marketMoves = false
            let name = "\(language == .english ? "en" : "zh")-\(theme.rawValue)"
            _ = try await writesAChange(user)
            try user.takesPicture(to: URL(fileURLWithPath: "\(place)/a217-change-1-written-\(name).png"))
            try await drops(in: user.controller.orderWindowSheetController.leftColumnView.chartCanvasView, user)
            try user.takesPicture(to: URL(fileURLWithPath: "\(place)/a217-change-2-dropped-\(name).png"))
            await user.press("z", .command)
            await user.settle()
            try user.takesPicture(to: URL(fileURLWithPath: "\(place)/a217-change-3-back-\(name).png"))
            await user.press(.escape)
            let order = try await dragsALine(user)
            try await drops(in: user.controller.tradePageViewController.chartCanvasView, user)
            var patch = BrokerOrderPatch()
            patch.quantity = order.totalQuantity.wholeShares + 1
            _ = try await user.broker.modifyOrder(id: order.id, patch: patch)
            await user.settle()
            await user.press("z", .command)
            await user.settle()
            try user.takesPicture(to: URL(fileURLWithPath: "\(place)/a217-change-4-not-back-\(name).png"))
        }
    }
}
