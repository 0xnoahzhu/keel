import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Portfolio: tables, gallery and their menus. P1 to P4 are findings of `docs/dev/reviews/WALK-1.md`; whoever repairs one takes its
/// `withKnownIssue` away.
@Suite("Using the app: Portfolio")
@MainActor
struct UsingPortfolioTests {
    @Test("P1: Place Again in the gallery opens the cancelled order, not a new purchase")
    func placeAgainInGallery() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Cancelled 2")
            try await user.click("Show as a gallery of tiles")
            try await user.rightClick(.row("NVDA", in: PortfolioGalleryView.self))
            try await user.click(.row("Place Again…"))
            #expect(await user.waits { user.draft != nil })
            #expect(user.draft?.contract.symbol == "NVDA")
            #expect(user.draft?.side == .sell)
            #expect(user.draft?.quantity == 100)
            #expect(user.draft?.limitPrice == 195)
        }
    }

    @Test("P2: Modify, a new price and Return lead to the review of the change")
    func modifyOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            // Only drawn, and only while the pointer is over the row: Modify… stands near the right end.
            let row = Spot.row("AAPL", in: PortfolioTableView.self)
            try await user.hover(over: row)
            try await user.click(row.part(0.886, 0.5))
            try await user.click(.kind(NSTextField.self, in: ModifyOrderPopover.self))
            await user.press("a", .command)
            await user.type("230")
            #expect(user.keyboardOwner.text == "230")
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.sees("Review Change"))
        }
    }

    @Test("P3: the right-click menu of a position works with the mouse")
    func menuOfPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.row("Add to Position…"))
            #expect(await user.nowSees("Buy NVDA"))
        }
    }

    @Test("C8: Open Option Chain of a held option opens it at the expiry and the row of the contract", arguments: [900.0, 600])
    func chainOpensAtPosition(height: Double) async throws {
        try await AppUser.opensKeel(width: height == 600 ? 960 : 1440, height: height) { user in
            try await user.rightClick(.row("TSLA Dec 18 340 Put", in: PortfolioTableView.self))
            #expect(await user.nowSees(.row("Open TSLA Option Chain")))
            await user.press(.up)
            await user.press(.return)
            let chain = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { chain.viewModel.expiryId == "20261218" })
            #expect(chain.viewModel.contractUnderCursor?.displayLabel == "TSLA Dec 18 340 P")
            // The row is in view and has the keyboard: Space previews it.
            #expect(await user.nowSees(.named("Buy one TSLA Dec 18 340 Put")))
            await user.press(.space)
            #expect(await user.waits { user.store.previewedChainContract?.displayLabel == "TSLA Dec 18 340 P" })
        }
    }

    @Test("P4: Down goes to the next position")
    func arrowGoesToNextPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            #expect(user.selectedRows() == [0])
            await user.press(.down)
            #expect(user.selectedRows() == [1])
            #expect(user.store.selection == .position(id: "AAPL"))
        }
    }

    @Test("P5: Return on a position opens its symbol and never a text field in the table")
    func returnOpensPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.down)
            await user.press(.return)
            #expect(user.store.navigation.page == .trade)
            #expect(user.store.navigation.activeSymbol == "AAPL")
            #expect(!user.sees(.kind(NSText.self, in: PortfolioTableView.self)))
            #expect(user.keyboardOwner.responder === user.window)
        }
    }

    @Test("P13: one press of an arrow key is one tile")
    func arrowInGallery() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Show as a gallery of tiles")
            try await user.click(.row("AAPL", in: PortfolioGalleryView.self))
            await user.press(.right)
            #expect(user.store.selection == .position(id: "MSFT"))
            await user.press(.left)
            #expect(user.store.selection == .position(id: "AAPL"))
        }
    }

    @Test("P17: the question about cancelling an order keeps Return from the table, and Esc keeps the order")
    func questionKeepsReturn() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            let row = Spot.row("AMD", in: PortfolioTableView.self)
            try await user.click(row.part(0.945, 0.5))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            await user.press(.return)
            #expect(user.sees(.kind(KeelConfirmationAlertView.self)))
            // A cell that was opened as text has lost the keyboard to the window by now.
            #expect(user.keyboardOwner.responder !== user.window)
            #expect(user.store.navigation.page == .portfolio)
            #expect(!user.sees(.kind(ModifyOrderPopover.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
            #expect(user.sees(row))
        }
    }

    @Test("P23: the Modify popover says what it makes of a price, and why it cannot go on")
    func modifyPopoverExplains() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensModifyPopover(of: "AMD")
            let price = Spot.kind(NSTextField.self, number: 1, in: ModifyOrderPopover.self)
            #expect(try await user.popoverNote == nil)
            for (typed, words, isRefusal) in [
                ("200.555", "rounded to 200.56", false), ("9999", "above the last price", false),
                ("0", "above zero", true), ("abc", "Type a price", true), ("", "price", true),
            ] {
                try await user.click(price)
                await user.press("a", .command)
                if typed.isEmpty { await user.press(.delete) } else { await user.type(typed) }
                let note = try #require(try await user.popoverNote)
                #expect(note.text.contains(words), "\(typed): \(note.text)")
                #expect(note.isRefusal == isRefusal)
                #expect(user.button("Review…").isEnabled != isRefusal)
            }
        }
    }

    @Test("P23: going from the price to the quantity stays in the Modify popover")
    func modifyPopoverTakesBothFields() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensModifyPopover(of: "AMD")
            try await user.click(.kind(NSTextField.self, number: 1, in: ModifyOrderPopover.self))
            await user.press("a", .command)
            await user.type("135")
            try await user.click(.kind(NSTextField.self, number: 2, in: ModifyOrderPopover.self))
            #expect(!user.sees("Review Change"))
            await user.press("a", .command)
            await user.type("250")
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees("Review Change"))
            await user.waits(.seconds(2))
            try await user.click(user.button("Confirm"))
            #expect(await user.nowMisses("Review Change"))
            let orders = user.store.liveOpenOrders.filter { $0.contract.symbol == "AMD" && $0.status.isWorking }
            #expect(orders.count == 1)
            #expect(orders.first?.limitPrice == 135)
            #expect(orders.first?.totalQuantity == 250)
        }
    }

    @Test("O22: the question of Cancel All names every order that it cancels, attached ones too")
    func cancelAllCounts() async throws {
        try await AppUser.opensKeel { user in
            await user.press("k", .command)
            try await user.click(.kind(NSTextField.self, in: CommandPalettePopover.self))
            await user.type("buy 10 nvda @ 170 stp 165")
            await user.press(.return)
            #expect(await user.nowSees("Buy NVDA"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees("Review Order"))
            await user.waits(.seconds(2))
            try await user.click(user.button("Confirm"))
            #expect(await user.nowMisses("Review Order"))
            #expect(await user.waits { user.store.liveOpenOrders.filter(\.status.isWorking).count == 6 })
            try await user.click("Orders 6")
            try await user.click("Cancel All…")
            #expect(await user.waits { user.button("Cancel 6 Orders?").window != nil })
        }
    }

    @Test("P3: the menu of a position opens at the pointer", arguments: [CGSize(width: 1440, height: 900), CGSize(width: 960, height: 600)])
    func menuOpensAtPointer(size: CGSize) async throws {
        try await AppUser.opensKeel(width: size.width, height: size.height) { user in
            for symbol in ["NVDA", "QQQ"] {
                try await user.rightClick(.row(symbol, in: PortfolioTableView.self).part(0.2, 0.5))
                try await user.expectsMenuAtPointer("\(symbol)")
                await user.press(.escape)
            }
        }
    }

    @Test("P21: the market goes on while a sound plays and while macOS asks for permission")
    func marketGoesOnBesideSounds() async throws {
        let mac = SlowMac()
        try await AppUser.opensKeel(mac: mac) { user in
            user.store.isAppInForeground = false
            let contract = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            _ = try await user.store.placeOrder(BrokerOrderRequest(contract: contract, side: .buy, orderType: "MKT", quantity: 1))
            #expect(await user.nowSees("Filled 4"))
            #expect(await user.waits { mac.playCount > 0 && mac.postCount > 0 })
            #expect(user.store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.quantity == 601)
            let before = try await user.text(of: .row("QQQ", in: ListPaneView.self))
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(try await user.text(of: .row("QQQ", in: ListPaneView.self)) != before)
            #expect(!mac.hasEnded, "the app waited for macOS")
        }
    }

    @Test("P12: the line of an order tile ends at the last price, and the order's price is the dashed one")
    func orderTileDrawsTrades() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            try await user.click("Show as a gallery of tiles")
            #expect(await user.nowSees(.row("NVDA", in: PortfolioGalleryView.self)))
            let gallery = try #require(try await user.finds(.kind(PortfolioGalleryView.self)).view as? PortfolioGalleryView)
            let tiles = gallery.portfolioViewModel.gallery.tiles
            #expect(tiles.count == 4)
            for tile in tiles {
                let spark = try #require(tile.sparkline), level = try #require(tile.dashedOrderLevelY)
                let end = try #require(spark.points.last), former = try #require(spark.points.dropLast().last)
                #expect(abs(end.y - level) > 1 && abs(end.y - former.y) < abs(end.y - level), "\(tile.id)")
            }
        }
    }

    @Test("P15, P16: Add on a short option proposes a price on its step, and the review counts the short position")
    func addsToShortOption() async throws {
        try await AppUser.opensKeel { user in
            for _ in 0..<4 {
                let row = Spot.row("TSLA Dec 18 340 Put", in: PortfolioTableView.self)
                try await user.rightClick(row)
                try await user.click(.row("Add to Position…"))
                #expect(await user.waits { user.draft?.limitPrice != nil })
                let draft = try #require(user.draft)
                #expect(draft.side == .sell)
                #expect(OrderPriceGrid.offStepReason(try #require(draft.limitPrice), contract: draft.contract) == nil, "\(draft.limitPrice ?? 0)")
                await user.press(.escape)
                await user.marketMovesOnce()
            }
            try await user.rightClick(.row("TSLA Dec 18 340 Put", in: PortfolioTableView.self))
            try await user.click(.row("Add to Position…"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.sees(.named("You are short 2 TSLA Dec 18 340 Put already", in: OrderReviewView.self)))
            #expect(!user.sees(.named("You hold no", in: OrderReviewView.self)))
        }
    }

    @Test("C19: the preview of the running day has one number for its profit, the account's")
    func oneProfitOfTheDay() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Filled 3")
            try await user.click("Show as a gallery of tiles")
            try await user.click(.at(340, 300))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            let peek = user.controller.peekContainerController
            for _ in 0..<3 {
                await user.waits(.seconds(5))
                let facts = peek.viewModel.overviewFacts
                let day = facts.first { $0.label == "Day P&L" }?.kind, now = facts.first { $0.label == "Now" }?.kind
                #expect(day != nil && day == now, "\(String(describing: day)) \(String(describing: now))")
            }
        }
    }
}

extension AppUser {
    fileprivate func opensModifyPopover(of symbol: String) async throws {
        try await click("Orders 4")
        // Only drawn: on a selected row Modify… stands near the right end.
        let row = Spot.row(symbol, in: PortfolioTableView.self)
        try await click(row)
        try await click(row.part(0.886, 0.5))
        #expect(await nowSees(.kind(ModifyOrderPopover.self)))
    }

    fileprivate var popoverNote: TicketNotice? {
        get async throws {
            try #require(try await finds(.kind(ModifyOrderPopover.self)).view as? ModifyOrderPopover).viewModel.fieldNote
        }
    }
}
