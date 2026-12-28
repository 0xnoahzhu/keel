import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// File › Make Card…, with mouse and keyboard (`PLAN.md` `A61`).
@Suite("Using the app: result cards", .serialized)
@MainActor
struct UsingTheCardsTests {
    private func sheet(_ user: AppUser) async throws -> MakeCardSheet {
        #expect(await user.nowSees(.kind(MakeCardSheet.self)))
        return try #require(user.sight.views(of: MakeCardSheet.self).first as? MakeCardSheet)
    }

    /// Whether something in this part of the view comes nearer to the colour of the text than a muted line can. Thin letters never reach it whole.
    /// The view has no ground of its own: white or black is taken for it.
    private func isWritten(in color: NSColor, not muted: NSColor, onDark isDark: Bool, in view: NSView, _ part: CGRect) throws -> Bool {
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: part)), ground: CGFloat = isDark ? 0 : 1
        view.cacheDisplay(in: part, to: picture)
        /// How far it stands out from the ground.
        func strength(_ color: NSColor?) -> CGFloat {
            guard let color = color?.usingColorSpace(.sRGB) else { return 0 }
            return abs(color.greenComponent - ground) * color.alphaComponent
        }
        var strongest: CGFloat = 0
        for x in 0..<picture.pixelsWide {
            for y in 0..<picture.pixelsHigh { strongest = max(strongest, strength(picture.colorAt(x: x, y: y))) }
        }
        return strongest > (strength(muted) + strength(color)) / 2
    }

    /// A folder of the test's own, away afterwards. In place of the panel of the system `answers` is asked, with the name that was filled in.
    private func withFolder(answers: @escaping @MainActor (URL, String) -> URL?, _ body: @MainActor (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-cards-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ask = MakeCardSheet.askForPlace
        MakeCardSheet.askForPlace = { _, name in answers(folder, name) }
        defer {
            MakeCardSheet.askForPlace = ask
            try? FileManager.default.removeItem(at: folder)
        }
        try await body(folder)
    }

    @Test("Shift-Command-K makes a card of what is selected, the button beside Day P&L one of today; arrows go through the styles, Return saves, Escape closes", .timeLimit(.minutes(3)))
    func keys() async throws {
        try await withFolder(answers: { $0.appendingPathComponent($1) }) { folder in
            try await AppUser.opensKeel { user in
                // The position that is selected, or the day when nothing is.
                let selected: CardSubject = if case .position(let id) = user.store.selection { .position(id) } else { .today }
                await user.press("k", [.command, .shift])
                #expect(try await sheet(user).body.model?.subject == selected)
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(MakeCardSheet.self)))
                // The small button beside Day P&L.
                let summary = try #require(user.sight.views(of: AccountSummaryView.self).first as? AccountSummaryView)
                #expect(!user.sees(.view(summary.makeCardButton)))
                let tile = try #require(summary.tileFrame(for: .dayPnL))
                try await user.hover(over: .view(summary).part(tile.midX / summary.bounds.width, tile.midY / summary.bounds.height))
                try await user.click(.named("Make a card of today"))
                let sheet = try await sheet(user)
                #expect(sheet.body.model?.subject == .today)
                #expect(sheet.body.model?.style == .chart)
                // The list of styles begins at its top, with the heading of the quiet ones.
                #expect(sheet.body.picker.visibleRect.minY == 0)
                #expect(sheet.body.model?.isLive == true)
                #expect(!sheet.body.footnote.isEmpty)
                await user.press(.right)
                #expect(await user.waits { sheet.body.model?.style.number == 16 })
                await user.press(.down)
                #expect(await user.waits { sheet.body.model?.style.number == 19 })
                await user.press(.left)
                #expect(await user.waits { sheet.body.model?.style.number == 18 })
                #expect(await user.waits { sheet.body.saveButton.isEnabled })
                await user.press(.return)
                #expect(await user.waits { sheet.body.said == "Saved in \u{201C}\(folder.lastPathComponent)\u{201D}." })
                let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
                #expect(files.count == 1 && files.allSatisfy { $0.hasPrefix("Keel ") && $0.hasSuffix(".png") })
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(MakeCardSheet.self)))
                #expect(user.store.settings.cardChoices.style.number == 18)
                #expect(user.store.market.needs(for: .cards).isEmpty)
            }
        }
    }

    @Test("From the menu of a position: the card of that position; the amount switched off is remembered", .timeLimit(.minutes(3)))
    func fromPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.row("Make Card\u{2026}"))
            let sheet = try await sheet(user)
            let position = try #require(user.store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.option == nil })
            #expect(sheet.body.model?.subject == .position(position.id))
            #expect(sheet.body.aboutButton.options.first?.title == "NVDA, not sold yet")
            try await user.click(.view(sheet.body.amountSwitch))
            #expect(await user.waits { !user.store.settings.cardChoices.showsAmount })
            #expect(await user.waits { sheet.body.model?.page.card.amtText.isEmpty == true })
            try await user.click(.view(sheet.body.closeButton))
            #expect(await user.nowMisses(.kind(MakeCardSheet.self)))
        }
    }

    @Test("From the menu of a filled trade: the card of that sale; one that closed nothing says why it has none", .timeLimit(.minutes(3)))
    func fromFilled() async throws {
        try await AppUser.opensKeel { user in
            let reason = "This trade closed nothing, so it has no result yet."
            @MainActor func item(_ fill: OrderExecution) -> ContextMenuItemSpec? {
                user.store.portfolioViewModelImmediate().filledTab.daySections.flatMap(\.rows).first { $0.executionId == fill.id }?.contextMenuItems.last
            }
            try await user.click("Filled 3")
            let sale = try #require(user.store.liveExecutions.first { ($0.realizedPnL ?? 0) != 0 })
            let opening = try #require(user.store.liveExecutions.first { ($0.realizedPnL ?? 0) == 0 })
            #expect(item(opening)?.title == "Make Card\u{2026}" && item(opening)?.disabledReason == reason)
            #expect(item(sale)?.isEnabled == true)
            try await user.rightClick(.row(sale.contract.symbol, in: PortfolioTableView.self))
            try await user.click(.row("Make Card\u{2026}"))
            let sheet = try await sheet(user)
            guard case .trade(let id) = sheet.body.model?.subject else { Issue.record("no card of a trade"); return }
            #expect(id.symbol == sale.contract.symbol)
            #expect(sheet.body.aboutButton.options.first?.title == "\(sale.contract.symbol), sold today")
            await user.press(.escape)
            // In a replay the account of this moment is not on show.
            #expect(user.store.enterReplay(dayOffset: 0, relativeMinuteET: 800))
            await user.settle()
            let summary = try #require(user.sight.views(of: AccountSummaryView.self).first as? AccountSummaryView)
            #expect(summary.makeCardButton.isHidden)
            #expect(item(sale)?.disabledReason == "A replay is on. Back to Today to make a card.")
        }
    }

    @Test("The button on History, and the command there: the card of the sale, the stock, the marked days or the period that is chosen", .timeLimit(.minutes(3)))
    func fromHistory() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History")
            #expect(await user.nowSees(.kind(HistoryView.self)))
            let history = user.store.tradeHistory, page = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            #expect(await user.waits { page.table.count > 0 })
            @MainActor func makes(_ subject: CardSubject, _ words: String) async throws {
                try await user.click(.view(page.cardButton))
                let sheet = try await sheet(user)
                #expect(sheet.body.model?.subject == subject, "\(words)")
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(MakeCardSheet.self)))
            }
            try await makes(.allTime, "Nothing is chosen.")
            let all = try #require(page.model).days
            history.choose(.lastThreeMonths)
            #expect(await user.waits { page.model.map { $0.days != all } == true })
            let days = try #require(page.model).days
            try await makes(.days(history.viewModel(localizer: user.store.localizer).days), "\(days)")
            history.choose(.allTime)
            history.choose(stock: "AMD")
            try await makes(.stock("AMD"), "A stock is picked.")
            // The sale of today is above it. The row itself has no such command: the button stands on the page.
            let sold = try #require(history.content.trades.first { $0.contract.symbol == "AMD" && user.store.cards.hasCard($0.id) })
            #expect(!user.store.historyMenu(for: .trade(sold.id)).contains { $0.title.contains("Card") })
            user.store.setSelection(.trade(sold.id))
            await user.press("k", [.command, .shift])
            #expect(try await sheet(user).body.model?.subject == .trade(sold.id))
        }
    }

    @Test("A style that cannot draw this card is dimmed, says why, and is passed over; the one that was chosen is kept", .timeLimit(.minutes(3)))
    func dimmedStyles() async throws {
        try await AppUser.opensKeel { user in
            #expect(user.store.settings.cardChoices.style == .chart)
            let reason = "The first day is not known, so the days cannot be drawn."
            try await user.rightClick(.row("TSLA Dec 18 340 Put", in: PortfolioTableView.self))
            try await user.click(.row("Make Card\u{2026}"))
            let sheet = try await sheet(user)
            #expect(sheet.body.model?.style.number == 16 && sheet.body.footnote == reason)
            #expect(user.store.settings.cardChoices.style == .chart)
            let white = try #require(sheet.body.picker.cells.first { $0.style.number == 17 })
            try await user.click(.view(white))
            #expect(sheet.body.said == reason && sheet.body.model?.style.number == 16)
            await user.press(.right)
            #expect(await user.waits { sheet.body.model?.style.number == 20 })
            #expect(await user.waits { user.store.settings.cardChoices.style.number == 20 })
            await user.press(.left)
            #expect(await user.waits { sheet.body.model?.style.number == 16 })
        }
    }

    @Test("Behind the lock the card is gone, and afterwards the same one is there again", .timeLimit(.minutes(3)))
    func lock() async throws {
        try await AppUser.opensKeel { user in
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.row("Make Card\u{2026}"))
            let subject = try #require(try await sheet(user).body.model?.subject)
            #expect(subject != .today)
            await user.press("l", .command)
            #expect(user.store.isLocked)
            #expect(await user.nowMisses(.kind(MakeCardSheet.self)))
            #expect(user.store.market.needs(for: .cards).isEmpty)
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            #expect(try await sheet(user).body.model?.subject == subject)
        }
    }

    @Test("A120: Save\u{2026} asks every time where the card goes, with its name filled in; Cancel leaves nothing and says nothing; the line names the folder", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ], [AppearanceThemeChoice.light, .dark])
    func asksWhere(_ language: AppLanguageChoice, _ mode: AppearanceThemeChoice) async throws {
        var asked: [String] = [], isCancelled = true, isGone = false
        try await withFolder(answers: { folder, name in
            asked.append(name)
            return isCancelled ? nil : folder.appendingPathComponent(isGone ? "gone" : "Cards").appendingPathComponent("mine \(asked.count).png")
        }) { folder in
            let cards = folder.appendingPathComponent("Cards")
            try FileManager.default.createDirectory(at: cards, withIntermediateDirectories: true)
            var settings = KeelSettings()
            (settings.language, settings.theme) = (language, mode)
            try await AppUser.opensKeel(settings: settings) { user in
                let words = user.store.localizer
                await user.press("k", [.command, .shift])
                let sheet = try await sheet(user), body = sheet.body
                await user.press(.down)
                #expect(await user.waits { body.saveButton.isEnabled })
                #expect(body.saveButton.title == words.string("cards.save") && body.saveButton.title.hasSuffix("\u{2026}"))
                // Cancelled: nothing is said, nothing is left, and the button works again.
                try await user.click(.view(body.saveButton))
                #expect(await user.waits { asked.count == 1 && body.saveButton.isEnabled })
                #expect(body.said.isEmpty)
                #expect(try FileManager.default.subpathsOfDirectory(atPath: folder.path) == ["Cards"])
                let page = try #require(body.model?.page)
                #expect(asked == [MakeCardSheet.fileName(page) + ".png"])
                // Return asks again.
                isCancelled = false
                await user.press(.return)
                let said = words.slotted("cards.savedIn", ["folder": "Cards"])
                #expect(await user.waits { body.said == said }, "\(body.said)")
                #expect(try FileManager.default.contentsOfDirectory(atPath: cards.path) == ["mine 2.png"])
                #expect(await user.waits { body.saveButton.isEnabled })
                #expect(user.drawnTexts(in: body).contains { $0.text == said })
                #expect(try isWritten(in: body.theme.text, not: body.theme.muted, onDark: mode == .dark, in: body, CGRect(x: MakeCardView.left + 20, y: body.bounds.height - 58, width: 160, height: 48)))
                // A folder that is not there: said by its name, and the button asks again.
                isGone = true
                try await user.click(.view(body.saveButton))
                #expect(await user.waits { body.said == words.slotted("cards.notSavedIn", ["folder": "gone"]) }, "\(body.said)")
                #expect(await user.waits { body.saveButton.isEnabled } && asked.count == 3)
                #expect(try FileManager.default.contentsOfDirectory(atPath: cards.path) == ["mine 2.png"])
            }
        }
    }

    @Test("A197: Copy and Save produce the exact same opaque 960x1360 PNG bytes without an alpha channel and keep the file name", .timeLimit(.minutes(3)))
    func copyAndSaveGiveSameOpaqueBytes() async throws {
        let board = NSPasteboard.withUniqueName()
        let previousBoard = MakeCardSheet.pasteboard
        MakeCardSheet.pasteboard = { board }
        defer {
            MakeCardSheet.pasteboard = previousBoard
            board.releaseGlobally()
        }
        try await withFolder(answers: { $0.appendingPathComponent($1) }) { saveFolder in
            try await AppUser.opensKeel { user in
                // Open Make Card on a settled closed sale so live price ticks do not alter the card between Copy and Save.
                let sale = try #require(user.store.liveExecutions.first { ($0.realizedPnL ?? 0) != 0 })
                user.store.cards.openForFill(sale.id)
                let sheet = try await sheet(user), body = sheet.body
                // Load the square test page for style 15 (Chart) cleanly by switching away first, setting testPages, then switching back.
                await user.store.cards.choose(try #require(CardStyle(16)))
                #expect(await user.waits { body.page.drawn?.style.number == 16 })
                body.page.files.testPages["s15.html"] = Data(CardPageTests.squareTestPageHTML.utf8)
                await user.store.cards.choose(.chart)
                #expect(await user.waits { body.copyButton.isEnabled && body.saveButton.isEnabled && body.page.drawn?.style == .chart })
                let expectedName = MakeCardSheet.fileName(try #require(body.model?.page)) + ".png"

                // 1. Copy to isolated pasteboard.
                try await user.click(.view(body.copyButton))
                #expect(await user.waits { body.said == user.store.localizer.string("cards.copied") })
                let copiedData = try #require(board.data(forType: .png))

                // 2. Save to isolated folder.
                try await user.click(.view(body.saveButton))
                #expect(await user.waits { body.said == "Saved in \u{201C}\(saveFolder.lastPathComponent)\u{201D}." })
                let savedFiles = try FileManager.default.contentsOfDirectory(at: saveFolder, includingPropertiesForKeys: nil)
                let savedURL = try #require(savedFiles.first { $0.pathExtension == "png" })
                #expect(savedURL.lastPathComponent == expectedName)
                let savedData = try Data(contentsOf: savedURL)

                // Exact same bytes across Copy and Save; opaque 960x1360 RGB PNG with no alpha channel.
                #expect(savedData == copiedData, "Save bytes differed from Copy bytes")
                #expect(copiedData.count >= 26 && copiedData[25] == 2, "PNG must be RGB without alpha channel (color type 2)")
                let rep = try #require(NSBitmapImageRep(data: copiedData))
                #expect(!rep.hasAlpha && rep.samplesPerPixel == 3)
                #expect(rep.pixelsWide == 960 && rep.pixelsHigh == 1360)
            }
        }
    }

    @Test("A213: the page of a card changes no list of the window: bars and columns stay as they were, also when AppKit asks for wide bars", .timeLimit(.minutes(3)))
    func cardLeavesTheListsAlone() async throws {
        try await AppUser.opensKeel(width: 960, height: 868) { user in
            user.marketMoves = false
            user.store.selectPortfolioTab(.positions)
            await user.settle()
            let table = user.controller.portfolioPageViewController.tableView
            let lists = user.sight.views(of: KeelScrollView.self).compactMap { $0 as? KeelScrollView }
            #expect(!lists.isEmpty)
            @MainActor func columns() -> [CGFloat] { table.positionsTableView.tableColumns.map(\.width) }
            @MainActor func bars() -> [NSScroller.Style] { lists.map(\.scrollerStyle) }
            @MainActor func rooms() -> [CGFloat] { lists.map(\.contentSize.width) }
            let before = (columns(), bars(), rooms())

            await user.press("k", [.command, .shift])
            let sheet = try await sheet(user)
            #expect(await user.waits { sheet.body.model?.isLive == true })
            try await sheet.standsForItsPicture()
            await user.settle()
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(MakeCardSheet.self)))
            #expect(columns() == before.0)
            #expect(bars() == before.1)
            #expect(rooms() == before.2)

            // What AppKit does then on a Mac with a mouse; the test itself runs on any Mac.
            lists.forEach { $0.scrollerStyle = .legacy }
            user.controller.workspaceRootView.layoutSubtreeIfNeeded()
            await user.settle()
            #expect(columns() == before.0)
            #expect(bars() == before.1)
            #expect(rooms() == before.2)
        }
    }

    @Test("Up and down go one row of the small pictures, and nothing goes past an end")
    func rows() {
        func next(_ number: Int, _ across: Int, _ down: Int) -> Int? {
            CardStyle(number).flatMap { MakeCardView.neighbor(of: $0, across: across, down: down) }?.number
        }
        #expect(next(15, 0, 1) == 18 && next(15, -1, 0) == nil && next(15, 0, -1) == nil)
        #expect(next(24, 1, 0) == 29 && next(30, 1, 0) == 1 && next(28, 1, 0) == nil && next(28, 0, 1) == nil)
        // Twelve quiet ones fill four rows; the last row of all is full too.
        #expect(MakeCardView.rows.allSatisfy { $0.count == 3 } && MakeCardView.rows.count == 10)
        #expect(next(23, 0, 1) == 30 && next(30, 0, 1) == 3 && next(3, 0, -1) == 30)
    }
}
