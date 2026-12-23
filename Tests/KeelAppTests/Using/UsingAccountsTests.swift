import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// The accounts at the title, with mouse and keyboard, and what stands on every page after a change (`PLAN.md` A49).
@Suite("Using the app: accounts")
@MainActor
struct UsingAccountsTests {
    private static let paper = CanonicalMarket.accountId
    private static let live = CanonicalMarket.liveAccountId
    private static let paperName = "PAPER \(paper.masked)"
    private static let liveName = "LIVE \(live.masked)"

    // MARK: - The Popover

    @Test("A click at the title opens the accounts; Escape and a click beside them close it; the arrow keys and Return go to the other one, after a question")
    func popover() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.kind(AccountTitleButton.self))
            #expect(await user.nowSees(.kind(AccountPopover.self)))
            #expect(user.rows.map(\.choice.number) == [Self.paper, Self.live])
            let places = await user.broker.accounts().map { "IB Gateway on this Mac, port \($0.port)" }
            #expect(places.count == 2 && user.rows.map { $0.accessibilityHelp() } == places)
            #expect(user.window.firstResponder === user.rows.first, "The keys are at the account on show.")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(AccountPopover.self)))

            try await user.click(.kind(AccountTitleButton.self))
            try await user.click(.at(700, 300))
            #expect(await user.nowMisses(.kind(AccountPopover.self)))

            // The account on show: nothing changes, the popover closes.
            try await user.click(.kind(AccountTitleButton.self))
            await user.press(.return)
            #expect(await user.nowMisses(.kind(AccountPopover.self)))
            #expect(user.store.overlays.confirmationAlert == nil)

            try await user.click(.kind(AccountTitleButton.self))
            await user.press(.down)
            #expect(user.window.firstResponder === user.rows.last)
            await user.press(.return)
            #expect(await user.nowSees("Switch to the Live Account?"))
            // A second Return, too quick, does not go to LIVE.
            await user.press(.return)
            #expect(user.store.shownAccount == Self.paper && user.sees("Switch to the Live Account?"))
            await user.press(.escape)
            #expect(await user.nowMisses("Switch to the Live Account?"))
            #expect(user.store.shownAccount == Self.paper)

            try await user.goesToLive()
            #expect(user.words.contains(Self.live.masked))
        }
    }

    @Test("Tab reaches the account at the title, Space opens it, and VoiceOver reads and presses it and its rows")
    func keyboardAndVoiceOver() async throws {
        try await AppUser.opensKeel { user in
            let button = user.controller.toolbarController.toolbarView.accountButton
            #expect(button.isAccessibilityElement() && button.accessibilityRole() == .popUpButton)
            #expect(button.accessibilityLabel()?.contains(Self.paper.masked) == true && button.accessibilityLabel()?.contains("PAPER") == true)
            #expect(button.toolTip?.isEmpty == false)
            for _ in 0..<60 where user.window.firstResponder !== button { await user.press(.tab) }
            #expect(user.window.firstResponder === button)
            await user.press(.space)
            #expect(await user.nowSees(.kind(AccountPopover.self)))
            #expect(user.rows.map { $0.accessibilityLabel() } == [Self.paperName, Self.liveName])
            #expect(user.rows.map { $0.accessibilityValue() as? Int } == [1, 0])
            #expect(user.rows[1].accessibilityPerformPress())
            #expect(await user.nowSees("Switch to the Live Account?"))
        }
    }

    @Test("The menu Keel › Account has the same accounts and does the same")
    func menu() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Keel", "Account", Self.liveName)
            #expect(await user.nowSees("Switch to the Live Account?"))
            try await user.click("Switch to LIVE")
            #expect(await user.waits { user.store.shownAccount == Self.live })
            await user.settle()
            let menu = try #require(user.menuController.mainMenu.items.first?.submenu)
            menu.update()
            let accounts = try #require(menu.items.first { $0.title == "Account" }?.submenu)
            accounts.update()
            #expect(accounts.items.map(\.title) == [Self.paperName, Self.liveName])
            #expect(accounts.items.map(\.state) == [.off, .on])
            try await user.chooses("Keel", "Account", Self.paperName)
            #expect(await user.waits { user.store.shownAccount == Self.paper })
        }
    }

    // MARK: - Every Place

    @Test("After the change nothing of the first account stands on any page, tab, popover, menu, preview or chart; back it is all there")
    func everyPlace() async throws {
        try await AppUser.opensKeel { user in
            // A set of one symbol: its tile is a chart with the lines of the position and the orders.
            let list = try await user.store.watchlistStore.createList(name: "One", symbols: ["NVDA"])
            await user.store.refreshT16UndoAndWatchlists()
            user.store.selectChartsGridSet(id: list.id)
            let held = try #require(user.store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
            let ofPosition = AlertSubject.stockPosition(held)
            _ = try await user.store.saveAlert(
                subject: ofPosition, condition: AlertCondition(kind: .positionPnLAbove, parameters: [.value: .number(90_000)]),
                repeatRule: .everyTime, hours: .preMarketToAfterHours, note: "of the position", context: AlertSubjectContext(subject: ofPosition)
            )
            let ofSymbol = AlertSubject.symbol(held.contract)
            _ = try await user.store.saveAlert(
                subject: ofSymbol, condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(987)]),
                repeatRule: .everyTime, hours: .preMarketToAfterHours, note: "of the symbol", context: AlertSubjectContext(subject: ofSymbol)
            )
            let before = try await user.reads()
            let netLiquidation = "netLiquidation: \(try #require(user.store.liveAccount?.netLiquidation))"
            #expect(before[0].contains(netLiquidation), "\(netLiquidation)")
            // What only the first account has: its numbers, its symbols, the texts of its notices and alerts.
            let entries: [StoredNotificationEntry] = user.store.notificationEntries
            let ownNotices: [String] = entries.filter { $0.owner?.account == Self.paper }.map { $0.item.title }
            #expect(ownNotices.count > 3)

            // The change comes while the preview shows a position.
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            try await user.goesToLive()
            let after = try await user.reads()
            #expect(!user.store.overlays.isPeekOpen)
            for (place, words) in zip(AppUser.places, after) {
                for text in ["PAPER", Self.paper.masked, Self.paper.text, netLiquidation, "of the position"] {
                    #expect(!words.contains(text), "\(place) shows \(text)")
                }
                for title in ownNotices { #expect(!words.contains(title), "\(place) shows \(title)") }
            }
            for symbol in ["META", "TSLA", "AMD"] { #expect(!after[0].contains(symbol), "Portfolio shows \(symbol)") }
            #expect(after[0].contains("QQQ") && after[0].contains("MSFT"))
            #expect(!before[9].contains("lines: 0") && after[9].contains("lines: 0"), "\(before[9].suffix(9)), \(after[9].suffix(9))")
            #expect(after[1].contains("No ") && after[5].contains("No Trades Imported"))
            #expect(user.store.alertEngineState.rules.contains { $0.note == "of the symbol" })

            try await user.chooses("Keel", "Account", Self.paperName)
            #expect(await user.waits { user.store.shownAccount == Self.paper && !user.store.livePositions.isEmpty })
            await user.settle()
            let back = try await user.reads()
            #expect(back[0].contains(netLiquidation) && back[0].contains("TSLA") && !back[0].contains(Self.live.masked))
            for title in ownNotices { #expect(back.contains { $0.contains(title) } == before.contains { $0.contains(title) }, "\(title)") }
            #expect(user.store.alertEngineState.rules.contains { $0.note == "of the position" })
        }
    }

    @Test("In Chinese the button, the popover, the question, the line and the menu are Chinese, and nothing is cut off", arguments: [TextSizeChoice.default, .large])
    func inChinese(_ size: TextSizeChoice) async throws {
        var settings = KeelSettings()
        (settings.language, settings.textSize) = (.simplifiedChinese, size)
        try await AppUser.opensKeel(settings: settings) { user in
            let words = user.store.localizer
            try await user.click(.kind(AccountTitleButton.self))
            #expect(await user.nowSees(.kind(AccountPopover.self)))
            #expect(user.words.contains(words.string("account.title")) && !user.words.contains("on this Mac"))
            await user.press(.down)
            await user.press(.return)
            #expect(await user.nowSees(Spot(stringLiteral: words.string("account.ask.live.title"))))
            try await user.click(Spot(stringLiteral: words.string("account.ask.cancel")))
            await user.broker.signInToOtherAccount()
            #expect(await user.waits { user.store.shownAccount == Self.live && user.store.accountDesk.note != nil })
            await user.settle()
            #expect(user.words.contains(words.string("account.changed.text")))
            #expect(user.words.contains(words.format("account.changed.title", user.store.fullName(of: Self.live))))
        }
    }

    // MARK: - IB Gateway Signs In to Another

    private enum Open: String, CaseIterable { case orderWindow, review, sheet, popover, replay, lock, whatIf }

    @Test("IB Gateway signs in to the other account while something is open: it closes, one line says so, and nothing of before can be sent", arguments: Open.allCases)
    private func gatewayChanges(_ open: Open) async throws {
        try await AppUser.opensKeel { user in
            switch open {
            case .orderWindow, .review:
                await user.press("b")
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                if open == .review {
                    try await user.click(user.button("Review…"))
                    #expect(await user.nowSees(.kind(OrderReviewView.self)))
                }
            case .sheet:
                try await user.click("History")
                try await user.click(.named("Import Statement…", in: HistoryView.self))
                #expect(await user.nowSees(.kind(ImportStatementSheet.self)))
            case .popover: try await user.click(.named("Notifications", in: nil))
            case .replay: #expect(user.store.enterReplay(dayOffset: 0, relativeMinuteET: nil))
            case .lock: #expect(await user.store.lockWorkspace())
            case .whatIf: user.store.setT16WhatIfOpenFlag(true)
            }
            await user.settle()
            let session = user.store.openedReview()
            let sent = await user.broker.openOrders(of: Self.paper).count

            await user.broker.signInToOtherAccount()
            #expect(await user.waits { user.store.shownAccount == Self.live && !user.store.livePositions.isEmpty })
            await user.settle()
            #expect(user.store.overlays.sheet == nil && user.store.overlays.popover == nil && user.store.openedReview() == nil)
            #expect(user.store.activeOrderDraft == nil && !user.store.replayEngine.isReplaying && !user.store.isWhatIfOpen)
            #expect(!user.sees(.kind(OrderFormView.self)) && !user.sees(.kind(OrderReviewView.self)) && !user.sees(.kind(ImportStatementSheet.self)))
            if open == .lock {
                #expect(user.store.isLocked && !user.words.contains(Self.live.masked) && !user.words.contains(Self.paper.masked))
                _ = await user.store.enterLockPINText("123456")
                await user.settle()
            }
            #expect(await user.nowSees(Spot(stringLiteral: "IB Gateway is signed in to \(Self.liveName) now.")) || user.words.contains("signed in to \(Self.liveName)"))
            #expect(user.words.contains("closed, not sent") == [.orderWindow, .review].contains(open))
            // The review that a hand still holds sends nothing.
            if let session {
                await session.confirm()
                await user.settle()
            }
            await user.broker.signInToOtherAccount()
            #expect(await user.waits { user.store.shownAccount == Self.paper })
            #expect(await user.broker.openOrders(of: Self.paper).count == sent)
        }
    }

    @Test("The risk per trade that is being typed in Settings belongs to the account it was typed for, and goes with it")
    func riskBeingTyped() async throws {
        try await AppUser.opensKeel { user in
            let main = user.window
            try await user.chooses("Keel", "Settings…")
            await user.turns(to: try #require(await user.opensWindow("settings")))
            try await user.click("Trading")
            try await user.doubleClick("Risk per trade (USD)")
            await user.type("777")
            await user.broker.signInToOtherAccount()
            #expect(await user.waits { user.store.shownAccount == Self.live })
            await user.settle()
            #expect(!user.words.contains("777"))
            await user.press(.tab)
            await user.settle()
            #expect(user.store.settings.riskPerTradeByAccount.values.allSatisfy { $0 != 777 })

            try await user.doubleClick("Risk per trade (USD)")
            await user.type("321")
            await user.press(.return)
            #expect(await user.waits { user.store.settings.riskPerTradeByAccount[Self.live] == 321 })
            #expect(user.store.settings.riskPerTrade(in: Self.paper) != 321)
            await user.turns(to: main)
        }
    }

    @Test("The command of the Simulate menu does it too, and Dismiss takes the line away")
    func simulateMenu() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Simulate", "IB Gateway Signs In to the Other Account")
            #expect(await user.waits { user.store.shownAccount == Self.live })
            await user.settle()
            #expect(user.words.contains("signed in to \(Self.liveName) now."))
            try await user.click(.named("Dismiss", in: KeelBannerView.self))
            #expect(await user.nowMisses(.kind(KeelBannerView.self)))
        }
    }

    @Test("A docked and a floating preview close, and an order of the next account goes to the next account")
    func previewsAndTheNextOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            user.store.floatPeek(to: PeekPanelPoint(x: 400, y: 200))
            await user.settle()
            #expect(user.store.overlays.isPeekFloating)
            try await user.goesToLive()
            #expect(!user.store.overlays.isPeekOpen && !user.sees(.kind(PeekCardSurfaceView.self)))

            try await user.click(.row("MSFT", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.orderWindowSays("LIVE") && !user.orderWindowSays("PAPER"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.store.openedReview()?.review.accountNumber == Self.live)
            #expect(user.orderWindowSays(Self.live.masked) && !user.orderWindowSays(Self.paper.masked) && !user.orderWindowSays(Self.live.text))
        }
    }

    // MARK: - An Imported Statement

    @Test("The line after the import of another account has a button that goes to its History; the rest of that account says it is not connected")
    func importedStatement() async throws {
        try await AppUser.opensKeel { user in
            let other: AccountNumber = "U0000042"
            let text = StatementWriter(
                account: other.text, rows: [.init(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "10", price: "180.5")]
            )
            try await user.click("History")
            #expect(await user.store.tradeHistory.importStatement(text.data))
            await user.settle()
            #expect(user.store.navigation.page == .history, "The page stays where it is.")
            try await user.click(.named("Show That Account", in: HistoryView.self))
            #expect(await user.nowSees("Switch to the Live Account?"))
            try await user.click("Switch to LIVE")
            #expect(await user.waits { user.store.shownAccount == other })
            #expect(await user.waits { (user.sight.views(of: HistoryView.self).first as? HistoryView)?.table.count == 1 })
            #expect(user.sees(.row("NVDA", in: HistoryTableView.self)))
            #expect(user.words.contains("No IB Gateway") || user.words.contains("not connected"), "\(user.describesWindow("onnect"))")
            try await user.click(.kind(AccountTitleButton.self))
            #expect(user.rows.map(\.choice.number) == [Self.paper, other, Self.live])
            #expect(user.rows[1].accessibilityHelp() == "Imported statements only")
            try await user.click(.view(user.rows[0]))
            #expect(await user.waits { user.store.shownAccount == Self.paper && !user.store.livePositions.isEmpty })
            #expect(await user.nowMisses(.kind(KeelBannerView.self)))
        }
    }
}

extension AppUser {
    fileprivate var rows: [AccountRowView] { controller.accountPopover?.rows ?? [] }

    /// Everything that is in sight or read by VoiceOver in the main window.
    fileprivate var words: String { sight.things().map(\.description).joined(separator: "\n") }

    /// What VoiceOver reads of the order window or the review as a whole.
    fileprivate func orderWindowSays(_ part: String) -> Bool {
        sight.views(of: NSView.self).contains { view in
            String(describing: Swift.type(of: view)).contains("OrderWindow") && (view.accessibilityValue() as? String)?.contains(part) == true
        }
    }

    fileprivate func goesToLive() async throws {
        try await click(.kind(AccountTitleButton.self))
        #expect(await nowSees(.kind(AccountPopover.self)))
        try await click(.view(rows[rows.count - 1]))
        try await click("Switch to LIVE")
        #expect(await waits { self.store.shownAccount == CanonicalMarket.liveAccountId && !self.store.livePositions.isEmpty })
        await settle()
    }

    fileprivate static let places = [
        "Positions", "Orders", "Filled", "Cancelled", "Positions as tiles", "History", "Trade", "Trade as tiles", "Option Chain", "Charts",
        "the bell", "Notifications", "the menus"
    ]

    /// The words of every place, in the order of `places`.
    fileprivate func reads() async throws -> [String] {
        var found: [String] = []
        store.closeQuickLook()
        try await chooses("View", "Portfolio")
        for tab in [PortfolioTabId.positions, .orders, .filled, .cancelled] {
            store.selectPortfolioTab(tab)
            await settle()
            // The strip of the figures is drawn, and `words` does not know it.
            let figures = sight.views(of: AccountSummaryView.self).compactMap { $0 as? AccountSummaryView }.map { "\($0.viewModel)" }
            found.append(words + "\n" + figures.joined())
        }
        store.selectPortfolioTab(.positions)
        store.setDisplayMode(.gallery, for: .portfolio)
        await settle()
        found.append(words)
        store.setDisplayMode(.list, for: .portfolio)
        await store.navigate(to: .history)
        await settle()
        found.append(words)
        try await chooses("View", "Trade")
        await settle()
        found.append(words)
        store.setDisplayMode(.gallery, for: .trade)
        await settle()
        found.append(words)
        store.setDisplayMode(.list, for: .trade)
        #expect(await store.dispatchCommand(.chain))
        await settle()
        found.append(words)
        try await chooses("View", "Charts")
        _ = await waits { self.controller.chartsPageViewController.gridView.tileViews.count == 1 }
        await settle()
        let lines = controller.chartsPageViewController.gridView.tileViews.first?.content.context.lines ?? []
        found.append(words + "\nlines: \(lines.count { $0.kind == .averageCost || $0.kind == .order })")
        store.togglePopover("notifications.bell")
        await settle()
        found.append(words)
        store.closePopover()
        try await chooses("View", "Notifications")
        await settle()
        found.append(words)
        // The menus name both accounts in one place, and nowhere else.
        let menus = store.menus().flatMap { CommandRouter.flatCommands(in: [$0]) }.filter { $0.item.account == nil }.map(\.item.title)
        found.append(menus.joined(separator: "\n"))
        try await chooses("View", "Portfolio")
        store.selectPortfolioTab(.positions)
        await settle()
        return found
    }
}
