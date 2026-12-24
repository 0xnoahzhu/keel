import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// `A90`: what the commands act on, and what the alerts say. The names carry the numbers of `AUDIT-1.md`.
@Suite("A90: menus, lists and alerts")
@MainActor
struct MenusListsAndAlertsTests {
    private struct Desk {
        let store: KeelStore
        let broker: SimulatedBroker
        let sound: SilentSoundOutput
        let notifier: SilentUserNotifier

        @MainActor func title(_ id: CommandId) -> String { CommandRouter.find(id, in: store.menus())?.title ?? "" }
        @MainActor func isOn(_ id: CommandId) -> Bool { CommandRouter.find(id, in: store.menus())?.isEnabled == true }
    }

    private func withDesk(_ body: @MainActor (Desk) async throws -> Void) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock, tickInterval: .seconds(86_400))
        let (sound, notifier) = (SilentSoundOutput(), SilentUserNotifier())
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, initialPIN: "123456", effects: .silent(sound: sound, notifier: notifier)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        do {
            try await body(Desk(store: store, broker: broker, sound: sound, notifier: notifier))
        } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    // MARK: - Commands

    @Test("FRAME-1: Option Chain and Depth and Time & Sales open the stock that Buy names")
    func commandsOfOneStock() async throws {
        try await withDesk { desk in
            let store = desk.store
            @MainActor func select(_ matches: (Position) -> Bool) async throws -> String {
                await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
                await store.navigate(to: .portfolio)
                let row = store.effectivePositions.first(where: matches)
                store.setSelection(.position(id: try #require(row).id))
                #expect(store.activeSymbol == "NVDA")
                return try #require(row).contract.symbol
            }
            for command in [CommandId.chain, .book] {
                let share = try await select { $0.contract.kind != .option && $0.contract.symbol != "NVDA" }
                #expect(desk.title(.buy).contains(share))
                #expect(desk.isOn(command))
                #expect(await store.dispatchCommand(command))
                #expect(store.activeSymbol == share)
                #expect(store.navigation.page == .trade && store.navigation.tradeSubView == (command == .chain ? .optionChain : .chart))
                let underlying = try await select { $0.contract.kind == .option && $0.contract.symbol != "NVDA" }
                #expect(await store.dispatchCommand(command))
                #expect(store.activeSymbol == underlying)
            }
            // Dimmed for exactly the symbol it would open.
            await store.selectSymbol("SPX", page: .trade, tradeSubView: .chart)
            #expect(!desk.isOn(.chain))
            let share = try #require(store.effectivePositions.first { $0.contract.kind != .option })
            await store.navigate(to: .portfolio)
            store.setSelection(.position(id: share.id))
            #expect(desk.isOn(.chain))
        }
    }

    @Test("FRAME-5: the timeline folds only where it stands")
    func timelineCommand() async throws {
        try await withDesk { desk in
            let store = desk.store
            for page in [WorkspacePageId.portfolio, .charts, .history, .notifications] {
                await store.navigate(to: page)
                #expect(!desk.isOn(.timeline), "\(page)")
                let before = store.settings.showReplayBar
                #expect(await !store.dispatchCommand(.timeline))
                #expect(store.settings.showReplayBar == before)
            }
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            store.setDisplayMode(.gallery)
            #expect(!desk.isOn(.timeline))
            store.setDisplayMode(.list)
            #expect(desk.isOn(.timeline))
            let before = store.settings.showReplayBar
            #expect(await store.dispatchCommand(.timeline))
            #expect(store.settings.showReplayBar != before)
        }
    }

    @Test("FRAME-X3: every key that a list answers has a row in Keyboard Shortcuts, in both languages")
    func keysOfAList() async throws {
        try await withDesk { desk in
            for language in SupportedLanguage.allCases {
                let localizer = Localizer(language: language)
                let groups = CommandRouter.shortcutCheatSheet(from: desk.store.menus(), localizer: localizer)
                let lists = try #require(groups.first { $0.title == localizer.string("shortcuts.group.lists") })
                #expect(lists.rows.map(\.keys) == [
                    "\u{2191} \u{2193}", "\u{2190} \u{2192}", "\u{23CE}", language == .english ? "Space" : "\u{7A7A}\u{683C}", "\u{2325}\u{2191} \u{2325}\u{2193}", "\u{232B}"
                ])
                #expect(!lists.rows.contains { $0.actionDescription.hasPrefix("shortcuts.") })
            }
            // And each does it.
            let store = desk.store
            await store.selectSymbol("NVDA", page: .portfolio)
            let list = store.selectedWatchlistId
            #expect(await store.handleWatchlistKeyEvent(KeyInputEvent(key: .arrowRight, modifiers: [], isEditingText: false)))
            #expect(store.selectedWatchlistId != list)
            #expect(await store.handleWatchlistKeyEvent(KeyInputEvent(key: .arrowLeft, modifiers: [], isEditingText: false)))
            #expect(store.selectedWatchlistId == list)
        }
    }

    // MARK: - Words

    @Test("FRAME-6: no fact of a notification in the demo market names an account, also not one that an older Keel wrote down")
    func demoFacts() async throws {
        try await withDesk { desk in
            let store = desk.store, view = NotificationsViewModel(store: store)
            let old = NotificationItem(
                id: "old", timestamp: store.clock.now, kind: .reject, title: "Order rejected", body: "",
                facts: [NotificationFact(label: "Account", value: "DU0000000 \u{00B7} Paper")], isUnread: true
            )
            await store.deliverCategoryNotification(preferenceKind: .systemNotice, soundCue: .systemNotice, owner: .everyone, item: old)
            #expect(store.notificationEntries.contains { $0.id == "old" })
            view.chooseCategory(.all)
            for entry in store.notificationEntries {
                await view.select(entry.id)
                let facts = view.reader(width: 400)?.facts ?? []
                for fact in facts { #expect(!fact.value.contains("Paper") && !fact.value.contains("DU"), "\(entry.id): \(fact.value)") }
                if entry.id == "old" { #expect(facts.contains(NotificationFact(label: "Account", value: "DEMO"))) }
            }
        }
    }

    @Test("TRADE-5: a trade outside regular hours names its session, in both languages", arguments: SupportedLanguage.allCases)
    func sessionOfAPrint(language: SupportedLanguage) async throws {
        try await withDesk { desk in
            let store = desk.store
            try await store.changeSetting(.language(language == .english ? .english : .simplifiedChinese))
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            store.selectTradeDetailTab(.book)
            store.syncTradeDetailNeeds(isVisible: true)
            await store.market.settled()
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let sessions: [String?] = ["pre", "after", "overnight", "regular", nil, "something else"]
            for (index, session) in sessions.enumerated() {
                await desk.broker.say([.tradePrint(contractId: nvda.id, print: TradePrint(
                    timestamp: store.clock.now.addingTimeInterval(Double(index)), price: 184.35, size: 1_000 + index, venue: "NYSE", side: .buy, session: session
                ))])
            }
            await store.flushBrokerEvents()
            let rows = await store.tradeDetailViewModel(symbol: "NVDA").tape.rows
            for (index, session) in sessions.enumerated() {
                let tip = try #require(rows.first { $0.size == 1_000 + index }?.tooltip)
                let name = session.flatMap(SessionKind.init(rawValue:)).flatMap { $0 == .regular ? nil : store.phraseBook.sessionName($0) }
                #expect(tip == [store.localizer.string("tradeDetail.atAskCap"), name].compactMap(\.self).joined(separator: " \u{00B7} "))
            }
        }
    }

    @Test("FRAME-7: why an index has no chain is one sentence of the language, with the fund that has one")
    func indexHasNoChain() {
        #expect(PhraseBook(localizer: .english).indexHasNoChain(of: "SPY")
            == "An index cannot be traded. Trade its ETF: SPY has a chain.")
        let chinese = PhraseBook(localizer: Localizer(language: .simplifiedChinese))
        for text in [chinese.indexHasNoChain(of: "SPY"), chinese.indexHasNoChain(of: nil)] {
            let left = text.replacingOccurrences(of: "SPY", with: "").replacingOccurrences(of: "ETF", with: "")
            #expect(!left.contains { $0.isASCII && $0.isLetter }, "\(text)")
        }
    }

    // MARK: - The number at the bell

    @Test("Point 11: the bell counts what is not read, also fills behind another app, and one whose number an earlier start of the demo market used")
    func bellCountsFills() async throws {
        try await withDesk { desk in
            let store = desk.store, view = NotificationsViewModel(store: store)
            store.isAppInForeground = false
            let share = try #require(store.effectivePositions.first { $0.contract.kind != .option }).contract
            @MainActor func fill(_ price: Double, secondsAgo: Double) throws -> OrderExecution {
                try OrderExecution(
                    id: "x1", execId: "exec-x1", orderId: 9, accountId: try #require(store.shownAccount), contract: share, side: .buy, quantity: 10,
                    price: price, venue: "ARCA", timestamp: store.clock.now.addingTimeInterval(-secondsAgo), commission: 1
                )
            }
            let before = store.shownNotificationBadge.unreadCount
            for (count, earlier) in [(1, 86_400.0), (2, 0)] {
                await desk.broker.say([.executionRecorded(try fill(100 + Double(count), secondsAgo: earlier))])
                await store.flushBrokerEvents()
                #expect(store.shownNotificationBadge.unreadCount == before + count)
                #expect(store.notificationEntries.count { $0.item.isUnread } == before + count)
            }
            // The entry of the earlier one stays, and only the one it belongs to shows what IB said of the fill.
            let entries = store.notificationEntries.filter { $0.item.kind == .fill && $0.item.title.contains(" 10 \(share.symbol) @ 10") }
            #expect(entries.map { String($0.item.title.suffix(6)) } == ["102.00", "101.00"])
            let known = try #require(store.liveExecutions.first { $0.execId == "exec-x1" }).timestamp
            view.chooseCategory(.all)
            for (index, entry) in entries.enumerated() {
                await view.select(entry.id)
                let facts = view.reader(width: 400)?.facts ?? []
                #expect(facts.contains { $0.label == "Fill" } == (known == entry.item.timestamp), "\(facts)")
                // Whoever chooses one has read it, and a read one is not counted.
                #expect(store.shownNotificationBadge.unreadCount == before + 1 - index)
            }
        }
    }

    // MARK: - Bulletins

    @Test("ALERTS-3: a bulletin goes through each of its three channels by itself")
    func bulletinChannels() async throws {
        func hear(inKeel: Bool, others: Bool) async throws -> (inList: Bool, sounds: Int, notices: Int) {
            var result = (false, 0, 0)
            try await withDesk { desk in
                let store = desk.store
                try await store.changeSetting(.channels(.systemNotice, NotificationChannelFlags(inKeel: inKeel, macOS: others, sound: others)))
                store.isAppInForeground = false
                desk.sound.reset()
                desk.notifier.reset()
                await desk.broker.say([.bulletinReceived(ExchangeBulletin(
                    id: "a90", kind: .system, timestamp: store.clock.now, dayOffset: 0, minuteET: 832, title: "Notice", text: "A test."
                ))])
                await store.flushBrokerEvents()
                result = (
                    store.notificationEntries.contains { $0.id == "bul-a90" }, desk.sound.playedCues.count, desk.notifier.postedRequests.count
                )
            }
            return result
        }
        #expect(try await hear(inKeel: false, others: true) == (false, 1, 1))
        #expect(try await hear(inKeel: true, others: false) == (true, 0, 0))
        #expect(try await hear(inKeel: false, others: false) == (false, 0, 0))
    }
}

/// The same for alerts that nobody could watch, on a broker that says only what the test makes it say.
@Suite("A90: alerts that are not watched say so")
@MainActor
struct AlertsNotWatchedTests {
    private static let now = OtherMarketBroker.referenceNow
    private static let stock = OtherMarketBroker.contract(for: "ZZTA")

    private struct Fixture {
        let clock: TestClock
        let broker: OtherMarketBroker
        let store: KeelStore
        let root: URL

        @MainActor func send(_ events: BrokerEvent...) async {
            for event in events { await broker.emit(event) }
            await settle()
        }

        @MainActor func settle() async { for _ in 0..<60 { await store.flushBrokerEvents() } }

        @MainActor func price(_ last: Double) async {
            clock.advance(by: .seconds(1))
            await send(.quoteUpdated(contractId: stock.id, quote: Quote(
                symbol: stock.symbol, last: last, bid: last - 0.01, ask: last + 0.01, bidSize: 300, askSize: 300, high: 181, low: 172,
                previousClose: 178, feedKind: .live, lastTradeTimestamp: clock.now
            )))
        }

        @MainActor func line(_ id: String = "a") -> String? { store.alertStatusLines()[id] }

        @MainActor func close() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func open(
        _ rules: [AlertRule], closed: Date? = nil, news: OtherMarketBroker.News = .two, positions: [Position]? = nil, scansMissed: Bool = true
    ) async throws -> Fixture {
        let clock = TestClock(now: closed ?? Self.now)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a90-\(UUID().uuidString)", isDirectory: true)
        let disk = try DiskStore(rootDirectory: root)
        var settings = KeelSettings()
        settings.alertConfiguration.scanMissedWhileClosed = scansMissed
        try await disk.writeJSON(settings, to: disk.settingsFileURL)
        try await disk.noteMarketsAreApart()
        try await disk.saveAlerts(rules, for: OtherMarketBroker.accountId)
        let broker = OtherMarketBroker(clock: clock, mode: .silent)
        // Without them the look back at the price alert waits for the silent broker.
        await broker.setBars((0..<180).map {
            Bar(timestamp: Self.now.addingTimeInterval(Double($0 - 180) * 60), open: 180, high: 180, low: 180, close: 180, volume: 1_000, interval: .minute1)
        }, for: "ZZTA", interval: .minute1)
        await broker.setNews(news)
        if let positions { await broker.setPositions(positions) }
        func makeStore() throws -> KeelStore { try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent()) }
        if closed != nil {
            let before = try makeStore()
            try await before.start()
            await before.shutdown()
            clock.setNow(Self.now)
        }
        let store = try makeStore()
        try await store.start()
        let fixture = Fixture(clock: clock, broker: broker, store: store, root: root)
        await fixture.settle()
        return fixture
    }

    private func make(
        _ kind: AlertKindId, _ parameters: AlertParameterValues = [:], id: String = "a", subject: AlertSubject = .symbol(stock),
        stop: Double? = nil
    ) throws -> AlertRule {
        try AlertRule(
            id: id, subject: subject, condition: AlertCondition(kind: kind, parameters: parameters, capturedReferencePrice: stop),
            repeatRule: .everyTime, hours: .allSessions, createdAt: Self.now.addingTimeInterval(-30 * 86_400)
        )
    }

    private static let whileClosed = "Not watched while Keel was closed"

    @Test("ALERTS-2: after a time in which Keel was closed the alert on a bid size says so until its next value; the one on a price does not")
    func whileClosed() async throws {
        let rules = [
            try make(.bidSizeAbove, [.value: .number(5_000)]), try make(.risesAbove, [.value: .number(190)], id: "price")
        ]
        let closed = Self.now.addingTimeInterval(-3_600)
        let f = try await open(rules, closed: closed)
        #expect(f.line() == Self.whileClosed)
        #expect(f.line("price") != Self.whileClosed)
        let engine = EngineText(localizer: Localizer(language: .simplifiedChinese), now: Self.now)
        #expect(!engine.alertStatus(Self.whileClosed).contains("Not watched"))
        await f.price(180)
        #expect(f.line() != Self.whileClosed)
        // An outage is told in other words, and never in these.
        await f.broker.setConnectionUp(false)
        await f.settle()
        f.clock.advance(by: .seconds(600))
        await f.broker.setConnectionUp(true)
        await f.settle()
        #expect(f.line() != Self.whileClosed)
        await f.close()

        let off = try await open(rules, closed: closed, scansMissed: false)
        #expect(off.line() != Self.whileClosed)
        await off.close()
    }

    @Test("ALERTS-X1: an alert on headlines says that the login has no providers, and claims nothing before IB has answered")
    func headlinesWithoutProviders() async throws {
        for (news, isWatched) in [(OtherMarketBroker.News.two, true), (.none, false), (.notAnswered, true)] {
            let f = try await open([try make(.newHeadline)], news: news)
            #expect((f.line() == "Not watching: no news providers on this login") == !isWatched, "\(news): \(f.line() ?? "")")
            await f.close()
        }
    }

    @Test("ALERTS-X2: an alert near a stop that is gone does not sound and says why; a new stop is watched")
    func stopThatIsGone() async throws {
        let held = try Position(
            id: "ZZTA", accountId: OtherMarketBroker.accountId, contract: Self.stock, quantity: 100, averagePrice: 176, marketPrice: 180,
            previousClose: 178, dayPnL: nil, unrealizedPnL: nil, realizedPnL: nil
        )
        let rule = try make(.nearMyStop, [.value: .number(1)], subject: .stockPosition(held), stop: 172)
        let f = try await open([rule], positions: [held])
        await f.send(.positionsUpdated(accountId: OtherMarketBroker.accountId, positions: [held]))
        await f.send(.ordersSnapshot(accountId: OtherMarketBroker.accountId, open: [], completed: []))
        for price in [180, 175, 173.0] { await f.price(price) }
        let gone = "Not watching: no working stop order on ZZTA"
        #expect(f.line() == gone)
        #expect(f.store.alertEngineState.rules.allSatisfy { $0.sounds.isEmpty })
        let engine = EngineText(localizer: Localizer(language: .simplifiedChinese), now: Self.now)
        #expect(engine.alertStatus(gone).contains("ZZTA") && !engine.alertStatus(gone).contains("working"))

        await f.price(180)
        let stop = try Order(
            id: "s", orderId: 7, accountId: OtherMarketBroker.accountId, contract: Self.stock, side: .sell, orderType: "STP",
            totalQuantity: 100, auxPrice: 175, status: .submitted
        )
        await f.send(.ordersSnapshot(accountId: OtherMarketBroker.accountId, open: [stop], completed: []))
        #expect(f.line() != gone)
        await f.price(177)
        #expect(f.store.alertEngineState.rules.allSatisfy { $0.sounds.isEmpty })
        await f.price(176.7)
        #expect(f.store.alertEngineState.rules.first?.sounds.count == 1)
        await f.close()
    }
}
