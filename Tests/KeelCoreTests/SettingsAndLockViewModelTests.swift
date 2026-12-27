import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore

private typealias Support = WorkspaceTestSupport

@Suite("KeelCore T19 — Settings, Lock Screen, Shortcuts, and About")
@MainActor
struct SettingsAndLockViewModelTests {

    private func key(_ key: ShortcutKey, _ modifiers: KeyModifiers = [], editing: Bool = false) -> KeyInputEvent {
        KeyInputEvent(key: key, modifiers: modifiers, isEditingText: editing)
    }

    /// Lets the tasks that the view models started run until `condition` holds; gives up after ten seconds.
    private func waitUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0..<10_000 where !condition() {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(condition(), sourceLocation: sourceLocation)
    }

    // MARK: - Settings: Every Pane

    /// Every choice, switch, and cell of the shown pane that would change something.
    private func offeredChanges(of model: SettingsViewModel) -> [(place: String, change: SettingChange)] {
        func unselected(_ place: String, _ options: [SettingsOption]) -> [(place: String, change: SettingChange)] {
            options.filter { !$0.isSelected }.map { ("\(place) \($0.title)", $0.change) }
        }
        return model.sections.flatMap { section -> [(place: String, change: SettingChange)] in
            switch section.content {
            case .rows(let rows):
                return rows.flatMap { row -> [(place: String, change: SettingChange)] in
                    switch row.control {
                    case .segments(let options), .popUp(let options): return unselected(row.id, options)
                    case .toggle(let toggle): return toggle.change.map { [(row.id, $0)] } ?? []
                    default: return []
                    }
                }
            case .appearance(let options, _):
                return unselected(section.id, options)
            case .notificationMatrix(_, let rows):
                return rows.flatMap { row in
                    row.cells.compactMap { cell in cell.change.map { ("\(row.id) \(cell.channel)", $0) } }
                }
            case .marketStrip, .lockScreenStocks:
                return []
            }
        }
    }

    private func written(_ store: KeelStore) -> KeelSettings { store.settings }

    @Test("Every choice and switch of the six panes writes at once, shows as chosen, and is taken back by the Undo of its note")
    func everySettingWithUndo() async throws {
        // An app that is signed for it, so that `Let alerts through Focus` can be chosen as well.
        let notifier = SilentUserNotifier()
        notifier.setCanBeTimeSensitive(true)
        try await Support.withStore(effects: .silent(notifier: notifier)) { store in
            let model = SettingsViewModel(store: store)
            #expect(model.panes.map(\.title) == ["General", "Trading", "Notifications", "Privacy and Security", "Connection", "Data Budget"])
            var tried: [SettingsPane: Int] = [:]
            for pane in SettingsPane.allCases {
                model.choosePane(pane)
                #expect(model.title == model.panes.first { $0.isSelected }?.title)
                for (place, change) in offeredChanges(of: model) {
                    if case .viewOnly(let isOn) = change {
                        // H02: it has a file of its own, and leaves no note with Undo.
                        await model.perform(change)
                        #expect(store.gatewayChoice.isReadOnly == isOn && store.undoSnapshot.note(for: .settings) == nil)
                        await store.changeGateway(.viewOnly(!isOn))
                        continue
                    }
                    let before = written(store)
                    await model.perform(change)
                    #expect(written(store) != before, "\(place)")
                    #expect(!offeredChanges(of: model).contains { $0.change == change }, "\(place) does not show as chosen")
                    let note = try #require(store.undoSnapshot.note(for: .settings), "\(place)")
                    #expect(Support.isReadable(note.text), "\(place)")
                    #expect(note.canUndo, "\(place)")
                    _ = await store.performUndo(entryId: store.undoSnapshot.note(for: .settings)?.undoEntryId)
                    #expect(written(store) == before, "\(place) is not taken back")
                    tried[pane, default: 0] += 1
                }
            }
            #expect(tried[.general] == 22)
            #expect(tried[.trading] == 7)
            // Eight kinds in three channels without the fixed one, the alert defaults, and the two switches of macOS.
            #expect(tried[.notifications] == 23 + 12 + 2)
            #expect(tried[.privacyAndSecurity] == 5)
            #expect(tried[.connection] == 1, "Reconnect automatically")
            #expect(tried[.dataBudget] == nil, "it shows what IB says")
        }
    }

    /// Every text that the shown pane puts on the screen, by its place.
    private func texts(of model: SettingsViewModel) -> [String: String] {
        var texts: [String: String] = ["title": model.title]
        func add(_ place: String, _ options: [SettingsOption]) {
            for (index, option) in options.enumerated() { texts["\(place) option \(index)"] = option.title }
        }
        for section in model.sections {
            texts[section.id] = section.title
            switch section.content {
            case .rows(let rows):
                for row in rows {
                    texts[row.id] = row.label
                    texts["\(row.id) help"] = row.help
                    switch row.control {
                    case .segments(let options), .popUp(let options): add(row.id, options)
                    case .toggle(let toggle): texts["\(row.id) reason"] = toggle.offReason
                    case .info(let text): texts["\(row.id) value"] = text
                    case .button(let button):
                        texts["\(row.id) value"] = button.text.isEmpty ? nil : button.text
                        texts["\(row.id) button"] = button.title
                        texts["\(row.id) reason"] = button.offReason
                    case .connection(let line):
                        texts["\(row.id) value"] = line.login?.modeText
                        texts["\(row.id) button"] = line.connectedText ?? line.connectTitle
                        texts["\(row.id) reason"] = line.offReason
                    case .field, .meter, .statement: break
                    }
                }
            case .appearance(let options, let help):
                add(section.id, options)
                texts["\(section.id) help"] = help
            case .marketStrip:
                let strip = model.marketStrip
                texts["strip count"] = strip.countText
                texts["strip hint"] = strip.hint
                texts["strip add"] = strip.addTitle
                texts["strip reason"] = strip.addOffReason
                for chip in strip.chips {
                    texts["strip chip \(chip.symbol)"] = chip.accessibilityLabel
                    texts["strip remove \(chip.symbol)"] = chip.removeTooltip
                }
            case .notificationMatrix(let columns, let rows):
                for (index, column) in columns.enumerated() { texts["column \(index)"] = column }
                for row in rows {
                    texts["kind \(row.id)"] = row.title
                    for cell in row.cells {
                        texts["kind \(row.id) \(cell.channel)"] = cell.accessibilityLabel
                        texts["kind \(row.id) \(cell.channel) reason"] = cell.offReason
                    }
                }
            case .lockScreenStocks:
                let list = model.lockStocks
                texts["lock built-in"] = list.builtInTitle
                texts["lock own"] = list.ownTitle
                texts["lock empty"] = list.emptyText
                texts["lock footer"] = list.footer
                texts["lock count"] = list.countAccessibilityLabel
                texts["lock add"] = list.addTooltip
                texts["lock remove"] = list.removeTooltip
                texts["lock line"] = list.line
                texts["lock field"] = list.search.placeholder
            }
        }
        return texts
    }

    @Test("All panes and all notes read in each of the seven languages", arguments: [true, false])
    func panesInEveryLanguage(isConnected: Bool) async throws {
        try await Support.withStore { store in
            let model = SettingsViewModel(store: store)
            if !isConnected { await store.setSimulatedConnection(up: false) }
            for change in [GatewayChange.host("192.0.2.10"), .port(4321)] { await store.changeGateway(change) }
            @MainActor func readPanes() -> [SettingsPane: [String: String]] {
                var panes: [SettingsPane: [String: String]] = [:]
                for pane in SettingsPane.allCases {
                    model.choosePane(pane)
                    panes[pane] = texts(of: model)
                }
                return panes
            }
            let english = readPanes()
            #expect(english.values.map(\.count).reduce(0, +) > 200)
            for text in english.values.flatMap(\.values) {
                #expect(Support.isReadable(text), "\(text)")
            }
            for language in Support.translations {
                await model.perform(.language(language))
                let translated = readPanes()
                for (pane, texts) in english {
                    #expect(translated[pane]?.keys == texts.keys)
                    for (place, text) in texts
                    where !Self.isTheSameEverywhere(text) {
                        // The Gateway's own page is called so in every language.
                        Support.expectTranslated(translated[pane]?[place] ?? "", from: text, language, except: "Lock and Exit")
                    }
                }
                guard isConnected else { continue }
                for pane in SettingsPane.allCases {
                    model.choosePane(pane)
                    for (_, change) in offeredChanges(of: model) {
                        if case .language = change { continue }
                        if pane == .connection { continue }
                        await model.perform(change)
                        let note = try #require(store.undoSnapshot.note(for: .settings))
                        Support.expectTranslated(store.shownNote(for: .settings)?.text ?? "", from: note.text, language)
                        _ = await store.performUndo(entryId: store.undoSnapshot.note(for: .settings)?.undoEntryId)
                    }
                }
            }
        }
    }

    /// Numbers, addresses, names, and the names of the languages in themselves.
    private static func isTheSameEverywhere(_ text: String) -> Bool {
        text.replacing(/AM|PM|ET|UTC/, with: "").filter(\.isLetter).isEmpty
            || ["DU\u{2022}\u{2022}\u{2022}0000 \u{00B7} PAPER", "IB Gateway 10.53", "IB Gateway", "F, PFE", "NASDAQ, ARCA, IEX", "PIN", "0.6 s"].contains(text)
            || AppLanguageChoice.allCases.contains { $0 != .system && $0.nativeDisplayName == text }
    }

    @Test("Up and Down walk the panes and stop at the first")
    func walksThePanes() async throws {
        try await Support.withStore { store in
            let model = SettingsViewModel(store: store)
            store.openSettings(pane: .general)
            #expect(model.handleKey(key(.arrowDown)))
            #expect(model.pane == .trading)
            #expect(!model.handleKey(key(.arrowDown, editing: true)))
            #expect(model.handleKey(key(.arrowUp)))
            #expect(model.handleKey(key(.arrowUp)))
            #expect(model.pane == .general, "it stops at the first")
        }
    }

    // MARK: - Settings: Market Strip

    @Test("A chip of the market strip is dragged to its place, one drop is one Undo, and far outside it goes back")
    func marketStripDragging() async throws {
        try await Support.withStore { store in
            let model = SettingsViewModel(store: store)
            let start = ["SPX", "NDX", "RUT", "VIX"]
            #expect(store.settings.marketStripSymbols == start)
            // Four chips of 60 points in a box for three: the last one stands in the second line.
            let layout = MarketStripChipLayout(widths: [60, 60, 60, 60], height: 24, availableWidth: 200)
            #expect(layout.positions(order: [0, 1, 2, 3]) == [
                ChartPoint(x: 0, y: 0), ChartPoint(x: 66, y: 0), ChartPoint(x: 132, y: 0), ChartPoint(x: 0, y: 30)
            ])

            model.dragStripChip(from: 0, dx: 30, dy: 0, layout: layout, isOutside: false)
            #expect(model.stripDrag?.to == 0, "less than half the way to the next place")
            model.dragStripChip(from: 0, dx: 128, dy: 4, layout: layout, isOutside: false)
            #expect(model.stripDrag?.to == 2)
            #expect(model.marketStrip.chips.map(\.isLifted) == [true, false, false, false])
            // The two it passed move one place forward, the last one stays.
            #expect(layout.offsets(from: 0, to: 2).map(\.x) == [132, -66, -66, 0])
            #expect(store.settings.marketStripSymbols == start, "nothing is written before the drop")
            await model.dropStripChip()
            #expect(store.settings.marketStripSymbols == ["NDX", "RUT", "SPX", "VIX"])
            #expect(model.marketStrip.chips.first { $0.isTabStop }?.symbol == "SPX")
            #expect(store.undoSnapshot.note(for: .settings)?.text == "Market strip symbols: NDX RUT SPX VIX.")
            _ = await store.performUndo(entryId: store.undoSnapshot.note(for: .settings)?.undoEntryId)
            #expect(store.settings.marketStripSymbols == start)

            // Down to the second line.
            model.dragStripChip(from: 1, dx: -66, dy: 30, layout: layout, isOutside: false)
            #expect(model.stripDrag?.to == 3)

            let box = ChartBox(width: 200, height: 54)
            #expect(!MarketStripChipLayout.isOutside(pointer: ChartPoint(x: 240, y: 20), box: box))
            #expect(MarketStripChipLayout.isOutside(pointer: ChartPoint(x: 260, y: 20), box: box))
            model.dragStripChip(from: 1, dx: 190, dy: 0, layout: layout, isOutside: true)
            await model.dropStripChip()
            #expect(store.settings.marketStripSymbols == start)
            model.dragStripChip(from: 0, dx: 128, dy: 0, layout: layout, isOutside: false)
            model.cancelStripDrag()
            await model.dropStripChip()
            #expect(store.settings.marketStripSymbols == start, "Esc ends the drag")
        }
    }

    @Test("On a chip the arrows go to the neighbor, with Command they move it, and Delete removes it")
    func marketStripKeys() async throws {
        try await Support.withStore { store in
            let model = SettingsViewModel(store: store)
            #expect(await model.handleStripKey(key(.arrowRight), on: "SPX") == .focusChip("NDX"))
            #expect(await model.handleStripKey(key(.arrowRight, .command), on: "NDX") == .focusChip("NDX"))
            #expect(store.settings.marketStripSymbols == ["SPX", "RUT", "NDX", "VIX"])
            #expect(await model.handleStripKey(key(.arrowLeft, .command), on: "NDX") == .focusChip("NDX"))
            #expect(await model.handleStripKey(key(.arrowLeft, .command), on: "NDX") == .focusChip("NDX"))
            #expect(store.settings.marketStripSymbols == ["NDX", "SPX", "RUT", "VIX"])
            #expect(await model.handleStripKey(key(.arrowLeft, .command), on: "NDX") == .focusChip("NDX"))
            #expect(store.settings.marketStripSymbols.first == "NDX", "the first one cannot go further")

            #expect(await model.handleStripKey(key(.arrowRight, .command), on: "NDX") == .focusChip("NDX"))
            #expect(store.settings.marketStripSymbols == ["SPX", "NDX", "RUT", "VIX"])

            #expect(await model.handleStripKey(key(.delete), on: "VIX") == .focusChip("RUT"))
            #expect(await model.handleStripKey(key(.delete), on: "SPX") == .focusChip("NDX"))
            #expect(store.settings.marketStripSymbols == ["NDX", "RUT"])
            _ = await store.performUndo(entryId: store.undoSnapshot.note(for: .settings)?.undoEntryId)
            _ = await store.performUndo(entryId: store.undoSnapshot.note(for: .settings)?.undoEntryId)
            #expect(store.settings.marketStripSymbols == ["SPX", "NDX", "RUT", "VIX"])
            for symbol in ["SPX", "NDX", "RUT"] { await model.removeStripSymbol(symbol) }
            #expect(await model.handleStripKey(key(.delete), on: "VIX") == .focusAdd)
            #expect(await model.handleStripKey(key(.arrowUp), on: "VIX") == .ignored)
        }
    }

    @Test("A120: a symbol that could not be added is said, until something else is typed; without a connection the rows give way to the reason")
    func notAdded() async throws {
        try await Support.withStore { store in
            var isOffline = false, tried: [String] = [], keeps = false
            let search = SymbolSearchViewModel(store: store, place: SymbolSearchPlace(
                field: .lockStocks, words: "symbolSearch.lock", offReason: { isOffline ? "No connection." : nil },
                suggested: { [FoundSymbol(symbol: "AVGO", name: "Broadcom Inc"), FoundSymbol(symbol: "TSM")] }, find: { _ in [] },
                add: { found in
                    tried.append(found.symbol)
                    return keeps
                }
            ))
            search.open()
            #expect(await !search.add("TSM"))
            #expect(tried == ["TSM"] && search.isOpen)
            #expect(search.state == .message("TSM could not be added. Try again."))
            _ = await search.handleKey(key(.arrowDown, editing: true))
            #expect(search.state.rows.map(\.symbol) == ["AVGO", "TSM"] && search.state.rows.first?.isHighlighted == true)
            isOffline = true
            #expect(search.state == .message("No connection."))
            #expect(await !search.add("TSM"))
            #expect(tried == ["TSM"])
            (isOffline, keeps) = (false, true)
            #expect(await search.add("TSM"))
            #expect(!search.isOpen)
        }
    }

    @Test("The strip's search suggests before anything is typed, stays open for the next symbol, dims what is there, and closes when eight are on it")
    func marketStripSymbols() async throws {
        let clock = TestClock()
        try await Support.withStore(clock: clock) { store in
            let model = SettingsViewModel(store: store), search = model.stripSearch
            #expect(model.marketStrip.addTitle == "Add\u{2026}" && model.marketStrip.addOffReason == nil && !model.marketStrip.isSearchOpen)
            search.open()
            #expect(model.marketStrip.isSearchOpen && model.openSearch === search)
            guard case .suggested(let head, let rows) = search.state else { Issue.record("no suggestions"); return }
            #expect(head == "Suggested" && rows.prefix(4).map(\.symbol) == ["SPY", "QQQ", "IWM", "DIA"])
            #expect(rows.first?.name == "SPDR S&P 500 ETF Trust" || rows.first?.name.isEmpty == false)
            #expect(rows.first?.trailingText == "ETF" && rows.count == SymbolSearchViewModel.mostSuggested)
            #expect(rows.allSatisfy { $0.canAdd && !$0.isHighlighted })
            // Return on nothing adds nothing; an arrow key points at the first.
            #expect(await search.handleKey(key(.return, editing: true)))
            #expect(store.settings.marketStripSymbols.count == 4 && search.isOpen)
            #expect(await search.handleKey(key(.arrowDown, editing: true)))
            #expect(await search.handleKey(key(.return, editing: true)))
            #expect(store.settings.marketStripSymbols == ["SPX", "NDX", "RUT", "VIX", "SPY"])
            #expect(search.isOpen && search.typedText.isEmpty && search.state.rows.first?.symbol == "QQQ")

            // What is there is dimmed, and an index is an index.
            let sleepers = clock.pendingSleeperCount
            search.type("spx")
            await clock.waitForSleepers(atLeast: sleepers + 1)
            clock.advance(by: .milliseconds(400))
            await waitUntil { search.state.rows.first?.symbol == "SPX" }
            #expect(search.state.rows.first?.canAdd == false && search.state.rows.first?.trailingText == "On the strip")
            #expect(await !search.add("SPX"))
            search.type("zzzz")
            await clock.waitForSleepers(atLeast: sleepers + 1)
            clock.advance(by: .milliseconds(400))
            await waitUntil { search.state == .message("No US stock, ETF or index matches \u{201C}zzzz\u{201D}") }

            for (place, symbol) in ["nvda", "aapl", "tsla"].enumerated() {
                #expect(search.isOpen, "\(symbol)")
                search.type(symbol)
                await clock.waitForSleepers(atLeast: sleepers + 1)
                clock.advance(by: .milliseconds(400))
                await waitUntil { search.state.rows.contains { $0.symbol == symbol.uppercased() } }
                #expect(await search.handleKey(key(.return, editing: true)))
                #expect(store.settings.marketStripSymbols.count == 6 + place)
            }
            #expect(store.settings.marketStripSymbols == ["SPX", "NDX", "RUT", "VIX", "SPY", "NVDA", "AAPL", "TSLA"])
            #expect(!search.isOpen && model.marketStrip.countText == "8 of 8")
            #expect(model.marketStrip.addOffReason == "The strip holds up to 8 symbols.")
            search.open()
            #expect(!search.isOpen)
            await model.removeStripSymbol("TSLA")
            #expect(model.marketStrip.addOffReason == nil)
            await store.setSimulatedConnection(up: false)
            #expect(model.marketStrip.addOffReason == "Connect to IB Gateway to add a symbol.")
        }
    }

    // MARK: - Settings: Typed Values, PIN, Notifications

    @Test("A typed value is written when it can be read, and the old one comes back when it cannot")
    func typedValues() async throws {
        try await Support.withStore { store in
            let model = SettingsViewModel(store: store)
            @MainActor func enter(_ field: SettingsField, _ text: String) async -> Bool {
                model.typeField(field, text)
                let isValid = model.fieldState(field).isValid
                await model.commitField(field)
                return isValid
            }
            #expect(await enter(.riskPerTrade, "1,250.50"))
            #expect(store.settings.riskPerTrade(in: .sample) == 1_250.5)
            #expect(model.fieldState(.riskPerTrade).text == "1,250.50")
            #expect(store.undoSnapshot.note(for: .settings)?.text == "Risk per trade (USD): 1,250.50.")
            for wrong in ["", "0", "-5", "abc", "5 USD"] {
                #expect(await !enter(.riskPerTrade, wrong), "\(wrong)")
                #expect(model.fieldState(.riskPerTrade).text == "1,250.50")
            }
            _ = await store.performUndo(entryId: store.undoSnapshot.note(for: .settings)?.undoEntryId)
            #expect(store.settings.riskPerTrade(in: .sample) == 500)

            #expect(await enter(.stopDistance, "1.50"))
            #expect(await !enter(.stopDistance, "2R"), "a stop has no stop to be measured by")
            #expect(store.settings.defaultBracketStopDistance == "1.50")
            #expect(await enter(.targetDistance, "3r"))
            #expect(store.settings.defaultBracketTargetDistance == "3R")
            #expect(await !enter(.targetDistance, "3x"))

            // N89: a number alone is dollars, and the field says so.
            #expect(await enter(.stopDistance, "3"))
            #expect(model.fieldState(.stopDistance).text == "$3")
            #expect(store.undoSnapshot.note(for: .settings)?.text == "Stop distance: $3.")
            #expect(store.settings.defaultBracketStopDistance == "3")
            #expect(await enter(.stopDistance, "$2.50"))
            #expect(store.settings.defaultBracketStopDistance == "2.50")
            #expect(await enter(.stopDistance, "3 %"))
            #expect(model.fieldState(.stopDistance).text == "3%")
            for wrong in ["$3%", "$", "$0"] { #expect(await !enter(.stopDistance, wrong), "\(wrong)") }
            #expect(await !enter(.targetDistance, "$2R"))
            model.choosePane(.trading)
            for id in ["bracket.stop", "bracket.target"] {
                let row = model.sections.flatMap { section -> [SettingsRow] in
                    if case .rows(let rows) = section.content { rows } else { [] }
                }.first { $0.id == id }
                #expect(row?.help?.contains("$") == true, "\(id)")
            }

            model.typeField(.riskPerTrade, "9")
            model.choosePane(.connection)
            model.choosePane(.trading)
            #expect(model.fieldState(.riskPerTrade).text == "500", "leaving the pane drops what was not entered")
        }
    }

    @Test("Change PIN asks for the current one, says what is wrong, and the new PIN opens Keel")
    func changingThePIN() async throws {
        try await Support.withStore { store in
            let model = SettingsViewModel(store: store)
            await model.perform(.changePIN)
            #expect(model.pinForm?.title == "Change the PIN?")
            #expect(model.pinForm?.asksCurrentPIN == true)
            #expect(await !model.submitPIN(current: "123456", new: "12345", confirmation: "12345"))
            #expect(model.pinForm?.message == "The PIN has six characters and no spaces.")
            #expect(await !model.submitPIN(current: "123456", new: "abcdef", confirmation: "abcdeg"))
            #expect(model.pinForm?.message == "The two new PINs are not the same.")
            #expect(await !model.submitPIN(current: "000000", new: "abcdef", confirmation: "abcdef"))
            #expect(model.pinForm?.message == "Incorrect PIN")
            #expect(await model.submitPIN(current: "123456", new: "abcdef", confirmation: "abcdef"))
            #expect(model.pinForm == nil)
            #expect(store.undoSnapshot.note(for: .settings)?.text == "PIN changed.")

            #expect(await store.lockWorkspace())
            _ = await store.enterLockPINText("123456")
            #expect(store.isLocked)
            _ = await store.enterLockPINText("abcdef")
            #expect(!store.isLocked)
        }
    }

    @Test("Without a PIN Keel does not lock and says where to set one; the first PIN is asked for twice only")
    func firstPIN() async throws {
        try await Support.withStore(initialPIN: nil) { store in
            let model = SettingsViewModel(store: store)
            #expect(await !store.lockWorkspace())
            #expect(store.undoSnapshot.note(for: .settings)?.text == "Set a 6-character PIN in Settings \u{203A} Privacy and Security to lock Keel.")
            model.choosePane(.privacyAndSecurity)
            await model.perform(.changePIN)
            #expect(model.pinForm?.title == "Set a PIN?")
            #expect(model.pinForm?.asksCurrentPIN == false)
            #expect(await model.submitPIN(current: "", new: "k33l!?", confirmation: "k33l!?"))
            #expect(await store.lockWorkspace())
            _ = await store.enterLockPINText("k33l!?")
            #expect(!store.isLocked)
        }
    }

    @Test("The notification table keeps a lost connection in Keel, and dims the macOS column while macOS notifications are off")
    func notificationTable() async throws {
        try await Support.withStore { store in
            let model = SettingsViewModel(store: store)
            model.choosePane(.notifications)
            @MainActor func rows() -> [NotificationMatrixRow] {
                model.sections.lazy.compactMap { section -> [NotificationMatrixRow]? in
                    guard case .notificationMatrix(_, let rows) = section.content else { return nil }
                    return rows
                }.first ?? []
            }
            @MainActor func cell(_ kind: NotificationPreferenceKind, _ channel: NotificationChannel) throws -> NotificationMatrixCell {
                try #require(rows().first { $0.id == kind }?.cells.first { $0.channel == channel })
            }
            #expect(rows().count == 8)
            let fixed = try cell(.connection, .inKeel)
            #expect(fixed.isOn && fixed.change == nil)
            #expect(fixed.offReason == "A lost connection is always shown in Keel.")
            #expect(try cell(.fill, .sound).accessibilityLabel != cell(.fill, .macOS).accessibilityLabel)

            let sound = try #require(try cell(.fill, .sound).change)
            await model.perform(sound)
            #expect(store.settings.channels(for: .fill) == NotificationChannelFlags(inKeel: true, macOS: true, sound: false))
            #expect(try cell(.fill, .sound).isOn == false)

            await model.perform(.macOSNotifications(false))
            for kind in NotificationPreferenceKind.allCases {
                #expect(try cell(kind, .macOS).change == nil)
                #expect(try Support.isReadable(cell(kind, .macOS).offReason ?? ""))
                #expect(try cell(kind, .sound).change != nil)
            }
        }
    }

    // MARK: - Settings: Lock Screen Stocks

    private func symbols(_ state: SymbolSearchState) -> [String] {
        guard case .results(let rows) = state else { return [] }
        return rows.map(\.symbol)
    }

    @Test("The search asks IB 400 ms after the last key, and adds the highlighted stock with Return")
    func lockStockSearch() async throws {
        let clock = TestClock()
        try await Support.withStore(clock: clock) { store in
            let list = SettingsViewModel(store: store).lockStocks
            await waitUntil { !list.rows.isEmpty }
            #expect(list.builtInText == "AAPL, AMZN, GOOGL, META, MSFT, NVDA, TSLA")
            #expect(list.rows.map(\.symbol) == ["AMD", "SPY"])
            #expect(list.countText == "2 of 20")
            list.openSearch()
            guard case .suggested("Suggested", let offered) = list.search.state else { Issue.record("no suggestions"); return }
            #expect(offered.map(\.symbol).allSatisfy { !["AMD", "SPY", "NVDA", "TSLA", "SPX"].contains($0) } && !offered.isEmpty, "\(offered.map(\.symbol))")
            #expect(offered.allSatisfy { !$0.name.isEmpty && !$0.trailingText.isEmpty }, "What it is stands beside every one.")

            let sleepers = clock.pendingSleeperCount
            list.search.type("m")
            await clock.waitForSleepers(atLeast: sleepers + 1)
            clock.advance(by: .milliseconds(300))
            list.search.type("mi")
            await clock.waitForSleepers(atLeast: sleepers + 1)
            clock.advance(by: .milliseconds(399))
            try? await Task.sleep(for: .milliseconds(20))
            #expect(list.search.state == .searching("Searching\u{2026}"), "the second key started the wait again")
            clock.advance(by: .milliseconds(1))
            await waitUntil { symbols(list.search.state) == ["MSFT", "MU", "AMD", "SMCI"] }
            guard case .results(let rows) = list.search.state else { return }
            #expect(rows[0].trailingText == "In the list")
            #expect(rows[0].tooltip == "MSFT is in the list already.")
            #expect(rows[1].trailingText == "NASDAQ")
            #expect(rows.map(\.canAdd) == [false, true, false, true])
            #expect(rows.map(\.isHighlighted) == [false, true, false, false], "the highlight passes over what the list has")
            #expect(await !list.search.add("MSFT"))
            #expect(await list.search.handleKey(key(.arrowDown, editing: true)))
            guard case .results(let moved) = list.search.state else { return }
            #expect(moved.last?.isHighlighted == true)
            #expect(await list.search.handleKey(key(.arrowUp, editing: true)))
            #expect(await list.search.handleKey(key(.return, editing: true)))
            #expect(!list.isSearchOpen)
            #expect(list.rows.map(\.symbol) == ["AMD", "SPY", "MU"])
            #expect(list.rows.last?.name == "Micron Technology")
            #expect(list.rows.last?.isSelected == true)

            list.openSearch()
            #expect(list.search.typedText.isEmpty)
            list.search.type("zzzz")
            await clock.waitForSleepers(atLeast: sleepers + 1)
            clock.advance(by: .milliseconds(400))
            await waitUntil { list.search.state == .message("No US stock or ETF matches \u{201C}zzzz\u{201D}") }
            #expect(await list.search.handleKey(key(.escape, editing: true)))
            #expect(!list.isSearchOpen)
        }
    }

    @Test("The list holds twenty stocks, is worked with the keys, brings back what was removed, and does not add without a connection")
    func lockStockList() async throws {
        try await Support.withStore { store in
            let model = SettingsViewModel(store: store)
            let list = model.lockStocks
            await waitUntil { list.rows.map(\.symbol) == ["AMD", "SPY"] }
            #expect(list.removeTooltip == "Select a symbol to remove it.")
            #expect(await list.handleListKey(key(.arrowDown)))
            #expect(await list.handleListKey(key(.arrowDown)))
            #expect(list.rows.first { $0.isSelected }?.symbol == "SPY")
            #expect(list.removeTooltip == "Remove SPY")

            await store.setSimulatedConnection(up: false)
            #expect(!list.canAdd)
            #expect(list.line == "Connect to IB Gateway to add a symbol.")
            list.openSearch()
            #expect(!list.isSearchOpen)
            #expect(await list.handleListKey(key(.delete)))
            #expect(list.rows.map(\.symbol) == ["AMD"], "removing needs no connection")
            #expect(store.undoSnapshot.note(for: .settings)?.text == "SPY removed from Lock Screen Stocks.")
            _ = await store.performUndo(entryId: store.undoSnapshot.note(for: .settings)?.undoEntryId)
            #expect(list.rows.map(\.symbol) == ["AMD", "SPY"])

            await store.setSimulatedConnection(up: true)
            let others = LockSymbolList.canonicalSearchCatalog.filter { !$0.isBuiltIn && !["AMD", "SPY"].contains($0.symbol) }
            for entry in others.prefix(18) { try await store.addLockSymbol(entry) }
            #expect(list.countText == "20 of 20")
            #expect(!list.canAdd)
            #expect(list.line == "The list is full. Remove a symbol to add another.")
        }
    }

    // MARK: - Settings: Connection and Data Budget

    private func rows(_ model: SettingsViewModel) -> [SettingsRow] {
        model.sections.flatMap { section -> [SettingsRow] in if case .rows(let rows) = section.content { rows } else { [] } }
    }

    @Test("Connection says what IB Gateway is signed in to, or since when not and why, and reconnects; a refused login stands there too")
    func connectionPane() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(gatewayRun: .likeGateway, isLikeGateway: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let model = SettingsViewModel(store: store), broker = try #require(store.broker as? SimulatedBroker)
        model.choosePane(.connection)
        @MainActor func login() throws -> SettingsRow { try #require(rows(model).first { $0.id == "gateway.signedIn" }) }
        @MainActor func line() throws -> SettingsConnection {
            guard case .connection(let line) = try login().control else { throw StorageError.validationFailed("no line") }
            return line
        }
        #expect(try line().login == SettingsLogin(modeText: "PAPER", isLive: false, numbers: CanonicalMarket.accountId.masked))
        #expect(try line().connectedText == "Connected")
        #expect(try login().label == "Signed in to" && login().help == "Live or paper follows the login of IB Gateway.")
        #expect(rows(model).map(\.id).prefix(6) == ["gateway.host", "gateway.port", "gateway.signedIn", "gateway.reconnect", "market.viewOnly", "gateway.client"], "\(rows(model).map(\.id))")

        await store.gatewaySignsIn(to: [CanonicalMarket.liveAccountId, "U0000042"])
        #expect(try line().login == SettingsLogin(
            modeText: "LIVE", isLive: true, numbers: "\(CanonicalMarket.liveAccountId.masked), U\u{2022}\u{2022}\u{2022}0042"
        ))

        await broker.setConnectionUp(false)
        await store.flushBrokerEvents()
        #expect(try login().label == "Not connected since 1:52:00 PM.")
        #expect(try line().offReason == nil && line().connectedText == nil && line().login == nil && line().connectTitle == "Connect")
        await broker.meetConnections(with: .refuses(.gatewayProblem(.notPaper)))
        await model.perform(.connect)
        await store.flushBrokerEvents()
        #expect(!store.connectionState.isConnected)
        let why = try login().help ?? ""
        #expect(why.contains("paper"), "\(why)")
        await store.shutdown()
    }

    @Test("The settings of the connection leave no note with Undo, and nothing in the pane speaks of another market", arguments: SupportedLanguage.allCases)
    func connectionPane(_ language: SupportedLanguage) async throws {
        try await Support.withStore { store in
            try await store.setLanguage(language == .english ? .english : .simplifiedChinese)
            let model = SettingsViewModel(store: store)
            model.choosePane(.connection)
            let ids = ["gateway.host", "gateway.port", "gateway.signedIn", "gateway.reconnect", "market.viewOnly", "gateway.client"]
            #expect(Array(rows(model).map(\.id).prefix(6)) == ids, "\(rows(model).map(\.id))")
            // A112: neither a choice of a market nor a word of one.
            for text in texts(of: model).filter({ $0.key != "gateway.signedIn value" }).values {
                #expect(!text.lowercased().contains("demo") && !text.contains("\u{6F14}\u{793A}"), "\(text)")
            }
            let undo = store.undoSnapshot.undoEntries.count, note = store.undoSnapshot.note(for: .settings)
            for change in [GatewayChange.host("gateway.example"), .port(4_001), .clientId(50)] {
                #expect(await store.changeGateway(change))
                #expect(store.undoSnapshot.note(for: .settings) == note && store.undoSnapshot.undoEntries.count == undo)
            }
            #expect(Array(rows(model).map(\.id).prefix(6)) == ids)
        }
    }

    @Test("Data Budget counts what Keel uses of IB's limits, and colors a meter as it fills")
    func dataBudgetPane() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await Support.withStore(clock: clock, broker: broker) { store in
            let model = SettingsViewModel(store: store)
            model.choosePane(.dataBudget)
            @MainActor func history() throws -> (label: String, meter: SettingsMeter) {
                guard let section = model.sections.first(where: { $0.id == "budget" }), case .rows(let rows) = section.content,
                      let row = rows.first(where: { $0.id == "budget.history" }), case .meter(let meter) = row.control else {
                    throw StorageError.validationFailed("no meter")
                }
                return (row.label, meter)
            }
            let before = store.dataBudget.historyRequestsLast10Min
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            for _ in before..<50 {
                _ = try await broker.bars(contract: nvda, interval: .day1, query: .latest(count: 5), extendedHours: false, keepUpToDate: false)
            }
            await store.flushBrokerEvents()
            #expect(try history().label == "History requests in the last 10 minutes: 50 of 60")
            #expect(try history().meter.band != .normal)
            #expect(try abs(history().meter.fraction - 50.0 / 60) < 0.001)
        }
    }

    // MARK: - Lock Screen: PIN

    private func type(_ text: String, in lock: LockScreenViewModel) async {
        for character in text { await lock.handleKey(key(.character(String(character)))) }
    }

    @Test("Typing fills the six places wherever the focus is, and the line under them says what is wrong")
    func typingThePIN() async throws {
        try await Support.withStore { store in
            await store.navigate(to: .notifications)
            let lock = LockScreenViewModel(store: store)
            #expect(await store.lockWorkspace())
            #expect(lock.dateText == "Friday, December 4")
            #expect(lock.cells.count == 6)
            #expect(lock.message.text == "Enter 6-character PIN")

            await type("12a", in: lock)
            #expect(lock.cells.map(\.isFilled) == [true, true, true, false, false, false])
            #expect(lock.cells.firstIndex(where: \.hasCursor) == 3)
            await lock.handleKey(key(.delete))
            #expect(lock.cells.filter(\.isFilled).count == 2)
            await lock.handleKey(key(.space))
            #expect(lock.message.text == "Spaces can\u{2019}t be used")
            #expect(lock.cells.filter(\.isFilled).count == 2)
            await lock.handleKey(KeyInputEvent(key: .character("3"), isCapsLockOn: true))
            #expect(lock.message.text == "Caps Lock is on")
            await lock.handleKey(key(.letter("K"), .command))
            #expect(lock.cells.filter(\.isFilled).count == 3, "no command works here")
            #expect(store.overlays.sheet == nil)

            await type("999", in: lock)
            #expect(store.isLocked)
            #expect(lock.message.text == "Incorrect PIN")
            #expect(lock.message.tone == .error)
            #expect(lock.isShaking)
            #expect(lock.cells.allSatisfy { !$0.isFilled })
            await lock.endShake()
            #expect(!lock.isShaking)

            await type("123456", in: lock)
            #expect(!store.isLocked)
            #expect(store.navigation.page == .notifications, "it goes straight to where the person was")
        }
    }

    @Test("Five wrong PINs start a wait that counts down on the clock and doubles; choosing a stock still works")
    func waitAfterWrongPINs() async throws {
        let clock = TestClock()
        try await Support.withStore(clock: clock) { store in
            let lock = LockScreenViewModel(store: store)
            #expect(await store.lockWorkspace())
            for _ in 0..<5 { await type("000000", in: lock) }
            #expect(lock.areCellsInert)
            #expect(lock.message.text == "Too many attempts. Try again in 0:30")
            clock.advance(by: .seconds(12))
            await lock.tick()
            #expect(lock.message.text == "Too many attempts. Try again in 0:18")
            await type("123456", in: lock)
            #expect(store.isLocked, "the right PIN has to wait too")
            #expect(lock.cells.allSatisfy { !$0.isFilled })
            await lock.chooseStock("TSLA")
            #expect(lock.symbol == "TSLA")

            clock.advance(by: .seconds(18))
            await lock.tick()
            #expect(!lock.areCellsInert)
            #expect(lock.message.text == "Enter 6-character PIN")
            await type("000000", in: lock)
            #expect(lock.message.text == "Too many attempts. Try again in 1:00")
            clock.advance(by: .seconds(60))
            await lock.tick()
            await type("123456", in: lock)
            #expect(!store.isLocked)
        }
    }

    @Test("Touch ID asks only after a press of its button, and is not offered with PIN only")
    func touchID() async throws {
        let finger = MockBiometricAuth(queuedResults: [.failed(reason: "no match"), .authenticated, .authenticated])
        try await Support.withStore(effects: .silent(biometricAuth: finger)) { store in
            let lock = LockScreenViewModel(store: store)
            #expect(await store.lockWorkspace())
            #expect(lock.showsTouchID && lock.isTouchIDEnabled)
            #expect(lock.touchIDTitle == "Unlock with Touch ID")
            #expect(finger.authenticateCallCount == 0)
            await lock.unlockWithTouchID()
            #expect(store.isLocked)
            #expect(lock.message.text == "Touch ID did not unlock Keel. Enter your PIN.")
            // Tab goes to the button, Return presses it.
            for _ in 0..<4 where !lock.isFocused(.touchID) { await lock.handleKey(key(.tab)) }
            #expect(lock.isFocused(.touchID))
            await lock.handleKey(key(.return))
            #expect(!store.isLocked)
            #expect(finger.authenticateCallCount == 2)
            #expect(finger.lastLocalizedReason == "Unlock Keel")

            // The sheet of macOS says why in the user's language.
            try await store.changeSetting(.language(.simplifiedChinese))
            #expect(await store.lockWorkspace())
            await lock.unlockWithTouchID()
            #expect(!store.isLocked)
            #expect(finger.lastLocalizedReason == "\u{89E3}\u{9501} Keel")
            try await store.changeSetting(.language(.english))

            try await store.changeSetting(.unlockMethod(.pinOnly))
            #expect(await store.lockWorkspace())
            #expect(!lock.showsTouchID)
            await lock.unlockWithTouchID()
            #expect(store.isLocked)
            #expect(finger.authenticateCallCount == 3)
        }
    }

    @Test("A63: a switch turned on plays its own sound once; turned off, pressed again or taken back with Undo it plays none")
    func switchedOnSounds() async throws {
        let sounds = SilentSoundOutput()
        try await Support.withStore(effects: .silent(sound: sounds)) { store in
            let cues: [NotificationPreferenceKind: KeelSoundCue] = [
                .fill: .fill, .order: .order, .reject: .reject, .priceAlert: .priceAlert, .optionRisk: .optionRisk,
                .connection: .connectionLost, .systemNotice: .systemNotice, .marginWarning: .marginWarning,
            ]
            let before = sounds.playedCues.count
            var expected: [KeelSoundCue] = []
            for kind in NotificationPreferenceKind.allCases {
                for isOn in [false, true, true] {
                    try await store.changeSetting(.channels(kind, NotificationChannelFlags(inKeel: true, macOS: isOn, sound: isOn)))
                }
                expected.append(try #require(cues[kind]))
                #expect(Array(sounds.playedCues.dropFirst(before)) == expected, "\(kind)")
            }
            for isOn in [false, true, true] { try await store.changeSetting(.lockSound(isOn)) }
            expected.append(.lock)
            #expect(Array(sounds.playedCues.dropFirst(before)) == expected)

            try await store.changeSetting(.lockSound(false))
            #expect(await store.performUndo())
            #expect(store.settings.lockSoundEnabled)
            #expect(Array(sounds.playedCues.dropFirst(before)) == expected)
        }
    }

    @Test("Keel locks itself after the idle time of Settings; a key press starts the time again")
    func idleLock() async throws {
        let clock = TestClock()
        let sounds = SilentSoundOutput()
        try await Support.withStore(clock: clock, effects: .silent(sound: sounds)) { store in
            let lock = LockScreenViewModel(store: store)
            await lock.noteActivity()
            clock.advance(by: .seconds(14 * 60))
            await lock.tick()
            #expect(!store.isLocked)
            await lock.noteActivity()
            clock.advance(by: .seconds(14 * 60))
            await lock.tick()
            #expect(!store.isLocked, "the key press started the fifteen minutes again")
            store.openSettings()
            clock.advance(by: .seconds(60))
            await lock.tick()
            #expect(store.isLocked)
            #expect(sounds.playedCues == [.lock])
            await type("123456", in: lock)

            try await store.changeSetting(.autoLock(.never))
            clock.advance(by: .seconds(8 * 3_600))
            await lock.tick()
            #expect(!store.isLocked)
        }
    }

    // MARK: - Lock Screen: Stock and Candles

    @Test("In the menu of stocks letters jump, a digit types on, and a choice stays for the next lock")
    func stockMenu() async throws {
        try await Support.withStore { store in
            let lock = LockScreenViewModel(store: store)
            #expect(await store.lockWorkspace())
            #expect(lock.symbol == "NVDA")
            #expect(lock.pickerLabel == "Chart on the lock screen: NVDA, NVIDIA Corp. Choose a stock")
            await lock.togglePicker()
            #expect(lock.pickerItems.map(\.entry.symbol) == [
                "AAPL", "AMZN", "GOOGL", "META", "MSFT", "NVDA", "TSLA", "AMD", "SPY"
            ])
            #expect(lock.pickerItems.first { $0.hasSeparatorBefore }?.entry.symbol == "AMD")
            @MainActor func highlighted() -> String? { lock.pickerItems.first { $0.isHighlighted }?.entry.symbol }
            #expect(highlighted() == "NVDA")
            await type("m", in: lock)
            #expect(highlighted() == "META")
            await type("m", in: lock)
            #expect(highlighted() == "MSFT")
            await lock.handleKey(key(.arrowUp))
            await lock.pointAtPickerItem(8)
            #expect(highlighted() == "SPY")
            #expect(lock.cells.allSatisfy { !$0.isFilled })
            await lock.handleKey(key(.return))
            #expect(lock.symbol == "SPY")
            #expect(!lock.isPickerOpen)

            await lock.togglePicker()
            await type("1", in: lock)
            #expect(!lock.isPickerOpen)
            #expect(lock.cells.filter(\.isFilled).count == 1)
            await type("23456", in: lock)
            #expect(!store.isLocked)
            #expect(await store.lockWorkspace())
            #expect(lock.symbol == "SPY")
        }
    }

    @Test("The candles are IB's 15-minute bars: the last one follows the market, and only now moves on while IB is away")
    func lockCandles() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await Support.withStore(clock: clock, broker: broker) { store in
            let lock = LockScreenViewModel(store: store)
            /// What the lock screen gives back stays with IB for three more seconds.
            @MainActor func settle(streams: Int) async -> Bool {
                await store.market.settled()
                await lock.tick()
                for _ in 0..<500 {
                    if await broker.gatewayInfo().budget.liveBarStreamsUsed == streams { return true }
                    clock.advance(by: .milliseconds(20))
                    try? await Task.sleep(for: .milliseconds(1))
                }
                return false
            }
            #expect(await broker.gatewayInfo().budget.liveBarStreamsUsed == 0)
            #expect(await store.lockWorkspace())
            await lock.tick()
            #expect(lock.chart(width: 1_348, height: 580).candles.isEmpty, "nothing is invented until IB answers")
            await store.market.settled()
            #expect(await broker.gatewayInfo().budget.liveBarStreamsUsed == 1)

            let chart = lock.chart(width: 1_348, height: 580)
            #expect(chart.candles.count == 68)
            #expect(chart.candles.last?.x == 1_090)
            #expect(zip(chart.candles, chart.candles.dropFirst()).allSatisfy { $1.x - $0.x == LockChart.barSpacing })
            #expect(chart.candles.allSatisfy { $0.wickTop <= $0.bodyTop && $0.bodyTop < $0.bodyBottom && $0.bodyBottom <= $0.wickBottom })
            #expect(chart.candles.map(\.wickTop).min() == 40)
            #expect(chart.candles.map(\.wickBottom).max() == 540)
            #expect(chart.lastPrice?.text == "184.35")
            #expect(chart.now == LockChart.Mark(position: 1_090, text: "01:52 PM"))
            #expect(chart.hours.map(\.text).suffix(3) == ["12 PM", "", "4 PM"], "the time takes the place of 2 PM")

            // 190.00 becomes the close and the high of the last candle; no candle is added within the quarter of an hour.
            await broker.setPriceOverride(190, for: try #require(store.equityOrIndexContract(forSymbol: "NVDA")))
            await store.stepSimulatedTick()
            let risen = lock.chart(width: 1_348, height: 580)
            #expect(risen.candles.count == 68)
            #expect(risen.lastPrice?.text == "190.00")
            #expect(abs((risen.candles.last?.wickTop ?? 0) - 40) < 0.001, "it is the highest price of the chart now")
            #expect(risen.candles.last?.bodyTop == risen.lastPrice?.position)
            #expect(risen.candles.last?.isRising == true)

            // Without IB nothing says so: the candles stand still, and now moves away from them.
            await store.setSimulatedConnection(up: false)
            clock.advance(by: .seconds(45 * 60))
            await lock.tick()
            let away = lock.chart(width: 1_348, height: 580)
            #expect(away.candles.count == risen.candles.count)
            #expect(away.candles.last?.x == 1_090)
            #expect(away.now == LockChart.Mark(position: 1_090 + 3 * LockChart.barSpacing, text: "02:37 PM"))

            await store.setSimulatedConnection(up: true)
            #expect(await settle(streams: 1))
            await lock.chooseStock("TSLA")
            #expect(await settle(streams: 2), "the bars of the first stock run on for five minutes (A100)")
            clock.advance(by: .seconds(300))
            #expect(await settle(streams: 1), "the bars of the first stock were given back")
            #expect(lock.chart(width: 1_348, height: 580).lastPrice?.text != "190.00")
            await type("123456", in: lock)
            await store.market.settled()
            clock.advance(by: .seconds(300))
            #expect(await settle(streams: 0))
        }
    }

    @Test("A chart without bars, with one bar, or of a price that does not move keeps its lines and tags in the box")
    func candleGeometry() {
        let now = TestClock.canonicalNow
        let empty = LockChart(bars: [], lastPrice: 184.35, now: now, width: 800, height: 400)
        #expect(empty.candles.isEmpty && empty.prices.isEmpty && empty.lastPrice == nil)
        #expect(empty.now.position == 640)
        #expect(!empty.hours.isEmpty)

        let still = (0..<80).map { index in
            Bar(timestamp: now.addingTimeInterval(Double(index - 79) * 900), open: 10, high: 10, low: 10, close: 10, volume: 0)
        }
        let flat = LockChart(bars: still, lastPrice: nil, now: now, width: 800, height: 400)
        #expect(abs((flat.lastPrice?.position ?? 0) - 200) < 0.001, "a line through the middle")
        #expect(flat.candles.allSatisfy { $0.bodyBottom - $0.bodyTop == 1 })
        #expect(flat.candles.first.map { $0.x >= LockChart.bodyWidth / 2 } == true)

        // Two days later, after a weekend, now waits at the right edge.
        let later = LockChart(bars: still, lastPrice: nil, now: now.addingTimeInterval(172_800), width: 800, height: 400)
        #expect(later.now.position == 760)
        #expect(later.candles.last?.x == 640)
    }

    // MARK: - Lock Screen: Reset

    @Test("Reset Keel needs the word RESET, clears the PIN and the settings, and keeps lists, alerts, and notifications")
    func resettingKeel() async throws {
        try await Support.withStore { store in
            try await store.changeSetting(.riseAndFall(.redUp))
            let kept = (store.alertEngineState.rules.map(\.id), store.notificationEntries.count, store.watchlists.count)
            let lock = LockScreenViewModel(store: store)
            #expect(await store.lockWorkspace())
            #expect(lock.resetForm == nil)
            await lock.openReset()
            #expect(lock.resetForm?.title == "Reset Keel?")
            for wrong in ["", "reset", "RESET ", "RESE"] {
                await lock.typeResetText(wrong)
                #expect(lock.resetForm?.canSubmit == false, "\(wrong)")
                #expect(await !lock.confirmReset())
            }
            await type("123456", in: lock)
            #expect(store.isLocked, "what is typed now does not go to the places of the PIN")
            await lock.handleKey(key(.escape))
            #expect(lock.resetForm == nil)

            await lock.openReset()
            await lock.typeResetText("RESET")
            #expect(lock.resetForm?.canSubmit == true)
            #expect(await lock.confirmReset())
            #expect(!store.isLocked)
            #expect(store.lockState?.hasPIN == false)
            #expect(store.settings.riseAndFall == KeelSettings().riseAndFall)
            #expect(store.watchlists.count == kept.2)
            // The notices about the orders of the account come back with the account.
            #expect(store.notificationEntries.allSatisfy { $0.owner == .everyone })
            await store.reconnectNow()
            #expect(store.alertEngineState.rules.map(\.id) == kept.0)
            #expect(store.notificationEntries.count == kept.1)
        }
    }

    @Test("The lock screen reads in all seven languages, and Reduce Motion takes the transition away")
    func lockLanguages() async throws {
        #expect(LockScreenViewModel.openingDuration(reducesMotion: true) == 0)
        #expect(LockScreenViewModel.openingDuration(reducesMotion: false) == 0.45)
        let clock = TestClock()
        try await Support.withStore(clock: clock) { store in
            let lock = LockScreenViewModel(store: store)
            /// Every text of the lock screen, with each of its messages.
            @MainActor func texts() async throws -> [String: String] {
                #expect(await store.lockWorkspace())
                var texts = ["date": lock.dateText, "touch": lock.touchIDTitle, "forgot": lock.forgotTitle, "picker": lock.pickerLabel]
                texts["prompt"] = lock.message.text
                await lock.handleKey(key(.space))
                texts["space"] = lock.message.text
                await lock.handleKey(KeyInputEvent(key: .character("1"), isCapsLockOn: true))
                texts["caps"] = lock.message.text
                await lock.handleKey(KeyInputEvent(key: .delete, isCapsLockOn: false))
                await type("000000", in: lock)
                texts["wrong"] = lock.message.text
                for _ in 1..<5 { await type("000000", in: lock) }
                texts["wait"] = lock.message.text
                await lock.openReset()
                let form = try #require(lock.resetForm)
                texts["reset title"] = form.title
                texts["reset text"] = form.text
                texts["reset clears"] = form.clears
                texts["reset keeps"] = form.keeps
                texts["reset field"] = form.fieldLabel
                texts["reset submit"] = form.submitTitle
                texts["reset cancel"] = form.cancelTitle
                await lock.cancelReset()
                clock.advance(by: .seconds(30))
                await lock.tick()
                await type("123456", in: lock)
                #expect(!store.isLocked)
                return texts
            }
            let english = try await texts()
            for language in Support.translations {
                try await store.changeSetting(.language(language))
                // The company's name, the key's name, and the word to type are the same in every language.
                let names = ["picker": "NVIDIA Corp", "caps": "Caps Lock"]
                for (place, text) in try await texts() {
                    Support.expectTranslated(text, from: english[place] ?? "", language, except: names[place] ?? "RESET")
                }
            }
        }
    }

    // MARK: - Keyboard Shortcuts and About

    @Test("The shortcuts are those of the menus, in three columns in reading order, and the search keeps whole groups")
    func shortcuts() async throws {
        try await Support.withStore { store in
            let model = ShortcutsViewModel(store: store)
            let all = model.groups
            let inMenus = CommandRouter.shortcutCheatSheet(from: store.menus())
            #expect(all.map(\.title) == inMenus.map(\.title))
            #expect(all.flatMap(\.rows).count == inMenus.flatMap(\.rows).count)
            #expect(all.flatMap(\.rows).count > 40)

            let columns = model.columns()
            #expect(columns.count == 3)
            #expect(columns.flatMap { $0 } == all, "the order runs down the columns, and no group is broken")
            let heights = columns.map { $0.map { $0.rows.count + 2 }.reduce(0, +) }
            let tallestGroup = all.map { $0.rows.count + 2 }.max() ?? 0
            #expect((heights.max() ?? 0) <= max(tallestGroup, heights.reduce(0, +) / 3 + tallestGroup))
            #expect(model.columns(1).count == 1)

            model.type("  alert ")
            let found = model.groups.flatMap(\.rows)
            #expect(!found.isEmpty && found.count < 10)
            #expect(found.allSatisfy { $0.actionDescription.localizedStandardContains("alert") })
            let trade = try #require(all.first { $0.title == "Trade" })
            model.type("trade")
            #expect(model.groups.first { $0.title == "Trade" } == trade, "the title matches, so every row stays")
            model.type("no such thing")
            #expect(model.columns().isEmpty)
            #expect(Support.isReadable(model.emptyText))

            model.type("")
            for language in Support.translations {
                try await store.changeSetting(.language(language))
                #expect(model.groups.map(\.rows.count) == all.map(\.rows.count))
                for (group, english) in zip(model.groups, all) {
                    // A key is a sign in every language; what the pointer does is a word.
                    let words = english.rows.filter { ["Double-click", "Right-click", "Drag"].contains($0.keys) }.count
                    #expect(words == (english.title == "Pointer and Keys" ? 3 : 0))
                    let space = store.localizer.string("shortcuts.key.space")
                    #expect(group.rows.dropFirst(words).map(\.keys) == english.rows.dropFirst(words).map { $0.keys == "Space" ? space : $0.keys })
                    #expect(zip(group.rows, english.rows).prefix(words).allSatisfy { $0.keys != $1.keys })
                    for (row, before) in zip(group.rows, english.rows) {
                        #expect(Support.isReadable(row.actionDescription))
                        #expect(row.actionDescription != before.actionDescription)
                    }
                }
            }
        }
    }

    @Test("About names the version, the Gateway, and the account, in every language")
    func about() async throws {
        try await Support.withStore { store in
            let model = AboutViewModel(store: store, version: "1.0")
            #expect(model.name == "Keel")
            #expect(model.versionText == "Version 1.0")
            #expect(model.text == "A trading client for Interactive Brokers: US stocks, ETFs and their options, through IB Gateway 10.53 on this Mac.")
            #expect(model.accountText == "DEMO")
            let english = (text: model.text, icon: model.iconLabel)
            for language in Support.translations {
                try await store.changeSetting(.language(language))
                Support.expectTranslated(model.text, from: english.text, language, except: "Interactive Brokers")
                Support.expectTranslated(model.iconLabel, from: english.icon, language)
                #expect(model.versionText.contains("1.0"))
            }
        }
    }
}
