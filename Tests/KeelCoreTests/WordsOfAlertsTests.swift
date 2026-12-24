import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate

@Suite("KeelCore A103: the words of alerts and other small things")
@MainActor
struct WordsOfAlertsTests {
    private static let friday = TradeDate(year: 2026, month: 12, day: 4)
    private let chinese = EngineText(localizer: Localizer(language: .simplifiedChinese), now: Self.friday.easternDate(hour: 14, minute: 0))

    private func withStore(
        at now: Date? = nil, broker: SimulatedBroker? = nil, clock: TestClock? = nil, effects: SystemEffects = .silent(),
        _ body: (KeelStore, TestClock) async throws -> Void
    ) async throws {
        let clock = clock ?? now.map { TestClock(now: $0) } ?? TestClock()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, effects: effects)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        do { try await body(store, clock) } catch { await store.shutdown(); throw error }
        await store.shutdown()
    }

    /// What stands in `data/alerts-watched.json`.
    private struct Watched: Decodable { let date: Date }

    private func isChinese(_ text: String, keeps: String...) -> Bool {
        let rest = (keeps + ["NVDA", "AM", "PM", "IBKR"]).reduce(text) { $0.replacingOccurrences(of: $1, with: "") }
        return !rest.contains { $0.isASCII && $0.isLetter } && rest.unicodeScalars.contains { $0.value > 0x4E00 }
    }

    @Test("Every new sentence of the engine is read back in Chinese, and a headline stays as it came")
    func newSentences() {
        for line in ["NVDA passed through 178.00 to 180.00", "NVDA: reminder 15 min before the close", "NVDA Jan 15 200 C mid above 3.00"] {
            #expect(isChinese(chinese.alertSentence(line), keeps: "C"), "\(chinese.alertSentence(line))")
        }
        for line in ["Sounded Tue 10:45 AM at 187.02 \u{00B7} off", "Sounded Dec 15 10:45 AM \u{00B7} off", "Sounded 2 times today \u{00B7} last 2:01 PM \u{00B7} watching"] {
            #expect(isChinese(chinese.alertStatus(line)), "\(chinese.alertStatus(line))")
        }
        func body(_ text: String) -> String {
            chinese.body(of: NotificationItem(id: "a", timestamp: Self.friday.easternDate(hour: 11, minute: 1), kind: .priceAlert, symbol: "NVDA", title: "t", body: text))
        }
        for line in ["Trading in NVDA was halted at 11:01 AM ET. Now off.", "Trading in NVDA resumed at 11:20 AM ET. Sounds again after trading halts."] {
            #expect(isChinese(body(line)), "\(body(line))")
        }
        #expect(isChinese(body("Open Keel to see it."), keeps: "Keel"), "\(body("Open Keel to see it."))")
        let cost = chinese.title(of: NotificationItem(
            id: "a", timestamp: Self.friday.easternDate(hour: 11, minute: 1), kind: .priceAlert, symbol: "NVDA", title: "NVDA is back at your cost", body: ""
        ))
        #expect(isChinese(cost), "\(cost)")
        let news = body("Earnings in 3 days \u{00B7} 11:01 AM ET. Now off.")
        #expect(news.hasPrefix("Earnings in 3 days \u{00B7} ") && isChinese(news, keeps: "Earnings in", "days"), "\(news)")
        let fact = chinese.fact(NotificationFact(label: "Triggered", value: "11:01 AM ET \u{00B7} Halted"))
        #expect(isChinese(fact.value) && isChinese(fact.label), "\(fact)")
    }

    @Test("C13, C22: New Alert says that the condition is true already, in both languages", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func trueAlready(language: AppLanguageChoice) async throws {
        try await withStore { store, _ in
            try await store.changeSetting(.language(language))
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            window.typeText("180", in: .value)
            if language == .english {
                #expect(window.nowText.hasPrefix("NVDA is above 180.00 now. Sounds after a dip to ") && window.nowText.hasSuffix(" and a new rise."), "\(window.nowText)")
            } else {
                #expect(isChinese(window.nowText), "\(window.nowText)")
            }
            window.typeText("190", in: .value)
            #expect(window.nowText.contains("184.35"))
        }
    }

    @Test("C22: an alert on an option shows the price of the contract, and the window and the list use the same words")
    func priceOfTheContract() async throws {
        try await withStore { store, _ in
            let contract = try #require(store.livePositions.first { $0.contract.displayLabel == "TSLA Dec 18 340 P" }?.contract)
            let window = try #require(AlertWindowViewModel(request: .option(contractId: contract.id), store: store))
            let quote = try #require(store.liveQuote(for: contract))
            #expect(window.lastPriceText == (quote.last ?? quote.midpoint).map { KeelFormat.decimal($0, decimals: 2) })
            #expect(window.lastPriceText != store.equityOrIndexQuote(forSymbol: "TSLA")?.last.map { KeelFormat.decimal($0, decimals: 2) })
            #expect(window.chooseKind(.optionPriceAbove))
            let sentence = window.sentenceText
            #expect(sentence.contains(" midpoint rises above ") && window.nowText.hasPrefix("midpoint now "), "\(sentence) / \(window.nowText)")
            #expect(await window.save())
            #expect(store.alertEngineState.rules.last?.summaryText.contains(" midpoint rises above ") == true)
        }
    }

    @Test("R15: before the chosen hours begin New Alert says when it watches", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func watchedFrom(language: AppLanguageChoice) async throws {
        try await withStore(at: TradeDate(year: 2026, month: 12, day: 26).easternDate(hour: 12, minute: 0)) { store, _ in
            try await store.changeSetting(.language(language))
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            window.chooseHours(.preMarketToAfterHours)
            if language == .english {
                #expect(window.hoursDetail.hasSuffix(" \u{00B7} watched from Mon 4:00 AM ET"), "\(window.hoursDetail)")
            } else {
                #expect(isChinese(window.hoursDetail) && window.hoursDetail.contains("4:00 AM"), "\(window.hoursDetail)")
            }
        }
        try await withStore { store, _ in
            #expect(AlertWindowViewModel(request: .symbol("NVDA"), store: store)?.hoursDetail == "4:00 AM\u{2013}8:00 PM ET")
        }
    }

    @Test("C8: the filter of the page holds for the rows of positions")
    func filterOfThePage() async throws {
        try await withStore { store, _ in
            let view = NotificationsViewModel(store: store)
            defer { view.stop() }
            #expect(Set(view.riskRows.map(\.symbol)).count > 1)
            view.showAlerts(on: "NVDA")
            #expect(!view.riskRows.isEmpty && view.riskRows.allSatisfy { $0.symbol == "NVDA" })
            let risky = Set(store.positionRisks().map(\.underlyingSymbol))
            let quiet = try #require(store.livePositions.map(\.contract.symbol).first { !risky.contains($0) })
            view.showAlerts(on: quiet)
            #expect(view.riskRows.isEmpty && view.risksEmptyText == "Nothing about your \(quiet) position right now.")
        }
    }

    @Test("C12, X28: a bulletin stands under the name of IBKR, says its sentence once, and macOS tells it when Keel is behind")
    func bulletin() async throws {
        let clock = TestClock(), notifier = SilentUserNotifier()
        let text = "IBKR will reset its servers at 11:45 PM ET tonight."
        func bulletin(_ id: String, title: String) -> ExchangeBulletin {
            ExchangeBulletin(id: id, kind: .system, timestamp: clock.now, tradeDate: Self.friday, dayOffset: 0, minuteET: 832, title: title, text: text)
        }
        #expect(BulletinNotice.item(for: bulletin("1", title: "")).title == "Bulletin from IBKR")
        #expect(BulletinNotice.item(for: bulletin("1", title: "Servers")).title == "Servers")
        try await withStore(clock: clock, effects: .silent(notifier: notifier)) { store, _ in
            store.isAppInForeground = false
            let item = BulletinNotice.item(for: bulletin("9", title: text))
            await store.deliverCategoryNotification(preferenceKind: .systemNotice, soundCue: .systemNotice, owner: .everyone, item: item)
            let posted = try #require(notifier.postedRequests.last)
            #expect(posted.title == "Bulletin from IBKR" && posted.body == text)
            let view = NotificationsViewModel(store: store)
            defer { view.stop() }
            view.chooseCategory(.all)
            await view.select(item.id)
            let reader = try #require(view.reader(width: 400))
            #expect(reader.kindText == "IBKR bulletin" && reader.title == "Bulletin from IBKR" && reader.text == text && reader.quote == nil)
            #expect(view.pageGroups.flatMap(\.rows).first { $0.id == item.id }?.title == text)
            #expect(!reader.timeline.contains { $0.text == text })
        }
        // The list Bulletins from IB beside the chart, in the way IB Gateway sends them: the title is the beginning of the text.
        let broker = OtherMarketBroker(clock: clock, mode: .silent)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a103-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(broker: broker, clock: clock, diskStore: DiskStore(rootDirectory: root), effects: .silent())
        try await store.start()
        await broker.emit(.bulletinReceived(bulletin("12", title: String(text.prefix(20)))))
        await store.flushBrokerEvents()
        let row = try #require((await store.tradeDetailViewModel(symbol: "ZZTA")).news.bulletins.first { $0.id == "12" })
        #expect(row.title == text && row.body.isEmpty, "\(row)")
        await store.shutdown()
    }

    @Test("R13: zero, and what is written as zero, has no color")
    func zero() {
        for value in [0, -0.0, 0.004, -0.004] { #expect(SemanticValueTone.forSignedNumber(value) == .neutral) }
        #expect(SemanticValueTone.forSignedNumber(0.01) == .positive && SemanticValueTone.forSignedNumber(-0.01) == .negative)
        #expect(SemanticValueTone.forChange(0, ofSymbol: "VIX") == .neutral && SemanticValueTone.forChange(0.0012, ofSymbol: "ZZTA") == .positive)
        #expect(SemanticValueTone.forChange(0.5, ofSymbol: "VIX") == .negative)
    }

    @Test("R14: after midnight Filled, Cancelled and the realized profit speak of the same day, or name it")
    func sameDay() async throws {
        try await withStore { store, clock in
            await store.setHoldPrices(true)
            #expect(await store.portfolioViewModel().accountHeader.tiles.contains { $0.caption == "Realized today" })
            #expect(!store.effectiveCompletedOrders.isEmpty)
            clock.advance(by: .seconds(store.newYorkDay.addingCalendarDays(1).easternDate(hour: 0, minute: 5).timeIntervalSince(clock.now)))
            #expect(store.effectiveCompletedOrders.isEmpty && !store.liveCompletedOrders.isEmpty)
            #expect(store.dayOfRealizedProfit(412.6) == Self.friday && store.dayOfRealizedProfit(0) == nil)
            // Saturday noon is no more of today than Saturday at five past midnight; Monday at ten is.
            for (days, day) in [(0, Self.friday), (2, nil)] {
                let then = TradeDate(year: 2026, month: 12, day: 5 + days).easternDate(hour: 12, minute: 0)
                clock.advance(by: .seconds(then.timeIntervalSince(clock.now)))
                #expect(store.dayOfRealizedProfit(412.6) == day)
            }
        }
    }

    @Test("R14: a sale and a cancellation of late evening are both of the day before after midnight, and the profit names that day")
    func lateEvening() async throws {
        let evening = TradeDate(year: 2026, month: 12, day: 22), clock = TestClock(now: evening.easternDate(hour: 23, minute: 50))
        let broker = OtherMarketBroker(clock: clock, mode: .silent), contract = OtherMarketBroker.contract(for: "ZZTA")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a103-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(broker: broker, clock: clock, diskStore: DiskStore(rootDirectory: root), effects: .silent())
        try await store.start()
        await store.flushBrokerEvents()
        let account = OtherMarketBroker.accountId
        let order = try Order(
            id: "late", orderId: 91, accountId: account, contract: contract, side: .buy, orderType: "LMT", totalQuantity: 1, limitPrice: 1,
            tif: .day, status: .cancelled
        )
        let ended = CompletedOrder(order: order, completedAt: evening.easternDate(hour: 22, minute: 55))
        await broker.emit(.executionRecorded(try OrderExecution(
            execId: "late.01", orderId: 92, accountId: account, contract: contract, side: .sell, quantity: 5, price: 180, venue: "OVERNIGHT",
            timestamp: evening.easternDate(hour: 23, minute: 48), commission: 1, realizedPnL: 343.1
        )))
        await broker.emit(.ordersSnapshot(accountId: account, open: [], completed: [ended]))
        await store.flushBrokerEvents()
        #expect(store.effectiveCompletedOrders.map(\.order.id) == ["late"] && store.shownFills.contains { $0.execId == "late.01" })
        #expect(store.dayOfRealizedProfit(343.1) == nil)

        // Before Keel has asked the broker again, which is a moment after midnight.
        clock.advance(by: .seconds(15 * 60))
        #expect(!store.liveCompletedOrders.isEmpty && store.effectiveCompletedOrders.isEmpty)
        #expect(!store.shownFills.contains { $0.execId == "late.01" })
        #expect(store.dayOfRealizedProfit(343.1) == evening)
        await store.shutdown()
    }

    @Test("R12: the running day is not called missing")
    func runningDay() {
        let words = HistoryWords(localizer: .english), day = { TradeDate(year: 2026, month: 12, day: $0) }
        #expect(words.missing([day(4)...day(4)], today: day(4)) == nil)
        #expect(words.missing([day(2)...day(4)], today: day(4)) == "Dec 2 \u{2013} Dec 3 are not imported yet.")
    }

    @Test("X, 8: the parts of a label are joined as the language joins a list, and a sign stays with its amount")
    func joined() {
        #expect(["NVDA", "184.35"].spokenList() == "NVDA, 184.35")
        #expect(["NVDA", "\u{505C}\u{724C}"].spokenList() == "NVDA\u{3001}\u{505C}\u{724C}") // halted
        #expect("below -$500.00".withSignsKept == "below -\u{2060}$500.00")
    }

    @Test("C21, R10: what an alert saw last does not write the file every ten seconds; a sound does, at once, and all of it stands there at the end")
    func fileOfTheAlerts() async throws {
        let clock = TestClock()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a103-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root)
        try await disk.noteMarketsAreApart()
        let rule = try AlertRule(
            id: "a", subject: .symbol(OtherMarketBroker.contract(for: "ZZTA")), condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(190)]),
            repeatRule: .onlyOnce, createdAt: clock.now
        )
        try await disk.saveAlerts([rule], for: OtherMarketBroker.accountId)
        let broker = OtherMarketBroker(clock: clock, mode: .silent), contract = OtherMarketBroker.contract(for: "ZZTA")
        let store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
        try await store.start()
        func price(_ last: Double) async {
            await broker.emit(.quoteUpdated(contractId: contract.id, quote: Quote(
                symbol: "ZZTA", last: last, high: 181, low: 177, previousClose: 178, feedKind: .live, lastTradeTimestamp: clock.now
            )))
            await store.flushBrokerEvents()
        }
        let file = disk.rootDirectory.appending(path: "data/alerts.json")
        await price(180)
        var written = try Data(contentsOf: file), times = 0
        for step in 0..<24 {
            clock.advance(by: .seconds(10))
            await price(180 + Double(step) * 0.01)
            let now = try Data(contentsOf: file)
            if now != written { (written, times) = (now, times + 1) }
        }
        #expect(times <= 1, "\(times) times in four minutes")
        clock.advance(by: .seconds(7))
        await price(191)
        // A search after a crash begins behind the sound: it is not told twice.
        let watched = try await disk.readJSON(Watched.self, at: disk.rootDirectory.appending(path: "data/alerts-watched.json"))
        #expect(watched.map { abs($0.date.timeIntervalSince(clock.now)) < 1 } == true, "\(String(describing: watched))")
        let sounded = try #require(store.alertEngineState.rules.first)
        #expect(sounded.sounds.count == 1)
        #expect(try await disk.loadAlerts(for: OtherMarketBroker.accountId)?.first?.sounds.count == 1)
        await store.shutdown()
        #expect(try await disk.loadAlerts(for: OtherMarketBroker.accountId) == store.alertEngineState.rules)
    }
}
