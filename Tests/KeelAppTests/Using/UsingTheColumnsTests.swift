import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelSimulate
import KeelStorage
@testable import KeelUI

/// The 114 columns of Positions and the popover that shows and hides them (`PLAN.md` A123).
@Suite("Using the app: the columns of the positions")
@MainActor
struct UsingTheColumnsTests {
    private func table(_ user: AppUser) -> PortfolioTableView { user.controller.portfolioPageViewController.tableView }

    private func heads(_ user: AppUser) -> [String] { table(user).positionsTableView.tableColumns.map(\.title) }

    @Test("The start: ten columns with room for them; in narrower windows Earnings -> % of net liq -> Value -> Diluted cost give way, and they come back")
    func start() async throws {
        let all = ["Symbol", "Position", "Avg cost", "Diluted cost", "Last", "Day P&L", "Unrl. P&L", "Value", "% of net liq", "Earnings"]
        try await AppUser.opensKeel(width: 1_700) { user in #expect(heads(user) == all) }
        // No room is kept for the buttons of a row any more: the columns alone decide (A225, `ROW-BUTTONS.md` §6).
        try await AppUser.opensKeel(width: 1_440) { user in #expect(heads(user) == all, "\(heads(user))") }
        try await AppUser.opensKeel(width: 1_280) { user in
            #expect(heads(user) == all.filter { $0 != "Earnings" }, "\(heads(user))")
        }
        try await AppUser.opensKeel(width: 1_000) { user in
            #expect(heads(user) == all.filter { !["Earnings", "% of net liq", "Value", "Diluted cost"].contains($0) }, "\(heads(user))")
            // Somebody who chooses gets what was chosen, whatever the width: the table scrolls sideways.
            await user.store.setPortfolioColumnVisible(.beta, isVisible: true)
            #expect(await user.waits { heads(user) == all + ["Beta"] })
        }
    }

    @Test("Columns by keyboard: the field has the keys, typing finds, Return adds, the arrows choose another one, Esc closes")
    func chooserByKeyboard() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Columns\u{2026}")
            #expect(await user.nowSees(.kind(ColumnChooserPopover.self)))
            #expect(user.keyboardOwner.isEditingText)
            // Without a word Return adds nothing.
            await user.press(.return)
            #expect(user.store.portfolioState.columnLayout.hasDefaultColumns)
            await user.type("div")
            await user.press(.return)
            #expect(await user.waits { heads(user).last == "Next div. date" })
            await user.press(.down)
            await user.press(.return)
            #expect(await user.waits { user.store.portfolioState.columnLayout.visibleColumns.count == 12 })
            #expect(user.store.portfolioState.columnLayout.visibleColumns.last?.group == .dividends)
            #expect(user.sees(.kind(ColumnChooserPopover.self)) && user.keyboardOwner.text == "div")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ColumnChooserPopover.self)))
        }
    }

    @Test("The left list by keyboard: Tab goes there, the arrows choose, Option moves, Delete hides")
    func shownByKeyboard() async throws {
        try await AppUser.opensKeel(width: 1_700) { user in
            try await user.click("Columns\u{2026}")
            #expect(await user.nowSees(.kind(ColumnChooserPopover.self)))
            var steps = 0
            while !user.keyboardOwner.description.contains("ShownColumns"), steps < 8 {
                await user.press(.tab)
                steps += 1
            }
            #expect(user.keyboardOwner.description.contains("ShownColumns"), "Tab never reaches the list")
            await user.press(.down)
            await user.press(.up, .option)
            #expect(await user.waits { Array(heads(user).prefix(3)) == ["Symbol", "Avg cost", "Position"] })
            #expect(user.keyboardOwner.description.contains("ShownColumns"))
            await user.press(.delete)
            #expect(await user.waits { Array(heads(user).prefix(3)) == ["Symbol", "Position", "Diluted cost"] })
            // Symbol is always there.
            for _ in 0..<4 { await user.press(.up) }
            await user.press(.delete)
            #expect(await user.waits { heads(user).count == 9 })
            #expect(heads(user).first == "Symbol")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ColumnChooserPopover.self)))
        }
    }

    @Test("A column that was dragged in the left list stays the marked one: Delete hides it and not the one that stands in its old place")
    func draggedStaysMarked() async throws {
        try await AppUser.opensKeel(width: 1_700) { user in
            try await user.click("Columns\u{2026}")
            #expect(await user.nowSees(.kind(ColumnChooserPopover.self)))
            // From the ninth place to the third; the lines are 27 high.
            try await user.drag(.named("Hide % of net liq"), by: CGVector(dx: 0, dy: -6 * 27))
            #expect(await user.waits { Array(heads(user).prefix(4)) == ["Symbol", "Position", "% of net liq", "Avg cost"] })
            await user.press(.down, .option)
            #expect(await user.waits { Array(heads(user).prefix(4)) == ["Symbol", "Position", "Avg cost", "% of net liq"] })
            await user.press(.delete)
            #expect(await user.waits { !heads(user).contains("% of net liq") && heads(user).count == 9 })
        }
    }

    @Test("Opened again the popover looks for nothing, and it stands at its button although the note above the table has gone")
    func openedAgain() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Columns\u{2026}")
            await user.type("beta")
            await user.press(.return)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ColumnChooserPopover.self)))
            try await user.click("Columns\u{2026}")
            #expect(await user.nowSees(.kind(ColumnChooserPopover.self)))
            #expect(user.keyboardOwner.text?.isEmpty == true)
            let popover = user.controller.portfolioPageViewController.columnChooserPopover
            let button = table(user).columnsButtonAnchorRect(in: popover), bubble = popover.popoverView.frame
            // Its arrow touches the button.
            #expect(abs(bubble.minY - button.maxY) < 6, "\(bubble) under \(button)")
        }
    }

    @Test("Scrolled sideways, the row under the pointer is grey behind the name of the stock as well")
    func pointerOnAScrolledTable() async throws {
        try await AppUser.opensKeel { user in
            for column in PortfolioColumnId.allCases { await user.store.setPortfolioColumnVisible(column, isVisible: true) }
            await user.settle()
            let list = table(user).positionsTableView
            list.scroll(CGPoint(x: 900, y: 0))
            await user.settle()
            let content = try #require(user.window.contentView), row = list.convert(list.rect(ofRow: 2), to: nil)
            let left = list.enclosingScrollView?.convert(.zero, to: nil).x ?? 0
            // Between the symbol and the first column that scrolls, under the line of the letters.
            let place = CGRect(x: left + 100, y: content.bounds.height - row.minY - 4, width: 20, height: 2)
            let before = try user.picture(of: place)
            try await user.hover(over: .at(left + 600, content.bounds.height - row.midY))
            #expect(try user.picture(of: place) != before)
        }
    }

    @Test("With every column shown, no head and no figure is cut", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func nothingIsCut(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language), held: ["BRK B": 12_345, "GLD": -60]) { user in
            for column in PortfolioColumnId.allCases { await user.store.setPortfolioColumnVisible(column, isVisible: true) }
            await user.waits(.seconds(2))
            let shown = table(user).positionsTableView.tableColumns
            #expect(shown.count == PortfolioColumnId.allCases.count)
            let localizer = user.store.localizer
            let headFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
            let font = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
            for (index, column) in user.store.portfolioState.columnLayout.visibleColumns.enumerated() where index > 0 {
                let width = shown[index].width
                #expect(shown[index].title == column.localizedLabel(using: localizer))
                #expect(KeelTypography.measureSingleLine(shown[index].title, font: headFont).width <= width - 9, "\(shown[index].title)")
                // A company may have a long name, and a large gain is written smaller.
                guard column != .name, column != .unrealized else { continue }
                for row in user.controller.portfolioPageViewController.viewModel.positionsTab.rows where row.cells.indices.contains(index - 1) {
                    let text = row.cells[index - 1].text
                    #expect(KeelTypography.measureSingleLine(text, font: font).width <= width - 8, "\(column) of \(row.id): \(text)")
                }
            }
        }
    }

    @Test("A quote draws the cells that changed and no others; a choice, an order of the rows and a theme draw the table")
    func onlyChangedCells() async throws {
        try await AppUser.opensKeel(width: 1_700) { user in
            @MainActor func rows() -> [PortfolioPositionsTableRowViewModel] { user.controller.portfolioPageViewController.viewModel.positionsTab.rows }
            await user.waits(.seconds(1))
            let before = rows()
            await user.store.stepSimulatedTick(count: 1)
            await user.settle()
            let after = rows(), list = table(user).positionsTableView
            try #require(before.count == after.count && before != after)
            let places = try #require(table(user).placesDrawnAgain)
            #expect(!places.isEmpty)
            // What was drawn again is one cell each: never the name of the stock, never a column that says the same as before.
            let steady = ["Symbol", "Position", "Avg cost", "Diluted cost", "Earnings"]
            for title in steady {
                let index = try #require(list.tableColumns.firstIndex { $0.title == title })
                let column = list.rect(ofColumn: index).insetBy(dx: 6, dy: 0)
                #expect(places.allSatisfy { !$0.intersects(column) }, "\(title)")
            }
            #expect(places.allSatisfy { $0.height <= list.rect(ofRow: 0).height + 1 })
            user.store.setSelection(.position(id: after[1].positionId ?? ""))
            await user.settle()
            #expect(table(user).placesDrawnAgain == nil)
        }
    }

    /// `KEEL_MEASURE=20` (seconds), in a release build: what a second of quotes costs with all columns and forty positions (`PLAN.md` A123, 6).
    @Test("Speed", .enabled(if: ProcessInfo.processInfo.environment["KEEL_MEASURE"] != nil))
    func speed() async throws {
        let held = Dictionary(uniqueKeysWithValues: CanonicalMarket.dataKitStockAndETFSymbols.map { ($0, Decimal(100)) })
        func processorSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1_000_000 }
        }
        for all in [false, true] {
            try await AppUser.opensKeel(width: 1_700, held: held) { user in
                if all { for column in PortfolioColumnId.allCases { await user.store.setPortfolioColumnVisible(column, isVisible: true) } }
                await user.waits(.seconds(3))
                let rows = user.controller.portfolioPageViewController.viewModel.positionsTab.rows.count
                let list = table(user).positionsTableView, picture = try #require(list.bitmapImageRepForCachingDisplay(in: list.visibleRect))
                var said = 0.0, shown = 0.0, drawn = 0.0
                let seconds = max(20, Int(ProcessInfo.processInfo.environment["KEEL_MEASURE"] ?? "") ?? 0)
                for _ in 0..<(seconds * 5) {
                    var start = processorSeconds()
                    await user.store.stepSimulatedTick(count: 1)
                    said += processorSeconds() - start
                    start = processorSeconds()
                    user.controller.syncFromStore()
                    user.window.contentView?.layoutSubtreeIfNeeded()
                    shown += processorSeconds() - start
                    start = processorSeconds()
                    // More than the window does: it draws the cells that changed, this draws all that is in sight.
                    list.cacheDisplay(in: list.visibleRect, to: picture)
                    drawn += processorSeconds() - start
                }
                func share(_ figure: Double) -> String { String(format: "%.1f%%", figure / Double(seconds) * 100) }
                print("SPEED columns \(all ? 114 : 10) rows \(rows): market \(share(said)), table \(share(shown)), drawing \(share(drawn)) of a core")
            }
        }
    }
}
