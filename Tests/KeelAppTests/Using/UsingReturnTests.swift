import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A symbol and Return, struck in one go, with a broker that answers as late as the Gateway does (`PLAN.md` A54).
///
/// `AppUser.type` gives the app its turn after every key and never shows what these tests look for: they strike the keys with
/// `pressQuickly`.
@Suite("Using the app: Return takes what stands in the field")
@MainActor
struct UsingReturnTests {
    /// One of the five fields in which a symbol is typed.
    struct Field: Sendable, CustomTestStringConvertible {
        let name: String
        let opens: @MainActor @Sendable (AppUser) async throws -> Void
        /// The same when it has closed behind the symbol; nil for a field that stays for the next one.
        var opensAgain: (@MainActor @Sendable (AppUser) async throws -> Void)?
        /// A symbol that Keel knows and that is not in the field's list; nil where IB is asked for every symbol.
        var known: String?
        /// What it has opened or added so far.
        let taken: @MainActor @Sendable (AppUser) -> [String]
        /// The text that stands in it; nil when it is closed.
        let text: @MainActor @Sendable (AppUser) -> String?
        /// Whether it says that Keel is still searching.
        let saysSearching: @MainActor @Sendable (AppUser) -> Bool

        var testDescription: String { name }
    }

    private nonisolated static let panel = Field(
        name: "search panel",
        opens: { await $0.press("k", .command) },
        opensAgain: { await $0.press("k", .command) },
        known: "amd",
        taken: { $0.store.navigation.page == .trade ? [$0.store.navigation.activeSymbol] : [] },
        text: { $0.store.overlays.popover?.id == "palette" ? $0.panel.queryText : nil },
        saysSearching: { ($0.panel.viewModel?.searchingText ?? $0.panel.viewModel?.emptyText) == "Searching IB\u{2026}" }
    )
    private nonisolated static let list = Field(
        name: "add field of a list",
        opens: { await $0.press("a") },
        known: "vix",
        taken: { $0.symbolsOfList },
        text: { $0.store.watchlistUIState.isAddFieldActive ? $0.store.watchlistUIState.addQuery : nil },
        saysSearching: { user in
            guard let results = user.controller.addSymbolPopoverView else { return false }
            return (results.rows.isEmpty ? results.emptyText : results.searchingText) == "Searching IB\u{2026}"
        }
    )
    private nonisolated static let charts = Field(
        name: "Add Symbol of Charts",
        opens: { user in
            try await user.chooses("View", "Charts")
            try await user.click(.named("Add Symbol"))
        },
        taken: { $0.symbolsOfList },
        text: { $0.store.overlays.popover?.id == ChartsAddSymbolPopoverViewModel.popoverId ? $0.store.chartsGridState.addQuery : nil },
        saysSearching: { $0.controller.chartsPageViewController.addPopover.viewModel.statusText == "Searching\u{2026}" }
    )
    private nonisolated static let lockStocks = Field(
        name: "lock screen stocks",
        opens: { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            for _ in 0..<3 { await user.press(.down) }
            try await user.click("Add a symbol")
        },
        opensAgain: { try await $0.click("Add a symbol") },
        taken: { $0.store.lockSymbols?.userSymbols.map(\.symbol) ?? [] },
        text: { user in
            let stocks = user.controller.settingsWindowController.viewModel.lockStocks
            return stocks.isSearchOpen ? stocks.searchText : nil
        },
        saysSearching: { $0.controller.settingsWindowController.viewModel.lockStocks.searchState == .searching("Searching\u{2026}") }
    )
    private nonisolated static let strip = Field(
        name: "symbols of the market strip",
        opens: { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let editor = try #require(user.window.contentView?.firstSubview(MarketStripReorderView.self))
            editor.scrollToVisible(editor.bounds)
            await user.settle()
            try await user.click(.kind(NSTextField.self, in: MarketStripReorderView.self))
        },
        known: "spy",
        taken: { $0.store.settings.marketStripSymbols },
        text: { $0.controller.settingsWindowController.viewModel.marketStrip.fieldText.lowercased() },
        saysSearching: { $0.controller.settingsWindowController.viewModel.marketStrip.addOffReason == "Searching\u{2026}" }
    )

    nonisolated static let fields = [panel, list, charts, lockStocks, strip]

    private func inEach(
        _ field: Field, answers: SimulatedBroker.SearchManner = .takes(.seconds(1)),
        _ work: @MainActor (AppUser, _ before: [String]) async throws -> Void
    ) async throws {
        try await AppUser.opensKeel { user in
            try await field.opens(user)
            await user.broker.answerSearches(answers)
            try await work(user, field.taken(user))
        }
    }

    // MARK: - In one go

    @Test("V and Return is Visa, not VIX, which Keel knows already; MU is found though Keel never met it", arguments: fields)
    func inOneGo(_ field: Field) async throws {
        try await inEach(field) { user, _ in
            for symbol in ["V", "MU"] {
                if symbol == "MU" { try await field.opensAgain?(user) }
                let before = field.taken(user)
                await user.strikes(symbol.lowercased(), .return)
                #expect(field.taken(user) == before, "nothing is taken before IB has answered")
                #expect(field.saysSearching(user), "\(symbol)")
                #expect(await user.waits { field.taken(user).contains(symbol) }, "\(symbol)")
                #expect(Set(field.taken(user)).subtracting(before) == [symbol])
            }
        }
    }

    @Test("a symbol that Keel knows is taken at once", arguments: fields.filter { $0.known != nil })
    func knownSymbol(_ field: Field) async throws {
        try await inEach(field, answers: .never) { user, before in
            let known = try #require(field.known)
            await user.strikes(known, .return)
            #expect(Set(field.taken(user)).subtracting(before) == [known.uppercased()])
        }
    }

    // MARK: - What ends the wait

    @Test("a late answer, no answer, a refusal, another letter and Esc: nothing opens and nothing is added by itself", arguments: fields)
    func nothingByItself(_ field: Field) async throws {
        try await inEach(field) { user, before in
            // Each time another text: an answer that has come once is kept.
            for (text, manner) in [
                ("v", SimulatedBroker.SearchManner.takes(.seconds(7))), ("vi", .refused(code: 354, reason: "No permission")), ("mu", .never)
            ] {
                await user.broker.answerSearches(manner)
                await user.press("a", .command)
                await user.strikes(text, .return)
                await user.waits(.seconds(9))
                #expect(field.taken(user) == before, "\(manner)")
                #expect(field.text(user) == text, "the field stays as it was: \(manner)")
            }
            await user.broker.answerSearches(.takes(.seconds(1)))
            await user.press("a", .command)
            await user.strikes("m", .return)
            await user.strikes("s")
            await user.waits(.seconds(4))
            #expect(field.taken(user) == before)
            #expect(field.text(user) == "ms")

            await user.press("a", .command)
            await user.strikes("ma", .return)
            await user.press(.escape)
            #expect((field.text(user) ?? "").isEmpty)
            await user.waits(.seconds(4))
            #expect(field.taken(user) == before)
        }
    }

    @Test("a click, a lost connection and the lock end the wait", arguments: ["click", "connection", "lock"])
    func otherEnds(_ end: String) async throws {
        try await inEach(Self.panel) { user, before in
            await user.strikes("v", .return)
            #expect(user.store.heldReturn.isHeld(in: .palette))
            switch end {
            case "click": try await user.click(.kind(CommandPalettePopover.self).part(0.5, 0.02))
            case "connection": await user.store.setSimulatedConnection(up: false)
            default: #expect(await user.store.lockWorkspace())
            }
            #expect(!user.store.heldReturn.isHeld(in: .palette))
            await user.waits(.seconds(3))
            #expect(Self.panel.taken(user) == before)
        }
    }

    @Test("a click in the Settings window and the closing of that window end the wait", arguments: [lockStocks, strip])
    func settingsWindow(_ field: Field) async throws {
        try await inEach(field) { user, before in
            await user.strikes("v", .return)
            #expect(user.store.heldReturn.isHeld(in: field.name == Self.strip.name ? .marketStrip : .lockStocks))
            try await user.click(.at(300, 12))
            #expect(!user.store.keyAnswers.heldReturn.isHeld(in: .marketStrip) && !user.store.heldReturn.isHeld(in: .lockStocks))
            await user.waits(.seconds(3))
            #expect(field.taken(user) == before)
        }
        try await inEach(field) { user, before in
            await user.strikes("v", .return)
            await user.press("w", .command)
            await user.waits(.seconds(3))
            #expect(field.taken(user) == before)
        }
    }

    @Test("a click in the floating preview ends the wait")
    func floatingPreview() async throws {
        try await inEach(Self.panel) { user, _ in
            let preview = PeekFloatingPanel(contentRect: CGRect(x: 0, y: 0, width: 520, height: 400))
            preview.heldReturn = user.store.heldReturn
            await user.strikes("v", .return)
            #expect(user.store.heldReturn.isHeld(in: .palette))
            let click = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: CGPoint(x: 100, y: 100), modifierFlags: [], timestamp: 0,
                windowNumber: preview.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            preview.sendEvent(click)
            #expect(!user.store.heldReturn.isHeld(in: .palette))
        }
    }

    @Test("a refused search says so below the rows that Keel knows", arguments: [panel, list])
    func refusalBesideRows(_ field: Field) async throws {
        try await inEach(field, answers: .refused(code: 354, reason: "No permission")) { user, before in
            await user.strikes("vi", .return)
            await user.waits(.seconds(2))
            #expect(field.taken(user) == before)
            let line = field.name == Self.panel.name ? user.panel.viewModel?.searchingText : user.controller.addSymbolPopoverView?.searchingText
            #expect(line?.contains("No permission") == true, "\(line ?? "nothing")")
        }
    }

    @Test("a symbol typed while the connection was away is asked for when Return comes after it is back", arguments: [panel, list])
    func afterAnOutage(_ field: Field) async throws {
        try await inEach(field) { user, before in
            await user.store.setSimulatedConnection(up: false)
            await user.strikes("v")
            await user.waits(.seconds(2))
            await user.store.setSimulatedConnection(up: true)
            await user.waits(.seconds(1))
            await user.strikes("", .return)
            #expect(await user.waits { field.taken(user).contains("V") })
            #expect(Set(field.taken(user)).subtracting(before) == ["V"])
        }
    }

    // MARK: - A row that was chosen

    @Test("after an arrow key Return takes the highlighted row", arguments: fields.dropLast())
    func arrowKey(_ field: Field) async throws {
        try await inEach(field, answers: .atOnce) { user, before in
            await user.strikes(field.name == Self.lockStocks.name ? "c" : "v")
            await user.waits(.seconds(1))
            await user.press(.down)
            await user.press(.return)
            #expect(await user.waits { field.taken(user) != before })
            #expect(Set(field.taken(user)).subtracting(before).isDisjoint(with: ["V", "C"]), "\(field.taken(user))")
        }
    }

    @Test("a pointer that lies still over the results chooses nothing; one that moves does")
    func pointer() async throws {
        try await AppUser.opensKeel { user in
            try await user.hover(over: .at(1120, 150))
            await user.press("k", .command)
            await user.type("v")
            await user.waits(.seconds(1))
            #expect(user.panel.viewModel?.highlightedRow?.symbol == "V")
            await user.press(.return)
            #expect(await user.waits { user.store.navigation.activeSymbol == "V" })
        }
    }

    @Test("V/options is the chain of Visa, and V/ is Visa: a path counts for a symbol that Keel does not know yet too")
    func path() async throws {
        for (typed, isChain) in [("v/options", true), ("v/", false)] {
            try await inEach(Self.panel) { user, _ in
                await user.strikes(typed, .return)
                #expect(await user.waits { user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "V" })
                #expect((user.store.navigation.tradeSubView == .optionChain) == isChain, "\(typed)")
            }
        }
    }

    // MARK: - A typed order

    @Test("an order for a symbol that Keel does not know opens the order window when IB has named it, and sends nothing")
    func typedOrder() async throws {
        try await inEach(Self.panel) { user, _ in
            let orders = user.store.liveOpenOrders.count
            await user.strikes("buy 10 mu 110", .return)
            #expect(user.draft == nil)
            #expect(await user.waits { user.draft?.contract.symbol == "MU" })
            #expect(user.draft?.quantity == 10)
            #expect(user.draft?.limitPrice == 110)
            #expect(user.store.liveOpenOrders.count == orders)
        }
    }

    @Test("an order that needs the price of its new symbol waits for it too")
    func orderWaitsForThePrice() async throws {
        try await inEach(Self.panel) { user, _ in
            await user.strikes("sell 10 mu stp 1 lmt 0.9", .return)
            #expect(user.panel.viewModel?.highlightedRow?.disabledReason == "Searching IB\u{2026}")
            #expect(await user.waits { user.draft?.contract.symbol == "MU" })
            #expect(user.draft?.stopPrice == 1)
            #expect(user.draft?.limitPrice == 0.9)
        }
    }

    @Test("an order for a symbol that IB does not know stays in the panel")
    func unknownOrder() async throws {
        try await inEach(Self.panel) { user, _ in
            await user.strikes("buy 10 zzqq 110", .return)
            await user.waits(.seconds(4))
            #expect(user.draft == nil)
            #expect(Self.panel.text(user) == "buy 10 zzqq 110")
            #expect(user.panel.viewModel?.highlightedRow?.disabledReason == "Unknown symbol ZZQQ.")
        }
    }
}

extension AppUser {
    fileprivate var panel: CommandPalettePopover { controller.commandPalettePopover }

    /// Strikes the keys of a text and then `last` without giving the app a turn in between.
    fileprivate func strikes(_ text: String, _ last: Key? = nil) async {
        let keys = text.map { Key($0) } + [last].compactMap(\.self)
        await pressQuickly(keys.map { ($0, []) })
    }
}
