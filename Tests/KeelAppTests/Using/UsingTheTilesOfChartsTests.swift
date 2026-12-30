import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelTestSupport
@testable import KeelUI

/// What a click and the right button do on the candles of a tile, and on the tabs of the sets (step A68).
@Suite("Using the app: the tiles of Charts")
@MainActor
struct UsingTheTilesOfChartsTests {
    /// The candles of the first tile with candles, away from its head and its axis.
    private func candles(_ user: AppUser) async throws -> Spot {
        await user.press("3", .command)
        // Few enough tiles for candles.
        try await user.click(.named("Semis", in: ChartsSetTabsView.self))
        #expect(await user.waits { user.chartTile(0)?.canvas != nil && user.chartTile(0)?.content.tile.bars.isEmpty == false })
        return .view(try #require(user.chartTile(0)))
    }

    @Test("The right button on the candles opens the menu of the chart, on the head the menu of the tile")
    func twoMenus() async throws {
        try await AppUser.opensKeel { user in
            let tile = try await candles(user)
            try await user.rightClick(tile.part(0.4, 0.5))
            try await user.expectsMenuAtPointer("the menu of the chart")
            for title in ["Add Alert…", "Show Option Chain", "Zoom In", "Unpin Bar"] {
                #expect(user.sees(.row(title)), "\(title)")
            }
            #expect(!user.sees(.row("Extended Hours")))
            #expect(!user.sees(.row("Quick Look")))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))

            let head = try await user.frame(of: tile)
            try await user.rightClick(.at(head.minX + head.width * 0.5, head.minY + 12))
            #expect(user.sees(.row("Quick Look")))
            #expect(!user.sees(.row("Zoom In")))
        }
    }

    @Test("Alert at a price adds the alert for the stock of the tile, and Zoom In shows fewer candles")
    func chartMenuWorks() async throws {
        try await AppUser.opensKeel { user in
            let tile = try await candles(user)
            let symbol = try #require(user.chartTile(0)?.content.tile.symbol)
            let before = user.store.alertEngineState.rules.filter { $0.summaryText.contains(symbol) }.count
            try await user.rightClick(tile.part(0.4, 0.3))
            let page = user.controller.chartsPageViewController
            let alertAt = page.openMenuRows().compactMap { row -> String? in
                if case .item(let item) = row, item.id == "alertAt" { return item.title }
                return nil
            }.first
            try await user.click(.row(try #require(alertAt)))
            #expect(await user.waits { user.store.alertEngineState.rules.filter { $0.summaryText.contains(symbol) }.count == before + 1 })

            let shown = try #require(user.chartTile(0)?.canvas?.shownBars?.count)
            try await user.rightClick(tile.part(0.4, 0.5))
            try await user.click(.row("Zoom In"))
            #expect(await user.waits { (user.chartTile(0)?.canvas?.shownBars?.count ?? shown) < shown })
        }
    }

    @Test("A click on the candles pins the bar; Escape, or a second click on it, lets it go")
    func pinsABar() async throws {
        try await AppUser.opensKeel { user in
            let place = try await candles(user).part(0.4, 0.5)
            try await user.click(place)
            let pinned = try #require(user.chartTile(0)?.pinnedBar)
            try await user.hover(over: .view(try #require(user.chartTile(1))))
            #expect(user.chartTile(0)?.pinnedBar == pinned)
            await user.press(.escape)
            #expect(await user.waits { user.chartTile(0)?.pinnedBar == nil })
            #expect(user.store.navigation.page == .charts)

            try await user.click(place)
            #expect(user.chartTile(0)?.pinnedBar == pinned)
            await user.waits(.milliseconds(700))
            try await user.click(place)
            #expect(user.chartTile(0)?.pinnedBar == nil)
        }
    }

    @Test("The menu of a set opens at the pointer")
    func setMenuAtPointer() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            try await user.rightClick(.named("Semis", in: ChartsSetTabsView.self))
            try await user.expectsMenuAtPointer("the menu of a set")
        }
    }

    @Test("The three buttons of Repeat say in their help tags what each rule does")
    func repeatRulesExplained() async throws {
        try await AppUser.opensKeel { user in
            user.store.openSheet("alertwin", argument: "NVDA")
            #expect(await user.nowSees(.kind(AlertRepeatButtonView.self)))
            let tips = (1...3).compactMap { number in
                user.sight.views(of: AlertRepeatButtonView.self)[number - 1].toolTip
            }
            #expect(tips.first == "Sounds once, then turns itself off. (1)")
            #expect(Set(tips).count == 3)
        }
    }
}

@MainActor
private extension AppUser {
    func chartTile(_ index: Int) -> ChartTileView? {
        let views = controller.chartsPageViewController.gridView.tileViews
        return views.indices.contains(index) ? views[index] : nil
    }
}
