import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Lists that stay true, and what a person does beside them (`PLAN.md` G08), in the real window.
@Suite("Using the app: the lists, and small things")
@MainActor
struct UsingTheListsTests {
    // MARK: - 1. One ranking

    private enum SearchField: String, CaseIterable, Sendable { case panel, list, charts, lockStocks, strip }

    /// Opens the field and says which symbols it shows.
    private func open(_ field: SearchField, _ user: AppUser) async throws -> @MainActor () -> [String] {
        switch field {
        case .panel:
            await user.press("k", .command)
            return { user.panel.viewModel?.rows.filter { $0.id.hasPrefix("symbol-") }.compactMap(\.symbol) ?? [] }
        case .list:
            await user.press("a")
            return { user.controller.addSymbolPopoverView?.rows.map(\.symbol) ?? [] }
        case .charts:
            try await user.chooses("View", "Charts")
            try await user.click(.named("Add Symbol"))
            return { user.controller.chartsPageViewController.addPopover.viewModel.candidates.map(\.symbol) }
        case .strip:
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let editor = try #require(user.window.contentView?.firstSubview(MarketStripReorderView.self))
            editor.scrollToVisible(editor.bounds)
            await user.settle()
            try await user.click(.named("Add\u{2026}", in: MarketStripReorderView.self))
            return {
                guard case .results(let rows) = user.controller.settingsWindowController.viewModel.stripSearch.state else { return [] }
                return rows.map(\.symbol)
            }
        case .lockStocks:
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            for _ in 0..<3 { await user.press(.down) }
            try await user.click("Add a symbol")
            return {
                guard case .results(let rows) = user.controller.settingsWindowController.viewModel.lockStocks.search.state else { return [] }
                return rows.map(\.symbol)
            }
        }
    }

    @Test("every field ranks alike: mic, app, mu and tai, with an answer of IBKR that comes a second later", arguments: SearchField.allCases)
    private func ranking(_ field: SearchField) async throws {
        for typed in ["mic", "app", "mu", "tai"] {
            try await AppUser.opensKeel { user in
                let shown = try await open(field, user)
                await user.broker.answerSearches(.takes(.seconds(1)))
                await user.strikes(typed)
                await user.waits(.seconds(3))
                let symbols = shown()
                #expect(!symbols.isEmpty, "\(typed)")
                await user.broker.answerSearches(.atOnce)
                let found = try await user.broker.searchSymbols(query: typed) + user.store.searchWatchlistCandidates(query: typed)
                let names = Dictionary(found.map { ($0.symbol, $0.name) }) { first, _ in first }
                let ranks = symbols.map { SymbolSearchMatch.matchRank(symbol: $0, name: names[$0] ?? "", normalizedUpperQuery: typed.uppercased()) ?? 5 }
                #expect(ranks == ranks.sorted(), "\(typed): \(symbols) \(ranks)")
                let first = ["mic": ["MSFT", "MU"], "app": ["APP", "AAPL"], "mu": ["MU"], "tai": ["TSM"]][typed] ?? []
                #expect(first.contains(symbols.first ?? ""), "\(typed): \(symbols)")
            }
        }
    }

    @Test("A120: the market strip takes the row that is highlighted, as every search does, and not a symbol that Keel guessed unseen")
    func strip() async throws {
        try await AppUser.opensKeel { user in
            let shown = try await open(.strip, user)
            let before = user.store.settings.marketStripSymbols
            await user.type("mic")
            #expect(await user.waits { !shown().isEmpty })
            let search = user.controller.settingsWindowController.viewModel.stripSearch
            let highlighted = try #require(search.state.rows.first(where: \.isHighlighted)?.symbol)
            #expect(highlighted == shown().first)
            await user.press(.return)
            #expect(await user.waits { user.store.settings.marketStripSymbols == before + [highlighted] })
        }
    }

    // MARK: - 2. and 3. A scanner list

    @Test("IBKR's ranks are asked for again every minute; under the pointer the rows stay where they are")
    func ranksUnderThePointer() async throws {
        try await AppUser.opensKeel { user in
            let list = try #require(await user.store.createWatchlistScanner(preset: .hotByVolume))
            let code = try #require(list.scannerCode)
            #expect(await user.waits { user.symbolsOfList.count > 10 })
            @MainActor func ranks() -> [String] { user.store.watchlistUIState.scannerRowsByCode[code]?.map(\.symbol) ?? [] }
            @MainActor func turnsRound() async {
                let rows = user.store.watchlistUIState.scannerRowsByCode[code] ?? []
                user.store.market.takeScan(Array(rows.reversed()), for: code)
                await user.settle()
            }
            let pane = try #require(try await user.finds(.kind(ListPaneView.self)).view as? ListPaneView)
            @MainActor func shown() -> [String] { pane.symbolsInSight }
            @MainActor func first() -> [String] { Array(ranks().prefix(shown().count)) }
            #expect(shown().count > 5)
            #expect(shown() == first())

            try await user.hover(over: .kind(ListPaneView.self))
            let before = shown()
            await turnsRound()
            #expect(first() != before)
            #expect(shown() == before)
            #expect(user.store.watchlistUIState.isPointerOverRows)
            // The line that says so lies over the last row, not under it, and lets the mouse through.
            let pill = pane.heldOrderPill
            #expect(!pill.isHidden && pill.text == "Order held while you point")
            #expect(pane.subviews.firstIndex(of: pill) ?? 0 > pane.subviews.firstIndex { $0 is NSScrollView } ?? .max)
            #expect(pill.hitTest(CGPoint(x: pill.frame.midX, y: pill.frame.midY)) == nil)

            try await user.hover(over: .kind(PortfolioTableView.self))
            await user.settle()
            #expect(shown() == first())
            #expect(pill.isHidden)
            await turnsRound()
            #expect(shown() == first())
        }
    }

    @Test("a symbol of five letters stands whole in a list of fifty, with a bell beside one of four", arguments: [false, true])
    func roomForTheSymbol(hasScrollBar: Bool) async throws {
        try await AppUser.opensKeel { user in
            user.controller.setSidebarWidth(264)
            _ = await user.store.createWatchlistScanner(preset: .hotByVolume)
            #expect(await user.waits { user.symbolsOfList.count > 30 })
            if hasScrollBar { await user.showsScrollBarsAlways() }
            let pane = try #require(try await user.finds(.kind(ListPaneView.self)).view as? ListPaneView)
            let cut = user.drawnTexts(in: pane).filter(\.isCutOff).map(\.text)
            #expect(cut.allSatisfy { $0.count > 5 && !$0.contains(where: \.isNumber) }, "\(cut)")
            #expect(pane.visibleColumns.count == 4)
            let symbol = try #require(pane.columnHeaderFrames.first)
            #expect(symbol.width >= 60, "\(symbol)")
        }
    }

    // MARK: - A65. The head of the list and the marks of its rows

    @Test("the button beside + shows the list as tiles on Trade and goes back, and is not there on other pages")
    func listAsTiles() async throws {
        try await AppUser.opensKeel { user in
            let pane = try #require(try await user.finds(.kind(ListPaneView.self)).view as? ListPaneView)
            #expect(pane.tilesButton.isHidden)
            try await user.chooses("View", "Trade")
            #expect(!pane.tilesButton.isHidden && !pane.tilesButton.isToggled)
            #expect(pane.tilesButton.toolTip == "Show this list as tiles")
            try await user.click(.view(pane.tilesButton))
            #expect(await user.nowSees(.kind(TradeGalleryTilesView.self)))
            #expect(pane.tilesButton.isToggled && pane.tilesButton.toolTip == "Back to one symbol")
            try await user.click(.view(pane.tilesButton))
            #expect(await user.nowMisses(.kind(TradeGalleryTilesView.self)))
            #expect(user.store.navigation.tradeDisplayMode == .list && !pane.tilesButton.isToggled)
        }
    }

    @Test("the dot and the bell beside a symbol say what they mean, and the symbol itself says nothing")
    func marksSayWhatTheyMean() async throws {
        try await AppUser.opensKeel { user in
            _ = try await user.finds(.row("NVDA", in: ListPaneView.self))
            let pane = try #require(try await user.finds(.kind(ListPaneView.self)).view as? ListPaneView)
            #expect(pane.markTips(ofSymbol: "NVDA") == ["You hold NVDA", "An alert is set on NVDA"])
        }
    }

    // MARK: - 5. The lock

    @Test("Keel does not lock while only the preview that was dragged off its place is used, and locks when that ends")
    func lockWhileThePreviewIsUsed() async throws {
        try await AppUser.opensKeel(settings: KeelSettings(autoLockTimeout: .minutes5)) { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            try await user.drag(.at(1130, 85), by: CGVector(dx: -380, dy: 160))
            #expect(user.store.overlays.isPeekFloating)
            let panel = user.controller.peekContainerController.ensureFloatingPanel()

            @MainActor func passes(minutes: Int) async {
                for _ in 0..<(minutes * 6) where !user.store.isLocked {
                    user.clock.advance(by: .seconds(10))
                    await user.settle()
                }
            }
            // Three times four minutes are more than twice the time of the lock.
            for turn in 1...3 {
                await passes(minutes: 4)
                #expect(!user.store.isLocked, "turn \(turn)")
                let press = try #require(NSEvent.mouseEvent(
                    with: .leftMouseDown, location: CGPoint(x: 2, y: 2), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ))
                panel.sendEvent(press)
                await user.settle()
            }
            await passes(minutes: 4)
            #expect(!user.store.isLocked)
            await passes(minutes: 2)
            #expect(await user.waits { user.store.isLocked })
        }
    }

    // MARK: - 8. Focus

    @Test("the switch Let alerts through Focus is dimmed, and a click leaves the stored value as it is")
    func focusSwitch() async throws {
        try await AppUser.opensKeel { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            for _ in 0..<2 { await user.press(.down) }
            let kept = user.store.settings.alertConfiguration.letAlertsThroughFocus
            // The row lies below what can be seen at first.
            @MainActor func focus(in view: NSView) -> KeelSwitch? {
                if let toggle = view as? KeelSwitch, toggle.accessibilityLabel() == "Let alerts through Focus" { return toggle }
                return view.subviews.lazy.compactMap { focus(in: $0) }.first
            }
            let toggle = try #require(focus(in: user.controller.settingsWindowController.card))
            #expect(!toggle.isEnabled)
            #expect(toggle.toolTip?.contains("signed") == true)
            toggle.scrollToVisible(toggle.bounds)
            await user.settle()
            try await user.click(.view(toggle))
            await user.settle()
            #expect(user.store.settings.alertConfiguration.letAlertsThroughFocus == kept)
        }
    }

    // MARK: - 9. The PIN

    @Test("after a wrong current PIN the keyboard is in its field again, which is empty")
    func wrongPIN() async throws {
        try await AppUser.opensKeel { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            for _ in 0..<3 { await user.press(.down) }
            try await user.click("Change PIN…")
            #expect(await user.nowSees(.kind(ChangePinSheet.self)))
            let sheet = try #require(user.sight.views(of: ChangePinSheet.self).first as? ChangePinSheet)
            for text in ["999999", "135790", "135790"] {
                await user.type(text)
                if text != "135790" || sheet.repeatPinField.stringValue.isEmpty { await user.press(.tab) }
            }
            await user.press(.return)
            #expect(await user.waits { sheet.form.message == "Incorrect PIN" })
            #expect(sheet.currentPinField.stringValue.isEmpty)
            #expect(user.keyboardOwner.responder === sheet.currentPinField)
            await user.type("12")
            #expect(sheet.currentPinField.currentEditor()?.string.count == 2 || sheet.currentPinField.stringValue.count == 2)
            #expect(sheet.newPinField.stringValue == "135790")
        }
    }

    // MARK: - 10. and 11. What stands under one another

    @Test("in the smallest window with large text the two buttons of every pair are read whole")
    func pairsOfAlerts() async throws {
        var settings = KeelSettings()
        settings.textSize = .large
        try await AppUser.opensKeel(width: 960, height: 600, settings: settings) { user in
            try await user.chooses("Trade", "Add Alert…")
            await user.settle()
            let grid = try #require(user.sight.views(of: AlertKindGridView.self).first as? AlertKindGridView)
            let buttons = grid.subviews.compactMap { $0 as? AlertKindButtonView }
            #expect(buttons.count > 20)
            for button in buttons {
                #expect(button.frame.maxX <= grid.bounds.maxX + 0.5, "\(button.item?.title ?? "") \(button.frame) \(grid.bounds.width)")
                #expect(button.frame.width >= button.fittingWidth - 0.5, "\(button.item?.title ?? "")")
                #expect(!buttons.contains { $0 !== button && $0.frame.insetBy(dx: 0.5, dy: 0.5).intersects(button.frame.insetBy(dx: 0.5, dy: 0.5)) })
            }
        }
    }

    @Test("account figures in two rows: the bar under Excess liquidity stands below its last line, with and without a scenario", arguments: [false, true])
    func barUnderTheNumber(hasScenario: Bool) async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            let figures = try #require(user.sight.views(of: AccountSummaryView.self).first as? AccountSummaryView)
            if hasScenario {
                try await user.chooses("Trade", "What-If…")
                #expect(await user.waits { figures.viewModel.tiles.contains { $0.scenarioProjectionText != nil } })
                await user.settle()
            }
            let bar = try #require(figures.subviews.first { $0 is KeelMeterView && !$0.isHidden })
            let picture = try #require(figures.bitmapImageRepForCachingDisplay(in: figures.bounds))
            figures.cacheDisplay(in: figures.bounds, to: picture)
            let scale = CGFloat(picture.pixelsHigh) / figures.bounds.height
            let place = bar.frame
            /// Whether anything is drawn `above` points over the bar, in the width of a number.
            func hasInk(_ above: CGFloat) -> Bool {
                let row = Int((place.minY - above) * scale)
                let shades = (0..<60).compactMap { column in
                    picture.colorAt(x: Int((place.minX + CGFloat(column)) * scale), y: row)?.usingColorSpace(.deviceRGB)?.brightnessComponent
                }
                return (shades.max() ?? 0) - (shades.min() ?? 0) > 0.15
            }
            #expect(!hasInk(1), "the number stands in the bar")
            #expect((2...9).contains { hasInk(CGFloat($0)) }, "the bar has left its number")
            // The bar ends before the line below begins.
            #expect(bar.frame.maxY <= figures.bounds.height - 18)
        }
    }

    // MARK: - 12. and 13. Windows

    @Test("Keel goes on when its last window is closed")
    func lastWindow() {
        let app = AppDelegate(isHeadless: true, customEffects: .silent(), isolateSampleDay: true)
        #expect(!app.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
        #expect(app.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false), "without a window of its own macOS decides")
    }

    @Test("what is typed at once after New List… is its name, however long the disk takes")
    func nameTypedAtOnce() async throws {
        try await AppUser.opensKeel { user in
            #expect(await user.store.dispatchCommand(.newList))
            user.controller.syncFromStore()
            #expect(user.store.keyAnswers.isAnswering, "the presses wait for the field")
            // B and S would open the order window if they reached the page.
            await user.strikes("bs", .return)
            #expect(await user.waits { user.store.watchlists.contains { $0.name == "bs" } })
            #expect(user.draft == nil)
        }
    }

    @Test("a list deleted in the sidebar closes its charts window, and Undo opens it again")
    func chartsWindowOfADeletedList() async throws {
        try await AppUser.opensKeel { user in
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            let charts = user.controller.chartsPageViewController
            #expect(charts.popOutPanes["semis"] != nil)
            #expect(await user.store.requestDeleteWatchlist(id: "semis"))
            await user.settle()
            try await user.click(.named("Delete List", in: KeelConfirmationAlertView.self))
            #expect(await user.waits { charts.popOutPanes["semis"] == nil })
            #expect(await user.store.performUndo())
            #expect(await user.waits { charts.popOutPanes["semis"] != nil })
        }
    }
}
