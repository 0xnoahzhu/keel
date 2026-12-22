import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelUI

/// The order window: typing, the keyboard, changing an order. O1 to O4 are findings of `docs/dev/reviews/WALK-1.md`; whoever repairs
/// one takes its `withKnownIssue` away.
@Suite("Using the app: orders")
@MainActor
struct UsingOrdersTests {
    @Test("O1: a click into a field of the order window lets the user type")
    func typesQuantity() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            try await user.click(.named("Quantity", in: OrderFormView.self))
            await withKnownIssue("O1", isIntermittent: true) {
                #expect(user.keyboardOwner.isEditingText && user.keyboardOwner.isIn(OrderFormView.self))
                await user.type("250")
                #expect(user.draft?.quantity == 250)
                await user.press(.up)
                #expect(user.draft?.quantity ?? 0 > 250)
            }
        }
    }

    @Test("O2: Modify, a new price and Return lead to the review of the change of this order")
    func modifyOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            // Only drawn: on a selected row Modify… stands near the right end.
            let row = Spot.row("AMD", in: PortfolioTableView.self)
            try await user.click(row)
            try await user.click(row.part(0.871, 0.5))
            try await user.click(.kind(NSTextField.self, in: ModifyOrderPopover.self))
            await user.press("a", .command)
            await user.type("135")
            await user.press(.return)
            await withKnownIssue("O2", isIntermittent: true) {
                #expect(await user.nowSees(.kind(OrderReviewView.self)))
                #expect(user.sees("Review Change"))
            }
        }
    }

    @Test("O3: the order window has the keyboard as soon as it opens, and Tab goes from field to field")
    func orderWindowHasKeyboard() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            await withKnownIssue("O3", isIntermittent: true) {
                #expect(user.keyboardOwner.isIn(OrderFormView.self))
                let first = user.keyboardOwner
                await user.press(.tab)
                #expect(user.keyboardOwner.isIn(OrderFormView.self))
                #expect(user.keyboardOwner != first)
            }
        }
    }

    @Test("O4: Close Position… closes the selected position, not the last symbol of Trade")
    func closesSelectedPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.hasLookedAtMetaAndSelectsNvidia()
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            withKnownIssue("O4", isIntermittent: true) {
                #expect(user.sees(.named("on NVDA.", in: OrderReviewView.self)))
                #expect(!user.sees(.named("on META.", in: OrderReviewView.self)))
            }
        }
    }

    @Test("O4: Attach Stop and Target… is for the selected position, not the last symbol of Trade")
    func attachesToSelectedPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.hasLookedAtMetaAndSelectsNvidia()
            try await user.chooses("Trade", "Attach Stop and Target…")
            #expect(await user.waits { user.draft != nil })
            withKnownIssue("O4", isIntermittent: true) {
                #expect(user.draft?.contract.symbol == "NVDA")
            }
        }
    }
}

extension AppUser {
    fileprivate func hasLookedAtMetaAndSelectsNvidia() async throws {
        try await chooses("View", "Trade")
        try await click(.row("META", in: ListPaneView.self))
        try await chooses("View", "Portfolio")
        try await click(.row("NVDA", in: PortfolioTableView.self))
    }
}
