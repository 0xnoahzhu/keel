import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Which account IB Gateway is signed in to, with mouse and keyboard, and what stands on every page after a change (`PLAN.md` A62).
@Suite("Using the app: accounts")
@MainActor
struct UsingAccountsTests {
    private static let paper = CanonicalMarket.accountId
    private static let live = CanonicalMarket.liveAccountId
    private static let third: AccountNumber = "U0000042"
    private static let paperName = "PAPER \(paper.masked)"
    private static let liveName = "LIVE \(live.masked)"

    // MARK: - One Account

    @Test("One account is plain text: a click does nothing, no key gets there, one sentence is its help, and VoiceOver reads it", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func oneAccount(_ language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(settings: settings, likeGateway: true) { user in
            let title = user.title, words = user.store.localizer
            #expect(!title.isButton && title.accessibilityRole() == .staticText)
            #expect(title.accessibilityLabel() == words.format("account.button.label", user.store.fullName(of: Self.paper)))
            #expect(title.toolTip == words.string("account.help.paper"))
            try await user.click(.kind(AccountTitleView.self))
            #expect(!user.sees(.kind(KeelMenuView.self)) && user.store.overlays.popover == nil && !title.accessibilityPerformPress())
            for _ in 0..<40 {
                await user.press(.tab)
                #expect(user.window.firstResponder !== title)
            }
            await user.store.gatewaySignsIn(to: [Self.live])
            await user.settle()
            #expect(title.toolTip == words.string("account.help.live") && title.accessibilityLabel()?.contains("U\u{2022}") == true)
            await user.broker.setConnectionUp(false)
            #expect(await user.waits { title.toolTip == words.string("account.help.notConnected") })
            #expect(title.numberText == Self.live.masked, "The last one stays there, frozen.")
        }
    }

    @Test("Keel's own market has the tag DEMO, no number, no button and one sentence as its help, also at a second start")
    func demo() async throws {
        try await AppUser.opensKeel { user in
            let title = user.title
            #expect(title.numberText.isEmpty && title.tagView.model.text == "DEMO" && !title.isButton)
            #expect(title.toolTip == user.store.localizer.string("account.help.demo") && title.accessibilityLabel() == "Account: DEMO")
            #expect(!user.words.contains(Self.paper.masked) && !user.words.contains("PAPER"))
        }
    }

    @Test("Before any account was named there is neither a number nor a tag, and no gap before the hours")
    func noAccount() async throws {
        try await AppUser.opensKeel(gateway: .refuses(.gatewayProblem(.notPaper)), likeGateway: true) { user in
            #expect(user.title.frame.width == 0 && user.title.tagView.isHidden && !user.title.isAccessibilityElement())
            #expect(!user.words.contains("PAPER") && !user.words.contains("Account:"))
            #expect(user.capsule?.notice?.text == "Paper accounts only", "\(user.capsule?.notice?.spoken ?? "")")
        }
    }

    // MARK: - Several

    @Test("Three accounts: the title is a button with exactly these; mouse, Space, Return and the down arrow open them, the keys stay at the button")
    func severalAccounts() async throws {
        let login = [Self.live, Self.third, AccountNumber("U0000077")]
        try await AppUser.opensKeel(likeGateway: true, login: login) { user in
            let title = user.title
            #expect(title.isButton && title.accessibilityRole() == .popUpButton && title.toolTip == "The 3 live accounts of this login")
            try await user.click(.kind(AccountTitleView.self))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            #expect(user.accountRows.map(\.title) == login.map(\.masked) && user.accountRows.map(\.isChecked) == [true, false, false])
            #expect(!user.accountRows.contains { $0.title == Self.paper.masked })
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))
            try await user.click(.kind(AccountTitleView.self))
            try await user.click(.at(700, 300))
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))

            for _ in 0..<60 where user.window.firstResponder !== title { await user.press(.tab) }
            #expect(user.window.firstResponder === title)
            for key in [Key.space, .return, .down] {
                await user.press(key)
                #expect(await user.nowSees(.kind(KeelMenuView.self)), "\(key)")
                #expect(!user.store.overlays.isPeekOpen)
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(KeelMenuView.self)))
                #expect(user.window.firstResponder === title)
            }
            let positions = user.store.livePositions
            await user.press(.space)
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            try await user.click(.named(Self.third.masked, in: KeelMenuView.self))
            #expect(await user.waits { user.store.shownAccount == Self.third && !user.store.livePositions.isEmpty })
            await user.settle()
            #expect(user.store.livePositions != positions && title.numberText == Self.third.masked && user.window.firstResponder === title)
            #expect(user.store.connectionBanner == nil)

            // The keys choose too, and it is the row they stand on that counts.
            for (downs, chosen) in [(3, login[2]), (1, login[0]), (2, login[1])] {
                await user.press(.down)
                #expect(await user.nowSees(.kind(KeelMenuView.self)))
                for _ in 0..<downs { await user.press(.down) }
                await user.press(.return)
                #expect(await user.waits { user.store.shownAccount == chosen && title.numberText == chosen.masked }, "\(chosen)")
                #expect(await user.nowMisses(.kind(KeelMenuView.self)))
                #expect(user.window.firstResponder === title)
            }

            // The next login has one: the arrow goes.
            await user.store.gatewaySignsIn(to: [Self.third])
            await user.settle()
            #expect(!title.isButton && title.numberText == Self.third.masked && user.window.firstResponder !== title)
        }
    }

    // MARK: - Every Place

    @Test("After the change nothing of the first account stands on any page, tab, popover, menu, preview or chart; back it is all there")
    func everyPlace() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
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

            await user.store.gatewaySignsIn(to: [Self.paper])
            #expect(await user.waits { user.store.shownAccount == Self.paper && !user.store.livePositions.isEmpty })
            await user.settle()
            let back = try await user.reads()
            #expect(back[0].contains(netLiquidation) && back[0].contains("TSLA") && !back[0].contains(Self.live.masked))
            for title in ownNotices { #expect(back.contains { $0.contains(title) } == before.contains { $0.contains(title) }, "\(title)") }
            #expect(user.store.alertEngineState.rules.contains { $0.note == "of the position" })
        }
    }

    @Test("In Chinese the menu, the line and the kept order are Chinese, and nothing is cut off")
    func inChinese() async throws {
        var settings = KeelSettings()
        settings.language = .simplifiedChinese
        try await AppUser.opensKeel(settings: settings, likeGateway: true, login: [Self.live, Self.third]) { user in
            let words = user.store.localizer
            #expect(user.title.toolTip == words.format("account.help.several.live", "2"))
            #expect(user.title.frame.width >= user.title.intrinsicContentSize.width - 0.5)
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.typesALimit("170")
            await user.broker.signIn(to: [Self.paper])
            #expect(await user.waits { user.store.shownAccount == Self.paper && user.store.accountDesk.note != nil })
            await user.settle()
            let told = try #require(user.notes(words.format("notice.account.title", Self.paper.masked)).last, "\(user.store.toldNotices.map(\.spoken))")
            #expect(told.text == words.string("notice.account.kept"))
            #expect(user.store.notificationEntries.contains { $0.item.isUnread && $0.item.body.contains(Self.live.masked) })
        }
    }

    // MARK: - IB Gateway Signs In to Another

    private enum Open: String, CaseIterable { case orderWindow, review, sheet, popover, replay, lock, whatIf }

    @Test("IB Gateway signs in to the other account while something is open: it closes, one line says so, and nothing of before can be sent", arguments: Open.allCases)
    private func gatewayChanges(_ open: Open) async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            switch open {
            case .orderWindow, .review:
                await user.press("b")
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                try await user.typesALimit("170")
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

            await user.broker.signIn(to: [Self.live])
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
            #expect(await user.waits { !user.notes("Account is \(Self.live.masked) now").isEmpty }, "\(user.store.toldNotices.map(\.spoken))")
            #expect(user.notes("Your order is kept with the last one").isEmpty != [.orderWindow, .review].contains(open))
            // The review that a hand still holds sends nothing.
            if let session {
                await session.confirm()
                await user.settle()
            }
            await user.broker.signIn(to: [Self.paper])
            #expect(await user.waits { user.store.shownAccount == Self.paper })
            await user.settle()
            #expect(user.notes("Your order is still here").isEmpty != [.orderWindow, .review].contains(open))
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
            await user.broker.signIn(to: [Self.live])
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

    @Test("The other account is told once and goes by itself, and no menu has a command about an account")
    func dismissed() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            await user.store.gatewaySignsIn(to: [Self.live, Self.third])
            await user.settle()
            #expect(await user.waits { user.notes("Account is \(Self.live.masked) now").count == 1 }, "\(user.store.toldNotices.map(\.spoken))")
            #expect(user.store.connectionBanner?.title == "IB Gateway is signed in to \(Self.liveName) and 1 more now.")
            await user.waits(.seconds(20))
            #expect(await user.waits { user.capsule == nil })
            #expect(!user.store.menus().flatMap { CommandRouter.flatCommands(in: [$0]) }.contains { $0.item.title.contains("Account") })
        }
    }

    @Test("A docked and a floating preview close, and an order of the next account goes to the next account")
    func previewsAndTheNextOrder() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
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
}

extension AppUser {
    fileprivate var title: AccountTitleView { controller.toolbarController.toolbarView.accountTitle }

    /// The rows of the menu at the title.
    fileprivate var accountRows: [KeelMenuView.Item] {
        controller.accountMenu.superview == nil ? [] : controller.accountMenu.menuView.rows.compactMap { if case .item(let item) = $0 { item } else { nil } }
    }

    /// Types a limit price into the open order window.
    fileprivate func typesALimit(_ price: String) async throws {
        // In Chinese the button of the order type says the same word as the name of the field.
        let form = try #require(sight.views(of: OrderFormView.self).first as? OrderFormView)
        try await click(.view(try #require(form.priceField)))
        await press("a", .command)
        await type(price)
        await press(.tab)
        await settle()
    }

    /// Everything that is in sight or read by VoiceOver in the main window.
    fileprivate var words: String { sight.things().map(\.description).joined(separator: "\n") }

    /// What VoiceOver reads of the order window or the review as a whole.
    fileprivate func orderWindowSays(_ part: String) -> Bool {
        sight.views(of: NSView.self).contains { view in
            String(describing: Swift.type(of: view)).contains("OrderWindow") && (view.accessibilityValue() as? String)?.contains(part) == true
        }
    }

    fileprivate func goesToLive() async throws {
        await store.gatewaySignsIn(to: [CanonicalMarket.liveAccountId])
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
        let menus = store.menus().flatMap { CommandRouter.flatCommands(in: [$0]) }.map(\.item.title)
        found.append(menus.joined(separator: "\n"))
        try await chooses("View", "Portfolio")
        store.selectPortfolioTab(.positions)
        await settle()
        return found
    }
}
