import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// One owner for every key (`PLAN.md` A25): what each key does on every page and in everything that opens, always exactly once.
@Suite("Using the app: who takes a key")
@MainActor
struct UsingKeysTests {
    // MARK: - Pages

    /// One line of the table: on which page, after which click, which key, and what is so afterwards.
    struct Line: CustomTestStringConvertible, Sendable {
        let place: String
        let key: Key
        var modifiers: NSEvent.ModifierFlags = []
        let result: String
        let opens: @MainActor @Sendable (AppUser) async throws -> Void
        let holds: @MainActor @Sendable (AppUser) -> Bool

        var testDescription: String { "\(place): \(key) \(result)" }
    }

    private nonisolated static let positions: @MainActor @Sendable (AppUser) async throws -> Void = {
        try await $0.click(.row("AAPL", in: PortfolioTableView.self))
    }
    private nonisolated static let portfolioGallery: @MainActor @Sendable (AppUser) async throws -> Void = {
        try await $0.click("Show as a gallery of tiles")
        try await $0.click(.row("AAPL", in: PortfolioGalleryView.self))
    }
    private nonisolated static let tradeList: @MainActor @Sendable (AppUser) async throws -> Void = {
        try await $0.chooses("View", "Trade")
        try await $0.click(.row("AAPL", in: ListPaneView.self))
    }
    private nonisolated static let tradeGallery: @MainActor @Sendable (AppUser) async throws -> Void = {
        try await $0.chooses("View", "Trade")
        try await $0.chooses("View", "as Gallery")
        try await $0.click(.at(393, 192))  // NVDA, the first tile
    }
    private nonisolated static let charts: @MainActor @Sendable (AppUser) async throws -> Void = {
        try await $0.chooses("View", "Charts")
        try await $0.click(.kind(ChartTileView.self, number: 2))
    }
    private nonisolated static let options: @MainActor @Sendable (AppUser) async throws -> Void = {
        try await $0.chooses("View", "Trade")
        try await $0.click("Options")
    }
    private nonisolated static let notifications: @MainActor @Sendable (AppUser) async throws -> Void = {
        try await $0.chooses("View", "Notifications")
    }

    private nonisolated static func selects(_ selection: WorkspaceSelection) -> @MainActor @Sendable (AppUser) -> Bool {
        { $0.store.selection == selection }
    }
    private nonisolated static func isOn(_ page: WorkspacePageId, _ symbol: String) -> @MainActor @Sendable (AppUser) -> Bool {
        { $0.store.navigation.page == page && $0.store.navigation.activeSymbol == symbol }
    }
    private nonisolated static let previews: @MainActor @Sendable (AppUser) -> Bool = { $0.store.overlays.isPeekOpen }
    private nonisolated static func orders(_ side: OrderSide, _ symbol: String) -> @MainActor @Sendable (AppUser) -> Bool {
        { $0.draft?.side == side && $0.draft?.contract.symbol == symbol && $0.sees(.kind(OrderFormView.self)) }
    }

    nonisolated static let lines: [Line] = [
        Line(place: "Portfolio, positions", key: .down, result: "goes one row down", opens: positions, holds: selects(.position(id: "MSFT"))),
        Line(place: "Portfolio, positions", key: .up, result: "goes one row up", opens: positions, holds: selects(.position(id: "NVDA"))),
        Line(place: "Portfolio, positions", key: .space, result: "opens the preview", opens: positions, holds: previews),
        Line(place: "Portfolio, positions", key: .return, result: "opens Trade", opens: positions, holds: isOn(.trade, "AAPL")),
        Line(place: "Portfolio, positions", key: "b", result: "buys the selected symbol", opens: positions, holds: orders(.buy, "AAPL")),
        Line(place: "Portfolio, positions", key: "s", result: "sells the selected symbol", opens: positions, holds: orders(.sell, "AAPL")),
        Line(place: "Portfolio, positions", key: "m", result: "selects no row", opens: positions, holds: selects(.position(id: "AAPL"))),
        Line(place: "Portfolio, gallery", key: .right, result: "goes one tile on", opens: portfolioGallery, holds: selects(.position(id: "MSFT"))),
        Line(place: "Portfolio, gallery", key: .return, result: "opens Trade", opens: portfolioGallery, holds: isOn(.trade, "AAPL")),
        Line(place: "Portfolio, gallery", key: .space, result: "opens the preview", opens: portfolioGallery, holds: previews),
        Line(place: "Trade, list", key: .down, result: "goes one symbol down", opens: tradeList, holds: isOn(.trade, "MSFT")),
        Line(place: "Trade, list", key: .space, result: "opens the preview", opens: tradeList, holds: previews),
        Line(place: "Trade, list", key: "b", result: "buys the symbol", opens: tradeList, holds: orders(.buy, "AAPL")),
        Line(place: "Trade, gallery", key: .right, result: "goes one tile on", opens: tradeGallery, holds: selects(.symbol("AAPL"))),
        Line(place: "Trade, gallery", key: .return, result: "opens the chart", opens: tradeGallery) {
            $0.store.navigation.tradeDisplayMode == .list && $0.store.navigation.activeSymbol == "NVDA"
        },
        Line(place: "Trade, options", key: .left, modifiers: .command, result: "keeps the option chain", opens: options) {
            $0.store.navigation.page == .trade
        },
        Line(place: "Charts", key: .space, result: "opens the preview", opens: charts, holds: previews),
        Line(place: "Charts", key: .return, result: "opens Trade", opens: charts) { $0.store.navigation.page == .trade },
        Line(place: "Charts", key: "s", result: "sells the selected symbol", opens: charts, holds: orders(.sell, "AAPL")),
        Line(place: "Notifications", key: "b", result: "opens one order window", opens: notifications) { $0.draft?.side == .buy },
    ]

    @Test("On every page a key does one thing", arguments: lines)
    func keyOfPage(line: Line) async throws {
        try await AppUser.opensKeel { user in
            try await line.opens(user)
            await user.press(line.key, line.modifiers)
            #expect(await user.waits { line.holds(user) }, "\(user.store.navigation.page) \(String(describing: user.store.selection))")
        }
    }

    // MARK: - What lies on top

    /// The keys that would act on the page.
    private static let keysOfPage: [Key] = ["b", "s", "a", .space, .down, .right, .delete]

    @Test("What lies under a question hears nothing")
    func pageUnderQuestion() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Cancel All Orders…")
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            let before = (user.store.selection, user.store.navigation)
            for key in Self.keysOfPage { await user.press(key) }
            #expect(user.sees(.kind(KeelConfirmationAlertView.self)))
            #expect(user.draft == nil)
            #expect(!user.store.overlays.isPeekOpen)
            #expect(user.store.selection == before.0)
            #expect(user.store.navigation == before.1)
        }
    }

    @Test("What lies under an open menu hears nothing, and Esc closes only the menu")
    func pageUnderMenu() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press(.space)
            // Left of the preview, which lies over the right part of the page (A225).
            try await user.rightClick(.row("AAPL", in: PortfolioTableView.self).part(0.15, 0.5))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            await user.press(.down)
            await user.press("x")
            #expect(user.sees(.kind(KeelMenuView.self)))
            #expect(user.store.selection == .position(id: "AAPL"))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))
            #expect(user.store.overlays.isPeekOpen)
            await user.press(.escape)
            #expect(!user.store.overlays.isPeekOpen)
        }
    }

    @Test("What lies under the order window hears nothing")
    func pageUnderOrderWindow() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("b")
            for key in [Key.space, .down, .right, "a"] { await user.press(key) }
            #expect(user.sees("Buy AAPL"))
            #expect(!user.store.overlays.isPeekOpen)
            #expect(user.store.selection == .position(id: "AAPL"))
        }
    }

    @Test("The bell keeps the arrow keys and Return, and Esc closes only the bell")
    func bell() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press(.space)
            try await user.click(.named("Notifications, "))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            // Space before a bell row is chosen stays in the bell (A170); Down and B stay in the bell too.
            for key in [Key.space, .down, "b"] { await user.press(key) }
            #expect(user.store.selection != .position(id: "MSFT"))
            #expect(user.draft == nil)
            #expect(user.sees(.kind(BellPopoverBodyView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(user.store.overlays.isPeekOpen)
        }
    }

    @Test("A text takes the letters and arrows, and the page none of them")
    func textTakesLetters() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("k", .command)
            try await user.click(.kind(NSTextField.self, in: CommandPalettePopover.self))
            await user.type("bas ")
            #expect(user.keyboardOwner.text == "bas ")
            #expect(user.draft == nil)
            #expect(!user.store.overlays.isPeekOpen)
            await user.press(.escape)
            #expect(user.store.selection == .position(id: "AAPL"))
        }
    }

    // MARK: - One after the other

    @Test("Two quick presses act in their order: S and Return sell nothing yet, B and Esc leave no window")
    func quickPresses() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.pressQuickly([(.down, []), (.down, []), ("b", [])])
            #expect(user.draft?.contract.symbol == "META")
            await user.pressQuickly([("s", []), (.escape, [])])
            #expect(user.draft == nil)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))
        }
    }

    @Test("Two quick presses act in their order, also with the menu bar and the list")
    func quickPressesInList() async throws {
        try await AppUser.opensKeel { user in
            await user.pressQuickly([("2", .command), (.space, [])])
            #expect(user.store.navigation.page == .trade)
            #expect(user.store.overlays.isPeekOpen)
            await user.press(.escape)
            let list = user.symbolsOfList
            try await user.click(.row(list[0], in: ListPaneView.self))
            await user.pressQuickly([(.down, []), (.down, []), (.return, []), ("b", [])])
            #expect(user.store.navigation.activeSymbol == list[2])
            #expect(user.draft?.contract.symbol == list[2])
        }
    }

    @Test("A shortcut of the menu bar acts once")
    func shortcutActsOnce() async throws {
        try await AppUser.opensKeel { user in
            let wasShown = user.store.settings.showSidebar
            await user.press("s", [.command, .control])
            #expect(user.store.settings.showSidebar != wasShown)
        }
    }

    @Test("Esc while a column is dragged puts it back, and a click on the head has not taken the keyboard")
    func escapeWhileDragging() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            let owner = user.keyboardOwner
            let page = user.controller.portfolioPageViewController
            let before = page.tableView.portfolioViewModel.positionsTab.headers.map(\.id)
            let head = Spot.kind(PortfolioStickyHeaderView.self)
            try await user.holdMouse(on: head.part(0.35, 0.5))
            await user.dragPointer(by: CGVector(dx: 260, dy: 0))
            #expect(page.tableView.portfolioViewModel.positionsTab.activeColumnDragLabel != nil)
            #expect(user.keyboardOwner == owner)
            await user.press(.escape)
            #expect(page.tableView.portfolioViewModel.positionsTab.activeColumnDragLabel == nil)
            await user.letGo()
            #expect(page.tableView.portfolioViewModel.positionsTab.headers.map(\.id) == before)
        }
    }

    @Test("Option with an arrow changes the day once, and the order of the sets on Charts only while their tabs have the keyboard")
    func optionArrows() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Charts")
            let tabs = try #require(user.sight.views(of: ChartsSetTabsView.self).first)
            let before = await user.store.chartsGridViewModel().visibleTabSets.map(\.setId)
            user.window.makeFirstResponder(tabs)
            await user.press(.right, .option)
            let after = await user.store.chartsGridViewModel().visibleTabSets.map(\.setId)
            #expect(after != before)
            #expect(Set(after) == Set(before))
            #expect(!user.store.replayEngine.isReplaying)

            try await user.chooses("View", "Trade")
            await user.press(.left, .option)
            #expect(user.store.replayEngine.moment.tradeDayOffset == -1)
        }
    }

    @Test("Locked, a key reaches only the lock screen")
    func lockScreen() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("l", .command)
            #expect(user.store.isLocked)
            for key in Self.keysOfPage { await user.press(key) }
            #expect(user.store.isLocked)
            #expect(user.draft == nil)
            #expect(user.store.selection == .position(id: "AAPL"))
        }
    }
}
