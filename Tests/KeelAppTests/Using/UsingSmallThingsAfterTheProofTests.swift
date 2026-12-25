// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A111 through the real window: words and small things after the proof by hand.
@Suite("Using small things after the proof by hand", .serialized)
@MainActor
struct UsingSmallThingsAfterTheProofTests {
    @Test("PRF-loose-2: the gallery of Trade opened with the keyboard has the keyboard: an arrow moves the ring, Space shows the ringed tile")
    func galleryByKeys() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            await user.press("1", [.option, .command])
            await user.settle()
            let list = user.store.selectedWatchlistId
            await user.press("2", [.option, .command])
            let gallery = user.controller.tradePageViewController.galleryView
            #expect(await user.waits { !gallery.isHiddenOrHasHiddenAncestor && user.window.firstResponder === gallery.tilesView })
            await user.press(.right)
            await user.settle()
            #expect(user.store.selectedWatchlistId == list, "an arrow does not change the list")
            let ringed = try #require(gallery.viewModel.tiles.first(where: \.isSelected)?.symbol)
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            #expect(user.store.peekPanelViewModel().titleBar.title == ringed)
        }
    }

    @Test("PRF-loose-8: the note with Undo in Settings moves no switch under the pointer")
    func noteInSettingsMovesNothing() async throws {
        try await AppUser.opensKeel { user in
            user.store.openSettings(pane: .general)
            let window = try #require(await user.opensWindow("settings"))
            await user.turns(to: window)
            let root = try #require(window.contentView)
            let toggle = try #require(root.firstSubview(KeelSwitch.self))
            let place = toggle.convert(toggle.bounds, to: nil), wasOn = toggle.isOn
            try await user.click(.view(toggle))
            #expect(await user.waits { root.firstSubview(KeelNoteBarView.self) != nil })
            await user.settle()
            let now = try #require(root.firstSubview(KeelSwitch.self))
            #expect(now.isOn != wasOn && now.convert(now.bounds, to: nil) == place, "the second click meets the same switch")
        }
    }

    @Test("PRF-fates-1: four days without a limit are one word, and days with a number keep theirs")
    func unlimitedOnce() {
        func days(_ texts: [String]) -> [MarginDayTradeForecastItem] {
            texts.enumerated().map { MarginDayTradeForecastItem(id: "\($0.offset)", dayLabel: "Mon", countText: $0.element) }
        }
        #expect(MarginOutlookBodyView.shownDays(days(["Unlimited", "Unlimited"]), unlimited: "Unlimited").isEmpty)
        #expect(MarginOutlookBodyView.shownDays(days(["3", "Unlimited"]), unlimited: "Unlimited").count == 2)
    }

    @Test("PRF-chinese-4, -26: in Chinese an option inside a group keeps its symbol, and so does its preview")
    func optionsKeepTheirSymbol() async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese)) { user in
            let rows = user.controller.portfolioPageViewController.viewModel.positionsTab.rows.filter { $0.isChildOfMultiRowGroup && $0.kind == .position }
            #expect(rows.allSatisfy { $0.symbolTitle.hasPrefix($0.underlyingSymbol) }, "\(rows.map(\.symbolTitle))")
        }
    }

    @Test("PRF-loose-8: the last row of a page of Settings can be scrolled free of the note")
    func lastRowIsFree() async throws {
        try await AppUser.opensKeel { user in
            user.store.openSettings(pane: .general)
            let window = try #require(await user.opensWindow("settings"))
            await user.turns(to: window)
            let root = try #require(window.contentView)
            try await user.click(.view(try #require(root.firstSubview(KeelSwitch.self))))
            #expect(await user.waits { root.firstSubview(KeelNoteBarView.self) != nil })
            let note = try #require(root.firstSubview(KeelNoteBarView.self))
            let page = try #require(root.firstSubview(KeelSwitch.self)?.enclosingScrollView), document = try #require(page.documentView)
            document.scroll(CGPoint(x: 0, y: document.bounds.height))
            await user.settle()
            let last = try #require(document.subviews.filter { !$0.isHidden }.map { $0.convert($0.bounds, to: nil).minY }.min())
            #expect(last >= note.convert(note.bounds, to: nil).maxY, "no row lies under the note")
        }
    }

    @Test("PRF-loose-6, fates-16: with a long quantity every column of History ends on the page, and an option shows strike and right", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func historyHasRoom(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            let rows: [StatementWriter.Row] = [
                .init(symbol: "KO", time: "2026-03-02, 10:15:00", quantity: "1234.0371", price: "60"),
                .init(category: "Equity and Index Options", symbol: "NVDA 15JAN27 192.5 C", time: "2026-03-03, 10:15:00", quantity: "3", price: "9.18")
            ]
            _ = await user.store.tradeHistory.importStatement(StatementWriter(
                account: "DU0000000", period: "January 1, 2026 - November 30, 2026", generated: "2026-12-01, 06:00:00 EST", rows: rows
            ).data)
            await user.press("4", .command)
            await user.settle()
            let page = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            let columns = page.table.columns
            let end = try #require(columns.map { $0.x + $0.width }.max())
            #expect(page.table.longestQuantity == "1,234.0371" && end <= page.table.bounds.width, "\(end) of \(page.table.bounds.width)")
            let model = try #require(page.model)
            let row = try #require((0..<model.rowCount).map { model.row($0) }.first { $0.instrument.contains("192.5") })
            let cell = try #require(page.table.cells(of: row).first { $0.text.hasPrefix("NVDA") }), name = cell.text
            let width = try #require(columns.first { $0.id == HistoryPageState.TradeColumn.symbol.rawValue }?.width)
            #expect(name.hasSuffix(language == .english ? "192.5 C" : "192.5 \u{770B}\u{6DA8}"), "\(name)")
            #expect(KeelTypography.fits(name, font: HistoryRowsTableView.font(for: cell, width: width - 10), width: width - 10), "\(name) in \(width)")
        }
    }

    @Test("PRF-orders-7: a candle that was pinned is forgotten when its order window closes")
    func pinnedCandle() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            await user.press("b")
            #expect(await user.waits { user.sight.views(of: OrderLeftChartAndBookView.self).first != nil })
            @MainActor func left() throws -> OrderLeftChartAndBookView {
                try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView)
            }
            try await user.click(.view(left().chartCanvasView).part(0.5, 0.6))
            let view = try left()
            #expect(await user.waits { view.pinnedBarIndex != nil })
            // Escape would take the pin first and the window after it: its own button closes at once.
            try await user.click("Close this panel")
            #expect(await user.waits { user.sight.views(of: OrderLeftChartAndBookView.self).isEmpty })
            await user.press("b")
            #expect(await user.waits { !user.sight.views(of: OrderLeftChartAndBookView.self).isEmpty })
            #expect(try left().pinnedBarIndex == nil)
        }
    }

    @Test("PRF-chinese-16: with a stress test the first row of figures beside the preview is taller, so that no line lies on another")
    func stressTestHasRoom() async throws {
        try await AppUser.opensKeel(width: 960, height: 700) { user in
            let summary = try #require(user.sight.views(of: AccountSummaryView.self).first as? AccountSummaryView)
            let before = summary.preferredHeight(forWidth: 600)
            user.store.setWhatIfOpen(true)
            user.store.setWhatIfMovePercent(-5)
            await user.settle()
            #expect(summary.viewModel.tiles.contains { $0.scenarioProjectionText != nil })
            #expect(summary.preferredHeight(forWidth: 600) >= before + 15)
        }
    }
}
