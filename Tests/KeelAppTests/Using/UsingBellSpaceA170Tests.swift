import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

@Suite("Using the app: A170 Space in the Bell")
@MainActor
struct UsingBellSpaceA170Tests {
    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    private func openBell(_ user: AppUser, language: AppLanguageChoice = .english) async throws {
        let prefix = language == .english ? "Notifications, " : "\u{901A}\u{77E5}\u{FF0C}" // Notifications,
        try await user.click(.named(prefix))
        #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
    }

    private func switchBellTab(_ user: AppUser, to tab: NotificationPopoverTab, language: AppLanguageChoice = .english) async throws {
        _ = language
        let tabs = user.controller.bellPopoverController.bodyView.tabs
        try await user.click(.view(tabs).part(tab == .notifications ? 0.25 : 0.75, 0.5))
        await user.settle()
        #expect(user.controller.alertsCoordinator.notifications.tab == tab)
    }

    private func assertKeyboardInMainWindow(_ user: AppUser) {
        let popover = user.controller.bellPopoverController.bodyView
        #expect(!user.keyboardOwner.isIn(BellPopoverBodyView.self))
        let fr = user.window.firstResponder
        let isMainWindow = (fr === user.window) || ((fr as? NSView)?.window === user.window && (fr as? NSView)?.isDescendant(of: popover) != true)
        #expect(isMainWindow, "Expected main window to have keyboard, got \(String(describing: fr))")
    }

    // MARK: - 1. Baseline & Afterwards (Escape, Space, Round Close, Choosing Elsewhere)

    @Test("A170-1: Open bell with pointer, click alert, Space closes bell and opens preview; Escape returns keyboard to main window; Space reopens preview")
    func openBellClickAlertSpaceEscapeSpace() async throws {
        try await AppUser.opensKeel { user in
            // Click a row first so main window table has focus, then open the bell with the pointer
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            try await openBell(user)

            try await switchBellTab(user, to: .alerts)
            let popover = user.controller.bellPopoverController.bodyView
            let alertRow = try #require(popover.alertsTab.alertRows.first { $0.row?.sentence.contains("AAPL") == true })
            let expectedRuleId = try #require(alertRow.row?.id)

            // Click the alert row with the pointer
            try await user.click(.view(alertRow))
            #expect(await user.waits { user.store.selection == .alert(id: expectedRuleId) })

            // Space closes bell and opens preview of this alert in one step
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.store.overlays.popover == nil)
            #expect(user.store.overlays.isPeekOpen)
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            #expect(user.controller.peekContainerController.viewModel.titleBar.kindLabel == "Alert")
            #expect(user.controller.peekContainerController.viewModel.titleBar.title.contains("AAPL"))

            // Escape closes preview, bell does not come back, main window has keyboard
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            #expect(!user.sees(.kind(BellPopoverBodyView.self)))
            #expect(user.store.overlays.popover == nil)
            #expect(!user.store.overlays.isPeekOpen)
            assertKeyboardInMainWindow(user)

            // Space opens the same alert preview again
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            #expect(user.controller.peekContainerController.viewModel.titleBar.title.contains("AAPL"))

            // Space closes it; bell stays closed; Space reopens it
            await user.press(.space)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            #expect(!user.sees(.kind(BellPopoverBodyView.self)))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))

            // Round close button closes it; bell stays closed; Space reopens it
            let closeBtn = user.controller.peekContainerController.headerAndTabsView.closeButton
            try await user.click(.view(closeBtn))
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            #expect(!user.sees(.kind(BellPopoverBodyView.self)))
            assertKeyboardInMainWindow(user)
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))

            // Choosing something else on the page replaces the bell preview target
            try await user.click(.row("MSFT", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.kind == .stockPosition)
            #expect(user.controller.peekContainerController.viewModel.titleBar.title == "MSFT")
        }
    }

    // MARK: - 2. Every Page (Portfolio, Trade, Charts, History, Notifications) & Both Tabs

    @Test("A170-2: Space in bell works on Portfolio (Orders tab), Trade (NVDA showing AAPL alert/notif/risk), Charts, empty History, and Notifications")
    func worksOnAllFivePages() async throws {
        try await AppUser.opensKeel { user in
            let acctRule = try AlertRule(
                id: "a170-win-acct",
                subject: .account,
                condition: AlertCondition(kind: .marginCushionBelow, parameters: [.value: .number(25.0)]),
                summaryText: "Margin cushion falls below 25%",
                repeatRule: .onlyOnce,
                hours: .allSessions,
                createdAt: user.store.clock.now
            )
            try await user.store.addOrReplaceAlertRule(acctRule)
            await user.settle()

            // 1. Portfolio › Orders tab: risk row opens position preview without changing Orders tab
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            let popover = user.controller.bellPopoverController.bodyView
            let putRisk = try #require(popover.alertsTab.riskRows.first { $0.row?.title.contains("340 P") == true })
            try await user.click(.view(putRisk))
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.store.navigation.page == .portfolio)
            #expect(user.store.portfolioState.activeTab == .orders)
            #expect(user.controller.peekContainerController.viewModel.kind == .optionPosition)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            #expect(user.store.portfolioState.activeTab == .orders)

            // 2. Trade (NVDA): AAPL alert, Account alert, and AAPL fill notification open while NVDA stays behind
            try await user.chooses("View", "Trade")
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            await user.settle()

            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            let aaplAlert = try #require(popover.alertsTab.alertRows.first { $0.row?.sentence.contains("AAPL") == true })
            try await user.click(.view(aaplAlert))
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "NVDA")
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            #expect(user.controller.peekContainerController.viewModel.titleBar.title.contains("AAPL"))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            // Space reopens AAPL alert on Trade NVDA
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            #expect(user.controller.peekContainerController.viewModel.titleBar.title.contains("AAPL"))
            await user.press(.escape)

            // Account alert on Trade NVDA
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            let acctRow = try #require(popover.alertsTab.alertRows.first { $0.row?.id == acctRule.id })
            try await user.click(.view(acctRow))
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            #expect(user.controller.peekContainerController.viewModel.alertPreview?.isAccountAlert == true)
            #expect(user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "NVDA")
            await user.press(.escape)

            // AAPL fill notification via arrows in Bell > Notifications on Trade NVDA
            try await openBell(user)
            try await switchBellTab(user, to: .notifications)
            await user.press(.down) // n2 (TSLA option risk)
            await user.press(.down) // n5 (Sold 50 AAPL @ 222.80)
            #expect(user.store.selection == .notification(id: "n5"))
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.kind == .notification)
            #expect(user.controller.peekContainerController.viewModel.titleBar.title.contains("AAPL"))
            #expect(user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "NVDA")
            await user.press(.escape)

            // 3. Charts: alert chosen by arrows in Bell > Alerts opens and arrows walk bell list, not chart tiles
            try await user.chooses("View", "Charts")
            await user.settle()
            let activeSetBefore = user.store.chartsGridState.activeSetId
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            await user.press(.down) // selects first alert (a1 NVDA)
            await user.press(.down) // selects second alert (a2 AAPL)
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.store.navigation.page == .charts)
            #expect(user.store.chartsGridState.activeSetId == activeSetBefore)
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            #expect(user.controller.peekContainerController.viewModel.titleBar.title.contains("AAPL"))
            await user.press(.down) // walks bell Alerts list to TSLA alert, NOT chart tiles!
            #expect(await user.waits { user.controller.peekContainerController.viewModel.titleBar.title.contains("TSLA") })
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            await user.press(.escape)

            // 4. History page: Space in bell opens preview and Space reopens it without changing History
            try await user.chooses("View", "History")
            await user.settle()
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            await user.press(.down)
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.store.navigation.page == .history)
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            await user.press(.escape)

            // 5. Notifications page: bell opens n5 while page stays on Needs Action; page itself still previews Connection & Keel
            await user.store.navigate(to: .notifications)
            user.controller.alertsCoordinator.notifications.chooseCategory(.needsAction)
            await user.settle()
            try await openBell(user)
            try await switchBellTab(user, to: .notifications)
            await user.press(.down) // n2
            await user.press(.down) // n5 (not in Needs Action!)
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.store.navigation.page == .notifications)
            #expect(user.store.notificationsCategory == .needsAction)
            #expect(user.store.selection == .notification(id: "n5"))
            await user.press(.escape)

            // Notifications page stays as it is: Connection (n4) and Keel (n9) STILL preview with Space on the page
            user.controller.alertsCoordinator.notifications.chooseCategory(.kind(.connection))
            await user.settle()
            user.store.setSelection(.notification(id: "n4"))
            await user.settle()
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.kind == .notification)
            #expect(user.store.selection == .notification(id: "n4"))
            await user.press(.escape)

            user.controller.alertsCoordinator.notifications.chooseCategory(.kind(.system))
            await user.settle()
            user.store.setSelection(.notification(id: "n9"))
            await user.settle()
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.kind == .notification)
            #expect(user.store.selection == .notification(id: "n9"))
            await user.press(.escape)
        }
    }

    // MARK: - 3. Nothing Happens, Filters, Unread Preservation, Arrow Skipping

    @Test("A170-3: Nothing happens on no row, tab/filter/symbol mismatch, connection/Keel; list does not scroll; arrows skip non-previewable rows; unread untouched")
    func nothingHappensFiltersAndArrowSkipping() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let unreadBefore = user.store.notificationBadge.unreadCount

            try await openBell(user)
            let popover = user.controller.bellPopoverController.bodyView

            // No row chosen on Notifications tab -> Space does nothing, does not scroll
            let listOriginBefore = popover.listScroll.contentView.bounds.origin
            await user.press(.space)
            #expect(user.sees(.kind(BellPopoverBodyView.self)))
            #expect(!user.store.overlays.isPeekOpen)
            #expect(popover.listScroll.contentView.bounds.origin == listOriginBefore)

            // Walk to n3 (read NVDA price alert), switch filter to Unread -> n3 is left out -> Space does nothing
            await user.press(.down) // n2
            await user.press(.down) // n5
            await user.press(.down) // n3 (read)
            #expect(user.store.selection == .notification(id: "n3"))
            try await user.click(.named("Unread", in: BellPopoverBodyView.self))
            await user.settle()
            await user.press(.space)
            #expect(user.sees(.kind(BellPopoverBodyView.self)))
            #expect(!user.store.overlays.isPeekOpen)

            // Switch to Connection filter -> walk to n4 (connection) and n9 (Keel) -> Space does nothing
            try await user.click(.named("Connection", in: BellPopoverBodyView.self))
            await user.settle()
            await user.press(.down) // n4
            #expect(user.store.selection == .notification(id: "n4"))
            let connOrigin = popover.listScroll.contentView.bounds.origin
            await user.press(.space)
            #expect(user.sees(.kind(BellPopoverBodyView.self)))
            #expect(!user.store.overlays.isPeekOpen)
            #expect(popover.listScroll.contentView.bounds.origin == connOrigin)

            await user.press(.down) // n9
            #expect(user.store.selection == .notification(id: "n9"))
            await user.press(.space)
            #expect(user.sees(.kind(BellPopoverBodyView.self)))
            #expect(!user.store.overlays.isPeekOpen)

            // Back to All -> walk to n3 (just above n4 connection) -> Space opens n3; Down skips n4 to n7!
            try await user.click(.named("All", in: BellPopoverBodyView.self))
            await user.settle()
            user.store.setSelection(.notification(id: "n3"))
            await user.settle()
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.store.selection == .notification(id: "n3"))
            await user.press(.down) // skips n4 (connection) -> n7 (AMD order)
            #expect(await user.waits { user.store.selection == .notification(id: "n7") })
            await user.press(.down) // n6 (NVDA fill)
            #expect(await user.waits { user.store.selection == .notification(id: "n6") })
            await user.press(.down) // n1 (AAPL rejected order, unread & needs action)
            #expect(await user.waits { user.store.selection == .notification(id: "n1") })
            await user.press(.down) // skips n9 (Keel restart) -> n8 (MSFT fill)
            #expect(await user.waits { user.store.selection == .notification(id: "n8") })
            await user.press(.up) // skips n9 back to n1
            #expect(await user.waits { user.store.selection == .notification(id: "n1") })
            await user.press(.escape)

            // Unread & handled flags completely untouched
            #expect(user.store.notificationBadge.unreadCount == unreadBefore)
            let n1 = try #require(user.store.notificationEntries.first { $0.id == "n1" })
            #expect(n1.item.isUnread && !n1.isHandled)

            // Symbol filter on Alerts tab (from Trade NVDA alert count button) leaves AAPL alert out
            try await user.chooses("View", "Trade")
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            await user.settle()
            let aaplRule = try #require(user.store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "AAPL" })
            user.store.setSelection(.alert(id: aaplRule.id))
            try await user.click(.named("1", in: TradeQuoteHeaderView.self))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            #expect(user.controller.alertsCoordinator.notifications.alertSymbol == "NVDA")
            let alertsOrigin = popover.alertsScroll.contentView.bounds.origin
            await user.press(.space)
            #expect(user.sees(.kind(BellPopoverBodyView.self)))
            #expect(!user.store.overlays.isPeekOpen)
            #expect(popover.alertsScroll.contentView.bounds.origin == alertsOrigin)

            // Choose NVDA alert by arrow -> Space opens it -> Down walks to NVDA risk row (only NVDA!)
            await user.press(.down)
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.kind == .alert)
            #expect(user.controller.peekContainerController.viewModel.titleBar.title.contains("NVDA"))
            await user.press(.down)
            #expect(await user.waits { user.controller.peekContainerController.viewModel.kind == .stockPosition })
            #expect(user.controller.peekContainerController.viewModel.titleBar.title == "NVDA")
            await user.press(.down) // at end of NVDA-only bell list: stays on NVDA
            await user.settle()
            #expect(user.controller.peekContainerController.viewModel.titleBar.title == "NVDA")
        }
    }

    // MARK: - 4. Focused Controls, Fields, Menus, Held Space, and Blocking Modals

    @Test("A170-4: Space belongs to focused switch, button, tab, filter bar, menu, field; held Space never toggles; locked/question/sheet block")
    func focusedControlsFieldsHeldSpaceAndBlocks() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            let popover = user.controller.bellPopoverController.bodyView
            let firstRow = try #require(popover.alertsTab.alertRows.first)
            let ruleId = try #require(firstRow.row?.id)
            try await user.click(.view(firstRow))
            #expect(await user.waits { user.store.selection == .alert(id: ruleId) })

            // 1. Focused switch: Space toggles switch, bell stays open, no preview
            let enabledBefore = try #require(user.store.alertEngineState.rules.first { $0.id == ruleId }).isEnabled
            firstRow.onSwitch.takeKeyboard()
            await user.settle()
            await user.press(.space)
            #expect(user.sees(.kind(BellPopoverBodyView.self)))
            #expect(!user.store.overlays.isPeekOpen)
            #expect(await user.waits { user.store.alertEngineState.rules.first { $0.id == ruleId }?.isEnabled == !enabledBefore })
            // Restore enabled state
            try await user.store.setAlertEnabled(id: ruleId, enabledBefore)
            await user.settle()

            // 2. Focused tab bar: Space stays with tab bar, bell stays open, no preview
            popover.tabs.takeKeyboard()
            await user.settle()
            await user.press(.space)
            #expect(user.sees(.kind(BellPopoverBodyView.self)))
            #expect(!user.store.overlays.isPeekOpen)

            // 3. Focused button (See All): Space presses button (navigates to Notifications), does NOT open preview
            popover.seeAllButton.takeKeyboard()
            await user.settle()
            await user.press(.space)
            #expect(await user.waits { user.store.navigation.page == .notifications })
            #expect(!user.store.overlays.isPeekOpen)

            // 4. Focused filter bar on Notifications tab: Space stays with filter bar
            await user.store.navigate(to: .portfolio)
            await user.settle()
            try await openBell(user)
            try await switchBellTab(user, to: .notifications)
            await user.press(.down) // n2 selected
            popover.filterBar.takeKeyboard()
            await user.settle()
            await user.press(.space)
            #expect(user.sees(.kind(BellPopoverBodyView.self)))
            #expect(!user.store.overlays.isPeekOpen)

            // 5. Focused menu (Do Not Disturb pull-down): Space belongs to menu
            try await switchBellTab(user, to: .alerts)
            let rowForMenu = try #require(popover.alertsTab.alertRows.first)
            try await user.click(.view(rowForMenu))
            try await user.click(.view(popover.alertsTab.quietButton))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            await user.press(.space)
            #expect(!user.store.overlays.isPeekOpen)
            if user.sees(.kind(KeelMenuView.self)) { await user.press(.escape) }

            // 6. Focused text field (Move Level): Space types a space into the field
            user.controller.alertsCoordinator.notifications.beginMovingLevel(of: ruleId)
            await user.settle()
            #expect(user.keyboardOwner.isEditingText)
            let textBefore = user.keyboardOwner.text ?? ""
            await user.press(.space)
            #expect(user.sees(.kind(BellPopoverBodyView.self)))
            #expect(!user.store.overlays.isPeekOpen)
            let textAfter = user.keyboardOwner.text ?? ""
            #expect(textAfter.contains(" ") || textAfter == textBefore + " ")
            await user.press(.escape) // exits level field, bell stays open
            #expect(user.sees(.kind(BellPopoverBodyView.self)))

            // 7. Held Space does not toggle open and closed
            try await user.click(.view(rowForMenu))
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            await user.holds(.space, repetitions: 6)
            #expect(user.store.overlays.isPeekOpen)
            await user.press(.space)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            await user.holds(.space, repetitions: 6)
            #expect(!user.store.overlays.isPeekOpen)

            // 8. Order review open blocks Space from opening/toggling bell preview
            try await user.chooses("View", "Portfolio")
            await user.settle()
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.store.isOrderReviewOpen)
            await user.press(.space)
            #expect(user.store.isOrderReviewOpen)
            #expect(!user.store.overlays.isPeekOpen)
            await user.press(.escape)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))

            // 9. Locked blocks everything
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            try await user.click(.view(rowForMenu))
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.press(.space)
            #expect(!user.store.overlays.isPeekOpen)
        }
    }

    // MARK: - 5. Docked, Floating, Gallery, and Both Languages (English & Simplified Chinese)

    @Test("A170-5: Docked, floating, Gallery, both tabs, and Trade in English and Simplified Chinese")
    func dockedFloatingAndBothLanguages() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                try await openBell(user, language: language)
                try await switchBellTab(user, to: .alerts, language: language)
                let popover = user.controller.bellPopoverController.bodyView
                let aaplRow = try #require(popover.alertsTab.alertRows.first { $0.row?.symbol == "AAPL" })
                try await user.click(.view(aaplRow))

                await user.press(.space)
                #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
                #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                let peek = user.controller.peekContainerController
                #expect(!user.store.overlays.isPeekFloating)
                #expect(peek.viewModel.kind == .alert)
                #expect(peek.viewModel.titleBar.kindLabel == (language == .english ? "Alert" : "\u{63D0}\u{9192}")) // Alert

                // Float the preview, walk with Down arrow while floating, close with Escape, reopen docked with Space
                user.store.floatPeek(to: PeekPanelPoint(x: 240, y: 90), windowWidth: 1440, windowHeight: 900)
                await user.settle()
                #expect(user.store.overlays.isPeekFloating)
                await user.press(.down)
                #expect(await user.waits { peek.viewModel.titleBar.title.contains("TSLA") })
                #expect(user.store.overlays.isPeekFloating)

                await user.press(.escape)
                #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
                #expect(!user.sees(.kind(BellPopoverBodyView.self)))
                assertKeyboardInMainWindow(user)

                await user.press(.space)
                #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                #expect(!user.store.overlays.isPeekFloating)
                #expect(peek.viewModel.titleBar.title.contains("TSLA"))
                await user.press(.escape)

                // Gallery mode on Portfolio: bell preview opens alert and Space reopens it without snapping to a tile
                user.store.setDisplayMode(.gallery, for: .portfolio)
                await user.settle()
                try await openBell(user, language: language)
                try await switchBellTab(user, to: .alerts, language: language)
                let aaplGalleryRow = try #require(popover.alertsTab.alertRows.first { $0.row?.symbol == "AAPL" })
                try await user.click(.view(aaplGalleryRow))
                await user.press(.space)
                #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
                #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                #expect(peek.viewModel.kind == .alert)
                await user.press(.escape)
                await user.press(.space)
                #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                #expect(peek.viewModel.kind == .alert)
                await user.press(.escape)

                // Notifications tab in both languages: rejected order opens Notification preview, connection does nothing
                user.store.setDisplayMode(.list, for: .portfolio)
                await user.settle()
                try await openBell(user, language: language)
                try await switchBellTab(user, to: .notifications, language: language)
                user.store.setSelection(.notification(id: "n4")) // connection
                await user.settle()
                await user.press(.space)
                #expect(user.sees(.kind(BellPopoverBodyView.self)))
                #expect(!user.store.overlays.isPeekOpen)

                user.store.setSelection(.notification(id: "n1")) // rejected order
                await user.settle()
                await user.press(.space)
                #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
                #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                #expect(peek.viewModel.kind == .notification)
                #expect(peek.viewModel.titleBar.kindLabel == (language == .english ? "Notification" : "\u{901A}\u{77E5}")) // Notification
                await user.press(.escape)
            }
        }
    }

    // MARK: - 6. Pictures a170-* (Alert & Refused Order after Space from Bell, Dark & Light, EN & ZH)

    @Test("A170-6: Capture a170-* pictures of an alert and a refused order after Space from the bell in dark/light and EN/ZH")
    func captureA170Pictures() async throws {
        try FileManager.default.createDirectory(at: picturesDir, withIntermediateDirectories: true)

        @MainActor
        func saveBoth(_ name: String, user: AppUser) async throws {
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await user.store.setTheme(theme)
                await user.settle()
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
                let data = try OffscreenRenderer.renderPNGData(
                    view: user.controller.workspaceRootView,
                    size: CGSize(width: 1440, height: 900),
                    appearance: appearance
                )
                try data.write(to: picturesDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
            }
            try await user.store.setTheme(.dark)
            await user.settle()
        }

        for (language, suffix) in [(AppLanguageChoice.english, "en"), (.simplifiedChinese, "zh")] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false

                // 1. Alert (AAPL falls below 215.00) after Space from the bell on Portfolio
                try await openBell(user, language: language)
                try await switchBellTab(user, to: .alerts, language: language)
                let popover = user.controller.bellPopoverController.bodyView
                let aaplAlert = try #require(popover.alertsTab.alertRows.first { $0.row?.symbol == "AAPL" })
                try await user.click(.view(aaplAlert))
                await user.press(.space)
                #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
                #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                await user.store.settlePeek()
                await user.settle()
                try await saveBoth("a170-alert-\(suffix)", user: user)

                // 2. Refused order (n1: Order rejected · Sell 50 AAPL stop 220.00) after Space from the bell on Portfolio
                await user.press(.escape)
                try await openBell(user, language: language)
                try await switchBellTab(user, to: .notifications, language: language)
                // Walk arrows down to n1 (Order rejected)
                var foundN1 = false
                for _ in 0..<12 {
                    await user.press(.down)
                    if user.store.selection == .notification(id: "n1") {
                        foundN1 = true
                        break
                    }
                }
                #expect(foundN1)
                await user.press(.space)
                #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
                #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                await user.store.settlePeek()
                await user.settle()
                try await saveBoth("a170-reject-\(suffix)", user: user)
            }
        }
    }
}
