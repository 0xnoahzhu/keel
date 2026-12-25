import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelTestSupport
@testable import KeelUI

/// Whatever opens can be typed into at once, and when it closes the person goes on where they were. Everything that opens belongs in the
/// table `Opening`. The numbers are findings of `docs/dev/reviews/WALK-1.md`.
@Suite("Using the app: what opens takes the keyboard and gives it back")
@MainActor
struct UsingTheKeyboardTests {
    @Test("What opens has the keyboard, a letter arrives in it, Esc closes it alone and the keyboard is back", arguments: Opening.all)
    func opensAndCloses(_ opening: Opening) async throws {
        try await AppUser.opensKeel { user in
            try await opening.goThere(user)
            if let owner = opening.owner { try await user.click(owner()) }
            let before = user.keyboardOwner
            #expect(before.responder is NSView)
            #expect(!user.sees(.kind(opening.surface, in: opening.container)))
            let page = user.store.navigation.page

            try await opening.open(user)
            #expect(await user.nowSees(.kind(opening.surface, in: opening.container)))
            #expect(user.keyboardOwner.isIn(opening.surface), "\(user.keyboardOwner)")
            if opening.hasField {
                #expect(user.keyboardOwner.isEditingText, "\(user.keyboardOwner)")
                await user.type("7")
                #expect(user.keyboardOwner.text == "7")
            }
            #expect(user.sees(.kind(opening.surface, in: opening.container)))
            #expect(user.draft == nil || opening.surface == OrderFormView.self)

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(opening.surface, in: opening.container)))
            #expect(user.keyboardOwner == before, "\(user.keyboardOwner) instead of \(before)")
            #expect(user.store.navigation.page == page)
            #expect(user.window.contentView?.window != nil)
        }
    }

    // MARK: - The search panel and the lists

    @Test("S13: Command-F opens the search panel empty")
    func findOpensEmpty() async throws {
        try await AppUser.opensKeel { user in
            await user.press("f", .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            #expect(user.keyboardOwner.text == "")
        }
    }

    @Test("O6, O7: a click in the search field of the toolbar opens the panel, empty every time; Return opens the symbol")
    func toolbarSearch() async throws {
        try await AppUser.opensKeel { user in
            for _ in 0..<2 {
                try await user.click(.kind(KeelSearchField.self))
                #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
                #expect(user.keyboardOwner.text == "")
                await user.type("aapl")
                #expect(user.keyboardOwner.text == "aapl")
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))
            }
            // The table had the keyboard before, and the panel gives it back; a key of the page that opens then works at once.
            try await user.click(Opening.positions())
            try await user.click(.kind(KeelSearchField.self))
            await user.type("aapl")
            await user.press(.return)
            #expect(await user.waits { user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "AAPL" })
            #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))
            await user.press("b")
            #expect(await user.waits { user.draft?.contract.symbol == "AAPL" })
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.isKeyboardInOrderWindow)
        }
    }

    @Test("S29: Down goes through the results of the add field, and Return adds the highlighted one")
    func walksAddResults() async throws {
        try await AppUser.opensKeel { user in
            let before = user.symbolsOfList
            await user.press("a")
            await user.type("A")
            #expect(await user.waits { (user.addResults?.rows.count ?? 0) > 2 })
            let first = user.addResults?.highlightedCandidateSymbol
            await user.press(.down)
            let second = user.addResults?.highlightedCandidateSymbol
            #expect(second != nil && second != first)
            await user.press(.return)
            #expect(await user.waits { user.symbolsOfList == before + [second ?? ""] })
        }
    }

    @Test("S3: a name that is edited is kept when the person clicks elsewhere")
    func leavingKeepsName() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("File", "New List…")
            await user.type("Watch")
            try await user.click(.at(800, 700))
            #expect(await user.waits { user.store.watchlists.contains { $0.name == "Watch" } })
            #expect(await user.nowMisses(.kind(NSTextField.self, in: ListPaneView.self)))
        }
    }

    @Test("C16: New List… on the Charts page takes the name at once")
    func newListOnCharts() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Charts")
            try await user.chooses("File", "New List…")
            await user.type("Tech")
            await user.press(.return)
            #expect(await user.waits { user.store.watchlists.contains { $0.name == "Tech" } })
        }
    }

    // MARK: - Orders

    @Test("P6, O19: the Modify popover takes a price at once, and Tab goes on to the quantity without submitting")
    func modifyPopover() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            let row = Spot.row("AAPL", in: PortfolioTableView.self)
            try await user.hover(over: row)
            try await user.click(row.part(0.886, 0.5))
            #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
            #expect(user.keyboardOwner.isEditingText && user.keyboardOwner.isIn(ModifyOrderPopover.self))
            let price = user.keyboardOwner
            await user.type("135")
            #expect(price.text == "135")
            await user.press(.tab)
            #expect(user.sees(.kind(ModifyOrderPopover.self)))
            #expect(user.keyboardOwner.isEditingText && user.keyboardOwner.isIn(ModifyOrderPopover.self))
            #expect(user.keyboardOwner != price)
            await user.press(.tab, .shift)
            #expect(user.keyboardOwner == price)
        }
    }

    @Test("N87: Tab goes round through the whole window and comes back where it began, and with Shift the other way", arguments: ["1", "2", "3", "n"], [900.0, 600])
    func tabGoesRound(page: Character, height: Double) async throws {
        try await AppUser.opensKeel(width: height == 900 ? 1440 : 960, height: height) { user in
            await user.press(Key(page), page == "n" ? [.command, .shift] : .command)
            await user.settle()
            await user.press(.tab)
            let first = user.keyboardOwner
            var round = [first]
            while round.count < 90 {
                await user.press(.tab)
                #expect(user.keyboardOwner.responder !== user.window, "after \(round.last.map(String.init(describing:)) ?? "")")
                if user.keyboardOwner == first { break }
                round.append(user.keyboardOwner)
            }
            #expect(user.keyboardOwner == first, "\(round)")
            #expect(round.contains { $0.isIn(KeelSearchField.self) }, "the toolbar is part of it")
            #expect(round.contains { $0.isIn(ListPaneView.self) }, "the list too")
            let pageView: NSView = switch page {
            case "1": user.controller.portfolioPageViewController.view
            case "2": user.controller.tradePageViewController.mainView
            case "3": user.controller.chartsPageViewController.gridView
            default: user.controller.notificationsPageViewController.view
            }
            #expect(round.contains { ($0.responder as? NSView)?.isDescendant(of: pageView) == true }, "and the page: \(round)")
            for expected in round.reversed() {
                await user.press(.tab, .shift)
                #expect(user.keyboardOwner == expected)
            }
        }
    }

    @Test("O3: from the first field of the order window Tab reaches Review and comes round, and never leaves the window")
    func tabInOrderWindow() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(Opening.positions())
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.keyboardOwner.isEditingText)
            await user.type("10")
            #expect(await user.waits { user.draft?.quantity == 10 })
            let names = await user.goesRoundWithTab()
            #expect(names.first == "Quantity" && names.last == "Quantity", "\(names)")
            #expect(names.contains("Limit price") && names.contains("Time in force"), "\(names)")
            #expect(names.contains("Extended hours") && names.contains("More from IB"), "\(names)")
            #expect(names.contains { $0.hasPrefix("Review") }, "\(names)")
            #expect(user.draft?.quantity == 10)
            let back = await user.goesRoundWithTab(.shift)
            #expect(back == names.reversed(), "\(back)")
        }
    }

    @Test("O3: Review and Confirm are reached without the mouse, and Cancel leads back to where one came from")
    func tabInReview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(Opening.positions())
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.type("10")
            #expect(await user.goesWithTab(to: "Review"))
            await user.press(.space)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.isKeyboardInOrderWindow, "\(user.keyboardOwner)")
            #expect(await user.goesWithTab(to: "Cancel"))
            await user.press(.space)
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.controlName.hasPrefix("Review"), "\(user.keyboardOwner)")
            await user.press(.space)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let title = user.controlName
            #expect(await user.goesWithTab(to: "Confirm"), "\(title)")
        }
    }

    @Test("O3: the menu of order types has the keyboard, and choosing gives it back to the button")
    func orderTypeMenu() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(Opening.positions())
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(await user.goesWithTab(to: "Order type"))
            await user.press(.space)
            #expect(await user.nowSees(.kind(OrderTypeMenuView.self)))
            #expect(user.keyboardOwner.isIn(OrderTypeMenuView.self), "\(user.keyboardOwner)")
            await user.press(.return)
            #expect(await user.nowMisses(.kind(OrderTypeMenuView.self)))
            #expect(user.controlName.hasPrefix("Order type"), "\(user.keyboardOwner)")
        }
    }

    @Test("A137: the day on which a GTD order ends is chosen with the keyboard alone, and its button has the keyboard again afterwards")
    func goodTillDate() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(Opening.positions())
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.click(.named("GTD", in: OrderFormView.self))
            #expect(await user.waits { user.draft?.tif == .gtd })
            let days = try #require(user.controller.orderWindowSheetController.currentTicketViewModel).timeInForce.dates
            #expect(days.count == 10 && days[4].isSelected, "\(days.map(\.title))")
            #expect(await user.goesWithTab(to: "Good till"))
            await user.press(.space)
            #expect(await user.nowSees(.kind(OrderGoodTillDatePopover.self)))
            // There is no row above the first one: the choice stays where it is, and the next day is one step to the right.
            for key in [Key.up, .right, .down, .left] { await user.press(key) }
            await user.press(.return)
            #expect(await user.nowMisses(.kind(OrderGoodTillDatePopover.self)))
            #expect(user.draft?.goodTillDate == days[4].date.yyyymmdd, "\(user.draft?.goodTillDate ?? "none")")
            #expect(user.controlName.hasPrefix("Good till"), "\(user.keyboardOwner)")
            await user.press(.space)
            for key in [Key.right, .down] { await user.press(key) }
            await user.press(.return)
            #expect(user.draft?.goodTillDate == days[5].date.yyyymmdd, "\(user.draft?.goodTillDate ?? "none")")
        }
    }

    // MARK: - The option chain

    @Test("T9: the option chain has the keyboard when it opens, and Right goes from date to date, also after a click on a cell")
    func arrowsInChain() async throws {
        try await AppUser.opensKeel(height: 600) { user in
            try await user.chooses("View", "Trade")
            // Every step of the market brings the Greeks of all contracts in sight; here only the keys count.
            user.marketMoves = false
            try await user.click("Options")
            #expect(await user.nowSees(.kind(OptionChainTableView.self)))
            #expect(await user.waits { user.keyboardOwner.isIn(OptionChainTableView.self) })
            var dates = [user.chainDate]
            for step in 0..<3 {
                if step == 1 { try await user.click(.kind(OptionChainTableView.self).part(0.3, 0.5)) }
                await user.press(.right)
                #expect(await user.waits { user.chainDate != dates.last })
                #expect(user.keyboardOwner.isIn(OptionChainTableView.self), "\(user.keyboardOwner)")
                dates.append(user.chainDate)
            }
            #expect(Set(dates).count == 4, "\(dates)")
        }
    }

    // MARK: - PIN and lock screen

    @Test("A9, A10, S22: the PIN sheet has its first field ready, Tab goes to the next one, and the whole box takes a click")
    func pinSheet() async throws {
        try await AppUser.opensKeel { user in
            try await Opening.toPrivacy(user)
            try await user.click("Change PIN…")
            #expect(await user.nowSees(.kind(ChangePinSheet.self)))
            let sheet = try #require(user.sight.views(of: ChangePinSheet.self).first as? ChangePinSheet)
            let fields = [sheet.currentPinField, sheet.newPinField, sheet.repeatPinField]
            for field in fields {
                #expect(user.keyboardOwner.responder === field)
                await user.type("135790")
                #expect(user.keyboardOwner.text?.count == 6)
                await user.press(.tab)
            }
            #expect(fields.allSatisfy { $0.stringValue == "135790" })
            for field in fields.reversed() {
                let frame = try await user.frame(of: .view(field))
                try await user.click(.at(frame.minX - 5, frame.midY))
                #expect(user.keyboardOwner.responder === field)
                try await user.click(.at(frame.midX, frame.maxY + 3))
                #expect(user.keyboardOwner.responder === field)
            }
        }
    }

    @Test("A12: the field of Reset Keel takes typing at once")
    func resetKeel() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(Opening.positions())
            await user.press("l", .command)
            try await user.click("Forgot PIN?")
            #expect(await user.nowSees(.kind(ResetKeelDialog.self)))
            await user.type("RESET")
            #expect(user.keyboardOwner.isIn(ResetKeelDialog.self))
            #expect(user.keyboardOwner.text == "RESET")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ResetKeelDialog.self)))
            #expect(user.store.isLocked)
            #expect(!user.keyboardOwner.isIn(PortfolioTableView.self))
        }
    }

    @Test("A13, A27: a stock for the lock screen is typed at once, Return adds it, and Delete takes it out again")
    func lockStock() async throws {
        try await AppUser.opensKeel { user in
            try await Opening.toPrivacy(user)
            let before = user.lockStocks
            try await user.click("Add a symbol")
            await user.type("nflx")
            #expect(user.keyboardOwner.text == "nflx")
            await user.waits(.milliseconds(500))
            await user.press(.return)
            #expect(await user.waits { user.lockStocks == before + ["NFLX"] })
            #expect(user.keyboardOwner.isIn(LockStocksListBoxView.self), "\(user.keyboardOwner)")
            await user.press(.delete)
            #expect(await user.waits { user.lockStocks == before })
            await user.press(.escape)
            #expect(await user.waits { user.store.auxiliaryWindow("settings") == nil })
        }
    }

    /// One thing that can be opened.
    struct Opening: Sendable, CustomTestStringConvertible {
        let name: String
        let surface: NSView.Type
        var container: NSView.Type?
        var hasField = true
        /// Who has the keyboard before.
        var owner: (@MainActor @Sendable () -> Spot)?
        var goThere: @MainActor @Sendable (AppUser) async throws -> Void = { _ in }
        let open: @MainActor @Sendable (AppUser) async throws -> Void

        var testDescription: String { name }
    }
}

extension UsingTheKeyboardTests.Opening {
    typealias Way = @MainActor @Sendable (AppUser) async throws -> Void

    static let all: [Self] = portfolio + trade + charts + settings

    private static let portfolio: [Self] = [
        .init(name: "Search panel, Command-K", surface: CommandPalettePopover.self, owner: positions) { await $0.press("k", .command) },
        .init(name: "Search panel, Command-F", surface: CommandPalettePopover.self, owner: positions) { await $0.press("f", .command) },
        .init(name: "Search panel, click", surface: CommandPalettePopover.self, owner: positions) {
            try await $0.click(.kind(KeelSearchField.self))
        },
        .init(name: "Add field of a list, key A", surface: EmbeddedTextInputField.self, container: ListPaneView.self, owner: positions) { await $0.press("a") },
        .init(name: "Add field of a list, click", surface: EmbeddedTextInputField.self, container: ListPaneView.self, owner: positions) {
            try await $0.click("Add Symbol…")
        },
        .init(name: "Manage Lists", surface: ManageListsSheet.self, hasField: false, owner: positions) {
            try await $0.chooses("File", "Manage Lists…")
        },
        .init(name: "Lists", surface: WatchlistPickerPopover.self, hasField: false, owner: { .row("AAPL", in: ListPaneView.self) }) {
            try await $0.click($0.inListPane(60, 18))
        },
        .init(name: "Columns", surface: ColumnChooserPopover.self, owner: positions) { try await $0.click("Columns…") },
        .init(name: "Order window", surface: OrderFormView.self, hasField: false, owner: positions) { await $0.press("b") },
        .init(name: "Bell", surface: BellPopoverBodyView.self, hasField: false, owner: positions) {
            try await $0.click("Notifications, 3 unread, needs attention")
        },
    ]

    private static let trade: [Self] = [
        .init(name: "Day to replay", surface: ReplayCalendarPopover.self, hasField: false, owner: chart, goThere: toTrade) {
            try await $0.click(.kind(KeelButton.self, in: ReplayTimelineBarView.self))
        },
        .init(name: "Intervals", surface: ChartIntervalPopover.self, hasField: false, owner: chart, goThere: toTrade) {
            try await $0.click(.named("More", in: ChartToolbarView.self))
        },
        .init(name: "New alert", surface: AlertWindowBodyView.self, hasField: false, owner: chart, goThere: toTrade) {
            try await $0.click("Alert…")
        },
    ]

    private static let charts: [Self] = [
        .init(name: "Columns of the option chain", surface: OptionColumnChooserPopover.self, hasField: false, goThere: {
            try await toTrade($0)
            try await $0.click("Options")
            #expect(await $0.nowSees(.kind(OptionChainTableView.self)))
        }) { try await $0.click("Columns") },
        .init(name: "Add a chart", surface: ChartsAddSymbolPopover.self, owner: { .kind(MultiChartGridView.self).part(0.1, 0.1) }, goThere: {
            try await $0.chooses("View", "Charts")
        }) { try await $0.click("Add Symbol") },
    ]

    private static let settings: [Self] = [
        .init(name: "Change PIN", surface: ChangePinSheet.self, goThere: toPrivacy) { try await $0.click("Change PIN…") },
        // Its button has the keyboard afterwards, whoever had it before (`A120`).
        .init(name: "Stock for the lock screen", surface: KeelPopoverView.self, goThere: {
            try await toPrivacy($0)
            try #require($0.window.contentView?.firstSubview(LockScreenStocksView.self)).plusButton.takeKeyboard()
        }) {
            try await $0.click(.kind(KeelIconButton.self, in: LockScreenStocksView.self))
        },
    ]

    static let positions: @MainActor @Sendable () -> Spot = { .row("NVDA", in: PortfolioTableView.self) }
    private static let chart: @MainActor @Sendable () -> Spot = { .kind(ChartCanvasView.self).part(0.5, 0.2) }
    private static let toTrade: Way = { try await $0.chooses("View", "Trade") }

    static let toPrivacy: Way = { user in
        await user.press(",", .command)
        await user.turns(to: try #require(await user.opensWindow("settings")))
        for _ in 0..<3 { await user.press(.down) }
    }
}

extension AppUser {
    fileprivate var addResults: AddSymbolPopover? { controller.addSymbolPopoverView }

    fileprivate var lockStocks: [String] { store.lockSymbols?.userSymbols.map(\.symbol) ?? [] }

    fileprivate var chainDate: String? { controller.tradePageViewController.optionChainViewController.viewModel.expiryId }

    /// The control with the keyboard, by the words on it.
    fileprivate var controlName: String {
        (keyboardOwner.responder as? KeelButton)?.title ?? keyboardOwner.name
    }

    /// Presses Tab until the keyboard is where it began, and tells what it passed.
    fileprivate func goesRoundWithTab(_ modifiers: NSEvent.ModifierFlags = []) async -> [String] {
        var names = [controlName]
        repeat {
            await press(.tab, modifiers)
            #expect(isKeyboardInOrderWindow, "\(keyboardOwner)")
            names.append(controlName)
        } while names.last != names.first && names.count < 40
        return names
    }

    /// Presses Tab until a control with these words has the keyboard.
    fileprivate func goesWithTab(to words: String) async -> Bool {
        for _ in 0..<30 where !controlName.hasPrefix(words) {
            await press(.tab)
            #expect(isKeyboardInOrderWindow, "\(keyboardOwner)")
        }
        return controlName.hasPrefix(words)
    }

    fileprivate var isKeyboardInOrderWindow: Bool {
        (keyboardOwner.responder as? NSView)?.isDescendant(of: controller.orderWindowSheetController.view) == true
    }
}

