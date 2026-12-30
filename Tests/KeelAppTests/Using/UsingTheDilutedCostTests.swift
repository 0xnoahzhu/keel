import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// The diluted cost in Positions and in the preview, with mouse and keyboard (`PLAN.md` A58).
@Suite("Using the app: the diluted cost")
@MainActor
struct UsingTheDilutedCostTests {
    private func table(_ user: AppUser) -> PortfolioTableView { user.controller.portfolioPageViewController.tableView }

    private func heads(_ user: AppUser) -> [String] { table(user).positionsTableView.tableColumns.map(\.title) }

    private func symbols(_ user: AppUser) -> [String] {
        user.controller.portfolioPageViewController.viewModel.positionsTab.rows.filter { $0.kind == .position }.map(\.symbolTitle)
    }

    /// A line of one of the two lists in the Columns popover, which are drawn and have no names of their own.
    private func line(_ y: CGFloat, fromRight: CGFloat, of kind: String, _ user: AppUser) throws -> Spot {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let content = try #require(user.window.contentView)
        let list = try #require(all(content).first { String(describing: type(of: $0)) == kind })
        list.scrollToVisible(CGRect(x: 0, y: y - 13, width: 10, height: 26))
        let point = list.convert(CGPoint(x: list.bounds.maxX - fromRight, y: y), to: nil)
        return .at(point.x, content.bounds.height - point.y)
    }

    @Test("A click on the number opens the rounds, a tab leads back, the arrow keys go on to a stock with a dash and its reason")
    func preview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.named("Held 600 @ 176.20", in: PeekHeaderAndTabsView.self)), "\(user.describesWindow("Diluted"))")
            #expect(user.sees("Overview") && !user.sees("How the diluted cost came about"))
            try await user.click("Diluted cost 145.46")
            #expect(await user.nowSees("How the diluted cost came about"))
            #expect(user.sees("Apr 8 – Jul 7: Bought 400 @ 216.59, sold @ 274.05, earned 22,978.15."))
            #expect(user.sees("Diluted cost 145.46: (105,720.25 \u{2212} 18,441.67) \u{00F7} 600 shares."))
            // The line stays in the head on every tab.
            try await user.click("Book")
            #expect(await user.nowMisses("How the diluted cost came about"))
            #expect(user.sees("Diluted cost 145.46"))
            try await user.click("Details")
            #expect(await user.nowSees("How the diluted cost came about"))
            while user.store.selection != .position(id: "SPY") { await user.press(.down) }
            let reason = "The imported trades add up to 100 shares, not 200. Dec 1 – Dec 3 are not imported yet."
            #expect(await user.nowSees(Spot(stringLiteral: reason)))
            #expect(user.sees(Spot(stringLiteral: "No diluted cost: \(reason)")))
            // An option has none.
            while user.store.selection != .position(id: "TSLA-P340") { await user.press(.down) }
            #expect(await user.nowMisses(Spot(stringLiteral: "No diluted cost: \(reason)")))
        }
    }

    @Test("A click on the head sorts, the dashes stay last in both directions")
    func sorting() async throws {
        try await AppUser.opensKeel { user in
            #expect(heads(user).starts(with: ["Symbol", "Position", "Avg cost", "Diluted cost", "Last"]))
            let list = table(user).positionsTableView
            let column = try #require(list.tableColumns.firstIndex { $0.title == "Diluted cost" })
            let head = Spot.kind(PortfolioStickyHeaderView.self), rect = list.rect(ofColumn: column)
            let place = head.part(rect.midX / table(user).bounds.width, 0.5)
            // Only Nvidia and Apple have a number at the start; the dashes follow by symbol.
            let dashes = ["AMD", "META", "MSFT", "QQQ", "SPY"]
            try await user.click(place)
            #expect(await user.waits { symbols(user).prefix(7) == ["NVDA", "AAPL"] + dashes })
            try await user.click(place)
            #expect(await user.waits { symbols(user).prefix(7) == ["AAPL", "NVDA"] + dashes })
        }
    }

    @Test("Without room Diluted cost is the last optional column to go; when wide again it is back; Columns… hides it and offers it")
    func room() async throws {
        // The columns alone decide, with no room kept for the buttons of a row (A225).
        try await AppUser.opensKeel(width: 1_000) { user in
            #expect(heads(user) == ["Symbol", "Position", "Avg cost", "Last", "Day P&L", "Unrl. P&L"], "\(heads(user))")
        }
        try await AppUser.opensKeel(width: 1_100) { user in
            #expect(heads(user) == ["Symbol", "Position", "Avg cost", "Diluted cost", "Last", "Day P&L", "Unrl. P&L"], "\(heads(user))")
        }
        try await AppUser.opensKeel { user in
            #expect(heads(user).contains("Diluted cost"))
            try await user.click("Columns…")
            #expect(await user.nowSees(.kind(ColumnChooserPopover.self)))
            let place = try #require(heads(user).firstIndex(of: "Diluted cost"))
            try await user.click(line(29 * CGFloat(place) + 14, fromRight: 14, of: "ShownColumnsDocumentView", user))
            #expect(await user.waits { !heads(user).contains("Diluted cost") })

            var y: CGFloat = 0
            groups: for group in user.controller.portfolioPageViewController.viewModel.columnChooser.addableGroups {
                y += 20
                for item in group.items {
                    if item.id == .dilutedCost { break groups }
                    y += 29
                }
            }
            try await user.click(line(y + 12, fromRight: 14, of: "AddableColumnsDocumentView", user))
            #expect(await user.waits { heads(user).contains("Diluted cost") })
        }
    }

    @Test("VoiceOver reads the number with its name and a dash with its reason")
    func spoken() async throws {
        try await AppUser.opensKeel { user in
            let list = table(user).positionsTableView
            let column = try #require(list.tableColumns.first { $0.title == "Diluted cost" })
            @MainActor func cell(_ symbol: String) throws -> (label: String?, value: String?) {
                let row = try #require(user.controller.portfolioPageViewController.viewModel.positionsTab.rows.firstIndex { $0.symbolTitle == symbol })
                let cell = list.delegate?.tableView?(list, dataCellFor: column, row: row)
                return (cell?.accessibilityLabel(), list.dataSource?.tableView?(list, objectValueFor: column, row: row) as? String)
            }
            #expect(try cell("NVDA") == ("Diluted cost", "145.46"))
            let place = try #require(list.tableColumns.firstIndex { $0.title == "Diluted cost" })
            let middle = list.rect(ofColumn: place).midX / list.frame.width
            try await user.hover(over: .row("SPY", in: PortfolioTableView.self).part(middle, 0.5))
            #expect(list.toolTip?.hasPrefix("The imported trades add up to 100 shares, not 200.") == true)
            try await user.hover(over: .row("NVDA", in: PortfolioTableView.self).part(middle, 0.5))
            #expect(list.toolTip == nil)
            #expect(try cell("SPY").value == "\(KeelFormat.emDash), The imported trades add up to 100 shares, not 200. Dec 1 – Dec 3 are not imported yet.")
        }
    }
}
