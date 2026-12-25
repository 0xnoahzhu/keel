import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate

/// `PLAN.md` A129 in `KeelCore`: silenced alert row localization, alert-set timeline date, index alert title, and Chinese grouped options.
@MainActor
@Suite("KeelCore A129 — Alerts, Index Title, and Portfolio")
struct StepA129CoreTests {
    private typealias Fixture = AlertsToldOnceTests.Fixture
    private static let start = OtherMarketBroker.referenceNow
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")

    private func makeSimulatedStore(language: AppLanguageChoice = .english) async throws -> (KeelStore, SimulatedBroker, URL) {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a129-core")
        let disk = try DiskStore(rootDirectory: root)
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        let store = try KeelStore(broker: broker, simulationControl: broker, clock: clock, diskStore: disk, effects: .silent())
        try await store.start()
        if language != .english {
            try await store.setLanguage(language)
        }
        for _ in 0..<25 { await store.flushBrokerEvents() }
        return (store, broker, root)
    }

    // MARK: 1a — Silenced alert row in English and Chinese

    @Test("1a: silenced alert status translates cleanly in Chinese with zero English leftovers")
    func silencedStatusInBothLanguages() async throws {
        let day = TradeDate(year: 2026, month: 12, day: 22)
        let t1033 = day.easternDate(hour: 10, minute: 33)
        let t1035 = day.easternDate(hour: 10, minute: 35)
        let t1040 = day.easternDate(hour: 10, minute: 40)
        let dnd = AlertDoNotDisturbMode.forOneHour(from: day.easternDate(hour: 10, minute: 0))
        let nvda = AlertSubject.symbol(try Contract.stock("NVDA"))
        let snap191 = AlertMarketSnapshot(
            timestamp: t1033,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 191, previousClose: 178, feedKind: .live)]
        )

        let onlyOnce = try AlertRule(
            id: "o", subject: nvda, condition: .priceAbove(190), repeatRule: .onlyOnce, hours: .allSessions,
            createdAt: day.easternDate(hour: 9, minute: 0), lastEvaluatedValue: 185
        )
        let onceDay = try AlertRule(
            id: "d", subject: nvda, condition: .priceAbove(190), repeatRule: .onceADay, hours: .allSessions,
            createdAt: day.easternDate(hour: 9, minute: 0), lastEvaluatedValue: 185
        )
        let every = try AlertRule(
            id: "e", subject: nvda, condition: .priceAbove(190), repeatRule: .everyTime, hours: .allSessions,
            createdAt: day.easternDate(hour: 9, minute: 0), lastEvaluatedValue: 185
        )

        var state = AlertEvaluator.evaluate(state: AlertEngineState(rules: [onlyOnce, onceDay, every], doNotDisturb: dnd), snapshot: snap191).state
        let chinese = EngineText(localizer: Localizer(choice: .simplifiedChinese), now: t1033)
        for rule in state.rules {
            let en = AlertEvaluator.statusLine(for: rule, snapshot: snap191)
            #expect(en.hasPrefix("Silenced "), "\(en)")
            let zh = chinese.alertStatus(en)
            #expect(zh != en && !zh.contains("Silenced") && !zh.contains("Sounded"), "\(zh)")
        }

        // Mixed (1 sounded + 1 silenced) and all-silent (2 silenced).
        let snap185 = AlertMarketSnapshot(timestamp: t1035, quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 185, previousClose: 178, feedKind: .live)])
        let snap191Later = AlertMarketSnapshot(timestamp: t1040, quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 191, previousClose: 178, feedKind: .live)])
        state = AlertEvaluator.evaluate(state: state, snapshot: snap185).state
        state = AlertEvaluator.evaluate(state: state, snapshot: snap191Later).state
        let twoSilentEn = AlertEvaluator.statusLine(for: state.rules[2], snapshot: snap191Later)
        #expect(twoSilentEn.hasPrefix("Silenced 2 times today"), "\(twoSilentEn)")
        let twoSilentZh = chinese.alertStatus(twoSilentEn)
        #expect(twoSilentZh != twoSilentEn && !twoSilentZh.contains("Silenced") && !twoSilentZh.contains("times"), "\(twoSilentZh)")

        var mixed = AlertEvaluator.evaluate(state: AlertEngineState(rules: [every], doNotDisturb: .off), snapshot: snap191).state
        mixed = AlertEvaluator.evaluate(state: mixed, snapshot: snap185).state
        mixed.doNotDisturb = dnd
        mixed = AlertEvaluator.evaluate(state: mixed, snapshot: snap191Later).state
        let mixedEn = AlertEvaluator.statusLine(for: mixed.rules[0], snapshot: snap191Later)
        #expect(mixedEn.hasPrefix("Sounded 1, silenced 1 today"), "\(mixedEn)")
        let mixedZh = chinese.alertStatus(mixedEn)
        #expect(mixedZh != mixedEn && !mixedZh.contains("Sounded") && !mixedZh.contains("silenced"), "\(mixedZh)")
    }

    // MARK: 1c — Alert timeline shows date when created on another day

    @Test("1c: alert timeline shows date beside Alert set when created on another day, and clock time on the same day")
    func alertSetDateOnAnotherDay() async throws {
        let earlier = Self.start.addingTimeInterval(-86_400) // 1 day earlier
        let ruleEarlier = try AlertRule(
            id: "prev-day", subject: .symbol(Self.zzta), condition: .priceAbove(190), repeatRule: .onlyOnce, hours: .allSessions,
            createdAt: earlier
        )
        let ruleSameDay = try AlertRule(
            id: "same-day", subject: .symbol(Self.zzta), condition: .priceAbove(192), repeatRule: .onlyOnce, hours: .allSessions,
            createdAt: Self.start.addingTimeInterval(-3_600)
        )
        let f = try await Fixture([ruleEarlier, ruleSameDay])
        await f.price(185)
        await f.price(195)
        await f.settle()

        let page = NotificationsViewModel(store: f.store)
        page.chooseCategory(.all)

        let prevEntry = try #require(f.store.notificationEntries.first { $0.item.id.hasPrefix("alert-prev-day-") })
        await page.select(prevEntry.id)
        let prevReaderEn = try #require(page.reader(width: 600))
        let prevDate = EasternWallTime(date: earlier).calendarDate
        #expect(prevReaderEn.timeline.first?.timeText == prevDate.shortLabel, "\(prevReaderEn.timeline)")

        let sameEntry = try #require(f.store.notificationEntries.first { $0.item.id.hasPrefix("alert-same-day-") })
        await page.select(sameEntry.id)
        let sameReaderEn = try #require(page.reader(width: 600))
        #expect(sameReaderEn.timeline.first?.timeText == EasternWallTime(date: ruleSameDay.createdAt).timeLabel, "\(sameReaderEn.timeline)")

        // In Chinese the earlier date is localized too (no English month name).
        try await f.store.setLanguage(.simplifiedChinese)
        await page.select(prevEntry.id)
        let prevReaderZh = try #require(page.reader(width: 600))
        let expectedZh = WorkspaceDayNames(language: .simplifiedChinese).date(prevDate)
        #expect(prevReaderZh.timeline.first?.timeText == expectedZh, "\(prevReaderZh.timeline)")
        await f.close()
    }

    // MARK: 2 — Title of an alert on an index

    @Test("2: alert dialog on an index names the index instead of saying Orders cannot be sent right now")
    func indexAlertTitle() async throws {
        let (store, _, root) = try await makeSimulatedStore()
        defer {
            Task { @MainActor in await store.shutdown() }
            try? FileManager.default.removeItem(at: root)
        }

        // Direct openOrderTicket on SPX.
        #expect(!store.openOrderTicket(symbol: "SPX", side: .buy))
        let alert1 = try #require(store.overlays.confirmationAlert)
        #expect(alert1.title != store.localizer.string("review.blocked.title"), "\(alert1.title)")
        #expect(alert1.title == "SPX is an index", "\(alert1.title)")
        #expect(alert1.message == store.phraseBook.indexNotTradable)
        _ = await store.handleEscape()

        // Pressing B while Peek is open on SPX.
        store.setSelection(.index("SPX"))
        store.toggleQuickLook()
        #expect(store.overlays.isPeekOpen)
        _ = await store.handlePeekKeyEvent(KeyInputEvent(key: .character("b")), windowWidth: 1_440)
        let alert2 = try #require(store.overlays.confirmationAlert)
        #expect(alert2.title == "SPX is an index", "\(alert2.title)")
        #expect(alert2.message == store.phraseBook.indexNotTradable)
        _ = await store.handleEscape()

        // Same in Chinese (localized index title, not the generic order-blocked title).
        try await store.setLanguage(.simplifiedChinese)
        #expect(!store.openOrderTicket(symbol: "SPX", side: .sell))
        let alertZh = try #require(store.overlays.confirmationAlert)
        #expect(alertZh.title == "SPX \u{662F}\u{6307}\u{6570}", "\(alertZh.title)") // "SPX is an index"
        #expect(alertZh.title != store.localizer.string("review.blocked.title"))
        _ = await store.handleEscape()

        // Non-index block (disconnected NVDA) keeps "Orders cannot be sent right now".
        try await store.setLanguage(.english)
        await store.setSimulatedConnection(up: false)
        #expect(!store.openOrderTicket(symbol: "NVDA", side: .buy))
        #expect(store.overlays.confirmationAlert?.title == store.localizer.string("review.blocked.title"))
    }

    // MARK: 4b — PRF-fates-26 / PRF-loose-15: options inside a group in Chinese keep their symbol

    @Test("4b (PRF-fates-26, PRF-loose-15): options inside a group in Chinese keep their symbol")
    func chineseGroupedOptionsKeepSymbol() async throws {
        let (store, broker, root) = try await makeSimulatedStore(language: .simplifiedChinese)
        defer {
            Task { @MainActor in await store.shutdown() }
            try? FileManager.default.removeItem(at: root)
        }

        // Add an NVDA option alongside existing NVDA shares so NVDA forms a multi-row group.
        let nvdaCall = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 190, right: .call)
        let groupedOptionPos = try Position(
            id: "NVDA-C190",
            accountId: CanonicalMarket.accountId,
            contract: nvdaCall,
            quantity: 3,
            averagePrice: 6.50,
            marketPrice: 7.20,
            previousClose: 6.80,
            dayPnL: 120,
            unrealizedPnL: 210
        )
        broker.publishForTests([.positionsUpdated(accountId: CanonicalMarket.accountId, positions: store.livePositions + [groupedOptionPos])])
        for _ in 0..<15 { await store.flushBrokerEvents() }

        let vm = store.portfolioViewModelImmediate()
        let optionRows = vm.positionsTab.rows.filter { row in
            row.kind == .position && row.symbolTitle.contains("\u{770B}") // Call/Put character in Chinese
        }
        #expect(!optionRows.isEmpty)
        let grouped = optionRows.filter(\.isChildOfMultiRowGroup)
        let ungrouped = optionRows.filter { !$0.isChildOfMultiRowGroup }
        #expect(!grouped.isEmpty && !ungrouped.isEmpty, "Need both grouped (NVDA) and ungrouped (TSLA) options")
        for row in optionRows {
            #expect(row.symbolTitle.hasPrefix("\(row.underlyingSymbol) "), "\(row.symbolTitle)")
        }
    }
}
