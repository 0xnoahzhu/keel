import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// A94 in the store: which lines stand above the pages, why a price is missing, and what Settings says of the connection.
@Suite("A94: the connection, said right", .timeLimit(.minutes(2)))
@MainActor
struct TheConnectionSaidRightTests {
    /// A store over the simulated market that behaves as one over IB Gateway.
    private func opens(
        _ meets: SimulatedBroker.GatewayMishap? = nil, isReadOnly: Bool = false, settings: KeelSettings? = nil,
        _ work: (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let run = GatewayRun(
            choice: GatewayChoice(host: "gateway.example", port: 4_321, isReadOnly: isReadOnly), control: Places.shared
        )
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, initialSettings: settings, gatewayRun: run, isLikeGateway: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        if let meets { await broker.meetConnections(with: meets) }
        await store.open()
        await store.connect()
        do { try await work(store, broker, clock) } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    /// The page asks for the book, as it does when it is on the screen.
    private func readsBook(_ symbol: String, _ store: KeelStore) async {
        await store.selectSymbol(symbol, page: .trade)
        store.selectTradeDetailTab(.book)
        for _ in 0..<2 {
            store.syncTradeDetailNeeds(isVisible: true)
            await store.market.settled()
        }
        await store.flushBrokerEvents()
    }

    private func says(_ store: KeelStore) -> [String] { store.connectionBanners.map(\.title) }

    // MARK: - The lines above the pages

    @Test("REH-F11: view only, paused quotes and the news about the alerts stand together, orders first; Dismiss takes the news alone")
    func order() async throws {
        try await opens(isReadOnly: true) { store, broker, _ in
            await broker.setReadOnly(true)
            await store.flushBrokerEvents()
            store.accountDesk.tellsOfSimulatedAlerts = true
            let news = store.localizer.string("markets.alerts.title")
            guard case .viewOnly? = store.connectionBanners.first else { Issue.record("\(says(store))"); return }
            #expect(says(store).last == news && says(store).count == 2)
            await broker.setCompetingSessionPaused(true)
            await store.flushBrokerEvents()
            #expect(says(store).count == 3 && says(store)[1] == "Quotes paused." && says(store)[2] == news)
            store.dismissConnectionBanner()
            #expect(says(store).count == 2 && !says(store).contains(news))
            for banner in store.connectionBanners { store.dismiss(banner) }
            #expect(says(store).count == 2, "They go with their cause.")
            await broker.setCompetingSessionPaused(false)
            await store.flushBrokerEvents()
            #expect(says(store).count == 1)
        }
    }

    @Test("What came during an outage does not hide that nothing can be sent; Dismiss takes it away and leaves View only")
    func restoredBesideViewOnly() async throws {
        try await opens(isReadOnly: true) { store, broker, _ in
            await broker.setReadOnly(true)
            await store.flushBrokerEvents()
            store.lastOutageRecovery = BrokerOutageRecoverySummary(
                lostAt: store.clock.now.addingTimeInterval(-60), restoredAt: store.clock.now, backfilledBarsCount: 1, missedFillsCount: 2,
                subscriptionsPreservedByGateway: false
            )
            #expect(store.connectionBanners.map(\.canBeDismissed) == [true, false], "\(says(store))")
            guard case .restored? = store.connectionBanners.first, case .viewOnly? = store.connectionBanners.last else {
                Issue.record("\(says(store))")
                return
            }
            store.dismissConnectionBanner()
            #expect(store.lastOutageRecovery == nil && says(store).count == 1)
            guard case .viewOnly? = store.connectionBanner else { Issue.record("\(says(store))"); return }
        }
    }

    // MARK: - Why a price is missing

    @Test("REH-F12: without a connection nothing is called frozen where no row ever stood, and a stock says why its book is empty")
    func nothingFrozenWithoutRows() async throws {
        try await opens(.refuses(.gatewayProblem(.refused))) { store, _, _ in
            for symbol in ["SPX", "NVDA"] {
                await readsBook(symbol, store)
                let details = await store.tradeDetailViewModel()
                #expect(details.book.isUnavailable && details.tape.isUnavailable)
                #expect(details.book.bannerNotes.isEmpty && details.tape.bannerNotes.isEmpty)
                #expect(details.book.unavailableMessage != "\u{2014}" && details.tape.unavailableMessage != "\u{2014}", "\(symbol)")
            }
            // The tiles of Charts neither, and their sentence is short enough for a narrow one.
            store.chartsGridState.activeSetId = store.selectedWatchlistId
            await store.navigate(to: .charts)
            store.setChartsTilesVisible(await store.chartsGridViewModel().tiles, setId: store.chartsGridState.activeSetId)
            await store.market.settled()
            let tiles = await store.chartsGridViewModel().tiles
            #expect(!tiles.isEmpty && tiles.allSatisfy { $0.bars.isEmpty && !$0.isFrozen && $0.frozenStatusText == nil && $0.countdownOrStatusText != "Frozen" })
            #expect(tiles.allSatisfy { $0.messageText == "IB Gateway is not connected." }, "\(tiles.map(\.messageText))")
        }
    }

    @Test("While another session has the prices, the head of Trade, the strip, the book, the facts and the preview say so", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func paused(_ language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await opens(settings: settings) { store, broker, _ in
            await readsBook("NVDA", store)
            let nvda = try #require(store.brokerContract(forSymbol: "NVDA"))
            #expect(store.priceReason(for: nvda) == nil)
            await broker.setCompetingSessionPaused(true)
            await store.flushBrokerEvents()
            #expect(store.priceReason(for: nvda) == .takenByAnotherSession)
            // "Paused: login in use elsewhere", and the same in Chinese.
            let words = language == .english
                ? "Paused: login in use elsewhere" : "\u{5DF2}\u{6682}\u{505C}\u{FF1A}\u{767B}\u{5F55}\u{5728}\u{522B}\u{5904}\u{4F7F}\u{7528}"
            #expect(store.localizer.words(.takenByAnotherSession) == words)
            #expect(store.marketStrip.isFrozen && store.marketStrip.frozenText == words)
            let trade = await store.tradeChartViewModel().quoteHeader
            #expect(trade.frozenText == words && trade.isFrozen)
            let details = await store.tradeDetailViewModel()
            #expect(details.book.bannerNotes == [words])
            #expect(details.facts.sections.flatMap(\.rows).first { $0.id == "list:data" }?.value == words)
            let held = try #require(store.livePositions.first { $0.contract == nvda || $0.contract.symbol == "NVDA" && $0.contract.kind != .option })
            await store.navigate(to: .portfolio)
            store.setSelection(.position(id: held.id))
            store.openPeek()
            store.updatePeekMarketNeeds()
            let head = store.peekPanelViewModel().head
            #expect(head.quoteColumn?.sessionLabel == words && head.quoteColumn?.isFrozen == true)
            #expect(head.sentence.contains("@"), "The shares and what they cost stay: \(head.sentence)")
        }
    }

    @Test("After a reconnection the rows of the book from before are called frozen until the new ones have come")
    func bookOfBefore() async throws {
        try await opens { store, _, _ in
            await readsBook("NVDA", store)
            let before = await store.tradeDetailViewModel().book
            #expect(!before.isUnavailable && before.bannerNotes.isEmpty)
            @MainActor func isBack(_ seconds: Double) {
                let at = store.clock.now.addingTimeInterval(seconds)
                store.lastOutageRecovery = BrokerOutageRecoverySummary(lostAt: at.addingTimeInterval(-9), restoredAt: at)
            }
            isBack(5)
            #expect(await store.tradeDetailViewModel().book.bannerNotes == ["Frozen"])
            isBack(-3_600)
            #expect(await store.tradeDetailViewModel().book.bannerNotes.isEmpty)
        }
    }

    @Test("Each reason has a few words and a sentence of its own in both languages")
    func words() async throws {
        let codes = [354, 10_089, 10_090, 10_091, 10_168, 10_186]
        let reasons: [PriceReason] = [
            .takenByAnotherSession, .standsStill, .refused(.gatewayError(code: 354, message: "x")), .refused(.gatewayError(code: 200, message: "x")),
            .refused(.gatewayError(code: MarketHub.quoteLimitErrorCode, message: "x"))
        ]
        for localizer in [Localizer(choice: .english), Localizer(choice: .simplifiedChinese)] {
            #expect(Set(reasons.map(localizer.words)).count == reasons.count)
            #expect(Set(codes.map { localizer.words(.refused(.gatewayError(code: $0, message: "x"))) }).count == 1)
            for reason in reasons {
                let texts = [localizer.words(reason), localizer.sentence(reason, now: .now)]
                #expect(!texts.contains { $0.isEmpty || $0.contains("price.why") || $0.contains("%@") }, "\(texts)")
            }
            // What the login may see: five different words.
            let phrases = PhraseBook(localizer: localizer)
            let all: [BrokerMarketDataPermission] = [.streaming, .delayed, .unsubscribed, .competingSessionPaused, .unknown]
            #expect(Set(all.map(phrases.permissionLabel)).count == all.count)
        }
    }

    // MARK: - The account in the title

    @Test("REH-F9: a login that Keel does not take leaves no account of the last time in the title", arguments: [
        BrokerError.gatewayProblem(.notPaper), .gatewayProblem(.notInDollars)
    ])
    func title(_ error: BrokerError) async throws {
        try await opens { store, _, _ in
            #expect(store.toolbarStatus.account != nil)
        }
        try await opens(.refuses(error)) { store, _, _ in
            #expect(store.toolbarStatus.account == nil && store.toolbarStatus.accountModeBadgeText.isEmpty)
        }
    }

    // MARK: - A corrected address

    @Test("REH-F2, A120: with Connect a corrected port is asked at once, also after a refusal that nobody tries again, and the old reason is gone", arguments: [
        GatewayProblem.refused, .clientNumberInUse
    ])
    func corrected(_ problem: GatewayProblem) async throws {
        var settings = KeelSettings()
        settings.autoReconnect = false
        try await opens(.refuses(.gatewayProblem(problem)), settings: settings) { store, broker, clock in
            #expect(store.firstConnectionSentence == store.sentence(for: problem))
            clock.advance(seconds: 3_600)
            for _ in 0..<200 { await Task.yield() }
            #expect(store.isAwaitingFirstConnection, "Switched off: nobody tries again.")
            await broker.meetConnections(with: nil)
            await store.changeGateway(.port(4_322))
            #expect(!store.connectionState.isConnected && store.isAwaitingFirstConnection, "Typing connects nothing.")
            await store.reconnectNow()
            #expect(store.firstConnectionSentence != store.sentence(for: problem))
            for _ in 0..<2_000 where !store.connectionState.isConnected { try await Task.sleep(for: .milliseconds(2)) }
            #expect(store.connectionState.isConnected)
        }
    }

    // MARK: - Settings

    private func rows(_ model: SettingsViewModel) -> [String: SettingsRow] {
        Dictionary(model.sections.flatMap { section -> [SettingsRow] in
            if case .rows(let rows) = section.content { rows } else { [] }
        }.map { ($0.id, $0) }) { first, _ in first }
    }

    @Test("REH-F10: a wrong entry stays with its reason until it is changed or taken back, and takes as much room as the help")
    func wrongEntry() async throws {
        try await opens { store, _, _ in
            store.openSettings(pane: .connection)
            let model = SettingsViewModel(store: store)
            for (field, id, wrong) in [
                (SettingsField.gatewayHost, "gateway.host", "a b"), (.gatewayPort, "gateway.port", "70000"), (.gatewayClientId, "gateway.client", "0")
            ] {
                let choice = store.gatewayChoice
                let help = rows(model)[id]?.help
                #expect(help?.isEmpty == false)
                model.typeField(field, wrong)
                await model.commitField(field)
                let row = try #require(rows(model)[id])
                guard case .field(let state) = row.control else { Issue.record("\(id) is no field"); return }
                #expect(state.text == wrong && !state.isValid && store.gatewayChoice == choice)
                #expect(row.help == store.localizer.string("settings.\(id).wrong") && row.roomFor == help)
                #expect(model.takeBackWrongEntry(field) && !model.takeBackWrongEntry(field))
                #expect(rows(model)[id]?.help == help)
            }
        }
    }

    @Test("FRAME-X2: Reconnect automatically is on, is kept, and holds off the next attempt")
    func reconnectSwitch() async throws {
        try await opens(.refuses(.gatewayProblem(.refused))) { store, broker, clock in
            store.openSettings(pane: .connection)
            let model = SettingsViewModel(store: store)
            guard case .toggle(let toggle)? = rows(model)["gateway.reconnect"]?.control else { Issue.record("no switch"); return }
            #expect(toggle.isOn && toggle.change == .autoReconnect(false) && toggle.offReason == nil)
            await model.perform(.autoReconnect(false))
            #expect(!store.settings.autoReconnect)
            #expect(try await store.settingsStore.load().autoReconnect == false)
            let refusals = store.firstConnectionDesk.refusals
            clock.advance(seconds: 600)
            for _ in 0..<300 { await Task.yield() }
            #expect(store.firstConnectionDesk.refusals == refusals && store.isAwaitingFirstConnection)
            await broker.meetConnections(with: nil)
            await model.perform(.autoReconnect(true))
            for _ in 0..<2_000 where !store.connectionState.isConnected { try await Task.sleep(for: .milliseconds(2)) }
            #expect(store.connectionState.isConnected, "On again: it looks at once.")
        }
    }

    @Test("REH-F12: in Settings no sentence sends anybody to Settings, and no line names codes that did not come")
    func inSettings() async throws {
        for problem in GatewayProblem.allCases {
            try await opens(.refuses(.gatewayProblem(problem))) { store, _, _ in
                for (language, word) in [(AppLanguageChoice.english, "Settings"), (.simplifiedChinese, "\u{8BBE}\u{7F6E}\u{4E2D}")] {
                    try await store.changeSetting(.language(language))
                    let sentence = try #require(store.whyNotConnected(isInSettings: true))
                    // macOS's own settings are another window.
                    if [.refused, .unknownName, .clientNumberInUse].contains(problem) { #expect(!sentence.contains(word), "\(sentence)") }
                    #expect(!sentence.contains("gateway.problem"))
                }
            }
        }
    }
}

private actor Places: BrokerGatewayControl {
    static let shared = Places()
    func setReadOnly(_ isOn: Bool) {}
    func use(_ place: GatewayPlace) {}
    func leaveConnection() {}
    func setAutoReconnect(_ isOn: Bool) {}
}
