import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// `A107`, points 2 to 5 and 8: what needs action is kept and told once, stays with its account, and ends when it is over.
@MainActor
@Suite("KeelCore A107 — What Needs Action")
struct WhatNeedsActionTests {
    private static let own = OtherMarketBroker.accountId
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")
    private static let paper = CanonicalMarket.accountId
    private static let live = CanonicalMarket.liveAccountId

    @MainActor
    private final class Life {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker: OtherMarketBroker
        let disk: DiskStore
        let root: URL
        let sound = SilentSoundOutput()
        private(set) var store: KeelStore

        init(alerts: [AlertRule] = [], positions: [Position]? = nil) async throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a107-\(UUID().uuidString)", isDirectory: true)
            disk = try DiskStore(rootDirectory: root)
            try await disk.noteMarketsAreApart()
            if !alerts.isEmpty { try await disk.saveAlerts(alerts, for: own) }
            broker = OtherMarketBroker(clock: clock, mode: .silent)
            if let positions { await broker.setPositions(positions) }
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent(sound: sound))
            try await start()
        }

        func start() async throws {
            try await store.start()
            await settle()
        }

        func settle() async { for _ in 0..<40 { await store.flushBrokerEvents() } }

        func send(_ event: BrokerEvent) async {
            await broker.emit(event)
            await store.flushBrokerEvents()
        }

        func price(_ last: Double) async {
            await send(.quoteUpdated(contractId: zzta.id, quote: Quote(
                symbol: "ZZTA", last: last, high: 220, low: 150, previousClose: 178, feedKind: .live, lastTradeTimestamp: clock.now
            )))
        }

        func reopen() async throws {
            await store.shutdown()
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent(sound: sound))
            try await start()
        }

        func close() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static func position() throws -> Position {
        try Position(
            id: zzta.id, accountId: own, contract: zzta, quantity: 100, averagePrice: 178, marketPrice: 183, previousClose: 178, dayPnL: 0,
            unrealizedPnL: 500, realizedPnL: 0
        )
    }

    private func make(_ id: String, _ kind: AlertKindId, _ value: Double, subject: AlertSubject, stop: Double? = nil) throws -> AlertRule {
        try AlertRule(
            id: id, subject: subject,
            condition: AlertCondition(kind: kind, parameters: [.value: .number(value)], capturedReferencePrice: stop), summaryText: "sentence of \(id)",
            repeatRule: .everyTime, hours: .allSessions, createdAt: OtherMarketBroker.referenceNow.addingTimeInterval(-86_400)
        )
    }

    // MARK: - Orders That Nobody May See (JN3-A2)

    @Test("IB Gateway does not show orders: the empty list is no answer, and the alert near a stop goes on with its own stop")
    func hiddenOrders() async throws {
        let held = try Self.position()
        let life = try await Life(alerts: [try make("a", .nearMyStop, 1, subject: .stockPosition(held), stop: 172)], positions: [held])
        await life.send(.positionsUpdated(accountId: Self.own, positions: [held]))
        await life.send(.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: Self.own, showsOrders: false)))
        await life.send(.ordersSnapshot(accountId: Self.own, open: [], completed: []))
        await life.price(180)
        let line = life.store.alertStatusLines()["a"] ?? ""
        #expect(!line.contains("no working stop"), "\(line)")
        await life.price(173)
        #expect(life.store.alertEngineState.rules.first?.sounds.count == 1)
        await life.close()
    }

    @Test("IBKR has not named the positions yet: none is closed, and none is not \u{201C}none\u{201D} (JN3-A-X1)")
    func positionsNotNamedYet() async throws {
        let held = try Self.position()
        let life = try await Life(alerts: [try make("a", .nearMyStop, 1, subject: .stockPosition(held), stop: 172)], positions: [held])
        #expect(life.store.arePositionsKnown && life.store.areOrdersKnown)
        await life.send(.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: Self.own, knowsPositions: false, knowsOrders: false)))
        await life.send(.positionsUpdated(accountId: Self.own, positions: []))
        #expect(!life.store.arePositionsKnown && !life.store.areOrdersKnown)
        #expect(life.store.alertStatusLines()["a"]?.contains("closed") == false)
        #expect(life.store.noPositionsText == "IB Gateway has not sent the positions yet.")
        #expect(life.store.ordersNotKnownText == "IB Gateway has not sent the orders yet.")
        @MainActor func lineOfASell() throws -> String {
            let environment = try #require(life.store.orderTicketEnvironment(for: Self.zzta))
            return OrderTicketViewModel(draft: OrderTicketViewModel.freshDraft(side: .sell, environment: environment), environment: environment).side.positionLine
        }
        #expect(try lineOfASell() == "IB Gateway has not sent the positions yet.")
        // The end of IBKR's list: now it is.
        await life.send(.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: Self.own)))
        #expect(life.store.arePositionsKnown && life.store.areOrdersKnown)
        #expect(life.store.alertStatusLines()["a"]?.contains("closed") == true)
        #expect(life.store.noPositionsText.hasPrefix("No positions yet") && life.store.ordersNotKnownText == nil)
        #expect(try lineOfASell().hasPrefix("You hold no ZZTA"))
        await life.close()
    }

    // MARK: - IBKR's Servers Are Away

    @Test("Only IBKR's servers are away: the reason beside an order button and the help of the strip say so, in both languages")
    func serversAway() async throws {
        let life = try await Life()
        await life.price(183)
        await life.send(.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: Self.own, problem: .serversAway)))
        await life.send(.connectionChanged(.reconnecting(lostAt: life.clock.now, attempt: 1)))
        #expect(life.store.tradeGate.reason == "IB Gateway has no connection to IBKR. Orders cannot be sent until it is back.")
        let strip = life.store.marketStrip
        #expect(strip.frozenTooltip?.hasSuffix("IB Gateway has no connection to IBKR") == true, "\(strip.frozenTooltip ?? "none")")
        #expect(life.store.refusalText(for: BrokerError.notConnected) == "IB Gateway has no connection to IBKR. This comes when it is back.")
        #expect(life.store.refusalSentence(.notConnected) == "IB Gateway has no connection to IBKR.")
        #expect(life.store.noConnectionText == "IB Gateway has no connection to IBKR.")
        // The price that stands still and the search say the same (A117).
        #expect(life.store.shownPriceStanding?.reason == .servers)
        #expect(life.store.paletteEnvironment()?.areServersAway == true)
        await life.send(.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: Self.own)))
        #expect(life.store.refusalSentence(.notConnected) == "IB Gateway is not connected.")
        #expect(life.store.tradeGate.reason.hasPrefix("Not connected to IB Gateway"))
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            for key in ["phrase.gateServersAway", "strip.serversAwayTooltip", "ticket.mark.serversAwayHelp", "options.help.serversAway", "trade.serversAwayTip", "market.serversAway", "tradeDetail.refused.serversAway"] {
                let text = Localizer(language: language).string(key)
                #expect(text != key && text.contains("IBKR") && !text.contains("Not connected"))
            }
        }
        await life.close()
    }

    // MARK: - An Outage of an Earlier Run (JN3-A3)

    @Test("Keel is closed while the connection is lost: the next start ends the entry, which keeps trying no more")
    func quitDuringAnOutage() async throws {
        let life = try await Life()
        await life.send(.connectionChanged(.reconnecting(lostAt: life.clock.now, attempt: 1)))
        @MainActor func entries() -> [NotificationItem] { life.store.notificationEntries.map(\.item).filter { $0.kind == .connection } }
        #expect(entries().count == 1 && entries()[0].actionGuidance.isEmpty == false)
        life.clock.advance(by: .seconds(7_200))
        try await life.reopen()
        #expect(entries().count == 1, "\(entries().map(\.title))")
        #expect(entries().allSatisfy { $0.actionGuidance.isEmpty && !$0.body.contains("are frozen") }, "\(entries().map(\.body))")
        await life.close()
    }

    // MARK: - Always Kept (JN3-A4)

    @Test("With the switch In Keel off for orders, a lost answer still stands under Needs Action, and is as loud as a rejection")
    func keptWhateverTheSwitches() async throws {
        let life = try await Life()
        var settings = life.store.settings
        settings.notificationChannels[.order] = NotificationChannelFlags(inKeel: false, macOS: false, sound: false)
        life.store.adoptSettings(settings)
        let draft = OrderTicketViewModel.draft(for: try Order(
            id: "x", orderId: 9, accountId: Self.own, contract: Self.zzta, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 170, status: .submitted
        ))
        await life.store.tellOfLostAnswer(draft, in: Self.own, cancelled: [])
        #expect(life.store.notificationBadge.needsActionCount == 1)
        let played = life.sound.playedCues
        #expect(played.last == .reject, "\(played)")
        await life.close()
    }

    // MARK: - Told Once (JN3-A-X2)

    @Test("IB Gateway does not show orders, so the question stays open: it is told at the first change of the login and not at every one")
    func questionToldOnce() async throws {
        try await TradingStoreFixture.run(login: [Self.paper, Self.live]) { store, _ in
            let question = OrderQuestion(
                id: "q1", account: Self.paper, sentAt: store.clock.now,
                message: .order(BrokerOrderRequest(accountId: Self.paper, contract: try Contract.stock("NVDA"), side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100)),
                draft: nil, told: nil
            )
            await store.keepQuestion(question)
            @MainActor func lost() -> Int {
                store.notificationEntries.count { $0.item.title == Localizer.english.string("notifications.fact.answerLost") }
            }
            var kept = [question]
            for _ in 0..<3 {
                // As `findKeptOrders` reads it, while the lists tell nothing.
                store.trading.unanswered = Dictionary(uniqueKeysWithValues: kept.map { ($0.id, UnansweredOrder($0)) })
                await store.changeAccount(to: Self.live)
                kept = try await store.accountsDisk.orderQuestions(of: Self.paper)
                #expect(kept.count == 1)
                #expect(kept.first?.wasToldAsLost == true)
                await store.changeAccount(to: Self.paper)
                // The lists of this market do tell. With a Gateway that keeps its orders to itself the question stays.
                for question in kept { try await store.accountsDisk.keepOrderQuestion(question) }
            }
            #expect(lost() == 1)
        }
    }

    // MARK: - Collective Notices (JN3-A5)

    @Test("Twenty-five alerts within a minute: every one can be found, and none on a position stands in the entries of everyone")
    func burst() async throws {
        let held = try Self.position()
        let rules = try (0..<25).map { index in
            index % 2 == 0 ? try make("common\(index)", .risesAbove, 190 + Double(index) / 100, subject: .symbol(Self.zzta))
                : try make("own\(index)", .positionPnLAbove, 1_200 + Double(index), subject: .stockPosition(held))
        }
        let life = try await Life(alerts: rules, positions: [held])
        await life.price(183)
        await life.price(195)
        #expect(life.store.alertEngineState.rules.allSatisfy { $0.sounds.count == 1 })
        let entries = life.store.notificationEntries
        func texts(_ entry: StoredNotificationEntry) -> String { entry.item.title + "|" + entry.item.body + "|" + entry.item.lead + "|" + entry.id }
        for rule in rules {
            #expect(entries.contains { texts($0).contains("sentence of \(rule.id)") || texts($0).contains("\(rule.id):") || texts($0).contains("\(rule.id)-") }, "\(rule.id)")
        }
        #expect(!entries.filter { $0.owner == .everyone }.contains { texts($0).contains("of own") })
        #expect(entries.contains { $0.owner == .account(Self.own) && $0.item.title.contains("more alert") })
        await life.close()
    }

    // MARK: - Excess Liquidity (JN3-A9)

    @Test("Below zero, above, below: one entry that is over and one that is open")
    func marginEnds() async throws {
        let life = try await Life()
        let usual = try #require(life.store.liveAccount)
        func figures(_ excess: Double) throws -> AccountFigures {
            var fields = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(usual)) as? [String: Any])
            fields["excessLiquidity"] = excess
            return try JSONDecoder().decode(AccountFigures.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        @MainActor func open() -> [Bool] {
            life.store.notificationEntries.filter { $0.id.hasPrefix("margin-below-") }.map(\.activeNeedsAction)
        }
        await life.send(.accountUpdated(try figures(-1_200)))
        #expect(open() == [true])
        life.clock.advance(by: .seconds(300))
        await life.send(.accountUpdated(try figures(900)))
        #expect(open() == [false])
        // Again within a quarter of an hour: no second sound, but nothing says that it is over.
        life.clock.advance(by: .seconds(60))
        await life.send(.accountUpdated(try figures(-900)))
        #expect(open() == [true])
        await life.send(.accountUpdated(try figures(900)))
        life.clock.advance(by: .seconds(900))
        await life.send(.accountUpdated(try figures(-900)))
        #expect(open().sorted { !$0 && $1 } == [false, true])
        #expect(life.store.notificationBadge.needsActionCount == 1)
        await life.close()
    }
}
