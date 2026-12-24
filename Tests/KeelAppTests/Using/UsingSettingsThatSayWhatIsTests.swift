import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A120 in the real window: one search for a symbol everywhere, the button Connect, and what IBKR answered about market data.
@Suite("Using the app: settings say what is", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct UsingSettingsThatSayWhatIsTests {
    private actor Place: BrokerGatewayControl {
        private(set) var places: [GatewayPlace] = []
        private(set) var leaves = 0
        func setReadOnly(_ isOn: Bool) {}
        func use(_ place: GatewayPlace) { places.append(place) }
        func leaveConnection() { leaves += 1 }
        func setAutoReconnect(_ isOn: Bool) {}
    }

    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func settings(_ language: AppLanguageChoice) -> KeelSettings {
        var settings = KeelSettings()
        settings.language = language
        return settings
    }

    private func opens(_ pane: SettingsPane, _ user: AppUser) async throws {
        user.store.openSettings(pane: pane)
        await user.turns(to: try #require(await user.opensWindow("settings")))
        await user.settle()
    }

    private func reads(_ text: String, _ user: AppUser) -> Bool {
        (user.window.contentView?.spokenElements ?? []).contains {
            $0.accessibilityLabel()?.contains(text) == true || $0.accessibilityHelp()?.contains(text) == true
                || ($0.accessibilityValue() as? String)?.contains(text) == true
        }
    }

    // MARK: - One Search

    private func strip(_ user: AppUser) async throws -> MarketStripReorderView {
        let editor = try #require(user.window.contentView?.firstSubview(MarketStripReorderView.self))
        editor.scrollToVisible(editor.bounds)
        await user.settle()
        return editor
    }

    @Test("Three symbols in a row: a suggestion with the arrows, one typed, one clicked; the popover stays, and Esc gives the button the keyboard", arguments: languages)
    func threeInARow(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language)) { user in
            try await opens(.general, user)
            let words = user.store.localizer, editor = try await strip(user)
            let search = user.controller.settingsWindowController.viewModel.stripSearch
            let before = user.store.settings.marketStripSymbols
            try await user.click(.view(editor.addButton))
            #expect(await user.nowSees(.kind(SymbolSearchPopoverContentView.self)))
            #expect(reads(words.string("symbolSearch.suggested"), user) && reads("SPY", user))
            #expect(user.keyboardOwner.isIn(SymbolSearchPopoverContentView.self), "\(user.keyboardOwner)")
            await user.press(.down)
            await user.press(.down)
            await user.press(.return)
            #expect(await user.waits { user.store.settings.marketStripSymbols == before + ["QQQ"] })
            #expect(search.isOpen && user.keyboardOwner.isIn(SymbolSearchPopoverContentView.self))
            await user.type("nvda")
            await user.press(.return)
            #expect(await user.waits { user.store.settings.marketStripSymbols == before + ["QQQ", "NVDA"] })
            #expect(await user.waits { user.keyboardOwner.text == "" }, "The field is empty for the next one.")
            // What is there is dimmed and says so.
            await user.type("nvda")
            #expect(await user.waits { reads(words.string("symbolSearch.strip.there"), user) })
            await user.press("a", .command)
            await user.type("mic")
            #expect(await user.waits { search.state.rows.contains { $0.symbol == "MSFT" } })
            let rows = try #require(user.sight.views(of: SymbolSearchRowsView.self).first as? SymbolSearchRowsView)
            let place = try #require(search.state.rows.firstIndex { $0.symbol == "MSFT" })
            let row = rows.rowRect(place)
            try await user.click(.view(rows).part(row.midX / rows.bounds.width, row.midY / rows.bounds.height))
            #expect(await user.waits { user.store.settings.marketStripSymbols == before + ["QQQ", "NVDA", "MSFT"] })
            #expect(search.isOpen)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(SymbolSearchPopoverContentView.self)))
            #expect(user.window.firstResponder === editor.addButton, "\(user.keyboardOwner)")
            #expect(user.store.auxiliaryWindow("settings") != nil, "Esc closed the search only.")
            await user.press(.space)
            #expect(await user.waits { search.isOpen })
        }
    }

    @Test("A full strip and a lost connection dim the button, and it says which it is", arguments: languages)
    func whyNot(_ language: AppLanguageChoice) async throws {
        var full = settings(language)
        full.marketStripSymbols = ["SPX", "NDX", "RUT", "VIX", "SPY", "QQQ", "IWM"]
        try await AppUser.opensKeel(settings: full) { user in
            try await opens(.general, user)
            let words = user.store.localizer, editor = try await strip(user)
            try await user.click(.view(editor.addButton))
            await user.type("nvda")
            await user.press(.return)
            #expect(await user.waits { user.store.settings.marketStripSymbols.count == 8 })
            #expect(await user.nowMisses(.kind(SymbolSearchPopoverContentView.self)), "There is no room for another.")
            let reason = words.slotted("settings.strip.full", ["n": "8"])
            #expect(!editor.addButton.isEnabled && editor.addButton.disabledReason == reason, "\(editor.addButton.disabledReason ?? "")")
            try? await user.click(.view(editor.addButton))
            #expect(await user.nowMisses(.kind(SymbolSearchPopoverContentView.self)))
            await user.controller.settingsWindowController.viewModel.removeStripSymbol("NVDA")
            #expect(await user.waits { editor.addButton.isEnabled })
            // The connection goes while the search is open.
            await user.store.setSimulatedConnection(up: false)
            #expect(await user.waits { !editor.addButton.isEnabled && editor.addButton.disabledReason == words.string("settings.lock.offline") })
        }
    }

    @Test("Lock Screen Stocks: every suggestion says what it is, Esc gives the plus button the keyboard, and the wheel's place in the list stays while prices come", arguments: languages)
    func lockStocks(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language)) { user in
            try await opens(.privacyAndSecurity, user)
            let stocks = try #require(user.window.contentView?.firstSubview(LockScreenStocksView.self)), search = stocks.viewModel.search
            stocks.scrollToVisible(stocks.bounds)
            await user.settle()
            try await user.click(.view(stocks.plusButton))
            #expect(await user.nowSees(.kind(SymbolSearchPopoverContentView.self)))
            #expect(!search.state.rows.isEmpty && search.state.rows.allSatisfy { !$0.name.isEmpty && !$0.trailingText.isEmpty })
            let rows = try #require(user.sight.views(of: SymbolSearchRowsView.self).first as? SymbolSearchRowsView)
            await user.type("inc")
            #expect(await user.waits { search.state.rows.count > SymbolSearchViewModel.visibleRows }, "\(search.state.rows.count)")
            await user.settle()
            #expect(rows.visibleRect.minY < 1)
            rows.scrollToVisible(rows.rowRect(search.state.rows.count - 1))
            let place = rows.visibleRect.minY
            #expect(place > 1)
            user.controller.settingsWindowController.viewModel.onChange?()
            await user.settle()
            #expect(rows.visibleRect.minY == place)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(SymbolSearchPopoverContentView.self)))
            #expect(user.window.firstResponder === stocks.plusButton, "\(user.keyboardOwner)")
        }
    }

    @Test("The symbol of an order's price condition is found the same way: arrows and Return, a click, and Esc closes the matches before the editor", arguments: languages)
    func condition(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language)) { user in
            let words = user.store.localizer
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 184))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.click(.named(words.string("ticket.more.title")))
            try await user.click(user.button(words.string("ticket.ui.edit")))
            let popover = try #require(user.sight.views(of: OrderConditionsPopover.self).first as? OrderConditionsPopover)
            let symbol = Spot.named(words.string("portfolio.col.symbol"), in: OrderConditionsPopover.self)
            try await user.click(symbol)
            #expect(popover.matchesView == nil, "Nothing opens before something is typed.")
            await user.press("a", .command)
            await user.type("mic")
            #expect(await user.waits { popover.symbolSearch?.state.rows.isEmpty == false && popover.matchesView != nil }, "\(String(describing: popover.symbolSearch?.state)) \(String(describing: popover.symbolSearch?.typedText)) \(user.keyboardOwner)")
            #expect(popover.isChoosing, "The line below calls nothing unknown while matches stand there.")
            let first = try #require(popover.symbolSearch?.state.rows.first(where: \.isHighlighted)?.symbol)
            await user.press(.down)
            let next = try #require(popover.symbolSearch?.state.rows.first(where: \.isHighlighted)?.symbol)
            #expect(next != first)
            await user.press(.return)
            #expect(await user.waits { popover.matchesView == nil && user.keyboardOwner.text == next }, "\(user.keyboardOwner)")
            // Esc: the matches, then the editor.
            await user.press("a", .command)
            await user.type("cost")
            #expect(await user.waits { popover.symbolSearch?.state.rows.contains { $0.symbol == "COST" } == true })
            await user.press(.escape)
            #expect(await user.waits { popover.matchesView == nil } && !popover.isHidden && !popover.isChoosing)
            await user.press(.escape)
            #expect(await user.waits { user.sight.views(of: OrderConditionsPopover.self).isEmpty || popover.isHidden })
            #expect(await user.nowSees(.kind(OrderFormView.self)))
        }
    }

    // MARK: - Connect

    private func field(_ key: String, _ user: AppUser) throws -> KeelTextField {
        let label = user.store.localizer.string(key)
        return try #require(user.sight.views(of: KeelTextField.self).compactMap { $0 as? KeelTextField }.first { field in
            field.subviews.contains { $0.accessibilityLabel() == label } || field.accessibilityLabel() == label
        }, "\(key)")
    }

    private func line(_ user: AppUser) throws -> SettingsConnectionView {
        try #require(user.sight.views(of: SettingsConnectionView.self).first as? SettingsConnectionView)
    }

    @Test("The first connection by hand: the pane opens in Host, Return goes to Port, leaving connects nothing, and Connect takes the field that has the keyboard", arguments: languages)
    func firstConnection(_ language: AppLanguageChoice) async throws {
        let place = Place()
        try await AppUser.opensKeel(settings: settings(language), gateway: .slow(.zero), run: GatewayRun(control: place), likeGateway: true) { user in
            let store = user.store, words = store.localizer
            await store.connect()
            #expect(store.firstConnection == .withoutAddress)
            try await opens(.connection, user)
            let host = try field("settings.gateway.host", user), port = try field("settings.gateway.port", user)
            #expect(await user.waits { user.keyboardOwner.isIn(KeelTextField.self) })
            #expect(host.placeholder == "127.0.0.1" && port.placeholder.count == 4)
            #expect(words.string("settings.gateway.port.help").contains(port.placeholder), "The port of a paper Gateway, as the line below names it.")
            let button = try line(user).connectButton
            #expect(!button.isEnabled && button.disabledReason == words.string("settings.connect.typeFirst"))
            #expect(reads(words.string("start.notConnected"), user))
            await user.type("gateway.example")
            await user.press(.return)
            #expect(await user.waits { store.gatewayChoice.host == "gateway.example" })
            #expect(await place.places.isEmpty)
            await user.type("4321")
            #expect(await user.waits { (try? field("settings.gateway.port", user))?.text == "4321" }, "Return in Host went to Port.")
            #expect(await user.waits { (try? line(user).connectButton.isEnabled) == true }, "What stands in the field counts before it is left.")
            #expect(await place.places.isEmpty && !store.connectionState.isConnected)
            // Port still has the keyboard: the click takes what stands in it.
            try await user.click(.view(try line(user).connectButton))
            #expect(await user.waits { store.connectionState.isConnected })
            #expect(await place.places == [GatewayPlace(host: "gateway.example", port: 4321, clientId: 41)])
            #expect(await user.waits { reads(words.string("settings.data.farms.connected"), user) && (try? line(user).connectButton.isHidden) == true })
        }
    }

    @Test("A wrong port, then the right one, each with the button while Port has the keyboard; what is wrong stands beside it until then", arguments: languages)
    func wrongPort(_ language: AppLanguageChoice) async throws {
        let place = Place()
        let run = GatewayRun(choice: GatewayChoice(host: "gateway.example", port: 4_998), control: place)
        try await AppUser.opensKeel(settings: settings(language), gateway: .refuses(.gatewayProblem(.refused)), run: run, likeGateway: true) { user in
            let store = user.store
            try await opens(.connection, user)
            let refused = store.sentence(for: .refused, isInSettings: true)
            #expect(await user.waits { reads(refused, user) && (try? line(user).connectButton.isEnabled) == true })
            for port in ["4999", "4321"] {
                try await user.click(.view(try field("settings.gateway.port", user)))
                await user.press("a", .command)
                await user.type(port)
                #expect(await user.waits { reads(store.localizer.slotted("settings.connect.where", ["host": "gateway.example", "port": port]), user) })
                #expect(!store.connectionState.isConnected)
                if port == "4321" { await user.broker.meetConnections(with: nil) }
                try await user.click(.view(try line(user).connectButton))
                if port == "4999" { #expect(await user.waits { reads(refused, user) }, "\(refused)") }
            }
            #expect(await user.waits { store.connectionState.isConnected && !reads(refused, user) })
            #expect(await place.places.map(\.port) == [4_999, 4_321])
            #expect(await user.waits { (try? line(user).connectButton.isHidden) == true })
        }
    }

    @Test("An address that the disk does not take is said, and Connect does not go to the former one instead", arguments: languages)
    func unwritten(_ language: AppLanguageChoice) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a120-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let config = folder.appendingPathComponent("config").path(percentEncoded: false)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: config)
            try? FileManager.default.removeItem(at: folder)
        }
        let place = Place(), run = GatewayRun(choice: GatewayChoice(host: "gateway.example", port: 4_998), control: place)
        try await AppUser.opensKeel(settings: settings(language), folder: folder, gateway: .refuses(.gatewayProblem(.refused)), run: run, likeGateway: true) { user in
            let store = user.store
            try await opens(.connection, user)
            #expect(await user.waits { (try? line(user).connectButton.isEnabled) == true })
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: config)
            // The former address would take a connection now.
            await user.broker.meetConnections(with: nil)
            try await user.click(.view(try field("settings.gateway.port", user)))
            await user.press("a", .command)
            await user.type("4321")
            await user.press(.return)
            #expect(await user.waits { store.isGatewayChoiceUnsaved && reads(store.localizer.string("settings.market.unsaved"), user) })
            await user.settle()
            #expect(!store.connectionState.isConnected)
            #expect(await place.places.isEmpty)
            // The disk works again: the same press goes through.
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: config)
            try await user.click(.view(try field("settings.gateway.port", user)))
            await user.press("a", .command)
            await user.type("4321")
            try await user.click(.view(try line(user).connectButton))
            #expect(await user.waits { store.connectionState.isConnected && !store.isGatewayChoiceUnsaved })
            #expect(await place.places.map(\.port) == [4_321])
        }
    }

    // MARK: - Market Data

    @Test("Your Market Data says what IBKR answered: live, delayed by name, refused, and what nobody asked for", arguments: languages)
    func marketData(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language)) { user in
            let store = user.store, words = store.localizer
            try await opens(.dataBudget, user)
            @MainActor func shows(_ info: GatewayInfoSnapshot) async {
                store.gatewayInfo = info
                user.controller.settingsWindowController.viewModel.onChange?()
                await user.settle()
            }
            await shows(GatewayInfoSnapshot(
                accountId: nil, usEquitiesPermission: .streaming, usOptionsPermission: .unknown, delayedSymbols: ["SPX", "VIX"],
                dataSeen: BrokerDataSeen(delayedIndexes: ["SPX"], refusedIndexes: ["VIX"], depthVenues: ["IEX"], missingDepthVenues: ["NASDAQ", "NYSE"])
            ))
            #expect(reads(words.string("settings.group.marketData"), user))
            #expect(reads(words.string("settings.marketData.live"), user) && reads(words.string("settings.marketData.notAsked"), user))
            #expect(reads(words.string("settings.marketData.options.ask"), user))
            #expect(reads(store.phraseBook.permissionLabel(.delayed), user))
            #expect(reads(words.slotted("settings.marketData.withoutSubscription", ["names": words.list(["SPX", "VIX"])]), user))
            #expect(reads("IEX", user) && reads(words.slotted("settings.marketData.depth.missing", ["names": words.list(["NASDAQ", "NYSE"])]), user))
            // A book was refused and no exchange was named: that is an answer too.
            await shows(GatewayInfoSnapshot(
                accountId: nil, usEquitiesPermission: .streaming, usOptionsPermission: .streaming, delayedSymbols: [],
                dataSeen: BrokerDataSeen(liveIndexes: ["SPX"], isDepthRefused: true)
            ))
            #expect(reads(words.string("settings.marketData.none"), user) && reads(words.string("settings.marketData.depth.refused"), user))
            #expect(!reads(words.string("settings.marketData.notAsked"), user))
            // Nobody asked for anything: no word of a subscription.
            await shows(GatewayInfoSnapshot(accountId: nil, usEquitiesPermission: .unknown, usOptionsPermission: .unknown, delayedSymbols: [], dataSeen: BrokerDataSeen()))
            let missing = [words.string("settings.marketData.withoutSubscription"), words.string("settings.marketData.depth.missing")]
                .map { String($0.prefix { $0 != "{" }) }
            #expect(missing.allSatisfy { !reads($0, user) })
            #expect(reads(words.string("settings.marketData.depth.ask"), user) && reads(words.string("settings.marketData.indexes.ask"), user))
        }
    }
}
