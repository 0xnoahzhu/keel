import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelStorage
@testable import KeelUI

/// The page History with mouse and keyboard (`PLAN.md` A42, A59). Every statement is an invented file that the test writes itself.
@Suite("Using the app: the history of trades")
@MainActor
struct UsingTheHistoryTests {
    private typealias Row = StatementWriter.Row

    private static let twoTrades = [
        Row(symbol: "NVDA", time: "2026-12-01, 10:15:00", quantity: "10", price: "180.5", commission: "-0.35"),
        Row(symbol: "NVDA", time: "2026-12-02, 11:00:00", quantity: "-10", price: "182", commission: "-0.35", profit: "14.3", code: "C")
    ]

    private static func file(_ text: Data, _ name: String = "statement.csv") throws -> URL {
        let folder = TemporaryPlaces.place("keel-history")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try text.write(to: file)
        return file
    }

    private static func statement(_ rows: [Row], account: String = "DU0000000") throws -> URL {
        try file(StatementWriter(account: account, period: "December 1, 2026 - December 3, 2026", generated: "2026-12-04, 06:00:00 EST", rows: rows).data)
    }

    private static func page(_ user: AppUser) throws -> HistoryView {
        try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
    }

    /// The trades of the page: the 99 invented ones or those of a statement, and the three fills of today.
    private static func count(_ user: AppUser) -> Int { ((try? page(user))?.table.count) ?? -1 }

    /// A place in the head of a list.
    private static func head(_ head: HistoryHeadView, _ column: String) throws -> Spot {
        let rect = try #require(head.rect(ofColumn: column))
        return Spot.view(head).part(rect.midX / head.bounds.width, 0.5)
    }

    /// A place in the curve above a day.
    private static func place(_ user: AppUser, _ month: Int, _ day: Int) throws -> Spot {
        let page = try page(user), range = try #require(page.model).place(of: TradeDate(year: 2026, month: month, day: day))
        return Spot.view(page.curve).part((range.lowerBound + range.upperBound) / 2, 0.5)
    }

    private func opensImport(_ user: AppUser) async throws -> ImportStatementSheet {
        try await user.click("History")
        try await user.click(.named("Import Statement…", in: HistoryView.self))
        #expect(await user.nowSees(.kind(ImportStatementSheet.self)))
        return try #require(user.sight.views(of: ImportStatementSheet.self).first as? ImportStatementSheet)
    }

    // MARK: - The List

    @Test("Click, arrow keys, Space and Escape: the preview shows each trade that the keys reach")
    func listAndPreview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            #expect(await user.nowSees(.row("AMD", in: HistoryTableView.self)))
            try await user.click(.row("AMD", number: 2, in: HistoryTableView.self).part(0.3, 0.5))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            #expect(await user.nowSees("Sold 100 @ 131.20"))
            await user.press(.down)
            #expect(await user.nowSees("Bought 100 @ 571.30"))
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
            #expect(user.keyboardOwner.responder is HistoryTableView)
        }
    }

    @Test("Replay This Moment in the menu of a trade: the replay stands at it, Portfolio says one sentence, and History stays as it was")
    func replayFromTheMenu() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            // The first one is of today.
            let row = Spot.row("AMD", number: 2, in: HistoryTableView.self)
            try await user.click(row.part(0.3, 0.5))
            let before = try #require(Self.page(user).model)
            let selection = try #require(user.store.selection)
            #expect(await user.waits { user.store.replayRefusal(of: selection) == nil })
            try await user.rightClick(row)
            try await user.click(.row("Replay This Moment"))
            #expect(await user.waits { user.store.replayEngine.isReplaying && user.store.navigation.page == .trade })
            #expect(await user.nowSees("Back to Today"))
            try await user.click("Portfolio")
            #expect(await user.waits { !user.store.isPortfolioKnown })
            try await user.click("History")
            // It always shows all fills, those of today too, and the shares held now (REH-P22).
            #expect(await user.waits { (try? Self.page(user))?.model?.rowCount == before.rowCount })
            #expect(try Self.page(user).tiles.tiles.last?.value == before.tiles.last?.value && before.tiles.last?.value != KeelFormat.emDash)
        }
    }

    @Test("The search field shows one symbol; Escape shows all of them again")
    func search() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            try await user.click(.kind(NSTextField.self, in: HistoryView.self))
            await user.type("tsla")
            #expect(await user.nowMisses(.row("AMD", in: HistoryTableView.self)))
            #expect(user.sees(.row("TSLA", in: HistoryTableView.self)))
            await user.press(.escape)
            #expect(await user.nowSees(.row("AMD", in: HistoryTableView.self)))
        }
    }

    @Test("The right-click menu of a trade: only its symbol, and all of them again")
    func menu() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            try await user.rightClick(.row("AMD", in: HistoryTableView.self))
            #expect(await user.nowSees(.row("Replay This Moment")))
            try await user.click(.row("Show Only AMD"))
            #expect(await user.nowMisses(.row("SPY", in: HistoryTableView.self)))
            try await user.rightClick(.row("AMD", in: HistoryTableView.self))
            try await user.click(.row("Show All Symbols"))
            #expect(await user.nowSees(.row("SPY", in: HistoryTableView.self)))
        }
    }

    // MARK: - The Page

    @Test("Command-4, the side bar and the View menu open the page; List and Gallery say there why they are dimmed")
    func opensThePage() async throws {
        try await AppUser.opensKeel { user in
            await user.press("4", .command)
            #expect(await user.nowSees(.kind(HistoryView.self)))
            try await user.click("Portfolio")
            #expect(await user.nowMisses(.kind(HistoryView.self)))
            #expect(user.sees(.named("Cancelled 2")) && !user.sees("History 99"))
            try await user.click("History")
            #expect(await user.nowSees(.kind(HistoryView.self)))
            try await user.click("Trade")
            try await user.chooses("View", "History")
            #expect(await user.nowSees(.kind(HistoryView.self)))
            for command in [CommandId.asList, .asGallery] {
                let item = CommandRouter.find(command, in: user.store.menus())
                #expect(item?.isEnabled == false && item?.disabledReason == "History has no gallery.", "\(command)")
            }
        }
    }

    @Test("A click on a stock shows it on the right, All shows all of them, a double click opens it on Trade")
    func stocks() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            try await user.click(.row("AMD", in: HistoryStocksTableView.self))
            #expect(await user.nowMisses(.row("SPY", in: HistoryTableView.self)))
            let page = try Self.page(user), model = try #require(page.model)
            let stock = try #require(model.stocks.first { $0.symbol == "AMD" })
            #expect(page.tiles.tiles[0].value == stock.realized && "\(page.table.count)" == stock.trades)
            // The arrow keys go through the stocks.
            await user.press(.up)
            #expect(await user.waits { user.store.tradeHistory.page.stock != "AMD" })
            try await user.click(.row("All 23", in: HistoryStocksTableView.self))
            #expect(await user.waits { Self.count(user) == 102 })
            try await user.doubleClick(.row("AMD", in: HistoryStocksTableView.self))
            #expect(await user.waits { user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "AMD" })
        }
    }

    @Test("A click on a head sorts, another one turns it round")
    func sorting() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            let page = try Self.page(user)
            @MainActor func names() -> [String] { page.model?.stocks.dropFirst().map(\.name) ?? [] }
            let byResult = names()
            try await user.click(try Self.head(page.stockHead, "symbol"))
            #expect(await user.waits { names() == byResult.sorted() })
            try await user.click(try Self.head(page.stockHead, "symbol"))
            #expect(await user.waits { names() == byResult.sorted().reversed() })
            try await user.click(try Self.head(page.tradeHead, "date"))
            #expect(await user.waits { page.model?.row(0).time.hasPrefix("Dec 4") == false })
            #expect(user.store.tradeHistory.page.tradeOrder.isAscending)
        }
    }

    @Test("The menu with the periods: Today, a year, and Choose Dates\u{2026} with its two dates")
    func periods() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            let page = try Self.page(user)
            try await user.click(.view(page.periodButton))
            #expect(await user.nowSees(.row("Last 3 Months")))
            try await user.click(.row("Today"))
            #expect(await user.waits { Self.count(user) == 3 })
            try await user.click(.view(page.periodButton))
            try await user.click(.row("2026"))
            #expect(await user.waits { Self.count(user) == 102 && page.periodButton.isHidden == false })
            #expect(page.firstDay.isHidden)
            try await user.click(.view(page.periodButton))
            try await user.click(.row("Choose Dates\u{2026}"))
            #expect(await user.waits { !page.firstDay.isHidden && !page.lastDay.isHidden })
            page.firstDay.dateValue = TradeDate(year: 2026, month: 12, day: 4).easternDate(minuteOfDay: 720)
            _ = page.firstDay.sendAction(page.firstDay.action, to: page.firstDay.target)
            #expect(await user.waits { Self.count(user) == 3 })
        }
    }

    @Test("Dragging over the curve marks days, and the figures follow; the cross and a click take the mark away; the pointer says the day")
    func markByMouse() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            let page = try Self.page(user), whole = page.tiles.tiles
            try await user.hover(over: try Self.place(user, 10, 14))
            #expect(page.curve.pointer != nil)
            #expect((page.curve.accessibilityValue() as? String)?.hasPrefix("Oct 14:") == true, "\(page.curve.accessibilityValue() ?? "")")
            try await user.drag(try Self.place(user, 10, 1), to: try Self.place(user, 10, 30))
            #expect(await user.waits { page.model?.markedText == "Oct 1 \u{2013} Oct 30, 2026" }, "\(page.model?.markedText ?? "")")
            #expect(Self.count(user) < 102 && page.tiles.tiles != whole && page.tiles.tiles[3].value == "\(Self.count(user))")
            try await user.click(.view(page.markChip.button))
            #expect(await user.waits { page.model?.marked == nil && Self.count(user) == 102 })
            try await user.drag(try Self.place(user, 11, 20), to: try Self.place(user, 11, 2))
            #expect(await user.waits { page.model?.markedText == "Nov 2 \u{2013} Nov 20, 2026" }, "\(page.model?.markedText ?? "")")
            try await user.click(try Self.place(user, 9, 1))
            #expect(await user.waits { page.model?.marked == nil && Self.count(user) == 102 })
        }
    }

    @Test("Escape while the button is down brings the mark back that was there, and letting go changes nothing more")
    func escapeWhileDragging() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            let page = try Self.page(user)
            try await user.drag(try Self.place(user, 10, 1), to: try Self.place(user, 10, 30))
            let before = try #require(page.model?.marked)
            try await user.holdMouse(on: try Self.place(user, 6, 1))
            await user.dragPointer(by: CGVector(dx: 80, dy: 0))
            #expect(await user.waits { page.model?.marked.map { $0 != before } == true })
            await user.press(.escape)
            #expect(await user.waits { page.model?.marked == before })
            await user.dragPointer(by: CGVector(dx: 40, dy: 0))
            await user.letGo()
            #expect(page.model?.marked == before)
        }
    }

    @Test("Two digits of a month typed into the last date: the first digit is no reason to change the first date")
    func typedDates() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            let page = try Self.page(user)
            try await user.click(.view(page.periodButton))
            try await user.click(.row("Choose Dates\u{2026}"))
            #expect(await user.waits { !page.lastDay.isHidden })
            let first = try #require(page.model?.dates?.first)
            // The month of the date.
            try await user.click(Spot.view(page.lastDay).part(0.1, 0.5))
            await user.type("11")
            #expect(await user.waits { page.model?.days.upperBound == TradeDate(year: 2026, month: 11, day: 4) }, "\(String(describing: page.model?.dates))")
            #expect(page.model?.dates?.first == first && page.model?.days.lowerBound == first)
            #expect(page.firstDay.cell?.accessibilityLabel() == "From" && page.lastDay.cell?.accessibilityLabel() == "To")
        }
    }

    @Test("The curve with the keyboard: Left and Right go by a day with trades, Shift marks, Escape takes the mark away")
    func markByKeyboard() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            let page = try Self.page(user), days = try #require(page.model).tradeDays
            #expect(user.window.makeFirstResponder(page.curve))
            await user.press(.left)
            #expect(await user.waits { page.curve.pointer.flatMap { page.model?.day(at: $0) } == days.last })
            await user.press(.left)
            #expect(page.curve.pointer.flatMap { page.model?.day(at: $0) } == days[days.count - 2])
            await user.press(.left, .shift)
            await user.press(.left, .shift)
            #expect(await user.waits { page.model?.marked == days[days.count - 4]...days[days.count - 2] })
            await user.press(.right, .shift)
            #expect(await user.waits { page.model?.marked == days[days.count - 3]...days[days.count - 2] })
            #expect(user.keyboardOwner.responder === page.curve)
            // At the end of the days another press changes nothing.
            for _ in 0..<5 { await user.press(.right, .shift) }
            let end = days[days.count - 2]...days[days.count - 1]
            #expect(await user.waits { page.model?.marked == end }, "\(String(describing: page.model?.marked))")
            await user.press(.escape)
            #expect(await user.waits { page.model?.marked == nil && Self.count(user) == 102 })
        }
    }

    @Test("Beside the docked preview, in the smallest window and with the largest text the stocks and the amounts give way, and no figure is cut", arguments: [
        (width: 1440.0, height: 900.0, text: TextSizeChoice.default, language: AppLanguageChoice.english),
        (width: 1440.0, height: 900.0, text: .default, language: .simplifiedChinese), (width: 960.0, height: 600.0, text: .default, language: .english),
        (width: 960.0, height: 600.0, text: .large, language: .english), (width: 960.0, height: 600.0, text: .large, language: .simplifiedChinese)
    ])
    func narrow(_ window: (width: Double, height: Double, text: TextSizeChoice, language: AppLanguageChoice)) async throws {
        try await AppUser.opensKeel(width: window.width, height: window.height, settings: KeelSettings(language: window.language, textSize: window.text)) { user in
            await user.press("4", .command)
            let page = try Self.page(user)
            #expect(await user.waits { page.table.count == 102 })
            @MainActor func check(_ words: String) {
                let columns = page.table.columns
                for row in 0..<page.table.count {
                    for (cell, column) in zip(page.table.cells(row), columns) where column.isNumber || column.id == "date" {
                        let font = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
                        let width = KeelTypography.measureSingleLine(cell.text, font: font).width
                        #expect(width <= column.width - 9, "\(words): \(column.id) \(cell.text)")
                    }
                }
                let last = columns.last.map { $0.x + $0.width } ?? 0
                #expect(last <= page.table.frame.width + 1 && page.importButton.frame.maxX <= page.bounds.width, "\(words)")
                // The last figure ends inside what can be seen: nothing has to be scrolled to the side.
                #expect(last <= page.tradeScroll.contentSize.width + 1, "\(words): \(last) of \(page.tradeScroll.contentSize.width)")
                #expect(page.tradeScroll.frame.height > 40, "\(words): \(page.tradeScroll.frame)")
            }
            check("without the preview")
            if window.width > 1400 { #expect(page.showsStocks && page.table.columns.count == 8) }
            try await user.click(.row("AMD", in: HistoryTableView.self).part(0.2, 0.5))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            check("with the preview")
        }
    }

    @Test("Keel opens again on this page; a restart from Portfolio opens Positions")
    func restart() async throws {
        let folder = TemporaryPlaces.place("keel-history")
        defer { try? FileManager.default.removeItem(at: folder) }
        try await AppUser.opensKeel(settings: KeelSettings(launchPage: .lastPage), folder: folder) { user in
            await user.press("4", .command)
            #expect(await user.nowSees(.kind(HistoryView.self)))
        }
        try await AppUser.opensKeel(folder: folder) { user in
            #expect(await user.nowSees(.kind(HistoryView.self)))
            try await user.click("Portfolio")
        }
        try await AppUser.opensKeel(folder: folder) { user in
            #expect(user.store.navigation.page == .portfolio && user.store.portfolioState.activeTab == .positions)
        }
    }

    // MARK: - Import

    @Test("Import Statement…, Choose File…: the window closes, a line says what came, History has it instead of the invented trades")
    func importByChoosing() async throws {
        try await AppUser.opensKeel { user in
            let sheet = try await opensImport(user)
            let file = try Self.statement(Self.twoTrades)
            sheet.chooseFile = { _ in file }
            try await user.click("Choose File…")
            #expect(await user.nowMisses(.kind(ImportStatementSheet.self)))
            #expect(await user.waits { Self.count(user) == 5 })
            #expect(!user.notes("2 new trades").isEmpty, "\(user.store.toldNotices.map(\.spoken))")
            #expect(await user.nowSees(.row("NVDA", in: HistoryTableView.self)))
            #expect(user.store.tradeHistory.content.trades.count == 2)
            // The keyboard is back on the page, and the arrow keys go through the trades (chinese-27).
            #expect(await user.waits { user.keyboardOwner.responder is HistoryTableView }, "\(String(describing: user.keyboardOwner.responder))")
        }
    }

    @Test("A wrong file is named in the window, the step that helps is marked, and Escape closes the window")
    func wrongFile() async throws {
        try await AppUser.opensKeel { user in
            let sheet = try await opensImport(user)
            let file = try Self.file(Data("Statement,Header,Field Name,Field Value\nTransaction History,Header,Date,Account\n".utf8))
            sheet.chooseFile = { _ in file }
            try await user.click("Choose File…")
            #expect(await user.waits { user.store.tradeHistory.problem != nil })
            #expect(user.sees(.kind(ImportStatementSheet.self)))
            #expect(user.store.tradeHistory.importViewModel(localizer: user.store.localizer).markedStep == 2)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ImportStatementSheet.self)))
            #expect(Self.count(user) == 102)
        }
    }

    @Test("A file dropped on the list is imported; two files at once and a folder are not taken")
    func dropOnTheList() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            let view = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            let file = try Self.statement(Self.twoTrades), other = try Self.statement([])
            #expect(view.draggingEntered(FileDrag([file, other])) == [])
            #expect(view.draggingEntered(FileDrag([file.deletingLastPathComponent()])) == [])
            let drag = FileDrag([file])
            #expect(view.draggingEntered(drag) == .copy)
            #expect(view.performDragOperation(drag))
            #expect(await user.waits { Self.count(user) == 5 })
        }
    }

    @Test("The statement of another account goes into that account, and the line above the list says so")
    func otherAccount() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            let view = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            let own = FileDrag([try Self.statement(Self.twoTrades)])
            _ = view.draggingEntered(own)
            #expect(view.performDragOperation(own))
            #expect(await user.waits { Self.count(user) == 5 })
            let other = FileDrag([try Self.statement(Self.twoTrades, account: "U0001234")])
            _ = view.draggingEntered(other)
            #expect(view.performDragOperation(other))
            #expect(await user.waits { view.accountLine?.contains("LIVE U\u{2022}\u{2022}\u{2022}1234") == true && Self.count(user) == 2 })
            #expect(!user.describesWindow().contains("U0001234"))
        }
    }

    @Test("A statement of another account: the page shows it with a line, a trade has its preview, and the menu beside the period leads back")
    func statementOfAnotherAccount() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            let other = AccountNumber("U0000000"), login = try #require(user.store.shownAccount)
            try await user.click("History")
            let page = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            #expect(page.accountButton.isHidden && page.accountLine == nil)
            let own = Self.count(user)
            let file = try Self.statement(Self.twoTrades, account: other.text)
            #expect(await user.store.tradeHistory.importStatement(try Data(contentsOf: file)))
            user.store.tradeHistory.closeNote()
            #expect(await user.waits { Self.count(user) == 2 }, "nothing of today: the fills are those of the account of the login")
            #expect(page.accountLine == "Trades of LIVE \(other.masked). IB Gateway is signed in to PAPER \(login.masked).")
            await user.settle()
            #expect(page.accountLineRect.height > 0 && !page.accountButton.isHidden && user.store.shownAccount == login)
            #expect(user.describesWindow().contains("Trades of LIVE \(other.masked). IB Gateway is signed in to PAPER \(login.masked)."), "VoiceOver")
            try await user.click(.row("NVDA", in: HistoryTableView.self).part(0.3, 0.5))
            await user.press(.space)
            #expect(await user.nowSees("Sold 10 @ 182.00"))
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })

            // With the mouse back, with the keys there again.
            try await user.click(.view(page.accountButton))
            try await user.click(.named("PAPER \(login.masked)", in: KeelMenuView.self))
            #expect(await user.waits { Self.count(user) == own && page.accountLine == nil })
            #expect(!page.accountButton.isHidden)
            #expect(page.accountButton.accessibilityLabel() == "Account: PAPER \(login.masked)")
            try await user.click(.view(page.accountButton))
            await user.press(.down)
            await user.press(.down)
            await user.press(.return)
            #expect(await user.waits { Self.count(user) == 2 })

            // The login goes to it: its line goes, and the choice with it.
            await user.store.gatewaySignsIn(to: [other])
            await user.settle()
            #expect(page.accountLine == nil && user.store.tradeHistory.shown.account == other)
        }
    }

    @Test("In a narrow window the menu of the accounts and the buttons of the bar all have their place", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func otherAccountInANarrowWindow(_ language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        (settings.language, settings.textSize) = (language, .large)
        try await AppUser.opensKeel(width: 1024, height: 700, settings: settings, likeGateway: true) { user in
            await user.store.navigate(to: .history)
            let file = try Self.statement(Self.twoTrades, account: "U0000000")
            #expect(await user.store.tradeHistory.importStatement(try Data(contentsOf: file)))
            await user.settle()
            let page = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            let parts = [page.search, page.periodButton, page.accountButton, page.cardButton, page.importButton].filter { !$0.isHidden }
            #expect(parts.count == 5)
            for (index, part) in parts.enumerated() {
                #expect(page.bounds.contains(part.frame) && part.frame.width >= part.intrinsicContentSize.width - 1 || part === page.search, "\(part)")
                for other in parts[(index + 1)...] { #expect(!part.frame.intersects(other.frame), "\(part.frame) \(other.frame)") }
            }
            #expect(page.accountLineRect.maxX <= page.bounds.width && page.accountLineRect.minY >= parts.map(\.frame.maxY).max() ?? 0)
        }
    }

    @Test("Remove in the list of statements takes the trades away, Undo brings them back")
    func removeAndUndo() async throws {
        try await AppUser.opensKeel { user in
            let sheet = try await opensImport(user)
            let file = try Self.statement(Self.twoTrades)
            sheet.chooseFile = { _ in file }
            try await user.click("Choose File…")
            #expect(await user.waits { Self.count(user) == 5 })
            let view = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            try await user.click(.view(view.statementsButton))
            #expect(await user.nowSees("Imported Statements"))
            try await user.click(.kind(KeelButton.self, in: HistoryStatementsPopover.self))
            #expect(await user.waits { Self.count(user) == 3 }, "the fills of today stay")
            await user.press("z", .command)
            #expect(await user.waits { Self.count(user) == 5 })
        }
    }

    // MARK: - A Past Day

    @Test("While an earlier day plays, Positions, Orders, Filled and Cancelled are one sentence and have no preview; History stays", arguments: [
        "Positions", "Orders", "Filled", "Cancelled"
    ])
    func pastDay(tab: String) async throws {
        try await AppUser.opensKeel { user in
            #expect(user.store.enterReplay(dayOffset: -1, relativeMinuteET: 800))
            #expect(await user.nowSees("Back to Today"))
            try await user.click(.named(tab, in: PortfolioMessageView.self))
            #expect(await user.nowSees("IB keeps no portfolio of past days"))
            #expect(!user.sees(.kind(AccountSummaryView.self)))
            await user.press(.space)
            #expect(!user.store.overlays.isPeekOpen)
            try await user.click("History")
            #expect(await user.nowSees(.row("AMD", in: HistoryTableView.self)))
            try await user.click("Portfolio")
            try await user.click("Back to Today")
            #expect(await user.nowSees(.kind(AccountSummaryView.self)))
        }
    }
}

/// Files that somebody holds over the window. The pasteboard is one of its own, not the user's.
private final class FileDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard

    @MainActor init(_ files: [URL]) {
        draggingPasteboard = NSPasteboard.withUniqueName()
        super.init()
        draggingPasteboard.writeObjects(files.map { $0 as NSURL })
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() {}
}
