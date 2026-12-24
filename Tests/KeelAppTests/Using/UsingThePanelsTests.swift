import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI
import KeelTestSupport

/// What Settings, Keyboard Shortcuts, the menus and the lock screen do as the prototype does it (`PLAN.md` A69).
@Suite("Using the app: the panels and the lock screen in line with the prototype")
@MainActor
struct UsingThePanelsTests {
    @Test("Keyboard Shortcuts is ready for typing: the first key searches, Esc empties the search, then closes")
    func shortcutsSearchAtOnce() async throws {
        try await AppUser.opensKeel { user in
            await user.press("?")
            await user.turns(to: try #require(await user.opensWindow("settings.shortcuts")))
            #expect(await user.waits { user.keyboardOwner.isEditingText })
            await user.type("lens")
            let model = user.controller.shortcutsWindowController.viewModel
            #expect(await user.waits { model.searchText == "lens" })
            #expect(model.groups.map(\.title) == ["Charts"])
            await user.press(.escape)
            #expect(await user.waits { model.searchText.isEmpty })
            #expect(user.store.auxiliaryWindow("settings.shortcuts") != nil)
            await user.press(.escape)
            #expect(await user.waits { user.store.auxiliaryWindow("settings.shortcuts") == nil })
        }
    }

    @Test("A sentence of a sheet takes 18 points for each of its lines")
    func linesOfASentence() {
        let text = PanelLook.sentence("One\nTwo\nThree\nFour", color: .black)
        let size = text.boundingRect(with: CGSize(width: 300, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        #expect(size.height == 4 * KeelTypography.lineHeight(18))
    }

    @Test("Make Card stands after Open Chart in New Window")
    func placesInTheMenus() async throws {
        try await AppUser.opensKeel { user in
            let entries = user.store.menus().first { $0.id == .file }?.entries ?? []
            let file = entries.map { entry -> CommandId? in if case .item(let item) = entry { item.id } else { nil } }
            let place = try #require(file.firstIndex(of: .popOut))
            #expect(Array(file[place...].prefix(4)) == [.popOut, .makeCard, .export, .importFromMac])
        }
    }

    @Test("Cancel All Orders is written in red in the menu bar while there is something to cancel")
    func destructiveCommandIsRed() async throws {
        try await AppUser.opensKeel { user in
            let bar = MenuController(store: user.store)
            @MainActor func item() throws -> NSMenuItem {
                let title = user.store.localizer.string("menu.item.cancelAllOrders")
                return try #require(bar.mainMenu.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == title })
            }
            let red = try item().attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                var (shown, wanted): (NSColor?, NSColor?)
                NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                    (shown, wanted) = (red?.usingColorSpace(.sRGB), KeelTheme.default.danger.usingColorSpace(.sRGB))
                }
                #expect(shown != nil && shown == wanted)
            }
            let title = user.store.localizer.string("menu.item.closePosition")
            let harmless = bar.mainMenu.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == title }
            #expect(harmless != nil && harmless?.attributedTitle == nil)
        }
    }

    @Test("What belongs to a chart is dimmed in the menus of a page without one")
    func chartCommands() async throws {
        try await AppUser.opensKeel { user in
            @MainActor func enabled() -> [Bool] {
                [CommandId.vap, .ma, .hollow, .prevDay].map { CommandRouter.find($0, in: user.store.menus())?.isEnabled == true }
            }
            #expect(user.store.navigation.page == .portfolio && enabled() == [false, false, false, false])
            await user.press("2", .command)
            #expect(await user.waits { user.store.navigation.page == .trade })
            #expect(enabled() == [true, true, true, true])
        }
    }

    @Test("A typed character of the PIN is a dot in its place; the next place has the ring, and deleting takes the dot away", arguments: [false, true])
    func dots(reduceMotion: Bool) async throws {
        try await AppUser.opensKeel { user in
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: reduceMotion)
            await user.press("l", .command)
            #expect(await user.nowSees("Enter 6-character PIN"))
            let cells = user.controller.lockScreenCoverView.pinCellsView
            #expect(cells.dots.map(\.isHidden) == Array(repeating: true, count: 6))
            // A dot has grown in a sixth of a second: its time stands still until it was seen.
            cells.layer?.speed = 0
            await user.press("1")
            #expect(await user.waits { !cells.dots[0].isHidden })
            #expect((cells.dots[0].layer?.animation(forKey: LockPinDotView.growKey) != nil) == !reduceMotion)
            cells.layer?.speed = 1
            await user.press("3")
            #expect(await user.waits { cells.dots.map(\.isHidden) == [false, false, true, true, true, true] })
            await user.press(.delete)
            #expect(await user.waits { cells.dots.map(\.isHidden) == [false, true, true, true, true, true] })
        }
    }

    @Test("While the question Reset Keel? waits, Cancel leaves everything as it is, and the message of the lock stands again")
    func resetCancelled() async throws {
        try await AppUser.opensKeel { user in
            await user.press("l", .command)
            try await user.click("Forgot PIN?")
            #expect(await user.nowSees("Reset Keel?"))
            try await user.click(.named("Cancel", in: ResetKeelDialog.self))
            #expect(await user.nowMisses("Reset Keel?"))
            #expect(user.store.isLocked && user.sees("Enter 6-character PIN"))
        }
    }

    @Test("The list of stocks to add opens below the plus button, over the edge of Settings, takes the typing and gives the keyboard back")
    func popoverReachesOverTheEdge() async throws {
        try await AppUser.opensKeel { user in
            let settings = user.controller.settingsWindowController
            settings.opensPopoversInWindows(true)
            try await UsingTheKeyboardTests.Opening.toPrivacy(user)
            let host = user.window
            // Room below it, as on most screens; without any the popover would open above the button.
            host.setFrameOrigin(CGPoint(x: 200, y: 260))
            let stocks = try #require(settings.lockScreenStocksView)
            let plus = Spot.kind(KeelIconButton.self, in: LockScreenStocksView.self)
            try await user.click(plus)
            #expect(await user.waits { settings.searchPopoverWindow != nil })
            let popover = try #require(settings.searchPopoverWindow)
            let button = host.convertToScreen(stocks.convert(stocks.plusButtonAnchor(in: stocks), to: nil))
            #expect(popover.parent === host && popover.frame.maxY <= button.minY + 4 && popover.frame.minX <= button.midX)

            await user.turns(to: popover)
            #expect(await user.waits { user.keyboardOwner.isEditingText })
            await user.type("COST")
            await user.press(.return)
            #expect(await user.waits { user.store.lockSymbols?.userSymbols.contains { $0.symbol == "COST" } == true })
            #expect(await user.waits { settings.searchPopoverWindow == nil && popover.parent == nil })

            // A click beside it closes it, too.
            await user.turns(to: host)
            try await user.click(plus)
            #expect(await user.waits { settings.searchPopoverWindow != nil })
            try await user.click(.at(600, 100))
            #expect(await user.waits { settings.searchPopoverWindow == nil })
        }
    }

    @Test("The groups of Data Budget stand in the order of the prototype: limits, subscriptions, this Mac")
    func dataBudget() async throws {
        try await AppUser.opensKeel { user in
            user.store.openSettings(pane: .dataBudget)
            let sections = user.controller.settingsWindowController.viewModel.sections
            #expect(sections.map(\.id) == ["budget", "subscriptions", "onThisMac"])
        }
    }
}
