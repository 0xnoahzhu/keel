import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelStorage
@testable import KeelUI

/// What the pointer finds on Portfolio and in the preview since the app was brought in line with the prototype (A71).
@Suite("Using the app: the look of Portfolio")
@MainActor
struct UsingThePortfolioLookTests {
    @Test("a row says what the pointer rests on, and a head has no menu: Columns… is its one place")
    func rowsAndHeads() async throws {
        try await AppUser.opensKeel { user in
            let row = Spot.row("NVDA", in: PortfolioTableView.self), frame = try await user.frame(of: row)
            let page = try #require(try await user.finds(.kind(PortfolioTableView.self)).view as? PortfolioTableView)
            try await user.hover(over: .at(frame.minX + 100, frame.midY))
            #expect(page.positionsTableView.toolTip == page.portfolioViewModel.positionsTab.rows[0].workingOrderChipTooltip)
            #expect(page.positionsTableView.toolTip?.isEmpty == false)
            try await user.rightClick(.at(frame.minX + 200, frame.minY - 18))
            #expect(user.store.overlays.contextMenu == nil)
            #expect(!user.sees(.kind(KeelMenuView.self)))

            try await user.click("Orders 4")
            let order = try await user.frame(of: .row("AMD", in: PortfolioTableView.self))
            try await user.hover(over: .at(order.minX + 40, order.midY))
            let amd = try #require(page.portfolioViewModel.ordersTab.workingRows.first { $0.instrumentDisplayLabel == "AMD" })
            #expect(page.ordersTableView.toolTip == amd.detailText && !amd.detailText.isEmpty)
        }
    }

    @Test("a tile of the gallery says what its strip shows and its chart covers the whole trade date")
    func gallery() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Show as a gallery of tiles")
            let gallery = try #require(try await user.finds(.kind(PortfolioGalleryView.self)).view as? PortfolioGalleryView)
            @MainActor func nvidia() -> PortfolioGalleryTileViewModel? { gallery.portfolioViewModel.gallery.tiles.first { $0.underlyingSymbol == "NVDA" } }
            // The candles of the day come after the tile, and a tile is a copy.
            #expect(await user.waits { (nvidia()?.sparkline?.points.count ?? 0) > 100 })
            let tile = try #require(nvidia())
            let levels = try #require(tile.levels), day = try #require(levels.dayRange)
            #expect(levels.average == 176.2)
            #expect(levels.orders.map(\.price) == [172] && levels.orders.allSatisfy(\.isStop))
            #expect(day.lowerBound < day.upperBound)
            #expect(day.contains(try #require(levels.last)))
            #expect((tile.sparkline?.points.count ?? 0) > 100)

            let frame = try await user.frame(of: .row("NVDA", in: PortfolioGalleryView.self))
            try await user.hover(over: .at(frame.midX, frame.minY + 119))
            #expect(gallery.gridDocumentView.toolTip == tile.help.strip)
            #expect(tile.help.strip?.contains("your working orders") == true)
            try await user.hover(over: .at(frame.minX + 20, frame.minY + 18))
            #expect(gallery.gridDocumentView.toolTip == tile.help.title)
        }
    }

    @Test("a tile of Orders says side, quantity and price, not the symbol again", arguments: [
        (AppLanguageChoice.english, "600, stop 172.00"), (.simplifiedChinese, "600\u{FF0C}\u{6B62}\u{635F} 172.00"),
    ])
    func tileOfAnOrder(language: AppLanguageChoice, words: String) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.store.selectPortfolioTab(.orders)
            user.store.setDisplayMode(.gallery, for: .portfolio)
            #expect(await user.waits { user.controller.portfolioPageViewController.viewModel.gallery.tiles.first { $0.titleText == "NVDA" }?.subtitleText == words })
        }
    }

    @Test("Quick Look in the menu of a row has its key beside it and opens the preview")
    func quickLookInAMenu() async throws {
        try await AppUser.opensKeel { user in
            try await user.rightClick(.row("AAPL", in: PortfolioTableView.self))
            let menu = try #require(try await user.finds(.kind(KeelMenuView.self)).view as? KeelMenuView)
            guard case .item(let first)? = menu.rows.first else { Issue.record("the menu begins without an item"); return }
            #expect(first.shortcutText == "Space")
            try await user.click(.row("Quick Look", in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
        }
    }

    @Test("a fill in a tile of the gallery is chosen by a click")
    func lineOfTheGallery() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Filled 3")
            try await user.click("Show as a gallery of tiles")
            let gallery = try #require(try await user.finds(.kind(PortfolioGalleryView.self)).view as? PortfolioGalleryView)
            let grid = gallery.gridDocumentView
            let line = try #require(grid.fillLineHitRects.dropFirst().first)
            let place = grid.convert(line.rect, to: nil), height = user.window.contentView?.bounds.height ?? 0
            try await user.click(.at(place.midX, height - place.midY))
            #expect(await user.waits { gallery.portfolioViewModel.gallery.tiles.flatMap(\.lines).filter(\.isSelected).count == 1 })
        }
    }

    @Test("the preview is whole once its fade is over, after opening it and after another tab", arguments: [false, true])
    func fades(reduceMotion: Bool) async throws {
        try await AppUser.opensKeel { user in
            if reduceMotion {
                user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: true)
            }
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            let preview = user.controller.peekContainerController.view
            #expect(await user.waits { !preview.isHidden && preview.alphaValue == 1 })
            try await user.click(.named("News"))
            #expect(await user.waits { user.store.peekState.preferredTab == .news })
            #expect(await user.waits { preview.subviews.allSatisfy { $0.alphaValue == 1 } })
        }
    }
}
