import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// The window itself: questions, the search panel, the list in the sidebar. S1 to S5 are findings of `docs/dev/reviews/WALK-1.md`.
@Suite("Using the app: the window, the search panel and the sidebar list")
@MainActor
struct UsingTheWindowTests {
    @Test("S1: Keep Orders closes the question, Cancel All Orders cancels them")
    func questionAnswersClick() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Cancel All Orders…")
            try await user.click("Keep Orders")
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
            #expect(!user.store.liveOpenOrders.isEmpty)
        }
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Cancel All Orders…")
            try await user.click(.named("Cancel All Orders", in: KeelConfirmationAlertView.self))
            #expect(await user.waits { user.store.liveOpenOrders.isEmpty })
        }
    }

    @Test("S1: Delete List deletes the list")
    func deleteList() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("File", "Manage Lists…")
            try await user.click("Delete Mine")
            #expect(await user.nowSees(.named("Delete List", in: KeelConfirmationAlertView.self)))
            let before = user.store.watchlists.count
            try await user.click(.named("Delete List", in: KeelConfirmationAlertView.self))
            #expect(await user.waits { user.store.watchlists.count == before - 1 })
        }
    }

    @Test("A47 point 6: beside the docked preview a narrow window gives the room of the sidebar to the page, and stores nothing of it")
    func sidebarMakesRoom() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            @MainActor func pageWidth() -> CGFloat { user.controller.portfolioPageViewController.view.frame.width }
            let list = Spot.kind(ListPaneView.self)
            #expect(user.sees(list))
            // Below the edge of the smallest window.
            try await user.scroll(over: .row("SPY", in: PortfolioTableView.self), down: 200)
            try await user.click(.row("AMD", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(await user.nowMisses(list))
            #expect(pageWidth() >= 420)
            #expect(user.store.settings.showSidebar)

            // All tabs of Portfolio stand whole in what is left.
            let table = user.controller.portfolioPageViewController.tableView
            let bar = try #require(table.subviews.compactMap { $0 as? KeelTabBar }.first)
            let (tabs, room) = (bar.frame, table.bounds)
            #expect(tabs.minX >= 0 && tabs.maxX <= room.maxX, "\(tabs) \(room)")
            #expect(!user.drawnTexts(in: bar).contains { $0.isCutOff })

            // Called back it lies over the page, and a click beside it sends it away and does nothing else.
            let width = pageWidth()
            await user.press("s", [.command, .control])
            #expect(await user.nowSees(list))
            #expect(pageWidth() == width)
            let selection = user.store.selection
            try await user.click(.at(380, 300))
            #expect(await user.nowMisses(list))
            #expect(user.store.selection == selection)
            #expect(user.store.settings.showSidebar)

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            #expect(await user.nowSees(list))

            // A sidebar that the person has hidden stays hidden.
            await user.press("s", [.command, .control])
            #expect(await user.waits { !user.store.settings.showSidebar })
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            #expect(await user.nowMisses(list))
            #expect(!user.store.settings.showSidebar)
        }
    }

    @Test("A47 point 6: where there is room for the page the sidebar stays beside the preview")
    func sidebarStaysWithRoom() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AMD", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(await user.nowSees(.kind(ListPaneView.self)))
        }
    }

    @Test("A47 point 7: the market strip shows whole prices only, and nothing lies over them", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func stripInTheSmallestWindow(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 960, height: 600, settings: KeelSettings(language: language)) { user in
            // Below the edge of the smallest window.
            try await user.scroll(over: .row("SPY", in: PortfolioTableView.self), down: 200)
            try await user.click(.row("AMD", in: PortfolioTableView.self))
            await user.press(.space)
            await user.broker.setConnectionUp(false)
            #expect(await user.waits { !user.store.connectionState.isConnected })
            await user.settle()
            let strip = user.controller.marketStripView
            let cells = strip.cellRects.map(\.rect)
            let frozen = try #require(strip.frozenTagRect)
            let edges = strip.subviews.filter { !$0.isHidden && $0.frame.width > 0 }.map(\.frame.minX) + [frozen.minX]
            #expect(!cells.isEmpty)
            for cell in cells { #expect(edges.allSatisfy { cell.maxX <= $0 }, "\(cell) \(edges)") }
        }
    }

    @Test("N95: with large text the lines under the order book are whole", arguments: [AppLanguageChoice.english, .simplifiedChinese], [900, 878, 840])
    func linesUnderTheBook(language: AppLanguageChoice, height: Int) async throws {
        try await AppUser.opensKeel(height: CGFloat(height), settings: KeelSettings(language: language, textSize: .large)) { user in
            await user.press("2", .command)
            #expect(await user.nowSees(.kind(OrderBookPaneView.self)))
            let book = try #require(try await user.finds(.kind(OrderBookPaneView.self)).view as? OrderBookPaneView)
            await user.settle()
            let window = try #require(user.window.contentView)
            for line in book.footerPlacements.map(\.frame) {
                let place = book.convert(line, to: window)
                #expect(place.maxY <= window.bounds.maxY, "\(place)")
            }
            #expect(book.rowPlacements.count >= 6)
        }
    }

    @Test("S2: Command-K and Command-F open the search panel ready to type", arguments: ["k", "f"])
    func searchPanelTakesTyping(key: Character) async throws {
        try await AppUser.opensKeel { user in
            await user.press(Key(key), .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            #expect(await user.waits { user.keyboardOwner.isEditingText })
            await user.type("aap")
            #expect(user.keyboardOwner.text == "aap")
            #expect(user.sees(.kind(CommandPalettePopover.self)))
        }
    }

    @Test("S3: after the key A the symbol can be typed at once")
    func addFieldTakesTyping() async throws {
        try await AppUser.opensKeel { user in
            await user.press("a")
            #expect(await user.nowSees(.kind(NSTextField.self, in: ListPaneView.self)))
            #expect(user.keyboardOwner.isEditingText && user.keyboardOwner.isIn(ListPaneView.self))
            await user.type("s")
            #expect(user.draft == nil)
            #expect(user.keyboardOwner.text == "s")
        }
    }

    @Test("S3: after New List the name can be typed at once")
    func nameFieldTakesTyping() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("File", "New List…")
            #expect(user.keyboardOwner.isEditingText && user.keyboardOwner.isIn(ListPaneView.self))
            await user.type("Watch")
            await user.press(.return)
            #expect(await user.waits { user.store.watchlists.contains { $0.name == "Watch" } })
        }
    }

    @Test("S4: Esc closes the field of a list and adds nothing")
    func escapeAddsNothing() async throws {
        try await AppUser.opensKeel { user in
            let before = user.symbolsOfList
            await user.press("a")
            try await user.click(.kind(NSTextField.self, in: ListPaneView.self))
            await user.type("DIS")
            await user.press(.escape)
            #expect(user.symbolsOfList == before)
            #expect(await user.nowMisses(.kind(NSTextField.self, in: ListPaneView.self)))
        }
    }

    @Test("S4: a click elsewhere closes the field of a list and adds nothing")
    func clickElsewhereAddsNothing() async throws {
        try await AppUser.opensKeel { user in
            let before = user.symbolsOfList
            await user.press("a")
            try await user.click(.kind(NSTextField.self, in: ListPaneView.self))
            await user.type("NF")
            try await user.click(.at(800, 700))
            #expect(user.symbolsOfList == before)
        }
    }

    // Every change of the store sets the grey text of the field again (ListPaneView.syncTitleFields). AppKit then begins the editing
    // anew, the field reports that the editing has ended, and that is taken for Return. So it happens at the first symbol already.
    @Test("S5: a symbol is added by Return and not by a letter")
    func onlyReturnAdds() async throws {
        try await AppUser.opensKeel { user in
            let before = user.symbolsOfList
            await user.press("a")
            try await user.click(.kind(NSTextField.self, in: ListPaneView.self))
            await user.type("PLTR")
            #expect(user.symbolsOfList == before)
            await user.press(.return)
            #expect(await user.waits { user.symbolsOfList == before + ["PLTR"] })
            await user.type("S")
            #expect(user.symbolsOfList == before + ["PLTR"])
        }
    }

    // MARK: What opens stands beside what opened it

    @Test("S8: the menu of a row and of the list's name opens at the pointer", arguments: [CGSize(width: 1440, height: 900), CGSize(width: 960, height: 600)])
    func menusOfListOpenAtPointer(size: CGSize) async throws {
        try await AppUser.opensKeel(width: size.width, height: size.height) { user in
            for symbol in ["NVDA", "META", "QQQ"] {
                try await user.rightClick(.row(symbol, in: ListPaneView.self))
                try await user.expectsMenuAtPointer("the row of \(symbol)")
                await user.press(.escape)
            }
            try await user.rightClick(.named("Last", in: ListPaneView.self))
            try await user.expectsMenuAtPointer("the head Last")
            await user.press(.escape)
            try await user.rightClick(user.inListPane(40, 18))
            try await user.expectsMenuAtPointer("the name of the list")
        }
    }

    @Test("S8: the lists and the results of a search open under what was pressed")
    func popoversOfListOpenBelowIt() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            try await user.click(user.inListPane(40, 18))
            let name = CGRect(x: 8, y: user.topOfListPane + 6, width: 100, height: 24)
            #expect(try await user.distance(from: .kind(WatchlistPickerPopover.self), to: name) <= 12)
            await user.press(.escape)
            let bell = try await user.frame(of: "Notifications, 3 unread, needs attention")
            try await user.click("Notifications, 3 unread, needs attention")
            #expect(try await user.distance(from: .kind(BellPopoverBodyView.self), to: bell) <= 24)
        }
    }

    // MARK: Lists

    @Test("S6: Remove from List in the menu of a row leaves the note with Undo that the Delete key leaves")
    func removeByMenuCanBeUndone() async throws {
        try await AppUser.opensKeel { user in
            let list = try #require(user.store.watchlists.first { $0.id == user.store.selectedWatchlistId })
            var notes: [String] = []
            for way in ["menu", "key"] {
                if way == "menu" {
                    try await user.rightClick(.row("META", in: ListPaneView.self))
                    try await user.click(.row("Remove from List"))
                } else {
                    try await user.click(.row("META", in: ListPaneView.self))
                    await user.press(.delete)
                }
                #expect(await user.nowMisses(.row("META", in: ListPaneView.self)), "\(way)")
                notes.append(try #require(user.notes("META").first, "\(way)").model.text)
                try await user.click(.named("Undo", in: ListPaneView.self))
                #expect(await user.nowSees(.row("META", in: ListPaneView.self)), "\(way)")
                #expect(user.store.watchlists.first { $0.id == list.id }?.symbols == list.symbols, "\(way)")
            }
            #expect(notes[0] == notes[1])
        }
    }

    @Test("S6: Undo in the note takes back the change that the note tells about, also when another note stood there before")
    func undoOfSecondNote() async throws {
        try await AppUser.opensKeel { user in
            for symbol in ["META", "TSLA"] {
                try await user.rightClick(.row(symbol, in: ListPaneView.self))
                try await user.click(.row("Remove from List"))
                #expect(await user.waits { !user.notes(symbol).isEmpty })
            }
            try await user.click(.named("Undo", in: ListPaneView.self))
            #expect(await user.nowSees(.row("TSLA", in: ListPaneView.self)))
            #expect(!user.sees(.row("META", in: ListPaneView.self)))
        }
    }

    @Test("S27: a note in the sidebar can be read in full")
    func noteInSidebarIsWhole() async throws {
        try await AppUser.opensKeel { user in
            try await user.rightClick(.row("META", in: ListPaneView.self))
            try await user.click(.row("Remove from List"))
            #expect(await user.waits { !user.notes("META").isEmpty })
            let bar = try #require(user.notes("META").first)
            let picture = try #require(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
            DrawnTextRecorder.start()
            bar.cacheDisplay(in: bar.bounds, to: picture)
            let text = try #require(DrawnTextRecorder.stop().first { $0.text == bar.model.text })
            // In one line when it fits there, else in as many as it needs.
            #expect(text.isWrapped || text.neededSize.width <= text.availableSize.width)
            #expect(text.neededSize.height <= text.availableSize.height + 0.5)
            let rows = try await user.frame(of: .row("NVDA", in: ListPaneView.self))
            #expect(try await user.frame(of: .view(bar)).maxY <= rows.minY)
        }
    }

    @Test("S7: another head sorts at once, also while the pointer rests on the list")
    func sortsAtOnce() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.named("Last", in: ListPaneView.self))
            #expect(user.listFigures(0) == user.listFigures(0).sorted(by: >))
            try await user.click(.named("Change %", in: ListPaneView.self))
            #expect(user.listSort == .init(column: .changePercent, order: .descending))
            #expect(user.listFigures(2) == user.listFigures(2).sorted(by: >))
            try await user.click(user.inListPane(224, 47))
            #expect(user.listSort == .init(column: .changePercent, order: .ascending))
            #expect(user.listFigures(2) == user.listFigures(2).sorted(by: <))
        }
    }

    @Test("S7: what the disk answered before a head was pressed does not take the sorting back, not for a moment")
    func olderAnswerKeepsTheSorting() async throws {
        try await AppUser.opensKeel { user in
            let pane = user.controller.sidebarViewController.listPaneView
            @MainActor func sortings(after press: () -> Void) async -> Set<ListPaneView.ListSortState?> {
                press()
                var seen: Set<ListPaneView.ListSortState?> = []
                for _ in 0..<300 {
                    seen.insert(user.listSort)
                    await Task.yield()
                }
                return seen
            }
            for column in [ListPaneView.SortColumn.last, .changePercent, .symbol] {
                let older = Task { await pane.refreshAsyncState() }
                await Task.yield()
                #expect(await sortings { pane.cycleSort(on: column) }.map { $0?.column } == [column])
                await older.value
            }
            // Two heads, one soon after the other: the answer after the first press comes when the second one is written already.
            for pause in 0..<24 {
                pane.cycleSort(on: .last)
                for _ in 0..<pause { await Task.yield() }
                #expect(await sortings { pane.cycleSort(on: .changePercent) } == [.init(column: .changePercent, order: .descending)], "\(pause)")
            }
        }
    }

    @Test("S25: however short the press is, the head that was pressed sorts")
    func shortPressSortsByThisHead() async throws {
        try await AppUser.opensKeel { user in
            for (column, x) in [(ListPaneView.SortColumn.last, CGFloat(120)), (.change, 172), (.changePercent, 224), (.last, 120)] {
                user.tapsWithoutATurn(user.placeInList(x, AppUser.headsOfList))
                #expect(user.listSort?.column == column, "\(column), before the disk has answered")
                await user.settle()
                #expect(user.listSort?.column == column, "\(column)")
            }
        }
    }

    @Test("S25: Esc takes back a head that is still pressed")
    func escTakesThePressBack() async throws {
        try await AppUser.opensKeel { user in
            try await user.holdMouse(on: .named("Last", in: ListPaneView.self))
            #expect(await user.waits { user.store.watchlistUIState.columnMoveDrag != nil })
            await user.press(.escape)
            #expect(await user.waits { user.store.watchlistUIState.columnMoveDrag == nil })
            await user.letGo()
            #expect(user.listSort == nil)
            try await user.click(.named("Last", in: ListPaneView.self))
            #expect(user.listSort == .init(column: .last, order: .descending))
        }
    }

    @Test("S25: Esc gives a column back its width and its place while the pointer still holds it")
    func escTakesTheDragBack() async throws {
        try await AppUser.opensKeel { user in
            let last = Spot.named("Last", in: ListPaneView.self)
            let before = try await user.finds(last).view.frame
            for (part, distance) in [(last.part(0.05, 0.5), CGFloat(-30)), (last.part(0.6, 0.5), 60)] {
                try await user.holdMouse(on: part)
                await user.dragPointer(by: CGVector(dx: distance, dy: 0), steps: 4)
                #expect(await user.waits { user.store.watchlistUIState.columnResize != nil || user.store.watchlistUIState.columnMoveDrag?.hasExceededThreshold == true })
                await user.press(.escape)
                await user.letGo()
                await user.settle()
                #expect(user.store.watchlistUIState.columnResize == nil && user.store.watchlistUIState.columnMoveDrag == nil)
                #expect(try await user.finds(last).view.frame == before)
                #expect(user.listSort == nil)
            }
        }
    }

    // MARK: Commands and what lies behind

    @Test("S14: Replay Day… opens the calendar at the replay bar, from every page", arguments: ["Portfolio", "Trade", "Charts", "Notifications"])
    func replayDay(page: String) async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            try await user.chooses("View", page)
            try await user.chooses("Trade", "Replay Day…")
            #expect(await user.nowSees(.kind(ReplayCalendarPopover.self)))
            #expect(user.store.navigation.page == .trade)
            let day = user.controller.tradePageViewController.replayTimelineBarView
            #expect(try await user.distance(from: .kind(ReplayCalendarPopover.self), to: user.place(of: day)) <= 16)
        }
    }

    @Test("A19: what lies behind a sheet or a question does not follow the pointer, and does again when it is closed")
    func coveredPageStaysStill() async throws {
        try await AppUser.opensKeel { user in
            let table = try #require(user.sight.views(of: PortfolioTableView.self).first as? PortfolioTableView)
            let row = Spot.row("MSFT", in: PortfolioTableView.self)
            try await user.hover(over: row)
            #expect(table.hoveredRowKey == "positions:2")
            let place = try await user.frame(of: row)
            try await user.chooses("Trade", "Cancel All Orders…")
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            #expect(table.hoveredRowKey == nil)
            try await user.hover(over: .at(place.midX, place.maxY + 14))
            #expect(table.hoveredRowKey == nil)
            try await user.click("Keep Orders")
            try await user.hover(over: row)
            #expect(table.hoveredRowKey == "positions:2")
        }
    }

    @Test("S19: with the order window open, B and S choose the side, Option-Command-I does nothing any more (A90) and Esc puts it away")
    func keysOfOpenOrderWindow() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(user.draft?.side == .buy)
            await user.press("s")
            #expect(user.draft?.side == .sell)
            #expect(user.sees("Sell NVDA"))
            await user.press("b")
            #expect(user.draft?.side == .buy)
            await user.press("i", [.command, .option])
            await user.settle()
            #expect(user.sees("Buy NVDA") && user.draft?.side == .buy)
            await user.press(.escape)
            #expect(await user.nowMisses("Buy NVDA"))
            #expect(user.draft == nil)
        }
    }

    @Test("S20: a click on a button of the toolbar leaves the keyboard where it was")
    func buttonLeavesKeyboard() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            let owner = user.keyboardOwner
            #expect(owner.isIn(PortfolioTableView.self))
            try await user.click("Show or hide the sidebar")
            #expect(await user.waits { !user.store.settings.showSidebar })
            #expect(user.keyboardOwner == owner)
            await user.press(.space)
            #expect(user.store.overlays.isPeekOpen)
            #expect(!user.store.settings.showSidebar)
        }
    }

    @Test("S20: Tab still reaches the buttons, and Space presses the one with the keyboard")
    func tabReachesButton() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            user.window.recalculateKeyViewLoop()  // AppKit does it when a window first comes on the screen
            for _ in 0..<60 where user.keyboardOwner.name != "Show or hide the sidebar" { await user.press(.tab) }
            #expect(user.keyboardOwner.name == "Show or hide the sidebar")
            let wasShown = user.store.settings.showSidebar
            await user.press(.space)
            #expect(user.store.settings.showSidebar != wasShown)
            #expect(!user.store.overlays.isPeekOpen)
        }
    }

    @Test("S21: after a click on the gallery half of the switch, and after the command of the menu, the arrow keys walk the tiles")
    func switchLeavesArrows() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Show as a gallery of tiles")
            #expect(await user.nowSees(.kind(PortfolioGalleryView.self)))
            await user.press(.right)
            #expect(user.store.selection == .position(id: "AAPL"))
            try await user.chooses("View", "Trade")
            try await user.chooses("View", "as Gallery")
            await user.press(.right)
            #expect(user.store.navigation.tradeDisplayMode == .gallery)
            #expect(user.store.selection == .symbol("AAPL"))
        }
    }

    @Test("S12, C15: the app comes back as it was left: size and place of its windows, and Charts with set, interval, sync and order")
    func comesBackAsItWasLeft() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-two-starts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let screen = try #require(NSScreen.main).visibleFrame
        // Inside the screen of whatever Mac runs this.
        let main = CGRect(x: screen.minX + 20, y: screen.minY + 10, width: 1000, height: 640)
        let charts = CGRect(x: screen.minX + 60, y: screen.minY + 30, width: 500, height: 360)

        try await AppUser.opensKeel(folder: folder) { user in
            user.window.setFrame(main, display: false)
            await user.settle()
            await user.press("3", .command)
            user.store.selectChartsGridSet(id: "etfs")
            try await user.chooses("File", "Open Chart in New Window")
            _ = await user.waits { !user.controller.chartsPageViewController.popOutWindows.isEmpty }
            await user.turns(to: try #require(user.controller.chartsPageViewController.popOutWindows["etfs"]?.window))
            user.window.setFrame(charts, display: false)
            await user.settle()
            await user.turns(to: try #require(user.controller.window))
            await user.waits(.seconds(1))
            // Nothing after this but the choices themselves.
            try await user.click("15m")
            try await user.click("My Order")
            try await user.click(.row("By Change"))
            try await user.click("Sync")
            try await user.click(.row("Interval", in: KeelMenuView.self))
        }

        try await AppUser.opensKeel(folder: folder) { user in
            #expect(user.window.frame == main)
            let chartWindow = user.controller.chartsPageViewController.popOutWindows["etfs"]?.window
            #expect(chartWindow?.frame == charts)
            await user.press("3", .command)
            #expect(user.store.chartsGridState.activeSetId == "etfs")
            #expect(user.sees("By Change"))
            #expect(user.store.chartsGridState.toolbarInterval == .minute15)
            #expect(!user.store.chartsGridState.isIntervalSynced)
        }
    }

    @Test("C15: a chart window that was closed stays closed")
    func closedChartWindowStaysClosed() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-two-starts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try await AppUser.opensKeel(folder: folder) { user in
            try await user.chooses("File", "Open Chart in New Window")
            #expect(await user.waits { !user.controller.chartsPageViewController.popOutWindows.isEmpty })
            let window = try #require(user.controller.chartsPageViewController.popOutWindows.values.first?.window)
            window.performClose(nil)
            #expect(await user.waits { user.store.chartsGridState.poppedOutWindows.isEmpty })
        }
        try await AppUser.opensKeel(folder: folder) { user in
            #expect(user.controller.chartsPageViewController.popOutWindows.isEmpty)
        }
    }

    @Test("A5: a text size that is chosen while Keel is open gives the window that opens with this size", arguments: [TextSizeChoice.large, .small])
    func textSizeAtOnce(size: TextSizeChoice) async throws {
        var changed: [String: CGSize] = [:]
        var before: [String: CGSize] = [:]
        try await AppUser.opensKeel { user in
            before = user.drawnSizes()
            try await user.store.changeSetting(.textSize(size))
            await user.settle()
            changed = user.drawnSizes()
        }
        var settings = KeelSettings()
        settings.textSize = size
        try await AppUser.opensKeel(settings: settings) { user in
            let opened = user.drawnSizes()
            let both = Set(opened.keys).intersection(changed.keys)
            #expect(both.count > 60)
            #expect(both.filter { opened[$0] != changed[$0] }.isEmpty)
            let resized = both.filter { before[$0] != nil && before[$0] != changed[$0] }
            #expect(resized.count > both.count / 2, "only \(resized.count) of \(both.count) texts have another size")
        }
    }

    @Test("A5: with large texts no figure of the account and no row of the positions is cut off", arguments: [1440.0, 1280.0])
    func largeTextIsWhole(width: Double) async throws {
        var settings = KeelSettings()
        settings.textSize = .large
        try await AppUser.opensKeel(width: width, settings: settings) { user in
            let cut = user.drawnTexts().filter(\.isCutOff).map(\.text)
            #expect(cut.isEmpty)
        }
    }

    @Test("S11: nothing lies under the buttons that close and zoom the window, with and without toolbar and sidebar", arguments: [true, false])
    func windowButtonsAreFree(hasSidebar: Bool) async throws {
        try await AppUser.opensKeel { user in
            if !hasSidebar { try await user.chooses("View", "Hide Sidebar") }
            try await user.chooses("View", "Hide Toolbar")
            await user.settle()
            let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { user.window.standardWindowButton($0) }
                .map { user.sight.toWindow($0.convert($0.bounds, to: nil)) }
            #expect(buttons.count == 3)
            let under = user.sight.things().filter { thing in
                !thing.name.isEmpty && ["Button", "Row", "StaticText"].contains(thing.role)
                    && buttons.contains { $0.insetBy(dx: -2, dy: -2).intersects(thing.frame) }
            }
            #expect(under.isEmpty)
            let strip = try await user.frame(of: .kind(MarketStripView.self))
            #expect(!buttons.contains { $0.intersects(strip) })
        }
    }

    @Test("A90: no menu and no row of Keyboard Shortcuts speaks of an inspector, and Option-Command-I opens no order")
    func noInspector() async throws {
        try await AppUser.opensKeel { user in
            let rows = CommandRouter.shortcutCheatSheet(from: user.store.menus()).flatMap(\.rows)
            let titles = user.store.menus().flatMap(\.entries).compactMap { if case .item(let item) = $0 { item.title } else { nil } }
            #expect(!titles.isEmpty && !(titles + rows.map(\.actionDescription)).contains { $0.contains("Inspector") })
            #expect(!rows.contains { $0.keys == "\u{2325}\u{2318}I" })
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("i", [.option, .command])
            #expect(await user.nowMisses("Buy NVDA"))
            #expect(user.store.activeOrderDraft == nil)
        }
    }

    @Test("S28: the grey text and the typed text of the search field end before the key that opens it", arguments: [1440.0, 960.0])
    func searchTextEndsBeforeKey(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 600) { user in
            let field = try #require(user.sight.views(of: KeelSearchField.self).first as? KeelSearchField)
            let text = try #require(user.sight.views(of: NSTextField.self, in: field).first)
            #expect(text.frame.maxX <= field.bounds.maxX - KeelTypography.measureSingleLine("\u{2318}K", font: KeelTypography.font(.subheadline)).width)
        }
    }

    @Test("A17: while Keel is locked VoiceOver finds the lock screen and nothing behind it")
    func lockedTreeIsLockScreen() async throws {
        try await AppUser.opensKeel { user in
            #expect(user.sight.things().contains { $0.name.contains("NVDA") })
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            let cover = user.controller.lockScreenCoverView
            let behind = user.sight.things().filter { !$0.isOnlyDrawn && !$0.view.isDescendant(of: cover) && !$0.name.isEmpty && $0.role != "Window" }
            #expect(behind.isEmpty)
        }
    }

    @Test("A18, O26: every control says what it does", arguments: ["Portfolio", "Trade", "Charts", "Notifications", "order window", "palette", "alert window", "settings"])
    func controlsHaveNames(place: String) async throws {
        try await AppUser.opensKeel { user in
            switch place {
            case "order window":
                try await user.click(.row("NVDA", in: PortfolioTableView.self))
                await user.press("b")
                #expect(await user.nowSees("Buy NVDA"))
            case "palette":
                await user.press("k", .command)
                #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
                await user.type("a")
                #expect(user.sight.things().contains { !$0.isOnlyDrawn && $0.view.isDescendant(of: user.palette) && $0.role == "Button" })
            case "alert window":
                try await user.chooses("View", "Trade")
                try await user.chooses("Trade", "Add Alert…")
                #expect(await user.nowSees(.kind(AlertFormView.self)))
            case "settings":
                for pane in [SettingsPane.trading, .notifications, .privacyAndSecurity, .connection, .dataBudget] {
                    user.store.openSettings(pane: pane)
                    await user.turns(to: try #require(await user.opensWindow("settings")))
                    #expect(user.namelessControls.isEmpty, "\(pane)")
                }
                user.store.openSettings(pane: .general)
                await user.turns(to: try #require(await user.opensWindow("settings")))
                let choices = user.sight.things().filter { $0.role == "RadioButton" && !$0.isOnlyDrawn }.map(\.name)
                #expect(choices.contains("Data Budget") && choices.contains("Auto") && choices.contains("Dark"))
            default:
                try await user.chooses("View", place)
            }
            #expect(user.namelessControls.isEmpty)
        }
    }

    @Test("C21: a rising VIX is red in the market strip and a falling one green, as in the preview")
    func vixIsBadNews() async throws {
        #expect(SemanticValueTone.forChange(0.4, ofSymbol: "VIX") == .negative)
        #expect(SemanticValueTone.forChange(-0.4, ofSymbol: "VIX") == .positive)
        #expect(SemanticValueTone.forChange(0.4, ofSymbol: "SPX") == .positive)
        #expect(SemanticValueTone.forChange(nil, ofSymbol: "VIX") == .neutral)
        try await AppUser.opensKeel { user in
            let vix = try #require(user.store.equityOrIndexContract(forSymbol: "VIX"))
            let change = try #require(user.store.quote(for: vix)?.change)
            let expected: SemanticValueTone = change >= 0 ? .negative : .positive
            await user.store.activateMarketStripCell(baseSymbol: "VIX")
            #expect(await user.waits { user.store.navigation.activeSymbol == "VIX" })
            #expect(await user.store.tradeChartViewModel().quoteHeader.tone == expected)
            #expect(user.store.marketStrip.items.first { $0.baseSymbol == "VIX" }?.tone == (change >= 0 ? .adverse : .favorable))
        }
    }

    @Test("C22: a price of five figures stands whole in the list, also in the smallest window", arguments: [1440.0, 960.0])
    func indexPriceIsWhole(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 600) { user in
            #expect(await user.store.openWatchlistAddSymbolField())
            #expect(await user.store.commitWatchlistAddSymbol("NDX"))
            #expect(await user.waits { user.symbolsOfList.contains("NDX") })
            await user.settle()
            let cut = user.drawnTexts(in: user.controller.sidebarViewController.listPaneView).filter(\.isCutOff).map(\.text)
            #expect(!cut.contains { $0.contains(where: \.isNumber) }, "\(cut)")
        }
    }

    @Test("S23: in a list longer than the sidebar every column and its head end beside the scroll bar", arguments: [264, 212])
    func longListBesideScrollBar(width: Int) async throws {
        try await AppUser.opensKeel { user in
            user.controller.setSidebarWidth(CGFloat(width))
            _ = await user.store.createWatchlistScanner(preset: .hotByVolume)
            let long = await user.waits { user.symbolsOfList.count > 30 }
            #expect(long)
            await user.showsScrollBarsAlways()
            let list = try #require(try await user.finds(.kind(ListPaneView.self)).view as? ListPaneView)
            let scroll = try #require(user.sight.views(of: NSScrollView.self, in: list).first as? NSScrollView)
            #expect(scroll.contentSize.width < list.bounds.width)
            #expect(scroll.documentView?.frame.width == scroll.contentSize.width)
            let last = try #require(list.columnHeaderFrames.last)
            #expect(last.maxX <= scroll.contentSize.width)
            #expect(list.columnHeaderFrames.count == (width == 264 ? 4 : 3))
        }
    }
}

extension AppUser {
    /// The symbols of the list in the sidebar.
    var symbolsOfList: [String] {
        store.watchlists.first { $0.id == store.selectedWatchlistId }?.symbols ?? []
    }

}

extension AppUser {
    /// How the list on show is sorted.
    fileprivate var listSort: ListPaneView.ListSortState? {
        let pane = controller.sidebarViewController.listPaneView
        return pane.sortStateByListId[pane.activeList.id]
    }

    /// The figures of one column of the list, from the top to the bottom.
    fileprivate func listFigures(_ column: Int) -> [Double] {
        sight.things()
            .filter { $0.role == "Row" && $0.view.isDescendant(of: controller.sidebarViewController.listPaneView) }
            .sorted { $0.frame.minY < $1.frame.minY }
            .compactMap { row in
                let figure = row.value.split(separator: " ")[column]
                return Double(figure.replacing("\u{2212}", with: "-").replacing("+", with: "").replacing("%", with: ""))
            }
    }
}

extension AppUser {
    /// The texts that a view, or the whole window, draws when it is drawn once more.
    func drawnTexts(in view: NSView? = nil) -> Set<DrawnText> {
        guard let view = view ?? sight.root, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return [] }
        DrawnTextRecorder.start()
        view.cacheDisplay(in: view.bounds, to: picture)
        return DrawnTextRecorder.stop()
    }

    /// By text: the room it takes.
    fileprivate func drawnSizes() -> [String: CGSize] {
        Dictionary(drawnTexts().map { ($0.text, $0.neededSize) }, uniquingKeysWith: { $0.width > $1.width ? $0 : $1 })
    }

    fileprivate var palette: NSView { sight.views(of: CommandPalettePopover.self).first ?? NSView() }

    /// VoiceOver asks the cell of a field, not the field.
    private func hasName(_ thing: SeenThing) -> Bool {
        guard let field = thing.view as? NSTextField else { return !thing.name.isEmpty }
        return field.cell?.accessibilityLabel()?.isEmpty == false
    }

    /// What can be pressed or typed into and has no name for VoiceOver.
    var namelessControls: [SeenThing] {
        let own = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        return sight.things().filter { thing in
            ["Button", "RadioButton", "CheckBox", "PopUpButton", "MenuButton", "TextField", "Slider"].contains(thing.role)
                && !hasName(thing) && !own.contains { $0 === thing.view }
                && sequence(first: thing.view, next: \.superview).allSatisfy { !($0 is NSScroller) }
        }
    }
}
