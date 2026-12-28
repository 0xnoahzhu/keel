import AppKit
import KeelStorage
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelTestSupport
@testable import KeelUI

/// Portfolio: tables, gallery and their menus. P1 to P4 are findings of `docs/dev/reviews/WALK-1.md`.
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
            // The last rows lie below the edge of a small window.
            if height == 600 { try await user.scroll(over: .row("MSFT", in: PortfolioTableView.self), down: 200) }
            try await user.rightClick(.row("TSLA Dec 18 340 Put", in: PortfolioTableView.self))
            #expect(await user.nowSees(.row("Open TSLA Option Chain")))
            // From below: Make Card, then the chain; Show Orders between them is dimmed.
            await user.press(.up)
            await user.press(.up)
            await user.press(.return)
            let chain = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { chain.viewModel.expiryId == "20261218" })
            #expect(chain.viewModel.contractUnderCursor?.displayLabel == "TSLA Dec 18 340 P")
            // The row is in view and has the keyboard: Space previews it.
            #expect(await user.nowSees(.named("Add to the strategy: buy one TSLA Dec 18 340 Put")))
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
                #expect(user.button("Review…")?.isEnabled == !isRefusal)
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
            try await user.opensOrder(.init(.buy, 10, "NVDA", limit: 170, attachedStop: 165))
            #expect(await user.nowSees("Buy NVDA"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees("Review Order"))
            await user.waits(.seconds(2))
            try await user.click(user.button("Confirm"))
            #expect(await user.nowMisses("Review Order"))
            #expect(await user.waits { user.store.liveOpenOrders.filter(\.status.isWorking).count == 6 })
            try await user.click("Orders 6")
            try await user.click("Cancel All…")
            #expect(await user.nowSees("Cancel all 6 working orders?"))
            let question = try #require(user.store.overlays.confirmationAlert?.message)
            #expect(question.contains("Buy limit 170.00 \u{00D7} 10 NVDA\n") && question.contains("Sell stop limit 165.00 \u{00D7} 10 NVDA\n"), "\(question)")
        }
    }

    @Test("P3: the menu of a position opens at the pointer", arguments: [CGSize(width: 1440, height: 900), CGSize(width: 960, height: 600)])
    func menuOpensAtPointer(size: CGSize) async throws {
        try await AppUser.opensKeel(width: size.width, height: size.height) { user in
            for symbol in ["NVDA", "QQQ"] {
                if size.height <= 600 && symbol == "QQQ" {
                    // Under A165, selecting NVDA grows it to 66 pt in a 960 x 600 window, pushing QQQ below the fold.
                    let table = user.portfolio.tableView.positionsTableView
                    for _ in 0..<4 where !user.sees(.row("QQQ", in: PortfolioTableView.self)) {
                        try await user.scroll(over: .view(table), down: 80)
                    }
                }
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
            // The broker tells the fill first, which is what sounds, and then the position.
            #expect(await user.waits { user.store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.quantity == 601 })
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
            let firstTitle = try #require(user.portfolio.galleryView.portfolioViewModel.gallery.tiles.first?.titleText)
            try await user.click(.row(firstTitle, in: PortfolioGalleryView.self).part(0.5, 0.12))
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

    // MARK: - PLAN.md A28

    @Test("P8: the blue time and Replay This Moment of a row open the row's own symbol at its minute")
    func replayFromRow() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Cancelled 2")
            try await user.click(.row("META", in: PortfolioTableView.self).part(0.04, 0.5))
            #expect(await user.waits { user.store.navigation.page == .trade && user.store.replayEngine.isReplaying })
            #expect(user.store.navigation.activeSymbol == "META")
            #expect(user.store.replayEngine.moment.calendarMinuteET == 10 * 60 + 22)

            await user.press("1", .command)
            try await user.click("Filled 2")
            try await user.rightClick(.row("AMD", in: PortfolioTableView.self))
            try await user.click(.row("Replay This Moment", in: KeelMenuView.self))
            #expect(await user.waits { user.store.navigation.page == .trade })
            #expect(user.store.navigation.activeSymbol == "AMD")
            #expect(user.store.replayEngine.moment.calendarMinuteET == 6 * 60 + 15)
        }
    }

    @Test("P9: Replay This Moment of a tile goes to the minute that stands on the tile")
    func replayFromTile() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Cancelled 2")
            try await user.click("Show as a gallery of tiles")
            try await user.rightClick(.row("META", in: PortfolioGalleryView.self))
            try await user.click(.row("Replay This Moment", in: KeelMenuView.self))
            #expect(await user.waits { user.store.navigation.page == .trade })
            #expect(user.store.navigation.activeSymbol == "META")
            #expect(user.store.replayEngine.moment.calendarMinuteET == 10 * 60 + 22)
        }
    }

    @Test("P10: Reduce, Add Alert, Option Chain and Show Orders in the menu of a position's tile do what they say")
    func menuOfPositionTile() async throws {
        try await AppUser.opensKeel { user in
            let tile = Spot.row("NVDA", in: PortfolioGalleryView.self)
            try await user.click("Show as a gallery of tiles")
            try await user.rightClick(tile)
            try await user.click(.row("Reduce Position…"))
            #expect(await user.nowSees("Sell NVDA"))
            #expect(user.draft?.side == .sell)
            await user.press(.escape)
            #expect(await user.waits { user.store.overlays.sheet == nil })

            try await user.rightClick(tile)
            try await user.click(.row("Add Alert…"))
            #expect(await user.waits { user.alertWindow == .position(id: "NVDA") })
            await user.press(.escape)
            #expect(await user.waits { user.store.overlays.sheet == nil })

            try await user.rightClick(tile)
            try await user.click(.row("Show Orders for NVDA"))
            #expect(await user.waits { user.portfolio.viewModel.activeTab == .orders })
            let order = try #require(user.store.effectiveOpenOrders.first { $0.contract.symbol == "NVDA" })
            #expect(user.store.selection == .order(id: order.id))

            try await user.click("Positions 8")
            try await user.rightClick(tile)
            try await user.click(.row("Open NVDA Option Chain"))
            #expect(await user.waits { user.store.navigation.page == .trade && user.store.navigation.tradeSubView == .optionChain })
        }
    }

    @Test("P10: Add Alert, Show Only and Modify in the menu of an order's tile do what they say, the popover beside its tile")
    func menuOfOrderTile() async throws {
        try await AppUser.opensKeel { user in
            let tile = Spot.row("NVDA", in: PortfolioGalleryView.self)
            try await user.click("Orders 4")
            try await user.click("Show as a gallery of tiles")
            try await user.rightClick(tile)
            try await user.click(.row("Add Alert…"))
            #expect(await user.waits { user.alertWindow == .symbol("NVDA") }, "A46: the order is about the stock")
            await user.press(.escape)
            #expect(await user.waits { user.store.overlays.sheet == nil })

            for symbol in ["AAPL", "NVDA"] {
                let modified = Spot.row(symbol, in: PortfolioGalleryView.self)
                let place = try await user.frame(of: modified)
                try await user.rightClick(modified)
                try await user.click(.row("Modify…"))
                #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
                #expect(try await user.distance(from: .kind(ModifyOrderPopover.self), to: place) <= 24)
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(ModifyOrderPopover.self)))
            }

            try await user.rightClick(tile)
            try await user.click(.row("Show Only NVDA"))
            #expect(await user.waits { user.portfolio.viewModel.gallery.tiles.count == 1 })
        }
    }

    @Test("P10: a row and its tile offer the same, and nothing that is offered is without function")
    func menusAgree() async throws {
        try await AppUser.opensKeel { user in
            let page = user.portfolio
            @MainActor func menus(of table: PortfolioCanvasNSTableView) -> [[String]] {
                (0..<table.numberOfRows).compactMap { row in
                    guard let menu = table.menu(ofRow: row, in: page.tableView) else { return nil }
                    for item in menu.items where item.isEnabled && item.title != "-" {
                        #expect(page.handler(for: item, in: menu) != nil, "\(item.id): \(item.title)")
                    }
                    #expect(menu.items.count > 2)
                    return menu.items.map(\.title)
                }
            }
            let tabs = [
                ("Positions 8", page.tableView.positionsTableView), ("Orders 4", page.tableView.ordersTableView),
                ("Cancelled 2", page.tableView.cancelledTableView), ("Filled 3", page.tableView.filledTableView)
            ]
            var rows: [String: [[String]]] = [:]
            for (tab, table) in tabs {
                try await user.click(.named(tab))
                rows[tab] = menus(of: table)
            }
            try await user.click("Show as a gallery of tiles")
            for (tab, _) in tabs {
                try await user.click(.named(tab))
                let tiles = page.viewModel.gallery.tiles
                #expect(!tiles.isEmpty)
                for tile in tiles {
                    let menu = PortfolioItemMenu(items: tile.contextMenuItems, symbol: "NVDA", happenedAt: tile.happenedAt)
                    for item in menu.items where item.isEnabled && item.title != "-" {
                        #expect(page.handler(for: item, in: menu) != nil, "\(tab), \(item.id): \(item.title)")
                    }
                }
                // A tile of Filled is a whole day, which has no card of its own; the others are the rows themselves.
                let offered = Set(tiles.map { $0.contextMenuItems.map(\.title) + (tab == "Filled 3" ? ["-", "Make Card\u{2026}"] : []) })
                #expect(offered.isSubset(of: Set(rows[tab] ?? [])), "\(tab): \(offered.subtracting(rows[tab] ?? []))")
            }
        }
    }

    @Test("P11: Add Alert in the menu of a working order opens the alert window for it")
    func alertForOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            try await user.rightClick(.row("AMD", in: PortfolioTableView.self))
            try await user.click(.row("Add Alert…", in: KeelMenuView.self))
            #expect(await user.waits { user.alertWindow == .symbol("AMD") }, "A46: the order is about the stock, not about the position")
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
        }
    }

    @Test("P18: the buttons of a row stand on its second line where they have no room behind the numbers, with added columns too (A165, A190)", arguments: [false, true], [true, false])
    func roomForButtons(isLarge: Bool, showsScrollBars: Bool) async throws {
        try await AppUser.opensKeel(width: isLarge ? 1440 : 960, height: isLarge ? 900 : 600) { user in
            let page = user.portfolio, table = page.tableView.positionsTableView
            if isLarge {
                for id in [PortfolioColumnId.costBasis, .bid, .ask, .dayRange, .volume, .beta] {
                    await user.store.setPortfolioColumnVisible(id, isVisible: true)
                }
            }
            if showsScrollBars { await user.showsScrollBarsAlways() }
            let scroll = try #require(table.enclosingScrollView)
            if isLarge {
                // A190: with added columns that scroll sideways, the buttons lay over the figures in sight and only the far end was free of them.
                // Now they stand on a second line of the chosen row, in sight wherever the table is, and the end keeps no empty room for them.
                #expect(page.tableView.positionsActionsHaveOwnLine)
                #expect(table.frame.width > scroll.contentSize.width && table.frame.width <= page.tableView.lastPositionTrackMaxX + 8)
                let aaplRow = try #require(page.viewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "AAPL" })
                try await user.hover(over: .row("AAPL", in: PortfolioTableView.self))
                #expect(page.tableView.shownActionRects(ofRow: aaplRow).buttons.isEmpty)
                try await user.click(.row("AAPL", in: PortfolioTableView.self))
                for right in [CGFloat(0), 2_000] {
                    try await user.scroll(over: .row("AAPL", in: PortfolioTableView.self), right: right)
                    if right > 0 { #expect(await user.waits { scroll.contentView.bounds.maxX >= table.frame.width - 1 }) }
                    let shown = page.tableView.shownActionRects(ofRow: aaplRow), seen = scroll.contentView.bounds
                    #expect(shown.row.height == 66 && shown.buttons.count == 4)
                    #expect(shown.buttons.allSatisfy { $0.minY >= shown.row.minY + 36 && $0.minX >= seen.minX && $0.maxX <= seen.maxX })
                }
            } else {
                // Under A165 at 960 wide with sidebar, columns stay without regard to buttons and the chosen row puts buttons on line 2 (66 pt).
                #expect(page.tableView.positionsActionsHaveOwnLine)
                #expect(table.frame.width <= scroll.contentSize.width + 0.5)
                try await user.click(.row("AAPL", in: PortfolioTableView.self))
                let aaplRow = try #require(page.viewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "AAPL" })
                let shown = page.tableView.shownActionRects(ofRow: aaplRow)
                #expect(abs(shown.row.height - 66) <= 0.5)
                #expect(!shown.buttons.isEmpty)
                #expect(shown.buttons.allSatisfy { $0.minY >= shown.row.minY + 36 && $0.maxX <= scroll.contentSize.width + 0.5 })
            }
        }
    }

    /// A71: Columns… is the one place of this command; the menu of a head is gone.
    @Test("P20: Reset to Default is there once a column was moved, and puts it back")
    func resetMovedColumns() async throws {
        try await AppUser.opensKeel { user in
            let head = Spot.kind(PortfolioStickyHeaderView.self)
            let order = user.portfolio.viewModel.positionsTab.headers.map(\.label)
            try await user.click("Columns…")
            #expect((try await user.finds(.named("Reset to Default", in: ColumnChooserPopover.self)).view as? KeelButton)?.isEnabled == false)
            try await user.click("Done")

            try await user.drag(head.part(0.5, 0.5), by: CGVector(dx: -330, dy: 0))
            #expect(await user.waits { user.portfolio.viewModel.positionsTab.headers.map(\.label) != order })
            try await user.click("Columns…")
            #expect((try await user.finds(.named("Reset to Default", in: ColumnChooserPopover.self)).view as? KeelButton)?.isEnabled == true)
            try await user.click(.named("Reset to Default", in: ColumnChooserPopover.self))
            #expect(await user.waits { user.portfolio.viewModel.positionsTab.headers.map(\.label) == order })
        }
    }

    @Test("P22: what VoiceOver reads in a cell of Orders, Filled and Cancelled belongs to the head of its column", arguments: [1440.0, 960])
    func cellsBelongToHeads(width: Double) async throws {
        try await AppUser.opensKeel(width: width) { user in
            let view = user.portfolio.tableView
            @MainActor func cell(_ table: NSTableView, _ row: Int, _ head: String) throws -> String {
                let column = try #require(table.tableColumns.first { $0.title == head }, "no column \(head)")
                let spoken = table.delegate?.tableView?(table, dataCellFor: column, row: row)
                #expect(spoken?.accessibilityLabel() == head)
                return try #require(table.dataSource?.tableView?(table, objectValueFor: column, row: row) as? String)
            }
            try await user.click("Orders 4")
            #expect(try cell(view.ordersTableView, 0, "Order") == "Sell stop 172.00")
            #expect(try cell(view.ordersTableView, 0, "Symbol") == "NVDA")
            #expect(try cell(view.ordersTableView, 0, "Qty") == "600")
            #expect(try cell(view.ordersTableView, 0, "Price") == "172.00")
            #expect(try cell(view.ordersTableView, 1, "State") == "Working")
            if width > 1_000 {
                #expect(try cell(view.ordersTableView, 0, "TIF") == "GTC")
                #expect(try cell(view.ordersTableView, 0, "Distance").contains("%"))
                #expect(try cell(view.ordersTableView, 5, "Time (ET)").hasSuffix("PM"))
            }
            try await user.click("Filled 3")
            #expect(try cell(view.filledTableView, 1, "Symbol") == "AAPL")
            #expect(try cell(view.filledTableView, 1, "Price") == "222.80")
            #expect(try cell(view.filledTableView, 1, "Realized P&L") == "+412.60")
            if width > 1_000 {
                #expect(try cell(view.filledTableView, 1, "Commission") == user.portfolio.viewModel.filledTab.daySections[0].rows[0].commissionText)
                #expect(try cell(view.filledTableView, 1, "Session and venue").contains("ARCA"))
            }
            try await user.click("Cancelled 2")
            #expect(try cell(view.cancelledTableView, 0, "Order") == "Sell limit 195.00")
            #expect(try cell(view.cancelledTableView, 0, "Time (ET)") == "11:05 AM")
            #expect(try cell(view.cancelledTableView, 0, "Reason") == "Cancelled by Trader")
        }
    }

    @Test("P24: scrolled sideways, nothing of the columns is drawn beside the table")
    func nothingBesideTheTable() async throws {
        try await AppUser.opensKeel { user in
            for id in [PortfolioColumnId.costBasis, .bid, .ask, .dayRange, .volume, .beta, .delta, .gamma, .theta] {
                await user.store.setPortfolioColumnVisible(id, isVisible: true)
            }
            await user.settle()
            let table = user.portfolio.tableView
            // The strip left of the table, over heads, rows and totals.
            let edge = user.place(of: table)
            let strip = CGRect(x: edge.minX + 1, y: edge.minY + 50, width: 12, height: edge.height - 60)
            let before = try user.picture(of: strip)
            try await user.scroll(over: .row("SPY", in: PortfolioTableView.self), right: 2_000)
            #expect(await user.waits { (table.positionsTableView.enclosingScrollView?.contentView.bounds.minX ?? 0) > 300 })
            try await user.hover(over: .named("Portfolio"))
            #expect(try user.picture(of: strip) == before)
        }
    }

    @Test("P25: both lists of the Columns popover end beside their scroll bars")
    func columnChooserBesideScrollBars() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Columns…")
            #expect(await user.nowSees(.kind(ColumnChooserPopover.self)))
            await user.showsScrollBarsAlways()
            #expect(try user.expectsNothingUnderScrollBars() >= 1)
        }
    }

    @Test("P26, A124: the hint about the preview takes no row of the page: the bell says it once and goes")
    func hintComesOnce() async throws {
        try await AppUser.opensKeel { user in
            let title = user.store.localizer.string("notice.tip.title")
            await user.waits(.seconds(2))
            #expect(await user.waits { user.notes(title).count == 1 })
            #expect(!user.sees("Hide this hint"))
            await user.waits(.seconds(10))
            await user.store.navigate(to: .charts)
            await user.store.navigate(to: .portfolio)
            await user.waits(.seconds(10))
            #expect(user.notes(title).count == 1 && user.capsule == nil)
        }
    }

    @Test("P27: the head that is dragged stands beside the line that shows its place")
    func landingLineIsSeen() async throws {
        try await AppUser.opensKeel { user in
            let head = Spot.kind(PortfolioStickyHeaderView.self)
            let view = try #require(try await user.finds(head).view as? PortfolioStickyHeaderView)
            try await user.holdMouse(on: head.part(0.5, 0.5))
            for step in [-30.0, -90, -60, -60, -60, -60, 500, 60, 500] {
                await user.dragPointer(by: CGVector(dx: step, dy: 0), steps: 2)
                let marks = try #require(view.landingMarks)
                #expect(!marks.chip.intersects(marks.line), "after \(step): \(marks)")
                #expect(view.bounds.contains(marks.chip))
            }
            await user.letGo()
        }
    }

    @Test("P28: the name of the sorted column stands whole beside its arrow", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func sortedHeadIsWhole(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1_700, settings: KeelSettings(language: language)) { user in
            for head in user.portfolio.viewModel.positionsTab.headers where !head.isPinnedFirst {
                let id = try #require(head.columnId)
                let column = try #require(user.portfolio.tableView.positionHeaderRect(for: id))
                let room = PortfolioStickyHeaderView.nameRect(inSortedHead: column).width
                let font = PortfolioStickyHeaderView.sortedHeadFont(head.label, width: room)
                #expect(KeelTypography.measureSingleLine(head.label, font: font).width <= room, "\(head.label)")
            }
        }
    }

    // MARK: - docs/dev/reviews/WALK-2.md

    @Test("N91: the account says when IB sent its figures: with every update, and after a fill")
    func accountTellsItsTime() async throws {
        try await AppUser.opensKeel { user in
            #expect(user.store.liveAccount?.asOfLabel == "1:50 PM")
            await user.waits(.seconds(11 * 60))
            #expect(user.store.liveAccount?.asOfMinuteET ?? 0 >= 14 * 60, "\(user.store.liveAccount?.asOfLabel ?? "")")
            let label = try #require(user.store.liveAccount?.asOfLabel)
            #expect(await user.waits { user.drawnTexts().contains { $0.text.contains(label) } })
        }
    }

    @Test("N98: in Chinese Margin outlook names a time, not a price")
    func outlookNamesATime() async throws {
        let chinese = Localizer(language: .simplifiedChinese)
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese)) { user in
            let header = user.store.accountHeaderViewModel()
            #expect(header.marginOutlook.lookAheadWhenText == chinese.format("account.marginLookAheadWhen", "4:00 PM"))
            // The word for price.
            #expect(header.marginOutlook.lookAheadWhenText.contains("\u{4EF7}") == false)
        }
    }

    @Test("N6: in a replay the tag of the positions lies over no control", arguments: [(960.0, 600.0), (1100, 700), (1440, 900)])
    func replayTagHasRoom(width: Double, height: Double) async throws {
        try await AppUser.opensKeel(width: width, height: height) { user in
            await user.press("2", .command)
            #expect(user.store.enterReplay(dayOffset: 0, relativeMinuteET: 800))
            await user.press("1", .command)
            for isPreviewOpen in [false, true] {
                if isPreviewOpen {
                    try await user.click(.row("NVDA", in: PortfolioTableView.self))
                    await user.press(.space)
                    #expect(await user.waits { user.store.overlays.isPeekOpen })
                }
                let table = user.portfolio.tableView
                let tag = table.replayTagView
                #expect(!tag.isHidden)
                // Beside the preview a window of 960 points leaves the page less room than the tag alone needs.
                if table.bounds.width >= tag.frame.width + 36 { #expect(tag.frame.minX >= 0 && tag.frame.maxX <= table.bounds.width) }
                for other in table.subviews where other !== tag && !other.isHidden && !(other is KeelGroundPart) {
                    #expect(!other.frame.intersects(tag.frame), "\(type(of: other)), preview open: \(isPreviewOpen)")
                }
            }
        }
    }

    @Test("PRF-fates-3: in a replay a line above the working orders says that they are those of now")
    func workingOrdersOfAReplay() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            let sentence = user.store.localizer.string("portfolio.replay.ordersOfNow")
            @MainActor func isThere() -> Bool { user.drawnTexts(in: user.portfolio.tableView).contains { $0.text == sentence } }
            try await user.click("Orders 4")
            #expect(!isThere())
            #expect(user.store.enterReplay(dayOffset: 0, relativeMinuteET: 800))
            #expect(await user.waits { isThere() })
            #expect(!user.store.toldNotices.contains { $0.spoken.contains(sentence) }, "it is no message")
            // The orders stand below it and can be chosen as ever.
            let order = try #require(user.store.effectiveOpenOrders.first { $0.contract.symbol == "AAPL" })
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            #expect(user.store.selection == .order(id: order.id))
        }
    }

    @Test("N8: What-If is dimmed in a replay, says why, and opens again today")
    func whatIfInAReplay() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            try await user.chooses("Trade", "Previous Day")
            let item = try #require(CommandRouter.find(.whatIf, in: user.store.menus()))
            #expect(!item.isEnabled)
            #expect(item.disabledReason == "What If works on today’s positions: go back to today first.")
            #expect(await user.store.dispatchCommand(.whatIf) == false)
            #expect(user.store.navigation.page == .trade)
            #expect(!user.store.isWhatIfOpen)

            try await user.chooses("Trade", "Back to Today")
            try await user.chooses("Trade", "What-If…")
            #expect(user.store.navigation.page == .portfolio)
            #expect(user.store.isWhatIfOpen)
            // From another page the command shows it; it does not close what nobody sees.
            await user.press("2", .command)
            try await user.chooses("Trade", "What-If…")
            #expect(user.store.navigation.page == .portfolio)
            #expect(user.store.isWhatIfOpen)
            try await user.chooses("Trade", "What-If…")
            #expect(!user.store.isWhatIfOpen)
        }
    }

    @Test("N9: the arrow keys keep the selected tile of the gallery in sight")
    func galleryFollowsTheSelection() async throws {
        try await AppUser.opensKeel(width: 1200, height: 760) { user in
            try await user.chooses("View", "as Gallery")
            try await user.click(.row("NVDA", in: PortfolioGalleryView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            let gallery = user.portfolio.galleryView
            let count = gallery.portfolioViewModel.gallery.tiles.count
            for step in 0..<(count * 2) {
                await user.press(step < count ? .right : .left)
                let scroll = try #require(gallery.subviews.compactMap { $0 as? NSScrollView }.first)
                #expect(await user.waits {
                    guard let index = gallery.portfolioViewModel.gallery.tiles.firstIndex(where: { $0.isSelected }) else { return false }
                    return scroll.documentVisibleRect.contains(gallery.tileFrames()[index])
                }, "step \(step)")
            }
        }
    }

    // MARK: - A44: the lists of Portfolio say everything they know

    @Test("N44: a double click on the quantity of a position opens a field, and Return parks what is typed as a draft", arguments: [1440.0, 960])
    func quantityCanBeTyped(width: Double) async throws {
        try await AppUser.opensKeel(width: width) { user in
            let page = user.portfolio, table = page.tableView.positionsTableView
            let row = try #require(page.viewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "MSFT" })
            let column = try #require(table.tableColumns.firstIndex { $0.title == "Position" })
            let cell = table.rect(ofColumn: column).intersection(table.rect(ofRow: row))
            let point = table.convert(CGPoint(x: cell.midX, y: cell.midY), to: user.window.contentView)
            try await user.doubleClick(.at(point.x, point.y))
            #expect(user.keyboardOwner.text == "120")
            #expect(user.sees(.kind(NSTextField.self, in: PortfolioTableView.self)))
            await user.press("a", .command)
            await user.type("150")
            #expect(user.keyboardOwner.text == "150")
            await user.press(.return)
            #expect(user.store.navigation.page == .portfolio)
            #expect(!user.sees(.kind(NSTextField.self, in: PortfolioTableView.self)))
            #expect(user.drawnTexts().contains { $0.text.contains("Buy 30 MSFT") })
            #expect(!user.drawnTexts().contains { $0.text.contains("Type the quantity") })

            // Add on the row opens the draft, as the note says. Nothing was sent.
            #expect(user.store.liveOpenOrders.filter(\.status.isWorking).count == 4)
            try await user.rightClick(.row("MSFT", in: PortfolioTableView.self))
            try await user.click(.row("Add to Position…"))
            #expect(await user.waits { user.draft != nil })
            #expect(user.draft?.quantity == 30 && user.draft?.side == .buy)
        }
    }

    @Test("N45: a click beside the figures of the account leaves all of them where they are")
    func accountFiguresStay() async throws {
        try await AppUser.opensKeel { user in
            #expect(user.drawnTexts().contains { $0.text == "Accrued dividends" })
            for x in stride(from: 1_340.0, through: 1_430, by: 10) {
                try await user.click(.at(x, 170))
                #expect(user.drawnTexts().contains { $0.text == "Accrued dividends" }, "\(x)")
            }
        }
    }

    @Test("N48: the row of an option with a working order names the contract and the order in full", arguments: [1440.0, 960], [AppLanguageChoice.english, .simplifiedChinese])
    func optionRowNamesOrder(width: Double, language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: width, settings: KeelSettings(language: language)) { user in
            let contract = try #require(user.store.effectivePositions.first { $0.contract.symbol == "TSLA" }?.contract)
            _ = try await user.store.placeOrder(BrokerOrderRequest(contract: contract, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 5))
            let tv = user.portfolio.tableView
            let table = tv.positionsTableView
            #expect(await user.waits { user.drawnTexts(in: table).contains { $0.text.contains(" 5.00") } })
            try await user.scroll(over: .row("NVDA", in: PortfolioTableView.self), down: 400)
            let tslaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.symbolTitle.contains("TSLA") })
            let expectedH: CGFloat = width >= 1440 ? 60 : 66
            #expect(abs(table.rect(ofRow: tslaIdx).height - expectedH) <= 0.5)
            let drawn = user.drawnTexts(in: table)
            #expect(drawn.contains { $0.text.contains("TSLA") && $0.text.contains("340") && !$0.isCutOff })
            #expect(drawn.contains { $0.text.contains(" 5.00") && !$0.isCutOff })
            #expect(drawn.filter(\.isCutOff).map(\.text).isEmpty)
        }
    }

    @Test("N53: Add and Reduce have the same words on a stock and on an option")
    func sameWordsOnEveryRow() async throws {
        try await AppUser.opensKeel { user in
            let table = user.portfolio.tableView.positionsTableView
            for name in ["NVDA", "TSLA Dec 18 340 Put"] {
                try await user.hover(over: .row(name, in: PortfolioTableView.self))
                let drawn = Set(user.drawnTexts(in: table).map(\.text))
                #expect(drawn.isSuperset(of: ["Add…", "Reduce…", "Close…", "Options"]), "\(name)")
                #expect(!drawn.contains("Add") && !drawn.contains("Reduce"), "\(name)")
            }
        }
    }

    @Test("N54, N56: the Modify popover names quantity and time in force in both languages, and VoiceOver its price field", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func modifyPopoverNamesAll(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            let words = user.store.localizer
            try await user.click(.named(words.string("portfolio.tab.orders") + " 4"))
            for (symbol, quantity, price) in [("AMD", "200", "portfolio.modifyField.limitPrice"), ("NVDA", "600", "portfolio.modifyField.stopPrice")] {
                try await user.rightClick(.row(symbol, in: PortfolioTableView.self))
                try await user.click(.row(words.string("portfolio.action.modify"), in: KeelMenuView.self))
                #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
                let popover = try await user.finds(.kind(ModifyOrderPopover.self)).view
                let drawn = user.drawnTexts(in: popover).map(\.text) + user.sight.things().map(\.name)
                #expect(drawn.contains { $0.contains(quantity) && $0.contains(symbol) && $0.contains("GTC") }, "\(symbol)")
                #expect(user.sees(.named(words.string(price), in: ModifyOrderPopover.self)))
                let field = try await user.finds(.kind(NSTextField.self, in: ModifyOrderPopover.self))
                #expect(field.view.accessibilityLabel() == words.string(price))
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(ModifyOrderPopover.self)))
            }
        }
    }

    @Test("N55: a tile of the gallery says what is held in the order of the words of its language", arguments: [
        (AppLanguageChoice.english, "600 shares"), (.simplifiedChinese, "\u{6301}\u{6709} 600")
    ])
    func tileSaysWhatIsHeld(language: AppLanguageChoice, held: String) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            try await user.click(.named(user.store.localizer.string("a11y.viewModeGallery")))
            #expect(await user.nowSees(.kind(PortfolioGalleryView.self)))
            let gallery = try await user.finds(.kind(PortfolioGalleryView.self)).view
            let drawn = user.drawnTexts(in: gallery).map(\.text)
            #expect(drawn.contains { $0.contains(held) }, "\(drawn.filter { $0.contains("600") })")
        }
    }
}

extension AppUser {
    fileprivate var portfolio: PortfolioPageViewController { controller.portfolioPageViewController }

    fileprivate var alertWindow: AlertWindowRequest? {
        guard let sheet = store.overlays.sheet, sheet.id == "alertwin" else { return nil }
        return AlertWindowRequest(argument: sheet.argument ?? "")
    }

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
