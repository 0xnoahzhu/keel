import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// A212 with the pointer and the keys: whatever opens the order window, its side and its contract are the ones that were clicked, while a draft
/// of the other side is kept for the same contract, and others for another stock and another option.
@Suite("Using the app: the order window opens as clicked (A212)", .serialized)
@MainActor
struct UsingTheOrderWindowAsClickedA212Tests {
    private func written(_ contract: Contract, _ side: OrderSide, quantity: Int, limit: Double) -> OrderDraft {
        OrderDraft(contract: contract, side: side, orderType: "LMT", quantity: quantity, limitPrice: limit, tif: .gtc, isTouched: true)
    }

    private func tile(_ user: AppUser, _ number: Int) -> ChartTileView? {
        let tiles = user.sight.views(of: ChartTileView.self).compactMap { $0 as? ChartTileView }
        return tiles.indices.contains(number) ? tiles[number] : nil
    }

    private func closeWindow(_ user: AppUser) async {
        await user.press(.escape)
        if user.sees(.kind(OrderFormView.self)) { await user.press(.escape) }
        #expect(await user.nowMisses(.kind(OrderFormView.self)))
        await user.settle()
    }

    /// Opens the window for both sides by `act`, each time over a kept draft of the other side, and closes it as it was opened.
    private func check(
        _ place: String, _ contract: Contract, _ user: AppUser, sides: [OrderSide] = [.buy, .sell], _ act: @MainActor (OrderSide) async throws -> Void
    ) async throws {
        let store = user.store
        let option = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 190, right: .put)
        let aapl = try #require(store.knownContract(forSymbol: "AAPL"))
        for side in sides {
            let other: OrderSide = side == .buy ? .sell : .buy
            for draft in [written(contract, other, quantity: 37, limit: 3.21), written(aapl, other, quantity: 12, limit: 220), written(option, other, quantity: 4, limit: 2)] {
                #expect(await store.openOrderTicket(draft: draft, reviews: false))
                await store.closeOrderWindow()
            }
            await user.settle()
            let kept = store.parkedOrderDraftsByKey
            #expect(kept[contract.id]?.side == other && kept.count >= 3)
            try await act(side)
            #expect(await user.nowSees(.kind(OrderFormView.self)), "\(place), \(side)")
            #expect(user.draft?.contract.id == contract.id && user.draft?.side == side, "\(place), \(side): \(String(describing: user.draft?.side)) \(user.draft?.contract.id ?? "none")")
            #expect(user.draft?.quantity == 37, "\(place), \(side)")
            await closeWindow(user)
            #expect(store.parkedOrderDraftsByKey == kept, "\(place), \(side)")
        }
    }

    @Test("Trade: the rungs of the book, B and S, the menu Trade, the menu of a list")
    func trade() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            await user.press("2", .command)
            try #require(await user.nowSees(.kind(OrderBookPaneView.self)))
            try await check("book", nvda, user) { side in
                let book = user.controller.tradePageViewController.detailViewController.bookAndTapeView.bookPane
                book.layoutSubtreeIfNeeded()
                let rung = try #require(book.rowPlacements.first { $0.row.side == (side == .buy ? .ask : .bid) && $0.row.isInteractive })
                let place = book.convert(CGPoint(x: rung.frame.midX, y: rung.frame.midY), to: nil)
                try await user.click(.at(place.x, user.window.frame.height - place.y))
                #expect(user.draft?.limitPrice == rung.row.price)
            }
            try await check("key", nvda, user) { await user.press($0 == .buy ? "b" : "s") }
            try await check("menu Trade", nvda, user) { try await user.chooses("Trade", $0 == .buy ? "Buy NVDA\u{2026}" : "Sell NVDA\u{2026}") }
            try await check("menu of a list", nvda, user) { side in
                try await user.rightClick(.row("NVDA", in: ListPaneView.self))
                try await user.click(.row(side == .buy ? "Buy\u{2026}" : "Sell\u{2026}"))
            }
        }
    }

    @Test("Option chain: the shares above it, the menu of a contract")
    func optionChain() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            #expect(await user.nowSees(.named("Add to the strategy: buy one NVDA Dec 11 185 Call")))
            try await check("shares of the chain", nvda, user) { try await user.click(.named($0 == .buy ? "Buy Shares" : "Sell Shares")) }
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
            try await check("menu of a contract", call, user) { side in
                try await user.rightClick(.named("Add to the strategy: buy one NVDA Dec 11 185 Call"))
                try await user.click(.row("\(side == .buy ? "Buy" : "Sell") NVDA Dec 11 185 Call\u{2026}"))
            }
        }
    }

    @Test("Charts: the menu of a tile")
    func charts() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("3", .command)
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            #expect(await user.waits { tile(user, 0)?.canvas != nil && tile(user, 0)?.content.tile.bars.isEmpty == false })
            let symbol = try #require(tile(user, 0)?.content.tile.symbol)
            let contract = try #require(user.store.knownContract(forSymbol: symbol))
            try await check("tile", contract, user) { side in
                try await user.rightClick(.view(try #require(tile(user, 0))).part(0.4, 0.5))
                try await user.click(.row("\(side == .buy ? "Buy" : "Sell") \(symbol)\u{2026}"))
            }
        }
    }

    @Test("Portfolio: the menu of a row, B and S, and the preview with its buttons and keys")
    func portfolio() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            // At the left of the row: the preview, once open, lies over its right part (A225).
            let row = Spot.row("NVDA", in: PortfolioTableView.self).part(0.15, 0.5)
            try await check("menu of a row", nvda, user) { side in
                try await user.rightClick(row)
                try await user.click(.named(side == .buy ? "Add to Position\u{2026}" : "Reduce Position\u{2026}", in: KeelMenuView.self))
            }
            try await check("key on a row", nvda, user) { side in
                try await user.click(row)
                await user.press(side == .buy ? "b" : "s")
            }
            for isKey in [false, true] {
                try await check(isKey ? "key in the preview" : "button of the preview", nvda, user) { side in
                    try await user.click(row)
                    if !user.store.overlays.isPeekOpen { await user.press(.space) }
                    #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                    if isKey { await user.press(side == .buy ? "b" : "s") } else {
                        try await user.click(.named(side == .buy ? "Add\u{2026}" : "Reduce\u{2026}", in: PeekCommandBarView.self))
                    }
                }
            }
        }
    }
}
