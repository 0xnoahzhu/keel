import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// The preview panel and the Charts page. C1 to C4 are findings of `docs/dev/reviews/WALK-1.md`; whoever repairs one takes its
/// `withKnownIssue` away.
@Suite("Using the app: preview and Charts")
@MainActor
struct UsingChartsTests {
    @Test("C1: S sells the selected position and no other")
    func sellsSelectedPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("s")
            #expect(await user.waits { user.draft != nil })
            withKnownIssue("C1", isIntermittent: true) {
                #expect(user.sees("Sell AAPL"))
                #expect(user.draft?.contract.symbol == "AAPL")
            }
        }
    }

    @Test("C2: Modify… in the preview of a working order opens this order")
    func modifyInPreview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            try await user.click(.row("AMD", in: PortfolioTableView.self).part(0.1, 0.5))
            await user.press(.space)
            try await user.click(.named("Modify…", in: PeekCommandBarView.self))
            #expect(await user.nowSees(.named("134.00", in: OrderFormView.self)))
        }
    }

    @Test("C2: Modify Stop… in the preview of a position opens its stop")
    func modifyStopInPreview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            try await user.click(.named("More", in: PeekCommandBarView.self))
            try await user.click(.row("Modify Stop…"))
            #expect(await user.nowSees(.named("172.00", in: OrderFormView.self)))
        }
    }

    @Test("C3: one press of an arrow key is one row, also with Shift")
    func shiftArrowTakesNextRow() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press(.down, .shift)
            withKnownIssue("C3", isIntermittent: true) {
                #expect(user.selectedRows() == [1, 2])
            }
        }
    }

    @Test("C3: one press of an arrow key is one row, also on Filled")
    func arrowOnFilled() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Filled 3")
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            let start = try #require(user.selectedRows().first)
            await user.press(.down)
            withKnownIssue("C3", isIntermittent: true) {
                #expect(user.selectedRows() == [start + 1])
            }
        }
    }

    @Test("C4: while a question is open, keys do nothing to the page behind it", arguments: [Key.delete, Key.return])
    func questionTakesAllKeys(key: Key) async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            try await user.click(.kind(ChartTileView.self, number: 2))
            try await user.rightClick(.named("Semis", in: ChartsSetTabsView.self))
            try await user.click("Delete Set…")
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            let before = user.symbolsOfList
            await user.press(key)
            withKnownIssue("C4", isIntermittent: true) {
                #expect(user.symbolsOfList == before)
                #expect(user.store.navigation.page == .charts)
            }
        }
    }

    @Test("C26: the menus of the Charts page open at the pointer and beside their buttons", arguments: [CGSize(width: 1440, height: 900), CGSize(width: 960, height: 600)])
    func menusOfChartsPage(size: CGSize) async throws {
        try await AppUser.opensKeel(width: size.width, height: size.height) { user in
            try await user.chooses("View", "Charts")
            let page = Spot.view(user.controller.chartsPageViewController.view)
            for (x, y) in [(0.3, 0.3), (0.3, 0.8)] {
                try await user.rightClick(page.part(x, y))
                try await user.expectsMenuAtPointer("the tile at \(x), \(y)")
                await user.press(.escape)
            }
        }
    }
}
