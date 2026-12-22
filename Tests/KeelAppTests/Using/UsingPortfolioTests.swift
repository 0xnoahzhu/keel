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
            withKnownIssue("P1", isIntermittent: true) {
                #expect(user.draft?.side == .sell)
                #expect(user.draft?.quantity == 100)
                #expect(user.draft?.limitPrice == 195)
            }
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
            await withKnownIssue("P2", isIntermittent: true) {
                #expect(await user.nowSees(.kind(OrderReviewView.self)))
                #expect(user.sees("Review Change"))
            }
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
}
