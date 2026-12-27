import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// The preview panel and the Charts page. C1 to C4 are findings of `docs/dev/reviews/WALK-1.md`.
@Suite("Using the app: preview and Charts")
@MainActor
struct UsingChartsTests {
    @Test("C1: S sells the selected position and no other")
    func sellsSelectedPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("s")
            #expect(await user.waits { user.draft != nil })
            #expect(user.sees("Sell AAPL"))
            #expect(user.draft?.contract.symbol == "AAPL")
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
            #expect(user.selectedRows() == [1, 2])
            await user.press(.down, .shift)
            #expect(user.selectedRows() == [1, 2, 3])
            await user.press(.up, .shift)
            #expect(user.selectedRows() == [1, 2])
            #expect(user.store.multiSelectedPositionIds == ["AAPL", "MSFT"])
        }
    }

    @Test("C3: one press of an arrow key is one row, also on Filled")
    func arrowOnFilled() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Filled 3")
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            let start = try #require(user.selectedRows().first)
            await user.press(.down)
            #expect(user.selectedRows() == [start + 1])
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
            #expect(user.symbolsOfList == before)
            #expect(user.store.navigation.page == .charts)
        }
    }

    @Test("C5: Return in the preview opens the page and closes the preview")
    func returnClosesPreview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(user.store.overlays.isPeekOpen)
            await user.press(.return)
            #expect(!user.store.overlays.isPeekOpen)
            #expect(user.store.navigation.page == .trade)
            #expect(user.store.navigation.activeSymbol == "AAPL")
        }
    }

    @Test("C6: on Charts the preview goes with the tile that the arrow key chooses")
    func previewFollowsTiles() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            try await user.click(.kind(ChartTileView.self, number: 2))
            await user.press(.space)
            await user.press(.down)
            let tiles = await user.store.chartsGridViewModel().tiles
            let chosen = try #require(tiles.firstIndex { $0.isSelected })
            #expect(chosen == 4)
            #expect(user.store.selection == .symbol(tiles[chosen].symbol))
        }
    }

    @Test("C6: on Trade the preview goes one symbol down the list, and the page keeps its own")
    func previewFollowsList() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            let list = user.symbolsOfList
            try await user.click(.row(list[1], in: ListPaneView.self))
            await user.press(.space)
            let shown = user.store.navigation.activeSymbol
            await user.press(.down)
            #expect(user.store.selection == .symbol(list[2]))
            await user.press(.down)
            #expect(user.store.selection == .symbol(list[3]))
            #expect(user.store.navigation.activeSymbol == shown)
        }
    }

    @Test("C12: on Orders the arrow keys go through the rows as they are drawn, also with the preview open")
    func ordersInDrawnOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            try await user.click(.row("NVDA", in: PortfolioTableView.self).part(0.1, 0.5))
            await user.press(.space)
            var rows = user.selectedRows()
            for _ in 0..<12 {
                await user.press(.down)
                guard let row = user.selectedRows().first, row != rows.last else { break }
                rows.append(row)
            }
            // Row 4 is the caption of what was done today; it cannot be chosen.
            #expect(rows == [0, 1, 2, 3, 5, 6, 7, 8, 9])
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

    // MARK: - What the preview shows

    @Test("C9: the preview shows the notification that the chosen category shows, and follows another category")
    func previewKeepsToTheCategory() async throws {
        try await AppUser.opensKeel { user in
            await user.press("n", [.command, .shift])
            try await user.click(.named("Orders, ", in: NotificationCategoriesView.self))
            await user.press(.space)
            for category in ["Orders", "Price Alerts (2)"] {
                if category != "Orders" {
                    // Beside the preview the categories are a pop-up above the list.
                    try await user.click(.kind(KeelPullDownButton.self, in: NotificationsPageView.self))
                    try await user.click(.row(category, in: KeelMenuView.self))
                }
                await user.settle()
                let listed = user.store.listedNotificationEntries.map(\.id)
                #expect(!listed.isEmpty)
                guard case .notification(let id, _) = user.previewed else {
                    Issue.record("The preview shows \(user.previewed)")
                    continue
                }
                #expect(listed.contains(id))
            }
        }
    }

    @Test("C10: on Filled as tiles, Space previews the chosen day, and its tile stays marked")
    func previewsTheChosenDay() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Filled 3")
            try await user.click("Show as a gallery of tiles")
            try await user.click(.row("Fri, Dec 4").part(0.5, 0.1))
            await user.press(.space)
            #expect(await user.nowSees("Preview: Fri, Dec 4, trading day"))
            #expect(user.controller.portfolioPageViewController.galleryView.portfolioViewModel.gallery.tiles.filter(\.isSelected).map(\.titleText) == ["Fri, Dec 4"])
        }
    }

    @Test("C11: after its order is cancelled the preview shows the cancelled order, never another stock")
    func showsWhatBecameOfAnOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            try await user.click(.row("AMD", in: PortfolioTableView.self).part(0.1, 0.5))
            await user.press(.space)
            try await user.click(.named("Cancel Order…", in: PeekCommandBarView.self))
            // The answer to the question itself belongs to S1.
            let alert = try #require(user.store.overlays.confirmationAlert)
            let answer = try #require(alert.buttons.firstIndex { $0.title == "Cancel Order" })
            await user.store.answerConfirmationAlert(id: alert.id, buttonIndex: answer)
            #expect(await user.waits { user.sees("Preview: AMD, cancelled order") })
            #expect(!user.sees(.named("Cancel Order…", in: PeekCommandBarView.self)))
        }
    }

    @Test("C11: a position that is closed leaves the fill that closed it in the preview")
    func showsWhatBecameOfAPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("MSFT", in: PortfolioTableView.self))
            await user.press(.space)
            try await user.chooses("Trade", "Close Position…")
            await user.waits(.seconds(2))
            try await user.ticksAllWarnings()
            try await user.click(user.button("Confirm"))
            await user.marketMovesOnce()
            #expect(await user.waits { user.sees("Preview: MSFT, fill") })
        }
    }

    @Test("Point 6: the details of a fill have the quote at its moment, and a dash until it has come")
    func quoteAtFillTime() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Filled 3")
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press(.space)
            guard case .fill(let id, _) = user.previewed else {
                Issue.record("The preview shows \(user.previewed)")
                return
            }
            #expect(user.store.peekState.fillQuotes.isEmpty)
            try await user.click(.named("Details", in: PeekHeaderAndTabsView.self))
            let fill = try #require(user.store.liveExecutions.first { $0.id == id })
            let quote = try #require(await user.broker.quoteAtFill(contract: fill.contract, at: fill.timestamp))
            #expect(await user.waits { user.store.peekState.fillQuotes[id] == quote })
            await user.settle()
            let row = try await user.finds(.named("Quote at fill time"))
            #expect(row.value == "\(KeelFormat.decimal(quote.bid)) / \(KeelFormat.decimal(quote.ask))")

            user.store.peekState.fillQuotes = [:]
            user.store.notifyT16StateChanged()
            #expect(await user.waits { user.previewFact("Quote at fill time") == "\u{2014}" })
        }
    }

    @Test("A30: in Chinese the foot of a bought fill is Chinese too")
    func footOfABoughtFillInChinese() async throws {
        let chinese = Localizer(language: .simplifiedChinese)
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese)) { user in
            try await user.click(.named(chinese.string("portfolio.tab.filled") + " 3"))
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.peekPanelViewModel().kind == .fill })
            #expect(user.store.peekPanelViewModel().footer.text
                == chinese.format("peek.fact.o.purchaseLeft", arguments: ["600", "NVDA", "176.20"]))
        }
    }

    @Test("C24: a stop is held at IB, and a position that is sold whole is flat")
    func wordsOfAWorkingOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            try await user.click(.row("NVDA", in: PortfolioTableView.self).part(0.1, 0.5))
            await user.press(.space)
            #expect(try await user.finds(.named("After a fill", in: PeekCardSurfaceView.self)).value == "flat")
            #expect(try await user.finds(.named("Sell stop × 600", in: PeekCardSurfaceView.self)).value.contains("held at IB"))
        }
    }

    // MARK: - The panel as a whole

    @Test("C17, P19: in the smallest window the buttons and the foot of the preview are in sight, and its middle scrolls")
    func previewFitsTheSmallestWindow() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            try await user.click("Orders 4")
            try await user.click(.row("AMD", in: PortfolioTableView.self).part(0.1, 0.5))
            await user.press(.space)
            for tab in ["Overview", "Details"] {
                try await user.click(.named(tab, in: PeekHeaderAndTabsView.self))
                let bar = try await user.frame(of: .kind(PeekCommandBarView.self))
                let panel = try await user.frame(of: .kind(PeekCardSurfaceView.self))
                #expect(bar.height == PeekCommandBarView.commandBarHeight + PeekCommandBarView.footerHeight)
                #expect(panel.maxY <= 600 && bar.maxY <= panel.maxY)
            }
            #expect(!user.sees(.named("Average cost", in: PeekDetailsScrollView.self)))
            try await user.scroll(over: .kind(PeekDetailsScrollView.self), down: 600)
            #expect(await user.nowSees(.named("Regular range", in: PeekCardSurfaceView.self)))
            #expect(user.sees(.named("Modify…", in: PeekCommandBarView.self)))
        }
    }

    @Test("C18: VoiceOver finds the buttons, the tabs and the numbers of the preview, and presses them")
    func previewSpeaks() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            for name in ["Close this panel", "Open", "Overview", "Book", "1D", "1Y", "Last", "Average cost", "More"] {
                #expect(user.sees(.named(name, in: PeekCardSurfaceView.self)), "\(name)")
            }
            // Every number that is drawn is told.
            let panel = user.store.peekPanelViewModel()
            let told = user.spokenTexts(in: PeekCardSurfaceView.self)
            for fact in panel.overviewFacts where fact.hasLabel { #expect(told.contains(fact.label), "\(fact.label)") }
            for entry in panel.stage.rail { #expect(told.contains(entry.priceText), "\(entry.label)") }

            #expect(try user.presses("Details", in: PeekHeaderAndTabsView.self))
            #expect(await user.waits { user.store.peekState.preferredTab == .details })
            #expect(user.spokenTexts(in: PeekCardSurfaceView.self).contains("Cost basis"))
            #expect(try user.presses("Book", in: PeekHeaderAndTabsView.self))
            #expect(await user.waits { user.spokenTexts(in: PeekCardSurfaceView.self).contains("Time and Sales") })
            #expect(await user.waits { user.spokenTexts(in: PeekBookAndNewsView.self).contains("Bid ") })
            #expect(try user.presses("Close this panel", in: PeekHeaderAndTabsView.self))
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
        }
    }

    @Test("C20: the hint beside the tabs of the tiles is whole or not there", arguments: [1200.0, 1440.0])
    func hintOfTheGallery(width: Double) async throws {
        try await AppUser.opensKeel(width: width) { user in
            try await user.click("Show as a gallery of tiles")
            await user.press(.space)
            for tab in ["Positions 8", "Filled 3"] {
                try await user.click(.named(tab))
                let gallery = user.controller.portfolioPageViewController.galleryView
                let cut = drawnTexts(of: gallery).filter { $0.text.contains("Space") && $0.isCutOff }
                #expect(cut.isEmpty)
                if let hint = gallery.hintRect {
                    #expect(hint.minX > (gallery.subviews.filter { !$0.isHidden && $0.frame.maxY <= 36 }.map(\.frame.maxX).max() ?? 0))
                }
            }
        }
    }

    @Test("Point 8: nothing in the preview of a working order is cut off", arguments: ["NVDA", "AMD", "AAPL", "META"])
    func textsOfThePreviewFit(symbol: String) async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            try await user.click(.row(symbol, in: PortfolioTableView.self).part(0.1, 0.5))
            await user.press(.space)
            let panel = try #require(user.window.contentView.flatMap { $0.firstSubview(PeekCardSurfaceView.self) })
            let drawn = drawnTexts(of: panel)
            #expect(drawn.contains { $0.text.contains("×") })
            #expect(drawn.filter(\.isCutOff).map(\.text).isEmpty)
        }
    }

    // MARK: - Charts

    @Test("N28: at 16 of 16 the Add Symbol popover says that the set is full")
    func fullSet() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Charts")
            for symbol in ["IWM", "DIA", "GOOGL", "AVGO", "JPM", "NFLX"] {
                #expect(await user.store.commitChartsAddSymbol(symbol))
            }
            try await user.click(.named("Add Symbol"))
            let popover = Spot.kind(ChartsAddSymbolPopover.self)
            #expect(await user.nowSees(popover))
            let footer = try #require(try await user.finds(popover).view as? ChartsAddSymbolPopover).footerLabel
            #expect(await user.waits { footer.text.contains("15 of 16. Return adds") }, "\(footer.text)")
            await user.type("TSM")
            #expect(await user.nowSees(.named("Taiwan Semi", in: ChartsAddSymbolPopover.self)))
            #expect((try await user.finds(popover).view as? ChartsAddSymbolPopover)?.searchField.showsCross == false, "Esc empties it")
            await user.press(.return)
            #expect(await user.waits { footer.text == "A set holds up to 16 symbols. Remove one first." }, "\(footer.text)")
            #expect(!drawnTexts(of: footer).contains { $0.isCutOff })
        }
    }

    @Test("A47 point 7: Return pressed before the search has answered adds the symbol when the answer names it, or else the first one found")
    func returnBeforeTheAnswer() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Charts")
            for (typed, added) in [("AVG", "AVGO"), ("INTC", "INTC")] {
                let before = user.symbolsOfCharts
                try await user.click(.named("Add Symbol"))
                #expect(await user.nowSees(.kind(ChartsAddSymbolPopover.self)))
                await user.pressQuickly(typed.map { (Key($0), .shift) } + [(.return, [])])
                await user.waits(.seconds(2))
                #expect(user.symbolsOfCharts == before + [added])
                await user.press(.escape)
            }
        }
    }

    @Test("A47 point 6: beside the preview the tools of Charts lie beside each other and over nothing", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func toolsInANarrowPage(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 960, height: 600, settings: KeelSettings(language: language)) { user in
            await user.press("3", .command)
            for hasPreview in [false, true] {
                if hasPreview {
                    try await user.click(.kind(ChartTileView.self))
                    await user.press(.space)
                    #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                }
                let page = user.controller.chartsPageViewController
                let grid = page.gridView.frame
                let tools = page.gridView.superview?.subviews.filter { !$0.isHidden && $0 !== page.gridView && $0.frame.height < 40 && $0.frame.width > 0 } ?? []
                #expect(tools.count == 5)
                for (index, tool) in tools.enumerated() {
                    #expect(tool.frame.minX >= 0 && tool.frame.maxX <= grid.maxX, "\(type(of: tool)) \(tool.frame)")
                    #expect(tool.frame.maxY <= grid.minY + 9, "\(type(of: tool)) \(tool.frame) \(grid)")
                    for other in tools[(index + 1)...] {
                        #expect(!tool.frame.insetBy(dx: 0.5, dy: 0.5).intersects(other.frame), "\(type(of: tool)) \(type(of: other))")
                    }
                }
            }
        }
    }

    @Test("A47 point 7: Frozen lies inside the narrow tiles of a chart window")
    func frozenInNarrowTiles() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            try await user.opensChartWindow()
            user.window.setContentSize(CGSize(width: 440, height: 420))
            await user.broker.setConnectionUp(false)
            #expect(await user.waits { !user.store.connectionState.isConnected })
            await user.settle()
            let tiles = user.sight.views(of: ChartTileView.self, in: user.window.contentView).compactMap { $0 as? ChartTileView }
            #expect(!tiles.isEmpty)
            for tile in tiles {
                #expect(user.drawnTexts(in: tile).count { $0.text == "Frozen" } == 1)
                // No room beside the figures of the head: the tag stands below them.
                #expect(!tile.hasFrozenInHead)
                #expect(tile.accessibilityLabel()?.contains("Frozen") == true)
            }
        }
    }

    @Test("C23: VoiceOver calls the sets, the arrangement and the buttons of a chart window by the names they show")
    func namesOnCharts() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            #expect(try await user.finds(.named("Semis", in: ChartsSetTabsView.self)).isEnabled)
            try await user.click("My Order")
            try await user.click("By Change")
            #expect(await user.nowSees("By Change"))
            #expect(!user.sees("My Order"))
            try await user.chooses("File", "Open Chart in New Window")
            let pane = try #require(user.controller.chartsPageViewController.popOutPanes.values.first)
            #expect(pane.keepOnTopButton.accessibilityLabel() == "Keep on Top")
            #expect(pane.backButton.accessibilityLabel() == "Back to Main Window")
        }
    }

    @Test("C25: Quick Look in the menu of a tile previews this tile")
    func quickLookOfATile() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            try await user.click(.kind(ChartTileView.self, number: 1))
            try await user.rightClick(.kind(ChartTileView.self, number: 3))
            try await user.click(.row("Quick Look"))
            #expect(await user.waits { user.previewed == .symbol("MSFT") })
            #expect(user.sees(.kind(PeekCardSurfaceView.self)))
        }
    }

    @Test("S24: tiles stand in their places after the window has changed its size on another page")
    func tilesFollowTheWindow() async throws {
        try await AppUser.opensKeel { user in
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            await user.press("3", .command)
            await user.press("1", .command)
            user.window.setFrame(CGRect(x: 40, y: 40, width: 1000, height: 650), display: false)
            await user.settle()
            await user.press("3", .command)
            let grid = user.controller.chartsPageViewController.gridView
            #expect(!grid.tileViews.isEmpty)
            for view in grid.tileViews {
                #expect(view.frame == grid.frame(of: view.content.tile.cell))
                #expect(grid.bounds.contains(view.frame))
            }
        }
    }

    @Test("Point 7: a tile that is scrolled to its left end loads older candles and stays where it is")
    func olderCandlesInATile() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            let tabs = user.controller.chartsPageViewController.setTabs
            @MainActor func pickSet(_ name: String) async throws {
                if tabs.overflowLabel != nil, !tabs.tabs.contains(where: { $0.name == name }) {
                    try await user.click(.named(tabs.overflowToolTip, in: ChartsSetTabsView.self))
                    try await user.click(.named(name, in: KeelMenuView.self))
                } else {
                    try await user.click(.named(name, in: ChartsSetTabsView.self))
                }
            }
            try await pickSet("Index ETFs")
            #expect(await user.waits { user.tile(0)?.content.tile.bars.isEmpty == false })
            let before = try #require(user.tile(0)?.content.tile.bars)
            for _ in 0..<8 where user.tile(0)?.content.tile.bars.count == before.count {
                try await user.scroll(over: .kind(ChartTileView.self, number: 1).part(0.4, 0.5), right: -600)
            }
            #expect(await user.waits { (user.tile(0)?.content.tile.bars.count ?? 0) > before.count })
            let tile = try #require(user.tile(0))
            #expect(try #require(tile.content.tile.bars.first).timestamp < before[0].timestamp)
            await user.marketMovesOnce()
            // Still at the old candles, not back at the newest one.
            #expect(try #require(tile.canvas?.shownBars).upperBound < tile.content.tile.bars.count - 1)
            // Another set and back: the newest candles again.
            try await pickSet("Semis")
            try await pickSet("Index ETFs")
            #expect(user.store.chartsGridState.olderBars.isEmpty)
        }
    }

    // MARK: - A chart window of its own

    @Test("C13: a chart window has the keyboard: arrows, Space, Delete")
    func keysOfAChartWindow() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensChartWindow()
            try await user.click(.kind(ChartTileView.self, number: 1))
            await user.press(.right)
            #expect(user.store.selection == .symbol("AAPL"))
            await user.press(.down)
            #expect(user.store.selection == .symbol("META"))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            #expect(user.previewed == .symbol("META"))
            await user.press(.space)
            #expect(!user.store.overlays.isPeekOpen)
        }
    }

    @Test("C14, S17: with a chart window in front the Window menu is for it, and what a key opens comes to the front")
    func menuOfAChartWindow() async throws {
        try await AppUser.opensKeel { user in
            var forward = 0
            user.store.bringMainWindowForward = { forward += 1 }
            try await user.opensChartWindow()
            try await user.chooses("Window", "Keep on Top")
            #expect(user.window.level == .floating)
            await user.press("b")
            #expect(await user.waits { user.draft != nil })
            #expect(forward == 1)
            await user.store.closeOrderWindow()
            await user.settle()
            try await user.chooses("Window", "Keel")
            #expect(forward == 2)
            await user.turns(to: user.window)
            try await user.chooses("Window", "Back to Main Window")
            #expect(await user.waits { user.store.chartsGridState.poppedOutWindows.isEmpty })
        }
    }

    @Test("S16: Open Chart in New Window opens a chart window from every page", arguments: ["1", "2", "3"])
    func opensAChartWindowFromEveryPage(page: Character) async throws {
        try await AppUser.opensKeel { user in
            await user.press(Key(page), .command)
            try await user.opensChartWindow()
            #expect(user.sees(.kind(ChartTileView.self)))
            #expect(user.controller.chartsPageViewController.popOutWindows.count == 1)
        }
    }

    // MARK: - docs/dev/reviews/WALK-2.md

    @Test("N13: a chart window at its first size cuts no figure, with eleven tiles too")
    func figuresOfAChartWindow() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            for symbol in ["IWM", "SMH"] {
                await user.press("a")
                #expect(await user.waits { user.keyboardOwner.isEditingText })
                await user.type(symbol)
                await user.press(.return)
                #expect(await user.waits { user.store.watchlists.contains { $0.symbols.contains(symbol) && $0.name == "Mine" } })
                await user.press(.escape)
                await user.press(.escape)
            }
            await user.press("3", .command)
            try await user.opensChartWindow()
            #expect(user.window.contentLayoutRect.size == CGSize(width: 640, height: 460) || user.window.frame.width == 640)
            let tiles = user.sight.views(of: ChartTileView.self, in: user.window.contentView).compactMap { $0 as? ChartTileView }
            #expect(tiles.count == 11)
            for tile in tiles {
                #expect(tile.showsChange)
                #expect(drawnTexts(of: tile).filter(\.isCutOff).isEmpty)
                #expect(drawnTexts(of: tile).contains { $0.text.contains("%") })
            }
        }
    }

    @Test("N14: Held has the same symbols on Charts and in the sidebar")
    func heldOnCharts() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            try await user.click(.named("Held", in: ChartsSetTabsView.self))
            let tiles = user.controller.chartsPageViewController.gridView
            #expect(await user.waits { tiles.tileViews.count == 8 })
            let onCharts = Set(user.store.effectivePositions.filter { $0.quantity != 0 }.map(\.contract.symbol))
            #expect(Set(tiles.tileViews.map(\.content.tile.symbol)) == onCharts)
        }
    }
}

// MARK: - What these tests look at

private extension AppUser {
    /// What the preview is about.
    var previewed: PeekResolvedTarget { store.peekPanelViewModel().target }

    func previewFact(_ label: String) -> String? {
        for row in store.peekPanelViewModel().detailGroups.flatMap(\.rows) where row.label == label {
            if case .text(let value, _, _, _, _) = row.kind { return value }
        }
        return nil
    }

    func tile(_ index: Int) -> ChartTileView? {
        let views = controller.chartsPageViewController.gridView.tileViews
        return views.indices.contains(index) ? views[index] : nil
    }

    /// Opens the chart window of the menu and goes on in it.
    var symbolsOfCharts: [String] {
        store.watchlists.first { $0.id == store.chartsGridState.activeSetId }?.symbols ?? []
    }

    func opensChartWindow() async throws {
        try await chooses("File", "Open Chart in New Window")
        _ = await waits { !self.controller.chartsPageViewController.popOutWindows.isEmpty }
        let opened = controller.chartsPageViewController.popOutWindows.values.first?.window
        await turns(to: try #require(opened))
    }

    /// Everything VoiceOver reads in the view of this kind, in one text.
    func spokenTexts(in kind: NSView.Type) -> String {
        accessibilityElements(in: kind).map { "\($0.accessibilityLabel() ?? "") \($0.accessibilityValue() ?? "")" }.joined(separator: "\n")
    }

    /// Presses a button the way VoiceOver does.
    func presses(_ name: String, in kind: NSView.Type) throws -> Bool {
        try #require(accessibilityElements(in: kind).first { $0.accessibilityLabel() == name }).accessibilityPerformPress()
    }

    private func accessibilityElements(in kind: NSView.Type) -> [any NSAccessibilityProtocol] {
        guard let view = window.contentView?.firstSubview(kind) else { return [] }
        var found: [any NSAccessibilityProtocol] = []
        func collect(_ element: Any) {
            guard let element = element as? any NSAccessibilityProtocol else { return }
            if (element as? NSView)?.isHiddenOrHasHiddenAncestor == true { return }
            found.append(element)
            element.accessibilityChildren()?.forEach(collect)
        }
        collect(view)
        return found
    }
}

private extension NSView {
    func firstSubview(_ kind: NSView.Type) -> NSView? {
        if isKind(of: kind) { return self }
        return subviews.lazy.compactMap { $0.firstSubview(kind) }.first
    }
}

/// The texts `view` draws, with the room each of them has.
@MainActor
private func drawnTexts(of view: NSView) -> Set<DrawnText> {
    DrawnTextRecorder.start()
    if let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: picture) }
    return DrawnTextRecorder.stop()
}
