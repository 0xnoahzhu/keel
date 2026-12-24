import AppKit
import Dispatch
import KeelStorage
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelTestSupport
@testable import KeelUI

/// What is typed, undone, clicked or chosen reaches the thing in front and nothing else. The numbers are findings of
/// `docs/dev/reviews/WALK-2.md`.
@Suite("Using the app: only what is in front answers")
@MainActor
struct UsingTheFrontWindowTests {
    // MARK: - Undo while typing

    @Test("N1: Undo and Redo in a field take back what was typed and bring it again", arguments: EditedField.all)
    func undoesTyping(_ edited: EditedField) async throws {
        try await AppUser.opensKeel { user in
            try await edited.open(user)
            #expect(await user.waits { user.keyboardOwner.isEditingText }, "\(user.keyboardOwner)")
            let field = user.keyboardOwner
            await user.press("a", .command)
            let before = field.text
            let typed = edited.typing
            await user.type(typed)
            #expect(field.text == typed)

            // A loop inside Undo would stop the whole test run and say nothing.
            let limit = TimeLimit(seconds: 60, of: "Undo in \(edited.name)")
            defer { limit.ends() }
            var steps = 0
            while field.text != before, steps < typed.count {
                await user.press("z", .command)
                steps += 1
            }
            #expect(field.text == before, "after \(steps) times Undo")
            // The keys of Redo find their command in the menu bar only when they come from a real keyboard.
            for _ in 0..<steps { try await user.chooses("Edit", "Redo") }
            #expect(field.text == typed, "after \(steps) times Redo")
            #expect(user.keyboardOwner == field, "\(user.keyboardOwner)")
            await user.type("5")
            #expect(field.text == typed + "5")
            await user.press("z", .command)
            #expect(field.text != typed + "5")
        }
    }

    // MARK: - Sheets and questions take the whole pointer

    @Test("N2, N3: a right click, another button and the wheel on a sheet or a question do nothing to the page", arguments: CoveringLayer.all)
    func coversThePage(_ layer: CoveringLayer) async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            try await layer.open(user)
            let shown = user.store.tradeChartState.instance(for: ChartInstanceState.mainInstanceId)
            // Over the chart, over the list and over the sheet itself.
            for (x, y) in [(500.0, 260.0), (100, 330), (720, 330), (720, 60)] {
                try await user.rightClick(.at(x, y))
                #expect(user.store.overlays.contextMenu == nil, "right click at \(x), \(y)")
                #expect(!user.sees(.kind(KeelMenuView.self)), "right click at \(x), \(y)")
                try await user.scroll(over: .at(x, y), right: 80, down: 80)
            }
            let now = user.store.tradeChartState.instance(for: ChartInstanceState.mainInstanceId)
            #expect(now.zoomLevel == shown.zoomLevel && now.viewedPart == shown.viewedPart)
            #expect(layer.isOpen(user))
        }
    }

    @Test("N2: a right click beside a popover closes it and opens nothing")
    func rightClickBesideAPopover() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            await user.press("k", .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            try await user.rightClick(.at(500, 300))
            #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))
            #expect(user.store.overlays.contextMenu == nil)
            // Nothing lies above the page any more.
            try await user.rightClick(.at(500, 300))
            #expect(await user.waits { user.store.overlays.contextMenu != nil })
        }
    }

    @Test("A click beside an open menu closes it and does nothing to the page", arguments: ["Indicators", "Measure"])
    func clickBesideAMenu(name: String) async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            // A click on a price of the book opens an order.
            let book = try await user.frame(of: .kind(OrderBookPaneView.self))
            let price = Spot.at(book.minX + 200, book.minY + 105)
            for isRight in [false, true] {
                try await user.click(.named(name))
                #expect(await user.nowSees(.kind(KeelMenuView.self)))
                if isRight { try await user.rightClick(price) } else { try await user.click(price) }
                #expect(await user.nowMisses(.kind(KeelMenuView.self)))
                #expect(user.draft == nil)
            }
            try await user.click(price)
            #expect(await user.waits { user.draft != nil })
        }
    }

    @Test("N85: a click beside a right-click menu only closes it", arguments: ["chart", "list", "positions"])
    func clickBesideARightClickMenu(place: String) async throws {
        try await AppUser.opensKeel { user in
            if place == "chart" { await user.press("2", .command) }
            let spot: Spot = switch place {
            case "chart": .at(700, 400)
            case "list": .row("AAPL", in: ListPaneView.self)
            default: .row("AMD", in: PortfolioTableView.self)
            }
            // Beside the menu lies another row of the list, or the page.
            let row = try await user.frame(of: .row("MSFT", in: ListPaneView.self))
            let beside: Spot = place == "chart" ? .at(row.midX, row.midY) : .at(500, 800)
            try await user.rightClick(spot)
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            let (page, tab, symbol) = (user.store.navigation.page, user.store.portfolioState.activeTab, user.store.navigation.activeSymbol)
            try await user.click(beside)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))
            #expect(user.store.navigation.page == page && user.store.portfolioState.activeTab == tab)
            #expect(user.store.navigation.activeSymbol == symbol)
        }
    }

    @Test("N86: VoiceOver finds the lines of an open menu, knows the ticked and the dimmed ones, and presses them")
    func menusSpeak() async throws {
        try await AppUser.opensKeel { user in
            @MainActor func lines() -> [any NSAccessibilityProtocol] {
                user.window.contentView?.firstSubview(KeelMenuView.self)?.accessibilityChildren()?.compactMap { $0 as? any NSAccessibilityProtocol } ?? []
            }
            try await user.rightClick(.row("AAPL", in: ListPaneView.self))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            let names = lines().compactMap { $0.accessibilityLabel() }
            #expect(names.count > 3 && names.allSatisfy { !$0.isEmpty }, "\(names)")
            #expect(lines().allSatisfy { ($0.accessibilityFrame()).width > 40 })
            // The same line stays the same element, or VoiceOver would lose its place.
            #expect(lines().first === lines().first)
            await user.press(.escape)

            await user.press("2", .command)
            try await user.click("Indicators")
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            let average = try #require(lines().first { $0.accessibilityRole() == .menuItem && $0.accessibilityLabel() == "MA 20" })
            #expect(average.accessibilityValue() as? Int == 1)
            #expect(average.accessibilityPerformPress())
            #expect(await user.waits { !user.store.tradeChartState.enabledMovingAverages.contains(20) })
        }
    }

    struct CoveringLayer: Sendable, CustomTestStringConvertible {
        let name: String
        let open: @MainActor @Sendable (AppUser) async throws -> Void
        let isOpen: @MainActor @Sendable (AppUser) -> Bool

        var testDescription: String { name }

        static let all: [Self] = [
            .init(name: "Question", open: { user in
                try await user.chooses("Trade", "Cancel All Orders…")
                #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            }, isOpen: { $0.store.overlays.confirmationAlert != nil }),
            .init(name: "Order window", open: { user in
                await user.press("b")
                #expect(await user.nowSees(.kind(OrderFormView.self)))
            }, isOpen: { $0.draft != nil }),
            .init(name: "Alert window", open: { user in
                try await user.chooses("Trade", "Add Alert…")
                #expect(await user.waits { user.store.overlays.sheet?.id == "alertwin" })
            }, isOpen: { $0.store.overlays.sheet?.id == "alertwin" }),
            .init(name: "Manage Lists", open: { user in
                try await user.chooses("File", "Manage Lists…")
                #expect(await user.nowSees(.kind(ManageListsSheet.self)))
            }, isOpen: { $0.store.overlays.sheet?.id == WatchlistManageSheetViewModel.sheetId })
        ]
    }

    // MARK: - A command brings what it opens to the front

    @Test(
        "N4: with Settings, Keyboard Shortcuts or About in front, what a command opens in the main window brings it forward",
        arguments: ["settings", "settings.shortcuts", "settings.about"]
    )
    func bringsTheMainWindowForward(from id: String) async throws {
        for act in BringingCommand.all {
            try await AppUser.opensKeel { user in
                var forward = 0
                user.store.bringMainWindowForward = { forward += 1 }
                user.store.openAuxiliaryWindow(id)
                await user.turns(to: try #require(await user.opensWindow(id)))
                #expect(forward == 0)
                try await act.does(user)
                #expect(await user.waits { forward == 1 }, "\(act.name)")
            }
        }
    }

    struct BringingCommand: Sendable {
        let name: String
        let does: @MainActor @Sendable (AppUser) async throws -> Void

        static let all: [Self] = [
            .init(name: "Search") { try await $0.chooses("File", "Search") },
            .init(name: "Trade") { try await $0.chooses("View", "Trade") },
            .init(name: "Charts") { try await $0.chooses("View", "Charts") },
            .init(name: "Buy") { try await $0.chooses("Trade", "Buy NVDA…") },
            .init(name: "Cancel All Orders") { try await $0.chooses("Trade", "Cancel All Orders…") },
            .init(name: "What-If") { try await $0.chooses("Trade", "What-If…") }
        ]
    }

    // MARK: - The buttons of a window that is only ever closed

    @Test("Settings, Keyboard Shortcuts and About show only the button that closes them", arguments: ["settings", "settings.shortcuts", "settings.about"])
    func onlyTheCloseButton(of id: String) async throws {
        try await AppUser.opensKeel { user in
            user.store.openAuxiliaryWindow(id)
            let window = try #require(await user.opensWindow(id))
            #expect(window.standardWindowButton(.closeButton)?.isHidden == false)
            #expect(window.standardWindowButton(.miniaturizeButton)?.isHidden == true)
            #expect(window.standardWindowButton(.zoomButton)?.isHidden == true)
        }
    }

    // MARK: - The keyboard and the lists

    @Test("N5: Delete and Option with the arrows change the list only while its rows have the keyboard")
    func deleteOnAColumnHead() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            try await user.click(.row("NVDA", in: ListPaneView.self))
            let before = user.store.watchlists
            let head = try #require(user.window.contentView?.firstSubview(WatchlistColumnHeaderButtonView.self))
            #expect(user.window.makeFirstResponder(head))
            await user.press(.delete)
            await user.press(.down, .option)
            #expect(user.store.watchlists == before)
            await user.press("1", .command)
            await user.press(.delete)
            #expect(user.store.watchlists == before)

            await user.press("2", .command)
            try await user.click(.row("NVDA", in: ListPaneView.self))
            await user.press(.delete)
            #expect(await user.waits { user.store.watchlists != before })
        }
    }

    @Test("N7: Reset Columns, Undo and Redo of a column change are seen at once")
    func resetsColumns() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            @MainActor func heads() -> [String] {
                user.sight.views(of: WatchlistColumnHeaderButtonView.self, in: user.window.contentView)
                    .sorted { $0.frame.minX < $1.frame.minX }.compactMap { $0.accessibilityLabel() }
            }
            let first = heads()
            let last = try #require(first.last)
            try await user.drag(.named(last, in: ListPaneView.self), by: CGVector(dx: -115, dy: 0))
            #expect(await user.waits { heads() != first })
            let moved = heads()
            try await user.rightClick(.kind(WatchlistColumnHeaderButtonView.self))
            try await user.click(.row("Reset Columns"))
            #expect(await user.waits { heads() == first })
            await user.press("z", .command)
            #expect(await user.waits { heads() == moved })
            try await user.chooses("Edit", "Redo Column Change")
            #expect(await user.waits { heads() == first })
        }
    }

    @Test("N10: VoiceOver finds the symbols, prices and names of the lists, and works them")
    func listsSpeak() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            @MainActor func spoken<Kind: NSView>(_ view: Kind.Type, _ name: String) -> (any NSAccessibilityProtocol)? {
                user.window.contentView?.firstSubview(view)?.spokenElements.first { $0.accessibilityLabel() == name }
            }
            let row = try #require(spoken(ListPaneView.self, "AAPL"))
            let value = try #require(row.accessibilityValue() as? String)
            #expect(value.contains("%") && value.contains("held"), "\(value)")
            #expect(row.accessibilityPerformPress())
            #expect(await user.waits { user.store.navigation.activeSymbol == "AAPL" })
            #expect(await user.waits { spoken(ListPaneView.self, "AAPL")?.isAccessibilitySelected() == true })
            #expect(await user.waits { spoken(ListPaneView.self, "NVDA")?.isAccessibilitySelected() == false })

            let title = try #require(user.window.contentView?.firstSubview(ListPaneView.self)?.spokenElements.first {
                $0.accessibilityLabel() == "Mine" && $0.accessibilityRole() == .popUpButton
            })
            #expect(title.accessibilityPerformPress())
            #expect(await user.waits { spoken(WatchlistPickerPopover.self, "Semis") != nil })
            #expect(await user.waits { spoken(WatchlistPickerPopover.self, "Mine")?.isAccessibilitySelected() == true })
            #expect(await user.waits { spoken(WatchlistPickerPopover.self, "Semis")?.isAccessibilitySelected() == false })
            #expect(spoken(WatchlistPickerPopover.self, "Semis")?.accessibilityValue() as? String == "4 symbols")
            #expect(spoken(WatchlistPickerPopover.self, "Manage Lists…")?.accessibilityPerformPress() == true)
            #expect(await user.waits { spoken(ManageListsSheet.self, "Semis") != nil })
            #expect(spoken(ManageListsSheet.self, "Rename Semis") != nil)
            #expect(spoken(ManageListsSheet.self, "Delete Semis") != nil)
        }
    }

    @Test("N12: the selected symbol keeps a mark while the keyboard is elsewhere")
    func selectedRowWithoutKeyboard() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            try await user.click(.row("AAPL", in: ListPaneView.self))
            await user.press(.tab)
            let list = try #require(user.window.contentView?.firstSubview(ListPaneView.self))
            #expect(user.window.firstResponder !== list)
            let content = try #require(user.window.contentView)
            let picture = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: picture)
            let scale = CGFloat(picture.pixelsWide) / content.bounds.width
            // Above the texts of the row there is only its fill.
            var fills: [NSColor?] = []
            for symbol in ["AAPL", "MSFT", "NVDA"] {
                let frame = try await user.frame(of: .row(symbol, in: ListPaneView.self))
                fills.append(picture.colorAt(x: Int(frame.midX * scale), y: Int((frame.minY + 3) * scale)))
            }
            #expect(fills[0] != fills[1])
            #expect(fills[1] == fills[2])
        }
    }

    @Test("Esc in the field of a popover closes it and leaves no mark of a field behind")
    func escapeInAPopover() async throws {
        try await AppUser.opensKeel { user in
            user.store.togglePopover("palette")
            _ = await user.store.handleKeyEvent(KeyInputEvent(key: .escape, isEditingText: true))
            #expect(user.store.overlays.popover == nil)
            #expect(!user.store.overlays.isTextInputFocused)
        }
    }

    @Test("A long note in the bell, on Charts and in the column chooser is read to its end", arguments: LongNote.all)
    func readsLongNotes(_ place: LongNote) async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            try await place.open(user)
            let text = String(repeating: "A sentence that is longer than the room beside its buttons. ", count: 5)
            await user.store.undoStack.postNote(in: place.area, text: text, kind: .warning)
            await user.store.refreshT16UndoAndWatchlists()
            let found = try await user.finds(.kind(place.container)).view
            // On Charts the note lies beside the tabs of the sets, on the page.
            let container = try #require(place.area == .lists ? found.superview : found)
            #expect(await user.waits { (container.firstSubview(KeelNoteBarView.self)?.bounds.height ?? 0) > 0 })
            let bar = try #require(container.firstSubview(KeelNoteBarView.self))
            #expect(bar.preferredHeight(forWidth: bar.bounds.width) > bar.intrinsicContentSize.height)
            #expect(bar.bounds.height >= bar.preferredHeight(forWidth: bar.bounds.width))
            #expect(container.bounds.contains(container.convert(bar.bounds, from: bar)))
        }
    }

    struct LongNote: Sendable, CustomTestStringConvertible {
        let name: String
        let area: UndoArea
        let container: NSView.Type
        let open: @MainActor @Sendable (AppUser) async throws -> Void

        var testDescription: String { name }

        static let all: [Self] = [
            .init(name: "Bell", area: .notifications, container: BellPopoverBodyView.self) { user in
                user.store.togglePopover("notifications.bell")
            },
            .init(name: "Charts", area: .lists, container: ChartsSetTabsView.self) { user in
                await user.press("3", .command)
                try await user.chooses("View", "Hide Sidebar")
            },
            .init(name: "Column chooser", area: .columns, container: ColumnChooserPopover.self) { try await $0.click("Columns…") }
        ]
    }

    /// A field of the app, and the way a person gets into it.
    struct EditedField: Sendable, CustomTestStringConvertible {
        let name: String
        var typing = "aap"
        let open: @MainActor @Sendable (AppUser) async throws -> Void

        var testDescription: String { name }
    }
}

/// Ends the test process when the app does not answer any more: nothing on the main thread could.
private final class TimeLimit: Sendable {
    private let timer: any DispatchSourceTimer & Sendable

    init(seconds: Int, of what: String) {
        timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + .seconds(seconds))
        timer.setEventHandler { fatalError("\(what) did not come back within \(seconds) seconds") }
        timer.resume()
    }

    func ends() { timer.cancel() }
}

extension UsingTheFrontWindowTests.EditedField {
    private typealias Opening = UsingTheKeyboardTests.Opening

    static let all: [Self] = [
        .init(name: "Search panel") { await $0.press("k", .command) },
        .init(name: "Search panel, an order", typing: "buy 10 aapl") { await $0.press("k", .command) },
        .init(name: "Add field of the list") { await $0.press("a") },
        .init(name: "Name of a list") { try await $0.chooses("File", "New List…") },
        .init(name: "Name in Manage Lists") { user in
            try await user.chooses("File", "Manage Lists…")
            try await user.click(.kind(KeelIconButton.self, in: ManageListsSheet.self))
        },
        .init(name: "Quantity of an order", typing: "250") { user in
            try await user.click(Opening.positions())
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
        },
        .init(name: "Limit price of an order", typing: "183.5") { user in
            try await user.click(Opening.positions())
            await user.press("b")
            try await user.click(.named("Limit price", in: OrderFormView.self))
        },
        .init(name: "Price in the Modify popover", typing: "135") { user in
            try await user.click("Orders 4")
            let row = Spot.row("AAPL", in: PortfolioTableView.self)
            try await user.hover(over: row)
            try await user.click(row.part(0.886, 0.5))
            #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
        },
        .init(name: "Move of What-If", typing: "-7") { user in
            try await user.chooses("Trade", "What-If…")
            try await user.click(.kind(NSTextField.self, in: WhatIfStressView.self))
        },
        .init(name: "Note of an alert") { user in
            try await user.chooses("Trade", "Add Alert…")
            let window = try #require(user.sight.views(of: AlertWindowBodyView.self).first)
            let note = try #require(user.sight.views(of: KeelTextField.self, in: window).last)
            try await user.click(.view(note))
        },
        .init(name: "Number of an alert", typing: "193.25") { user in
            try await user.chooses("Trade", "Add Alert…")
            try await user.click(.kind(AlertInputField.self))
        },
        .init(name: "Add a chart") { user in
            try await user.chooses("View", "Charts")
            try await user.click("Add Symbol")
        },
        .init(name: "Shortcuts search", typing: "lock") { user in
            await user.press("?")
            await user.turns(to: try #require(await user.opensWindow("settings.shortcuts")))
        },
        .init(name: "Stock for the lock screen") { user in
            try await UsingTheKeyboardTests.Opening.toPrivacy(user)
            try await user.click(.kind(KeelIconButton.self, in: LockScreenStocksView.self))
        },
        .init(name: "Market strip") { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let card = try #require(user.window.contentView?.firstSubview(MarketStripReorderView.self))
            card.scrollToVisible(card.bounds)
            await user.settle()
            try await user.click(.named("Add\u{2026}", in: MarketStripReorderView.self))
        },
        .init(name: "PIN", typing: "1357") { user in
            try await UsingTheKeyboardTests.Opening.toPrivacy(user)
            try await user.click("Change PIN…")
        },
    ]
}

extension NSView {
    func firstSubview<Kind: NSView>(_ kind: Kind.Type) -> Kind? {
        if let found = self as? Kind { return found }
        return subviews.lazy.filter { !$0.isHidden }.compactMap { $0.firstSubview(kind) }.first
    }

    /// Everything that VoiceOver finds in this view.
    var spokenElements: [any NSAccessibilityProtocol] {
        var found: [any NSAccessibilityProtocol] = []
        func collect(_ element: Any) {
            guard let element = element as? any NSAccessibilityProtocol, (element as? NSView)?.isHidden != true else { return }
            found.append(element)
            element.accessibilityChildren()?.forEach(collect)
        }
        collect(self)
        return found
    }
}
