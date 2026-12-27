import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// The points of `A90` with mouse, keyboard and VoiceOver in the real window. The names carry the numbers of `AUDIT-1.md`.
@Suite("Using the app: menus, lists and alerts (A90)")
@MainActor
struct UsingMenusListsAndAlertsTests {
    // MARK: - The market strip

    private func strip(_ user: AppUser) throws -> MarketStripView {
        try #require(user.sight.views(of: MarketStripView.self).first as? MarketStripView)
    }

    @Test("FRAME-2: VoiceOver reads every figure of the market strip, follows it, and opens it with a press")
    func stripForVoiceOver() async throws {
        try await AppUser.opensKeel { user in
            let strip = try strip(user)
            @MainActor func cells() -> [NSAccessibilityElement] { (strip.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement } }
            // What the strip shows is chosen in Settings and nowhere else: it has no button (the owner, 2026-12-24).
            #expect(strip.subviews.isEmpty && strip.accessibilityChildren()?.count == strip.cellRects.count)
            let first = cells()
            #expect(first.count == strip.cellRects.count && !first.isEmpty)
            for (cell, item) in zip(first, strip.viewModel.items) {
                let label = cell.accessibilityLabel() ?? ""
                #expect(cell.accessibilityRole() == .button)
                for part in [item.displaySymbol, item.formattedLast, item.formattedChangePercent] { #expect(label.contains(part), "\(label)") }
                if let tag = item.tagText, !tag.isEmpty { #expect(label.contains(tag), "\(label)") }
            }
            let ndx = try #require(first.first { $0.accessibilityLabel()?.hasPrefix("NDX") == true })
            #expect(ndx.accessibilityPerformPress())
            #expect(await user.waits { user.store.activeSymbol == "NDX" && user.store.navigation.page == .trade })
            // The children follow the figures.
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(cells().compactMap { $0.accessibilityLabel() } == Array(strip.viewModel.items.map(\.accessibilityLabel).prefix(strip.cellRects.count)))
        }
    }

    // MARK: - Command-F

    @Test("FRAME-3: Command-F on History goes to the field of the page, Command-K to the search of the toolbar")
    func findOnHistory() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            #expect(await user.nowSees(.row("AMD", in: HistoryTableView.self)))
            await user.press("f", .command)
            #expect(user.store.overlays.popover == nil)
            #expect(user.keyboardOwner.isIn(HistoryView.self) && user.keyboardOwner.isEditingText, "\(user.keyboardOwner)")
            await user.type("tsla")
            #expect(await user.nowMisses(.row("AMD", in: HistoryTableView.self)))
            #expect(user.sees(.row("TSLA", in: HistoryTableView.self)))
            await user.press("k", .command)
            #expect(await user.waits { user.store.overlays.popover?.id == "palette" })
            await user.press("f", .command)
            #expect(await user.waits { user.store.overlays.popover == nil })
            #expect(user.keyboardOwner.isIn(HistoryView.self), "\(user.keyboardOwner)")
            try await user.click("Portfolio")
            await user.press("f", .command)
            #expect(await user.waits { user.store.overlays.popover?.id == "palette" })
        }
    }

    // MARK: - Dragging to the end of a list

    /// A list of the person with `count` symbols, on show. Nobody has prices of them.
    private func longList(_ user: AppUser, count: Int) async throws -> [String] {
        let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)
        let symbols = (0..<count).map { "Q\(letters[$0 / 26])\(letters[$0 % 26])" }
        let list = try await user.store.watchlistStore.createList(name: "Long", symbols: symbols)
        await user.store.refreshT16UndoAndWatchlists()
        _ = await user.store.selectWatchlist(id: list.id)
        await user.settle()
        return symbols
    }

    private func rows(in kind: NSView.Type, _ user: AppUser) throws -> NSView {
        let surface = try #require(user.sight.views(of: kind).first)
        let scroll = user.sight.views(of: NSScrollView.self).first { $0.isDescendant(of: surface) } as? NSScrollView
        return try #require(scroll?.documentView)
    }

    /// Holds the first row in sight, goes near the lower end and stays there until the list stands at its end.
    private func holdsTheFirstRow(of rows: NSView, _ user: AppUser) async throws -> CGFloat {
        let clip = try #require(rows.enclosingScrollView?.contentView)
        #expect(rows.frame.height > clip.bounds.height + 60, "\(rows.frame.height) in \(clip.bounds.height)")
        try await user.holdMouse(on: Spot.view(clip).part(0.4, 14 / clip.bounds.height))
        await user.settle()
        await user.dragPointer(by: CGVector(dx: 0, dy: clip.bounds.height - 24))
        let last = rows.frame.height - clip.bounds.height
        _ = await user.waits { clip.bounds.minY >= last - 0.5 }
        await user.settle()
        return clip.bounds.minY
    }

    @Test("TRADE-2: a symbol held at the lower end of a long list scrolls it and lands where nobody could see; Esc stops it")
    func symbolToTheEnd() async throws {
        try await AppUser.opensKeel(width: 1200, height: 620) { user in
            let symbols = try await longList(user, count: 40)
            let rows = try rows(in: ListPaneView.self, user)
            let clip = try #require(rows.enclosingScrollView?.contentView)
            @MainActor func spot(_ y: CGFloat) -> Spot { Spot.view(clip).part(0.4, y / clip.bounds.height) }
            let offset = try await holdsTheFirstRow(of: rows, user)
            #expect(offset > 0)
            await user.letGo()
            #expect(await user.waits { user.store.watchlists.first { $0.name == "Long" }?.symbols.last == symbols[0] })

            // Back up, and Esc takes it back: nothing scrolls any more.
            try await user.holdMouse(on: spot(clip.bounds.height - 20))
            await user.settle()
            await user.dragPointer(by: CGVector(dx: 0, dy: -(clip.bounds.height - 40)))
            #expect(await user.waits { clip.bounds.minY < offset })
            await user.press(.escape)
            await user.settle()
            let there = clip.bounds.minY
            await user.waits(.milliseconds(200))
            #expect(clip.bounds.minY == there)
            await user.letGo()
            #expect(user.store.watchlists.first { $0.name == "Long" }?.symbols.last == symbols[0])
        }
    }

    @Test("TRADE-2: the popover of lists and Manage Lists scroll in the same way")
    func listsToTheEnd() async throws {
        try await AppUser.opensKeel(width: 1200, height: 620) { user in
            for number in 1...24 { _ = try await user.store.watchlistStore.createList(name: "List \(number)") }
            await user.store.refreshT16UndoAndWatchlists()
            await user.settle()
            for isSheet in [false, true] {
                if isSheet { user.store.openManageWatchlistsSheet() } else { user.store.togglePopover("watchlist.pick") }
                let kind: NSView.Type = isSheet ? ManageListsSheet.self : WatchlistPickerPopover.self
                #expect(await user.nowSees(.kind(kind)))
                let rows = try rows(in: kind, user), clip = try #require(rows.enclosingScrollView?.contentView)
                clip.scroll(to: .zero)
                let first = try #require(user.store.watchlists.first { !$0.isHidden })
                let offset = try await holdsTheFirstRow(of: rows, user)
                #expect(offset > 0)
                await user.letGo()
                #expect(await user.waits { user.store.watchlists.last { !$0.isHidden }?.id == first.id }, "\(kind)")
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(kind)))
            }
        }
    }

    @Test("TRADE-2: a row of Manage Lists stays under the pointer, and lands where it is let go")
    func manageListsUnderThePointer() async throws {
        try await AppUser.opensKeel(width: 1200, height: 620) { user in
            for number in 1...12 { _ = try await user.store.watchlistStore.createList(name: "List \(number)") }
            await user.store.refreshT16UndoAndWatchlists()
            user.store.openManageWatchlistsSheet()
            #expect(await user.nowSees(.kind(ManageListsSheet.self)))
            let rows = try rows(in: ManageListsSheet.self, user), clip = try #require(rows.enclosingScrollView?.contentView)
            clip.scroll(to: .zero)
            let held = try #require(user.store.watchlists.dropFirst().first).id
            try await user.holdMouse(on: Spot.view(clip).part(0.4, 1.5 * ManageListsSheet.rowHeight / clip.bounds.height))
            await user.settle()
            await user.dragPointer(by: CGVector(dx: 0, dy: 8 * ManageListsSheet.rowHeight))
            #expect(await user.waits { user.store.watchlistUIState.reorderDrag?.currentDeltaY == 8 * Double(ManageListsSheet.rowHeight) })
            // The others make room of one whole row.
            #expect(user.store.watchlistUIState.reorderDrag?.translationY(forRowAt: 3) == -Double(ManageListsSheet.rowHeight))
            #expect(clip.bounds.minY == 0)
            await user.letGo()
            #expect(await user.waits { user.store.watchlists.firstIndex { $0.id == held } == 9 })
        }
    }

    // MARK: - Prices and words

    @Test("TRADE-3: the list shows a price below a dollar and its change with four decimals, any other with two, and VoiceOver reads the same")
    func pricesInTheList() async throws {
        try await AppUser.opensKeel { user in
            let pane = try #require(user.sight.views(of: ListPaneView.self).first as? ListPaneView)
            @MainActor func row(_ symbol: String) -> (last: String, change: String)? {
                pane.shownRows.first { $0.symbol == symbol }.map { ($0.formattedLast, $0.formattedThird) }
            }
            let list = try await user.store.watchlistStore.createList(name: "Prices", symbols: ["AMD", "NVDA", "SPX"])
            await user.store.refreshT16UndoAndWatchlists()
            _ = await user.store.selectWatchlist(id: list.id)
            let amd = try #require(user.store.equityOrIndexContract(forSymbol: "AMD"))
            await user.broker.say([.quoteUpdated(contractId: amd.id, quote: Quote(symbol: "AMD", last: 0.4567, previousClose: 0.4444, feedKind: .live))])
            await user.store.flushBrokerEvents()
            #expect(await user.waits { row("AMD")?.last == "0.4567" })
            #expect(row("AMD")?.change.hasSuffix("0.0123") == true, "\(String(describing: row("AMD")))")
            let decimals = { (text: String) in text.split(separator: ".").last?.count }
            for symbol in ["NVDA", "SPX"] {
                #expect(row(symbol).map { decimals($0.last) == 2 && decimals($0.change) == 2 } == true, "\(String(describing: row(symbol)))")
            }
            let spoken = (try rows(in: ListPaneView.self, user).accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityValue() as? String }
            #expect(spoken.contains { $0.contains("0.4567") }, "\(spoken)")
        }
    }

    @Test("TRADE-5 and FRAME-7: the Interval menu of a tile and the dimmed Option Chain of an index are Chinese in the Chinese window")
    func chineseMenus() async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese)) { user in
            await user.press("3", .command)
            let charts = user.controller.chartsPageViewController
            #expect(await user.waits { !charts.viewModel.tiles.isEmpty })
            let tile = try #require(charts.viewModel.tiles.first)
            let intervals = charts.tileMenuRows(of: tile, setName: "").flatMap { row -> [KeelMenuView.Row] in
                if case .item(let item) = row, item.id == "interval-sub" { item.submenuRows ?? [] } else { [] }
            }.compactMap { row -> String? in if case .item(let item) = row { item.title } else { nil } }
            let localizer = user.store.localizer
            #expect(intervals == ChartsGridInterval.tileMenuIntervals.map { $0.localizedLabel(using: localizer) } && !intervals.contains("1D"))

            let list = try await user.store.watchlistStore.createList(name: "Index", symbols: ["SPX"])
            await user.store.refreshT16UndoAndWatchlists()
            _ = await user.store.selectWatchlist(id: list.id)
            await user.settle()
            try await user.rightClick(.row("SPX", in: ListPaneView.self))
            let menu = try #require(user.store.overlays.contextMenu)
            let why = try #require(menu.items.first { $0.id == "wl-chain:SPX" }?.disabledReason)
            #expect(why == user.store.phraseBook.indexHasNoChain(of: "SPY") && !why.contains("chain"), "\(why)")
        }
    }
}
