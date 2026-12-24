import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelDomain
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// A60: three places in the toolbar, one search for symbols and companies, and a lock whose way back in stands where Lock was.
@Suite("Using the app: the toolbar, its search and the lock's button")
@MainActor
struct UsingTheToolbarTests {
    private nonisolated static let widths: [Double] = [960, 1180, 1440, 1920]

    // MARK: - The two buttons of the lock

    @Test("The button that unlocks stands exactly where Lock was, in every width and with the toolbar hidden", arguments: widths, [false, true])
    func sameRectangle(width: Double, isToolbarHidden: Bool) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            let lock = user.place(of: user.bar.lockGroup)
            #expect(lock.width == 36 && lock.height == 36)
            if isToolbarHidden { try await user.chooses("View", "Hide Toolbar") }
            await user.press("l", .command)
            #expect(await user.nowSees(.kind(LockTouchIDButton.self)))
            #expect(user.place(of: user.cover.touchIDButton) == lock)
            let picker = user.place(of: user.cover.pickerButton)
            #expect(abs(picker.midX - width * 0.5) <= 1 && picker.midY == lock.midY, "the stock stands in the middle of the row")
            #expect(user.sees(.named("Unlock with Touch ID")))
        }
    }

    @Test("Lock and unlock by a click on one spot, in every text size", arguments: [TextSizeChoice.small, .default, .large])
    func oneSpot(textSize: TextSizeChoice) async throws {
        var settings = KeelSettings()
        settings.textSize = textSize
        try await AppUser.opensKeel(settings: settings) { user in
            let place = user.place(of: user.bar.lockGroup), spot = Spot.at(place.midX, place.midY)
            for _ in 0..<2 {
                try await user.click(spot)
                #expect(await user.waits { user.store.isLocked })
                #expect(user.place(of: user.cover.touchIDButton) == place)
                user.lastsAMoment()
                try await user.click(spot)
                #expect(await user.waits { !user.store.isLocked })
                user.lastsAMoment()
            }
        }
    }

    @Test("The words beside the padlock unlock too; both stand on one ground that ends where Lock ended", arguments: widths, [AppLanguageChoice.english, .simplifiedChinese])
    func words(width: Double, language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900, settings: KeelSettings(language: language)) { user in
            let lock = user.place(of: user.bar.lockGroup)
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            let words = user.place(of: user.cover.unlockWordsView), ground = user.place(of: user.cover.unlockGroundView)
            #expect(!user.cover.unlockWordsView.isHidden && !user.cover.touchIDButton.hasOwnGround)
            #expect(ground.maxX == lock.maxX && ground.minY == lock.minY && ground.height == lock.height && ground.contains(words))
            #expect(ground.minX >= user.place(of: user.cover.pickerButton).maxX + 8)
            #expect(user.drawnTexts().filter { $0.text == user.cover.unlockWordsView.text && $0.isCutOff }.isEmpty)
            user.lastsAMoment()
            try await user.click(.at(words.minX + 4, words.midY))
            #expect(await user.waits { !user.store.isLocked })
        }
    }

    @Test("A double click on Lock leaves Keel locked, and one on the button that unlocks leaves it open")
    func doubleClicks() async throws {
        try await AppUser.opensKeel { user in
            let place = user.place(of: user.bar.lockGroup), spot = Spot.at(place.midX, place.midY)
            try await user.doubleClick(spot)
            await user.waits(.seconds(2))
            #expect(user.store.isLocked)
            user.lastsAMoment()
            try await user.doubleClick(spot)
            await user.waits(.seconds(2))
            #expect(!user.store.isLocked)
        }
    }

    // MARK: - The three places

    @Test("The field stands in the middle of the content and gives way before the title; the bell and the lock stand at the right edge", arguments: widths)
    func places(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            for page in ["Portfolio", "Trade", "Charts"] {
                try await user.chooses("View", page)
                let bar = user.bar
                let field = bar.searchField.frame
                #expect(field.width <= 440 && field.width >= 140)
                if width >= 1440 { #expect(field.width == 440 && abs(field.midX - (bar.sidebarWidth + width) * 0.5) <= 1) }
                #expect(bar.lockGroup.frame.maxX == width - KeelMetrics.toolbarGroupGap && bar.bellGroup.frame.maxX < bar.lockGroup.frame.minX)
                #expect(field.maxX < bar.bellGroup.frame.minX && field.minX > bar.accountTitle.frame.maxX)
                #expect(user.drawnTexts().filter { $0.text == page && $0.isCutOff }.isEmpty)
            }
            // While an earlier day is replayed Back to Today joins them, left of the bell.
            try await user.chooses("Trade", "Previous Day")
            #expect(await user.waits { !user.bar.backToTodayGroup.isHidden })
            await user.settle()
            let bar = user.bar
            #expect(bar.backToTodayGroup.frame.maxX < bar.bellGroup.frame.minX && bar.searchField.frame.maxX < bar.backToTodayGroup.frame.minX)
            #expect(bar.searchField.frame.minX > bar.accountTitle.frame.maxX)
        }
    }

    /// A78: the line under the title gives way to its shorter half, not the field.
    @Test("In the usual window the field stays where it is and as wide as it is when a replay begins and ends")
    func fieldStaysDuringReplay() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            try await user.chooses("View", "Trade")
            let before = user.place(of: user.bar.searchField)
            #expect(before.width == 440)
            try await user.chooses("Trade", "Previous Day")
            #expect(await user.waits { !user.bar.backToTodayGroup.isHidden })
            await user.settle()
            #expect(user.place(of: user.bar.searchField) == before)
            #expect(user.drawnTexts().filter { $0.text.hasPrefix("Replaying") && $0.isCutOff }.isEmpty)
            try await user.click(.view(user.bar.backToTodayGroup))
            #expect(await user.waits { user.bar.backToTodayGroup.isHidden })
            await user.settle()
            #expect(user.place(of: user.bar.searchField) == before)
        }
    }

    @Test("The field: 440 wide in the middle, then narrower there, then over where the title leaves room, never under 140")
    func fieldGivesWay() {
        func frame(_ width: CGFloat, titleEnd: CGFloat) -> CGRect {
            ToolbarBarView.searchFrame(contentStart: 220, width: width, titleEnd: titleEnd, trailingStart: width - 110, y: 8, height: 36)
        }
        let wide = frame(1440, titleEnd: 480)
        #expect(wide.width == 440 && wide.midX == 830)
        let narrower = frame(1040, titleEnd: 480)
        #expect(narrower.width < 440 && narrower.width >= 240 && narrower.midX == 630)
        let beside = frame(900, titleEnd: 480)
        #expect(beside.width == 240 && beside.minX == 496)
        // While a window is made narrower the field never jumps.
        var last = wide
        for width in stride(from: CGFloat(1439), through: 700, by: -1) {
            let next = frame(width, titleEnd: 480)
            #expect(abs(next.minX - last.minX) <= 2 && abs(next.maxX - last.maxX) <= 2, "\(width)")
            last = next
        }
        let least = frame(760, titleEnd: 480)
        #expect(least.width == 140 && least.maxX == 634 && least.minX < 480 + 16, "only now the title gives way")
    }

    // MARK: - One field

    @Test("The search opens on the field, as wide as it, and the results hang under it; Esc gives the keyboard back", arguments: [1440.0, 960])
    func opensWhereItStands(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            let before = user.keyboardOwner
            let field = user.place(of: user.bar.searchField)
            try await user.click(.kind(KeelSearchField.self))
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            #expect(user.bar.searchField.isHidden, "there is never a second field")
            let open = user.place(of: user.search.panel.field)
            #expect(open.minY == field.minY && open.height == field.height && open.minX == min(field.minX, width - 8 - open.width), "the text stays where it is")
            #expect(width == 1440 ? open == field : open.width == 420 && open.maxX <= width - 8)
            await user.type("nv")
            let row = try await user.frame(of: .named("NVDA, ", in: CommandPalettePopover.self))
            #expect(row.minY >= open.maxY - 1 && row.minX >= open.minX - 1 && row.maxX <= open.maxX + 1)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))
            #expect(!user.bar.searchField.isHidden && user.keyboardOwner == before)
        }
    }

    @Test("A click on a result opens the symbol on Trade, from any page", arguments: ["Charts", "Notifications", "Portfolio"])
    func clickOpens(page: String) async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", page)
            await user.press("k", .command)
            await user.type("apple")
            try await user.click(.named("AAPL, ", in: CommandPalettePopover.self))
            #expect(await user.waits { user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "AAPL" })
            #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))
        }
    }

    @Test("The empty field shows what was looked at last, the newest first, in both languages", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func recents(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            for symbol in ["AAPL", "TSLA"] { await user.store.selectSymbol(symbol, page: .trade) }
            await user.press("k", .command)
            // The parts of a row are read as a list, in Chinese with its own comma.
            #expect(await user.nowSees(.named(language == .english ? "TSLA, " : "TSLA\u{3001}", in: CommandPalettePopover.self)))
            #expect(user.search.viewModel?.rows.prefix(2).map(\.symbol) == ["TSLA", "AAPL"])
            // "Search symbol or company" and "Recent".
            let words = language == .english
                ? ["Search symbol or company", "Recent"] : ["\u{641C}\u{7D22}\u{4EE3}\u{7801}\u{6216}\u{516C}\u{53F8}", "\u{6700}\u{8FD1}\u{4F7F}\u{7528}"]
            #expect(user.sight.things(in: user.search).contains { $0.role == "TextField" && $0.name == words[0] })
            #expect(user.drawnTexts().contains { $0.text == words[1] })
            #expect(user.namelessControls.isEmpty)
        }
    }

    @Test("An order, a command, a page and a time find nothing in the search and do nothing", arguments: [
        "buy 10 mu 110", "close nvda", "alert nvda", "dark", "lock", "charts", "replay 10:15"
    ])
    func findsSymbolsOnly(line: String) async throws {
        try await AppUser.opensKeel { user in
            let orders = user.store.liveOpenOrders.map(\.id), theme = user.store.settings.theme
            await user.press("k", .command)
            await user.type(line)
            await user.press(.return)
            await user.waits(.seconds(4))
            #expect(user.search.viewModel?.rows.isEmpty == true)
            #expect(user.sees(.kind(CommandPalettePopover.self)))
            #expect(user.store.overlays.sheet == nil && user.store.navigation.page == .portfolio && !user.store.isLocked)
            #expect(!user.store.replayEngine.isReplaying && user.store.settings.theme == theme && user.store.liveOpenOrders.map(\.id) == orders)
        }
    }

    // MARK: - Command-K

    @Test("Command-K puts the keyboard into the search from every page, also while an earlier day is replayed and with the toolbar hidden",
          arguments: ["Portfolio", "Trade", "Charts", "Notifications", "replay", "no toolbar"])
    func commandK(place: String) async throws {
        try await AppUser.opensKeel { user in
            switch place {
            case "replay":
                // The commands of a chart are dimmed on a page without one.
                try await user.chooses("View", "Trade")
                try await user.chooses("Trade", "Previous Day")
            case "no toolbar": try await user.chooses("View", "Hide Toolbar")
            default: try await user.chooses("View", place)
            }
            await user.press("k", .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            await user.type("tsla")
            #expect(user.search.queryText == "tsla")
            await user.press(.return)
            #expect(await user.waits { user.store.navigation.activeSymbol == "TSLA" && user.store.navigation.page == .trade })
            if place == "replay" { #expect(user.store.replayEngine.isReplaying) }
        }
    }

    @Test("Command-K does nothing over a sheet and while Keel is locked")
    func commandKElsewhere() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("File", "Manage Lists")
            #expect(await user.nowSees(.kind(ManageListsSheet.self)))
            await user.press("k", .command)
            #expect(!user.sees(.kind(CommandPalettePopover.self)) && user.sees(.kind(ManageListsSheet.self)))
            await user.press(.escape)
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.press("k", .command)
            #expect(user.store.isLocked && !user.sees(.kind(CommandPalettePopover.self)))
        }
    }

    // MARK: - What the search did before

    @Test("What could be typed in the search before has its place in the menu bar")
    func menusHaveTheCommands() async throws {
        try await AppUser.opensKeel { user in
            let store = user.store
            for (title, page) in [("Trade", WorkspacePageId.trade), ("Charts", .charts), ("Notifications", .notifications), ("Portfolio", .portfolio)] {
                try await user.chooses("View", title)
                #expect(store.navigation.page == page)
            }
            try await user.chooses("View", "Trade")
            try await user.chooses("View", "Appearance", "Dark")
            #expect(store.settings.theme == .dark)
            try await user.chooses("Trade", "Option Chain")
            #expect(store.navigation.tradeSubView == .optionChain)
            try await user.chooses("Trade", "Replay Day")
            #expect(await user.nowSees(.kind(ReplayCalendarPopover.self)))
            await user.press(.escape)
            try await user.chooses("Trade", "Previous Day")
            #expect(store.replayEngine.isReplaying)
            try await user.chooses("Trade", "Back to Today")
            #expect(await user.waits { !store.replayEngine.isReplaying })
            for title in ["Buy", "Sell"] {
                try await user.chooses("Trade", title)
                #expect(await user.nowSees(.kind(OrderFormView.self)), "\(title)")
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(OrderFormView.self)))
            }
            try await user.chooses("Trade", "Add Alert")
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            await user.press(.escape)
            try await user.chooses("File", "Manage Lists")
            #expect(await user.nowSees(.kind(ManageListsSheet.self)))
            await user.press(.escape)
            try await user.chooses("Keel", "Lock Keel")
            #expect(await user.waits { store.isLocked })
        }
    }

    // MARK: - The sidebar and the bell

    @Test("The sidebar has no row Notifications; Open Notifications under the bell opens the page", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func notifications(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            #expect(!SidebarViewController.places.contains(.notifications))
            let page = user.store.localizer.string("page.notifications")
            #expect(!user.sight.things().contains { $0.name == page }, "the bell names its count too")
            let bell = user.place(of: user.bar.bellGroup)
            try await user.click(.at(bell.midX, bell.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            // "Open Notifications"
            try await user.click(user.button(language == .english ? "Open Notifications" : "\u{6253}\u{5F00}\u{901A}\u{77E5}"))
            #expect(await user.waits { user.store.navigation.page == .notifications && user.store.overlays.popover == nil })
        }
    }

    // MARK: - The line of the connection

    @Test("A78: while the connection is lost the sidebar does not say how many orders work; it does again when the connection is back")
    func numberOfOrders() async throws {
        try await AppUser.opensKeel { user in
            let working = user.store.liveOpenOrders.filter(\.status.isWorking).count
            #expect(working > 1)
            let row = Spot.named(user.store.accessibilityLabels.sidebarDestinationLabel(page: .portfolio, badgeCount: working))
            #expect(user.sees(row))
            await user.store.setSimulatedConnection(up: false)
            #expect(await user.waits { !user.sees(row) })
            await user.store.setSimulatedConnection(up: true)
            #expect(await user.waits { user.sees(row) })
        }
    }

    @Test("The line above the pages and the toolbar do not hide each other in a narrow window")
    func connectionLine() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            await user.store.setSimulatedConnection(up: false)
            await user.settle()
            let bar = user.place(of: user.bar)
            let reconnect = try await user.frame(of: .named("Reconnect"))
            #expect(reconnect.minY >= bar.maxY || !reconnect.intersects(user.place(of: user.bar.searchField)))
            await user.press("k", .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
        }
    }
}

extension AppUser {
    fileprivate var bar: ToolbarBarView { controller.toolbarController.toolbarView }
    fileprivate var cover: LockScreenCoverView { controller.lockScreenCoverView }
    fileprivate var search: CommandPalettePopover { controller.commandPalettePopover }

    /// The time in which the button does not take the second click of a double click. The clicks carry the time of the Mac, not the one
    /// of the test's clock.
    fileprivate func lastsAMoment() { Thread.sleep(forTimeInterval: MainWindowController.secondsUntilSameSpotTakesClicks + 0.05) }
}
