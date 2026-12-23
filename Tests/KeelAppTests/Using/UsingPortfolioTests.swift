import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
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
            await withKnownIssue("P3", isIntermittent: true) {
                #expect(await user.nowSees("Buy NVDA"))
            }
        }
    }

    @Test("P4: Down goes to the next position")
    func arrowGoesToNextPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            #expect(user.selectedRows() == [0])
            await user.press(.down)
            withKnownIssue("P4", isIntermittent: true) {
                #expect(user.selectedRows() == [1])
                #expect(user.store.selection == .position(id: "AAPL"))
            }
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
