// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A84: the second list of small things.
@Suite("KeelCore A84: small things left over, the second list")
@MainActor
struct SmallThingsOfTheSecondListTests {
    private typealias Fixture = TradingFixture
    private static let account = OtherMarketBroker.accountId
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")

    /// The same figures with another excess liquidity. All fields are constants, so they go through their file format.
    private static func figures(_ account: AccountFigures, excess: Double) throws -> AccountFigures {
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(account))
        var fields = try #require(written as? [String: Any])
        fields["excessLiquidity"] = excess
        return try JSONDecoder().decode(AccountFigures.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    /// A store on a market that is not the simulated one, with a folder that outlives it.
    @MainActor
    private final class Life {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker: OtherMarketBroker
        let disk: DiskStore
        let root: URL
        private(set) var store: KeelStore

        init(alerts: [AlertRule] = []) async throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a84-\(UUID().uuidString)", isDirectory: true)
            disk = try DiskStore(rootDirectory: root)
            try await disk.noteMarketsAreApart()
            if !alerts.isEmpty { try await disk.saveAlerts(alerts, for: OtherMarketBroker.accountId) }
            broker = OtherMarketBroker(clock: clock)
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
        }

        func start() async throws {
            try await store.start()
            await settle()
        }

        func settle() async { for _ in 0..<40 { await store.flushBrokerEvents() } }

        func opensKeelAgain() async throws {
            await store.shutdown()
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
            try await start()
        }

        func close() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    // MARK: 1. Excess liquidity below zero

    @Test("Excess liquidity below zero has a word of its own in the colour of danger, and a help tag that says what IBKR does then")
    func belowZero() async throws {
        let life = try await Life()
        try await life.start()
        let store = life.store, usual = try #require(store.liveAccount)
        @MainActor func excess() throws -> AccountHeroTileViewModel {
            try #require(store.accountHeaderViewModel().tiles.first { $0.id == .excessLiquidity })
        }
        let words: [MarginCushionBand] = [0.05, 0, -0.01].map { MarginCushionBand.classify(cushionFraction: $0) }
        #expect(words == [.low, .low, .belowZero])

        await life.broker.setAccount(try Self.figures(usual, excess: -1_200))
        await life.settle()
        let tile = try excess()
        #expect(tile.cushionBand == .belowZero && tile.valueTone == .critical)
        #expect(tile.cushionBandWord == store.localizer.string("account.band.belowZero") && tile.cushionBandWord != store.localizer.string("account.band.low"))
        #expect(tile.helpTooltip.contains("close positions"), "\(tile.helpTooltip)")

        @MainActor func notices() -> [NotificationItem] { store.notificationEntries.map(\.item).filter { $0.id.hasPrefix("margin-below-") } }
        #expect(notices().count == 1 && notices().first?.needsAction == true)
        // The same state is told once, however often the figures come.
        await life.broker.setAccount(try Self.figures(usual, excess: -1_500))
        await life.settle()
        #expect(notices().count == 1)
        let chinese = EngineText(localizer: Localizer(language: .simplifiedChinese), now: life.clock.now)
        let item = try #require(notices().first)
        #expect(chinese.title(of: item) == Localizer(language: .simplifiedChinese).string("notifications.text.belowZero"))
        #expect(chinese.body(of: item).contains("1,200.00") && chinese.body(of: item) != item.body)
        await life.close()
    }

    // MARK: 2. A bulletin

    @Test("What the headline of a bulletin says is not said again under it", arguments: [
        ("Exchange closes early.", "Exchange closes early.", "Exchange closes early.", ""),
        ("Exchange closes early.", "Exchange closes early.\nOptions trade until 1:15 PM.", "Exchange closes early.", "Options trade until 1:15 PM."),
        ("Early close", "The exchange closes at 1 PM.", "Early close", "The exchange closes at 1 PM."),
        ("", "Only a text", "Only a text", "")
    ])
    func bulletin(title: String, text: String, headline: String, rest: String) {
        let words = TradeDetailViewModel.bulletinWords(title: title, text: text)
        #expect(words.title == headline && words.body == rest)
    }

    // MARK: 4. Added by You

    @Test("Outside the simulated market a new folder has no symbols under Added by You; the simulated one keeps its two")
    func addedByYou() async throws {
        let life = try await Life()
        try await life.start()
        #expect(try await life.store.lockSymbolList.snapshot().userSymbols.isEmpty)
        await life.close()
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        #expect(try await store.lockSymbolList.snapshot().userSymbols.count == 2)
        await store.shutdown()
    }

    // MARK: 6. An alert without history

    @Test("When IBKR has said that a symbol has no history, the alert says so and Keel does not ask again; a silent history is asked again")
    func noHistory() async throws {
        let start = OtherMarketBroker.referenceNow
        let rule = try AlertRule(
            id: "a", subject: .symbol(Self.zzta), condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(9_000)]),
            repeatRule: .onlyOnce, hours: .allSessions, isEnabled: true, createdAt: start.addingTimeInterval(-30 * 86_400)
        )
        for (error, isFinal) in [
            (BrokerError.gatewayError(code: 200, message: "No security definition has been found"), true),
            (.gatewayError(code: 162, message: "HMDS query returned no data"), true),
            (.gatewayError(code: 366, message: "The history did not answer in time"), false)
        ] {
            #expect(KeelStore.saysThereIsNoHistory(error) == isFinal)
        }
        let life = try await Life(alerts: [rule])
        struct Watched: Encodable { let date: Date; let accounts: [AccountNumber: Date]? }
        try await life.disk.writeJSON(Watched(date: start.addingTimeInterval(-7_200), accounts: nil), to: life.store.watchedFileURL)
        await life.broker.setRefusal(.gatewayError(code: 200, message: "No security definition has been found"), for: .bars)
        try await life.start()
        life.store.startAlertClock()
        await life.settle()
        // The remark stands in the help of the row, and the line shows where the market is (`A107`, JN3-A8).
        let kept = try #require(life.store.alertEngineState.rules.first)
        #expect(life.store.alertRemark(kept) == KeelStore.noHistoryStatus)
        #expect(life.store.alertStatusLines()["a"]?.contains("the market") == true, "\(life.store.alertStatusLines())")
        let asked = await life.broker.counts().bars
        for _ in 0..<60 {
            life.clock.advance(by: .seconds(5))
            await life.store.flushBrokerEvents()
        }
        #expect(await life.broker.counts().bars == asked)
        let chinese = EngineText(localizer: Localizer(language: .simplifiedChinese), now: start)
        #expect(chinese.alertStatus(KeelStore.noHistoryStatus) == Localizer(language: .simplifiedChinese).string("alerts.status.noHistory"))
        await life.close()
    }

    // MARK: 8. The file for another Mac

    @Test("What the window of the file for another Mac says about trades of the simulated account calls it DEMO")
    func demoInTheFile() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        #expect(store.isDemo)
        let account = try #require(store.shownAccount)
        #expect(AnotherMacWords(store: store).name(of: account) == store.localizer.string("toolbar.demo"))
        #expect(AnotherMacWords(store: store).name(of: "DU0000042") != store.localizer.string("toolbar.demo"))
        await store.shutdown()
    }

    // MARK: 10. Kept with the unanswered orders

    @Test("An exercise that was sent is known after Keel was opened again; a refused one, and one that IBKR has worked on by now, are not")
    func exerciseIsKept() async throws {
        let life = try await Life()
        try await life.start()
        let contract = try Contract.option(underlying: "ZZTA", expiry: "20261218", strike: 180, right: .call)
        let first = OptionExerciseRequest(accountId: Self.account, contract: contract, quantity: 2)
        let second = OptionExerciseRequest(accountId: Self.account, contract: contract, quantity: 3)
        await life.store.noteSentExercise(first, held: 5)
        await life.store.noteSentExercise(second, held: 5)
        try await life.opensKeelAgain()
        #expect(life.store.trading.sentExercises.map(\.request) == [first, second])
        await life.store.exerciseWasAnswered(second, code: 201, message: "Not today", isRefused: true, in: Self.account)
        try await life.opensKeelAgain()
        #expect(life.store.trading.sentExercises.map(\.request) == [first])
        life.clock.advance(by: .seconds(3 * 86_400))
        try await life.opensKeelAgain()
        #expect(life.store.trading.sentExercises.isEmpty)
        await life.close()
    }

    @Test("The question about a closing order keeps the orders that were cancelled for it; a question without them is read as before")
    func cancelledForAClose() async throws {
        let life = try await Life()
        let stop = try Fixture.workingOrder()
        let message = OrderQuestion.Message.order(BrokerOrderRequest(contract: Self.zzta, side: .sell, orderType: "MKT", quantity: 10))
        let kept = OrderQuestion(
            id: "order-7", account: Self.account, sentAt: life.clock.now, message: message, draft: nil, told: nil, cancelled: [stop]
        )
        try await life.disk.keepOrderQuestion(kept)
        #expect(try await life.disk.orderQuestions(of: Self.account).first?.cancelled == [stop])
        #expect(UnansweredOrder(kept).cancelled == [stop])
        let old = OrderQuestion(id: "order-8", account: Self.account, sentAt: life.clock.now, message: message, draft: nil, told: nil)
        let text = try #require(String(data: JSONEncoder().encode(old), encoding: .utf8))
        #expect(!text.contains("\"cancelled\""))
        let read = try JSONDecoder().decode(OrderQuestion.self, from: Data(text.utf8))
        #expect(UnansweredOrder(read).cancelled.isEmpty)
        await life.close()
    }

    // MARK: 12. The bar of the day without a connection

    @Test("Without a connection the bar of the day stays where the last price came in, also while Keel tries again; with one it is at the present moment")
    func barStandsStill() async throws {
        try await TradingStoreFixture.run { store, clock in
            let broker = try #require(store.broker as? SimulatedBroker)
            await store.setSimulatedConnection(up: false)
            await store.flushBrokerEvents()
            let lost = store.replayEngine.liveRelativeMinuteET
            clock.advance(by: .seconds(1_200))
            await broker.say([.connectionChanged(await broker.connectionState())])
            await store.flushBrokerEvents()
            #expect(!store.connectionState.isConnected && store.replayEngine.liveRelativeMinuteET == lost)
            store.returnToLive()
            #expect(store.replayEngine.liveRelativeMinuteET == lost)
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            store.returnToLive()
            #expect(store.replayEngine.liveRelativeMinuteET >= lost + 20)
        }
    }

    // MARK: 13. Good after

    @Test("The change window of a working order names the day IBKR sent when its Good after time is over, and the review keeps it")
    func goodAfterInThePast() throws {
        let now = Fixture.eastern(2026, 12, 9, 14)
        func ticket(after moment: Date, _ language: SupportedLanguage = .english) throws -> OrderTicketViewModel {
            let order = try Order(
                orderId: 7, accountId: Self.account, contract: Fixture.nvda(), side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 180, tif: .gtc,
                goodAfterTime: KeelFormat.timeOfDay(minute: EasternWallTime(date: moment).minuteOfDay), goodAfterMoment: moment
            )
            return try OrderTicketViewModel(modifying: order, environment: Fixture.environment(now: now, language: language))
        }
        // 9:30 PM alone would be tonight.
        let past = Fixture.eastern(2026, 12, 7, 21).addingTimeInterval(1_800)
        #expect(try ticket(after: past).draft.goodAfterTime == "Dec 7, 9:30 PM")
        #expect(TypedTime.moment(of: "Dec 7, 9:30 PM", now: now) == past)
        // The month and the day, as Chinese writes them.
        let chinese = try ticket(after: past, .simplifiedChinese)
        #expect(chinese.storedText(for: .goodAfterTime).contains("12\u{6708}7\u{65E5}"), "\(chinese.storedText(for: .goodAfterTime))")
        // One that is still to come needs no day.
        #expect(try ticket(after: Fixture.eastern(2026, 12, 9, 15)).draft.goodAfterTime == "3:00 PM")
        // Around New Year the nearest day of that name is meant.
        let january = Fixture.eastern(2027, 1, 4, 10)
        #expect(TypedTime.moment(of: "Dec 30, 9:30 PM", now: january) == Fixture.eastern(2026, 12, 30, 21).addingTimeInterval(1_800))
    }

    // MARK: 9. The chart of Trade behind the order window

    @Test("While a price of the order window cannot be read, the chart of Trade has no line for it")
    func noLineOfTheDraft() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let draft = OrderDraft(contract: try .stock("NVDA"), side: .buy, orderType: "LMT", quantity: 100, limitPrice: 171.37, isTouched: true)
        #expect(await store.openOrderTicket(draft: draft, reviews: false))
        @MainActor func labels() async -> [String] { await store.tradeChartViewModel().horizontalLevels.map(\.displayText).filter { $0.contains("171.37") } }
        #expect(await !labels().isEmpty)
        var ticket = try #require(store.orderTicket())
        ticket.type("abc", in: .limitPrice)
        #expect(ticket.commit(.limitPrice) == false)
        store.setUnreadDraftFields(of: ticket)
        #expect(await labels().isEmpty)
        store.setUnreadDraftFields(of: nil)
        #expect(await !labels().isEmpty)
        await store.shutdown()
    }
}
