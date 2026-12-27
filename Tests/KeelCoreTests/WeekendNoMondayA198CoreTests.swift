import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Step A198 Core tests: at the weekend no place says that today is Monday.
///
/// Covers all five places across Friday 7:59/8:00 PM, Saturday noon, Sunday 8:59/9:00 PM, Monday 10:00 AM,
/// holiday Friday (Christmas Dec 25, 2026), holiday Monday (MLK Jan 18, 2027), month/year end, live & replay,
/// clock transitions without a new fill arriving, and both English and Simplified Chinese.
@Suite("KeelCore A198: Weekend headings and dates without Monday")
@MainActor
struct WeekendNoMondayA198CoreTests {
    private static let enDash = "\u{2013}"
    private static let zhWeekendComma = "\u{5468}\u{672B}\u{FF0C}" // "Weekend," in Chinese
    private static let zhMonth = "\u{6708}"
    private static let zhDay = "\u{65E5}"
    private static let zhSat = "\u{5468}\u{516D}" // "Sat"
    private static let zhFri = "\u{5468}\u{4E94}" // "Fri"
    private static let zhSun = "\u{5468}\u{65E5}" // "Sun"
    private static let zhMon = "\u{5468}\u{4E00}" // "Mon"
    private static let zhTue = "\u{5468}\u{4E8C}" // "Tue"
    private static let zhHoursToday = "\u{4ECA}\u{65E5}\u{4EA4}\u{6613}\u{65F6}\u{6BB5}\u{FF08}\u{6765}\u{81EA} IBKR\u{FF09}"
    private static let zhHoursPrefix = "\u{4EA4}\u{6613}\u{65F6}\u{6BB5}\u{FF0C}"

    private static func day(_ y: Int, _ m: Int, _ d: Int) -> TradeDate {
        TradeDate(year: y, month: m, day: d)
    }

    private static func makeStore(now: Date, language: AppLanguageChoice = .english) async throws -> (KeelStore, OtherMarketBroker, TestClock, URL) {
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock, mode: .normal)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a198-core")
        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: DiskStore(rootDirectory: root),
            effects: .silent(),
            firstStart: FirstStartContent(lists: [Watchlist(id: "mine", name: "Mine", symbols: ["ZZTA", "QRNX"])])
        )
        try await store.start()
        if language != .english {
            try await store.setLanguage(language)
        }
        await store.selectSymbol("ZZTA")
        await store.market.settled()
        await store.flushBrokerEvents()
        return (store, broker, clock, root)
    }

    private static func seedFill(
        broker: OtherMarketBroker,
        store: KeelStore,
        id: String,
        timestamp: Date,
        price: Double = 120.50,
        quantity: Decimal = 10,
        realizedPnL: Double? = 42.0
    ) async throws {
        let contract = OtherMarketBroker.contract(for: "ZZTA")
        await broker.emit(.executionRecorded(try OrderExecution(
            execId: id,
            orderId: 501,
            accountId: OtherMarketBroker.accountId,
            contract: contract,
            side: .buy,
            quantity: quantity,
            price: price,
            venue: "IBEOS",
            timestamp: timestamp,
            commission: 1.0,
            realizedPnL: realizedPnL
        )))
        await store.flushBrokerEvents()
    }

    // MARK: - 1. Timeline date button (live and replayed, all clocks, en & zh)

    @Test("Timeline date button shows calendar date inside weekend session and trade date outside, live and replayed", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func timelineDateButtonLiveAndReplayed(language: AppLanguageChoice) async throws {
        // Holiday Friday (Christmas Dec 25, 2026) through Monday Dec 28, 2026
        let cases: [(Date, String, String)] = [
            // Normal Friday 7:59 PM (Jan 1, 2027 is holiday; use Jan 8, 2027 normal Friday!)
            (Self.day(2027, 1, 8).easternDate(hour: 19, minute: 59), "Fri, Jan 8", "1\(Self.zhMonth)8\(Self.zhDay) \(Self.zhFri)"),
            // Normal Friday 8:00 PM -> inside weekend -> Fri, Jan 8 (calendar date)
            (Self.day(2027, 1, 8).easternDate(hour: 20, minute: 0), "Fri, Jan 8", "1\(Self.zhMonth)8\(Self.zhDay) \(Self.zhFri)"),
            // Holiday Friday (Christmas Dec 25, 2026) 7:59 PM -> before weekend -> trade date Mon, Dec 28
            (Self.day(2026, 12, 25).easternDate(hour: 19, minute: 59), "Mon, Dec 28", "12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon)"),
            // Holiday Friday (Christmas Dec 25, 2026) 8:00 PM -> weekend begins -> calendar date Fri, Dec 25
            (Self.day(2026, 12, 25).easternDate(hour: 20, minute: 0), "Fri, Dec 25", "12\(Self.zhMonth)25\(Self.zhDay) \(Self.zhFri)"),
            // Saturday noon -> calendar date Sat, Dec 26
            (Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0), "Sat, Dec 26", "12\(Self.zhMonth)26\(Self.zhDay) \(Self.zhSat)"),
            // Sunday 8:59 PM -> still weekend -> calendar date Sun, Dec 27
            (Self.day(2026, 12, 27).easternDate(hour: 20, minute: 59), "Sun, Dec 27", "12\(Self.zhMonth)27\(Self.zhDay) \(Self.zhSun)"),
            // Sunday 9:00 PM -> weekend ended, overnight begins -> trade date Mon, Dec 28
            (Self.day(2026, 12, 27).easternDate(hour: 21, minute: 0), "Mon, Dec 28", "12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon)"),
            // Monday 10:00 AM -> trade date Mon, Dec 28
            (Self.day(2026, 12, 28).easternDate(hour: 10, minute: 0), "Mon, Dec 28", "12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon)"),
            // Weekday evening after 8:00 PM (Mon Dec 28 9:00 PM) -> keeps trade date Tue, Dec 29
            (Self.day(2026, 12, 28).easternDate(hour: 21, minute: 0), "Tue, Dec 29", "12\(Self.zhMonth)29\(Self.zhDay) \(Self.zhTue)")
        ]

        for (moment, expectedEn, expectedZh) in cases {
            let (store, _, _, root) = try await Self.makeStore(now: moment, language: language)
            defer { try? FileManager.default.removeItem(at: root) }
            let vm = store.replayTimelineViewModel(trackWidth: 800, trackHeight: 40)
            let expected = language == .simplifiedChinese ? expectedZh : expectedEn
            #expect(vm.dateLabel == expected, "Live \(moment) [\(language)]: expected '\(expected)', got '\(vm.dateLabel)'")
            await store.shutdown()
        }

        // Replaying a past weekend moment while live is Tuesday Dec 29, 2026 11:00 AM ET
        let tueMorning = Self.day(2026, 12, 29).easternDate(hour: 11, minute: 0)
        let (store, _, _, root) = try await Self.makeStore(now: tueMorning, language: language)
        defer { try? FileManager.default.removeItem(at: root) }
        // Replay Sat Dec 26 noon (relative minute -2160 on Mon Dec 28)
        #expect(store.enterReplay(at: Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)))
        let satVM = store.replayTimelineViewModel(trackWidth: 800, trackHeight: 40)
        let expectedSat = language == .simplifiedChinese ? "12\(Self.zhMonth)26\(Self.zhDay) \(Self.zhSat)" : "Sat, Dec 26"
        #expect(satVM.dateLabel == expectedSat, "Replayed Sat noon [\(language)]: got '\(satVM.dateLabel)'")

        // Replay Sun Dec 27 9:00 PM (outside weekend -> Mon, Dec 28)
        #expect(store.enterReplay(at: Self.day(2026, 12, 27).easternDate(hour: 21, minute: 0)))
        let sun9VM = store.replayTimelineViewModel(trackWidth: 800, trackHeight: 40)
        let expectedMon = language == .simplifiedChinese ? "12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon)" : "Mon, Dec 28"
        #expect(sun9VM.dateLabel == expectedMon, "Replayed Sun 9 PM [\(language)]: got '\(sun9VM.dateLabel)'")
        await store.shutdown()
    }

    // MARK: - 2 & 3. Portfolio > Filled & Trade > Activity (headings, weekend fill weekday, grouping unchanged)

    @Test("Portfolio Filled and Trade Activity share Weekend Dec 26-27 heading during weekend, flip to Mon Dec 28 at Sun 9 PM, and keep Sat weekday on fills", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func filledAndActivityWeekendHeadingsAndFillTimes(language: AppLanguageChoice) async throws {
        // Saturday Dec 26 noon with a Sat 2:15 PM? Use Sat 11:15 AM fill (known at Sat noon) and check both Sat noon and Sun 9 PM.
        let satNoon = Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
        let satFillTime = Self.day(2026, 12, 26).easternDate(hour: 11, minute: 15)
        let (store, broker, _, root) = try await Self.makeStore(now: satNoon, language: language)
        defer { try? FileManager.default.removeItem(at: root) }
        try await Self.seedFill(broker: broker, store: store, id: "wk.sat", timestamp: satFillTime)

        let pfSat = await store.portfolioViewModel()
        let actSat = (await store.tradeDetailViewModel(symbol: "ZZTA")).activity
        let expectedWkHead = language == .simplifiedChinese
            ? "\(Self.zhWeekendComma)12\(Self.zhMonth)26\(Self.enDash)27\(Self.zhDay)"
            : "Weekend, Dec 26\(Self.enDash)27"
        let expectedSatTime = language == .simplifiedChinese ? "\(Self.zhSat) 11:15 AM" : "Sat 11:15 AM"

        let filledSec = try #require(pfSat.filledTab.daySections.first { $0.tradeDate == Self.day(2026, 12, 28) })
        #expect(filledSec.tradeDate == Self.day(2026, 12, 28), "Trade date grouping must stay Monday Dec 28")
        #expect(filledSec.dayLabel == expectedWkHead, "Filled heading [\(language)]: got '\(filledSec.dayLabel)'")
        #expect(filledSec.rows.first { $0.executionId == "wk.sat" }?.timeLabel == expectedSatTime, "Filled time [\(language)]: got '\(filledSec.rows.first?.timeLabel ?? "")'")

        let actGroup = try #require(actSat.dayGroups.first { $0.rows.contains { $0.referenceId == "wk.sat" } })
        #expect(actGroup.title == expectedWkHead, "Activity heading [\(language)] must match Filled: got '\(actGroup.title)'")
        let actFillRow = try #require(actGroup.rows.first { $0.referenceId == "wk.sat" })
        #expect(actFillRow.timeLabel == expectedSatTime, "Activity weekend fill time [\(language)]: got '\(actFillRow.timeLabel)'")
        await store.shutdown()

        // Sunday Dec 27 9:00 PM with a Saturday Dec 26 2:15 PM fill
        let sun9pm = Self.day(2026, 12, 27).easternDate(hour: 21, minute: 0)
        let sat215 = Self.day(2026, 12, 26).easternDate(hour: 14, minute: 15)
        let (store2, broker2, _, root2) = try await Self.makeStore(now: sun9pm, language: language)
        defer { try? FileManager.default.removeItem(at: root2) }
        try await Self.seedFill(broker: broker2, store: store2, id: "wk.sat215", timestamp: sat215)
        // Note: todaysFills filters calendarDate >= newYorkDay (Sun Dec 27); add a Sun 2:15 PM weekend fill too
        let sun215 = Self.day(2026, 12, 27).easternDate(hour: 14, minute: 15)
        try await Self.seedFill(broker: broker2, store: store2, id: "wk.sun215", timestamp: sun215)

        let pfSun9 = await store2.portfolioViewModel()
        let actSun9 = (await store2.tradeDetailViewModel(symbol: "ZZTA")).activity
        let expectedMonFilled = language == .simplifiedChinese ? "12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon)" : "Mon, Dec 28"
        let expectedMonAct = language == .simplifiedChinese ? "12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon) \u{00B7} \u{4ECA}\u{5929}" : "Mon, Dec 28 \u{00B7} today"
        let expectedSunTime = language == .simplifiedChinese ? "\(Self.zhSun) 2:15 PM" : "Sun 2:15 PM"

        let secSun9 = try #require(pfSun9.filledTab.daySections.first { $0.tradeDate == Self.day(2026, 12, 28) })
        #expect(secSun9.dayLabel == expectedMonFilled, "Sun 9 PM Filled heading [\(language)]: got '\(secSun9.dayLabel)'")
        #expect(secSun9.rows.first { $0.executionId == "wk.sun215" }?.timeLabel == expectedSunTime, "Sun 9 PM Filled weekend fill time [\(language)]: got '\(secSun9.rows.first?.timeLabel ?? "")'")

        let grpSun9 = try #require(actSun9.dayGroups.first { $0.rows.contains { $0.referenceId == "wk.sun215" } })
        #expect(grpSun9.title == expectedMonAct, "Sun 9 PM Activity heading [\(language)]: got '\(grpSun9.title)'")
        let actSunFill = try #require(grpSun9.rows.first { $0.referenceId == "wk.sun215" })
        #expect(actSunFill.timeLabel == expectedSunTime, "Sun 9 PM Activity weekend fill time [\(language)]: got '\(actSunFill.timeLabel)'")
        await store2.shutdown()
    }

    @Test("Clock beat flips Filled, Activity, Facts, and Timeline at Friday 8:00 PM and Sunday 9:00 PM without a new fill arriving")
    func clockBeatFlipsHeadingsWithoutNewFill() async throws {
        // 1. Friday Jan 8, 2027 7:59:55 PM -> 8:00:05 PM (normal Friday: Fri daytime fill stays Fri Jan 8; after 8 PM Fri fill would be Weekend Jan 9-10;
        //    use Christmas Fri Dec 25 7:59:55 PM with a Thu evening fill under Mon Dec 28, or start at Fri Jan 8 7:59:55 PM and check Facts & Timeline + Fri 8 PM transition!)
        let fri759 = Self.day(2026, 12, 25).easternDate(hour: 19, minute: 59, second: 55)
        let (store1, broker1, clock1, root1) = try await Self.makeStore(now: fri759)
        defer { try? FileManager.default.removeItem(at: root1) }
        try await Self.seedFill(broker: broker1, store: store1, id: "fri.pre", timestamp: Self.day(2026, 12, 25).easternDate(hour: 10, minute: 0))

        var notifies1 = 0
        let token1 = store1.addObserver { notifies1 += 1 }
        defer { store1.removeObserver(token1) }
        let beforeFilled1 = await store1.portfolioViewModel().filledTab.daySections.first { $0.tradeDate == Self.day(2026, 12, 28) }?.dayLabel
        let beforeFacts1 = (await store1.tradeDetailViewModel(symbol: "ZZTA")).facts.sections.first { $0.id == "hours" }?.title
        #expect(beforeFilled1 == "Mon, Dec 28")
        #expect(beforeFacts1 == "Today\u{2019}s trading hours (from IBKR)")

        let countBefore1 = notifies1
        clock1.advance(by: .seconds(10)) // -> Fri Dec 25 8:00:05 PM ET (no new fill!)
        for _ in 0..<2_000 where notifies1 == countBefore1 { await Task.yield() }
        #expect(notifies1 > countBefore1, "Store must notify observers at Friday 8:00 PM without a new fill arriving")
        let afterFilled1 = await store1.portfolioViewModel().filledTab.daySections.first { $0.tradeDate == Self.day(2026, 12, 28) }?.dayLabel
        let afterAct1 = (await store1.tradeDetailViewModel(symbol: "ZZTA")).activity.dayGroups.first { $0.rows.contains { $0.referenceId == "fri.pre" } }?.title
        let afterFacts1 = (await store1.tradeDetailViewModel(symbol: "ZZTA")).facts.sections.first { $0.id == "hours" }?.title
        let afterTimeline1 = store1.replayTimelineViewModel(trackWidth: 800, trackHeight: 40).dateLabel
        #expect(afterFilled1 == "Weekend, Dec 26\(Self.enDash)27")
        #expect(afterAct1 == "Weekend, Dec 26\(Self.enDash)27")
        #expect(afterFacts1 == "Trading hours, Mon, Dec 28 (from IBKR)")
        #expect(afterTimeline1 == "Fri, Dec 25")
        await store1.shutdown()

        // 2. Sunday Dec 27 8:59:55 PM -> 9:00:05 PM without a new fill arriving
        let sun859 = Self.day(2026, 12, 27).easternDate(hour: 20, minute: 59, second: 55)
        let (store2, broker2, clock2, root2) = try await Self.makeStore(now: sun859)
        defer { try? FileManager.default.removeItem(at: root2) }
        try await Self.seedFill(broker: broker2, store: store2, id: "sun.fill", timestamp: Self.day(2026, 12, 27).easternDate(hour: 14, minute: 15))

        var notifies2 = 0
        let token2 = store2.addObserver { notifies2 += 1 }
        defer { store2.removeObserver(token2) }
        #expect(await store2.portfolioViewModel().filledTab.daySections.first { $0.tradeDate == Self.day(2026, 12, 28) }?.dayLabel == "Weekend, Dec 26\(Self.enDash)27")
        #expect((await store2.tradeDetailViewModel(symbol: "ZZTA")).activity.dayGroups.first { $0.rows.contains { $0.referenceId == "sun.fill" } }?.title == "Weekend, Dec 26\(Self.enDash)27")

        let countBefore2 = notifies2
        clock2.advance(by: .seconds(10)) // -> Sun Dec 27 9:00:05 PM ET (no new fill!)
        for _ in 0..<2_000 where notifies2 == countBefore2 { await Task.yield() }
        #expect(notifies2 > countBefore2, "Store must notify observers at Sunday 9:00 PM without a new fill arriving")
        let afterFilled2 = await store2.portfolioViewModel().filledTab.daySections.first { $0.tradeDate == Self.day(2026, 12, 28) }
        let afterAct2 = (await store2.tradeDetailViewModel(symbol: "ZZTA")).activity.dayGroups.first { $0.rows.contains { $0.referenceId == "sun.fill" } }
        let afterFacts2 = (await store2.tradeDetailViewModel(symbol: "ZZTA")).facts.sections.first { $0.id == "hours" }?.title
        let afterTimeline2 = store2.replayTimelineViewModel(trackWidth: 800, trackHeight: 40).dateLabel
        #expect(afterFilled2?.dayLabel == "Mon, Dec 28")
        #expect(afterFilled2?.rows.first { $0.executionId == "sun.fill" }?.timeLabel == "Sun 2:15 PM")
        #expect(afterAct2?.title == "Mon, Dec 28 \u{00B7} today")
        #expect(afterAct2?.rows.first { $0.referenceId == "sun.fill" }?.timeLabel == "Sun 2:15 PM")
        #expect(afterFacts2 == "Today\u{2019}s trading hours (from IBKR)")
        #expect(afterTimeline2 == "Mon, Dec 28")
        await store2.shutdown()
    }

    // MARK: - 4. Alert preview range in the head

    @Test("Alert preview dateRangeText ends with Dec 26-27 when newest candle is of the weekend, and Mon Dec 28 from Sun 9 PM on", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func alertPreviewDateRangeWeekend(language: AppLanguageChoice) async throws {
        let satNoon = Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
        let (store, broker, _, root) = try await Self.makeStore(now: satNoon, language: language)
        defer { try? FileManager.default.removeItem(at: root) }

        var fiveMin: [Bar] = []
        var cursor = Self.day(2026, 12, 21).easternDate(hour: 9, minute: 30)
        while cursor <= satNoon {
            if SessionSchedule.usEquities.session(at: cursor) != .closed {
                fiveMin.append(Bar(timestamp: cursor, open: 120, high: 121, low: 119, close: 120.5, volume: 100, interval: .minute5, session: SessionSchedule.usEquities.session(at: cursor).rawValue))
            }
            cursor = cursor.addingTimeInterval(300)
        }
        let oneMin = [Bar(timestamp: satNoon, open: 120, high: 121, low: 119, close: 120.5, volume: 100, interval: .minute1, session: SessionKind.weekend.rawValue)]
        let daily = [21, 22, 23, 24].map { d in
            Bar(timestamp: Self.day(2026, 12, d).easternDate(hour: 9, minute: 30), open: 120, high: 121, low: 119, close: 120.5, volume: 10_000, interval: .day1, session: SessionKind.regular.rawValue)
        }

        await broker.setBars(daily, for: "ZZTA", interval: .day1)
        await broker.setBars(fiveMin, for: "ZZTA", interval: .minute5)
        await broker.setBars(oneMin, for: "ZZTA", interval: .minute1)

        let win = try #require(AlertWindowViewModel(request: .symbol("ZZTA"), store: store))
        defer { win.close() }
        await win.loadHistory()
        win.chooseHours(.allSessions)
        let rangeSat = win.preview.dateRangeText
        let expectedEnd = language == .simplifiedChinese ? "12\(Self.zhMonth)26\(Self.enDash)27\(Self.zhDay)" : "Dec 26\(Self.enDash)27"
        let forbiddenMon = language == .simplifiedChinese ? "12\(Self.zhMonth)28\(Self.zhDay)" : "Dec 28"
        #expect(rangeSat.hasSuffix(expectedEnd), "Alert preview range on Sat noon [\(language)] must end with '\(expectedEnd)', got '\(rangeSat)'")
        #expect(!rangeSat.contains(forbiddenMon), "Alert preview range on Sat noon must not contain Monday '\(forbiddenMon)', got '\(rangeSat)'")

        // Regular hours only: newest bar is Thu Dec 24 (NOT weekend) -> does not end with Dec 26-27
        win.chooseHours(.regularOnly)
        let rangeReg = win.preview.dateRangeText
        #expect(!rangeReg.hasSuffix(expectedEnd), "Regular-hours alert preview must not end with weekend range, got '\(rangeReg)'")
        await store.shutdown()

        // Sunday 9:00 PM with Sun 9:00 PM overnight bar -> ends with Mon, Dec 28
        let sun9pm = Self.day(2026, 12, 27).easternDate(hour: 21, minute: 0)
        let (store2, broker2, _, root2) = try await Self.makeStore(now: sun9pm, language: language)
        defer { try? FileManager.default.removeItem(at: root2) }
        var fiveMin2 = fiveMin
        var c2 = Self.day(2026, 12, 27).easternDate(hour: 20, minute: 0)
        while c2 <= sun9pm {
            fiveMin2.append(Bar(timestamp: c2, open: 120, high: 121, low: 119, close: 120.5, volume: 100, interval: .minute5, session: SessionSchedule.usEquities.session(at: c2).rawValue))
            c2 = c2.addingTimeInterval(300)
        }
        await broker2.setBars(daily, for: "ZZTA", interval: .day1)
        await broker2.setBars(fiveMin2, for: "ZZTA", interval: .minute5)
        await broker2.setBars([Bar(timestamp: sun9pm, open: 120, high: 121, low: 119, close: 120.5, volume: 100, interval: .minute1, session: SessionKind.overnight.rawValue)], for: "ZZTA", interval: .minute1)

        let win2 = try #require(AlertWindowViewModel(request: .symbol("ZZTA"), store: store2))
        defer { win2.close() }
        await win2.loadHistory()
        win2.chooseHours(.allSessions)
        let rangeSun9 = win2.preview.dateRangeText
        let expectedMonEnd = language == .simplifiedChinese ? "12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon)" : "Mon, Dec 28"
        #expect(rangeSun9.hasSuffix(expectedMonEnd), "Alert preview range at Sun 9 PM [\(language)] must end with '\(expectedMonEnd)', got '\(rangeSun9)'")
        await store2.shutdown()
    }

    // MARK: - 5. Trade > Facts, Trading hours + Holiday Monday (MLK Jan 18, 2027)

    @Test("Trade Facts Trading hours shows Trading hours, Mon, Dec 28 during weekend and Today's trading hours from Sun 9 PM on, plus MLK holiday Monday", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func tradeFactsTradingHoursHeadingsAndHolidayMonday(language: AppLanguageChoice) async throws {
        let clocks: [(Date, Bool, String, String)] = [
            // Normal Fri Jan 8 7:59 PM -> today
            (Self.day(2027, 1, 8).easternDate(hour: 19, minute: 59), false, "Today\u{2019}s trading hours (from IBKR)", Self.zhHoursToday),
            // Holiday Fri Dec 25 8:00 PM -> Trading hours, Mon, Dec 28
            (Self.day(2026, 12, 25).easternDate(hour: 20, minute: 0), true, "Trading hours, Mon, Dec 28 (from IBKR)", "\(Self.zhHoursPrefix)12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon)\u{FF08}\u{6765}\u{81EA} IBKR\u{FF09}"),
            // Saturday Dec 26 noon -> Trading hours, Mon, Dec 28
            (Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0), true, "Trading hours, Mon, Dec 28 (from IBKR)", "\(Self.zhHoursPrefix)12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon)\u{FF08}\u{6765}\u{81EA} IBKR\u{FF09}"),
            // Sunday Dec 27 8:59 PM -> Trading hours, Mon, Dec 28
            (Self.day(2026, 12, 27).easternDate(hour: 20, minute: 59), true, "Trading hours, Mon, Dec 28 (from IBKR)", "\(Self.zhHoursPrefix)12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon)\u{FF08}\u{6765}\u{81EA} IBKR\u{FF09}"),
            // Sunday Dec 27 9:00 PM -> Today's trading hours
            (Self.day(2026, 12, 27).easternDate(hour: 21, minute: 0), false, "Today\u{2019}s trading hours (from IBKR)", Self.zhHoursToday),
            // Monday Dec 28 10:00 AM -> Today's trading hours
            (Self.day(2026, 12, 28).easternDate(hour: 10, minute: 0), false, "Today\u{2019}s trading hours (from IBKR)", Self.zhHoursToday)
        ]

        for (moment, expectWeekendRow, expectedEn, expectedZh) in clocks {
            let (store, _, _, root) = try await Self.makeStore(now: moment, language: language)
            defer { try? FileManager.default.removeItem(at: root) }
            let facts = (await store.tradeDetailViewModel(symbol: "ZZTA")).facts
            let hoursSec = try #require(facts.sections.first { $0.id == "hours" })
            let expected = language == .simplifiedChinese ? expectedZh : expectedEn
            #expect(hoursSec.title == expected, "Facts hours title at \(moment) [\(language)]: got '\(hoursSec.title)'")
            #expect(!hoursSec.rows.isEmpty, "Hours rows must remain present")
            if expectWeekendRow {
                #expect(hoursSec.rows.contains { $0.isCurrentSessionNow }, "Weekend row must stay marked Now during weekend")
            }
            await store.shutdown()
        }

        // Holiday Monday (MLK Day Jan 18, 2027) with IBKR around-the-clock weekend interval before Tue Jan 19, 2027
        let mlkWeekend = try HoursInterval(
            start: EasternWallTime(calendarDate: Self.day(2027, 1, 15), minuteOfDay: 1_200),
            end: EasternWallTime(calendarDate: Self.day(2027, 1, 18), minuteOfDay: 1_260)
        )
        let mlkSchedule = SessionSchedule.usEquities.applying(
            aroundTheClock: AroundTheClockHours(intervals: [mlkWeekend])
        )
        let satJan16 = Self.day(2027, 1, 16).easternDate(hour: 12, minute: 0)
        let (mlkStore, mlkBroker, _, mlkRoot) = try await Self.makeStore(now: satJan16, language: language)
        defer { try? FileManager.default.removeItem(at: mlkRoot) }
        _ = mlkStore.market.symbolDirectory.take({ meta in
            ContractMetadata(
                contract: meta.contract,
                timeZoneId: meta.timeZoneId,
                tradingHours: meta.tradingHours,
                liquidHours: meta.liquidHours,
                schedule: mlkSchedule,
                priceIncrementRule: meta.priceIncrementRule,
                supportedOrderTypes: meta.supportedOrderTypes,
                validExchanges: meta.validExchanges
            )
        }, of: "ZZTA")
        try await Self.seedFill(broker: mlkBroker, store: mlkStore, id: "mlk.sat", timestamp: Self.day(2027, 1, 16).easternDate(hour: 11, minute: 0))

        let blk = ChartDayBlock.of(wallTime: EasternWallTime(date: satJan16), schedule: mlkSchedule)
        #expect(blk == .weekend(saturday: Self.day(2027, 1, 16), sunday: Self.day(2027, 1, 17), tradeDate: Self.day(2027, 1, 19)))
        let expectedMlkHead = language == .simplifiedChinese
            ? "\(Self.zhWeekendComma)1\(Self.zhMonth)16\(Self.enDash)17\(Self.zhDay)"
            : "Weekend, Jan 16\(Self.enDash)17"
        let expectedMlkFacts = language == .simplifiedChinese
            ? "\(Self.zhHoursPrefix)1\(Self.zhMonth)19\(Self.zhDay) \(Self.zhTue)\u{FF08}\u{6765}\u{81EA} IBKR\u{FF09}"
            : "Trading hours, Tue, Jan 19 (from IBKR)"
        let mlkFilled = await mlkStore.portfolioViewModel().filledTab.daySections.first { $0.tradeDate == Self.day(2027, 1, 19) }?.dayLabel
        let mlkDetail = await mlkStore.tradeDetailViewModel(symbol: "ZZTA")
        let mlkAct = mlkDetail.activity.dayGroups.first { $0.rows.contains { $0.referenceId == "mlk.sat" } }?.title
        let mlkFacts = mlkDetail.facts.sections.first { $0.id == "hours" }?.title
        #expect(mlkFilled == expectedMlkHead, "MLK holiday Filled heading [\(language)]: got '\(mlkFilled ?? "nil")'")
        #expect(mlkAct == expectedMlkHead, "MLK holiday Activity heading [\(language)]: got '\(mlkAct ?? "nil")'")
        #expect(mlkFacts == expectedMlkFacts, "MLK holiday Facts heading [\(language)]: got '\(mlkFacts ?? "nil")'")
        await mlkStore.shutdown()
    }

    // MARK: - 6. Second round: Every Trade > Activity row of a weekend moment carries its weekday

    @Test("Trade Activity adds weekday to fill, notice, cancelled order, and alert of a weekend moment on Saturday and Monday, while orders and weekday rows stay unchanged", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func activityAllWeekendKindsCarryWeekday(language: AppLanguageChoice) async throws {
        let satNoon = Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
        let sat1105 = Self.day(2026, 12, 26).easternDate(hour: 11, minute: 5)
        let sat1110 = Self.day(2026, 12, 26).easternDate(hour: 11, minute: 10)
        let sat1115 = Self.day(2026, 12, 26).easternDate(hour: 11, minute: 15)
        let (store, broker, clock, root) = try await Self.makeStore(now: satNoon, language: language)
        defer { try? FileManager.default.removeItem(at: root) }
        let qrnx = OtherMarketBroker.contract(for: "QRNX")
        await store.selectSymbol("QRNX")
        await store.market.settled()

        let working = try Order(
            id: "ord.wk",
            orderId: 911,
            accountId: OtherMarketBroker.accountId,
            contract: qrnx,
            side: .buy,
            orderType: "LMT",
            totalQuantity: 5,
            limitPrice: 3_010.0,
            tif: .gtc,
            status: .submitted
        )
        let cancelledOrder = try Order(
            id: "can.wk",
            orderId: 912,
            accountId: OtherMarketBroker.accountId,
            contract: qrnx,
            side: .sell,
            orderType: "LMT",
            totalQuantity: 5,
            limitPrice: 3_090.0,
            tif: .day,
            status: .cancelled
        )
        let completed = CompletedOrder(order: cancelledOrder, completedAt: sat1110, outcome: .cancelled, statusText: "Cancelled")
        await broker.emit(.ordersSnapshot(accountId: OtherMarketBroker.accountId, open: [working], completed: [completed]))

        let satRule = try AlertRule(
            id: "alt.wk",
            subject: try AlertSubject.forContract(qrnx),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(3_100.0)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true,
            isArmed: true,
            createdAt: sat1105
        )
        try await store.addOrReplaceAlertRule(satRule)

        await broker.emit(.executionRecorded(try OrderExecution(
            execId: "fill.wk",
            orderId: 913,
            accountId: OtherMarketBroker.accountId,
            contract: qrnx,
            side: .buy,
            quantity: 10,
            price: 3_042.50,
            venue: "IBEOS",
            timestamp: sat1115,
            commission: 1.0,
            realizedPnL: 25.0
        )))
        await store.flushBrokerEvents()

        let satPrefix = language == .simplifiedChinese ? Self.zhSat : "Sat"
        let expectedWkHead = language == .simplifiedChinese
            ? "\(Self.zhWeekendComma)12\(Self.zhMonth)26\(Self.enDash)27\(Self.zhDay)"
            : "Weekend, Dec 26\(Self.enDash)27"

        let actSat = (await store.tradeDetailViewModel(symbol: "QRNX")).activity
        let wkGroup = try #require(actSat.dayGroups.first { $0.title == expectedWkHead })
        let fillRow = try #require(wkGroup.rows.first { $0.kind == .fill && $0.referenceId == "fill.wk" })
        let noticeRow = try #require(wkGroup.rows.first { $0.kind == .notification })
        let cancelledRow = try #require(wkGroup.rows.first { $0.kind == .cancelled && $0.referenceId == "can.wk" })
        let alertRow = try #require(wkGroup.rows.first { $0.kind == .alert && $0.referenceId == "alt.wk" })
        let orderRow = try #require(wkGroup.rows.first { $0.kind == .order && $0.referenceId == "ord.wk" })

        #expect(fillRow.timeLabel == "\(satPrefix) 11:15 AM", "Sat fill [\(language)]: got '\(fillRow.timeLabel)'")
        #expect(noticeRow.timeLabel == "\(satPrefix) 11:15 AM", "Sat notice [\(language)]: got '\(noticeRow.timeLabel)'")
        #expect(cancelledRow.timeLabel == "\(satPrefix) 11:10 AM", "Sat cancelled [\(language)]: got '\(cancelledRow.timeLabel)'")
        #expect(alertRow.timeLabel == "\(satPrefix) 11:05 AM", "Sat alert [\(language)]: got '\(alertRow.timeLabel)'")
        #expect(!orderRow.timeLabel.hasPrefix(satPrefix), "Working order stays without weekend weekday")

        // Point 4 (Saturday): newest stands on top — Sat 11:15 AM fill & notice and Sat 11:10 AM cancel above Sat 11:05 AM alert.
        let satFillIdx = try #require(wkGroup.rows.firstIndex { $0.id == fillRow.id })
        let satNoticeIdx = try #require(wkGroup.rows.firstIndex { $0.id == noticeRow.id })
        let satCancelIdx = try #require(wkGroup.rows.firstIndex { $0.id == cancelledRow.id })
        let satAlertIdx = try #require(wkGroup.rows.firstIndex { $0.id == alertRow.id })
        #expect(satFillIdx < satAlertIdx, "Sat 11:15 AM fill must stand above Sat 11:05 AM alert [\(language)]")
        #expect(satNoticeIdx < satAlertIdx, "Sat 11:15 AM notice must stand above Sat 11:05 AM alert [\(language)]")
        #expect(satCancelIdx < satAlertIdx, "Sat 11:10 AM cancel must stand above Sat 11:05 AM alert [\(language)]")

        // Monday Dec 28 at 10:00 AM: Saturday notice and alert under Mon, Dec 28 still carry Sat weekday; Monday rows stay plain.
        let mon1000 = Self.day(2026, 12, 28).easternDate(hour: 10, minute: 0)
        let mon0930 = Self.day(2026, 12, 28).easternDate(hour: 9, minute: 30)
        let mon0945 = Self.day(2026, 12, 28).easternDate(hour: 9, minute: 45)
        clock.setNow(mon1000)

        let monRule = try AlertRule(
            id: "alt.mon",
            subject: try AlertSubject.forContract(qrnx),
            condition: AlertCondition(kind: .fallsBelow, parameters: [.value: .number(3_000.0)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true,
            isArmed: true,
            createdAt: mon0930
        )
        try await store.addOrReplaceAlertRule(monRule)
        await broker.emit(.executionRecorded(try OrderExecution(
            execId: "fill.mon",
            orderId: 914,
            accountId: OtherMarketBroker.accountId,
            contract: qrnx,
            side: .buy,
            quantity: 5,
            price: 3_045.00,
            venue: "SMART",
            timestamp: mon0945,
            commission: 1.0,
            realizedPnL: 10.0
        )))
        await store.flushBrokerEvents()

        let expectedMonHead = language == .simplifiedChinese
            ? "12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon) \u{00B7} \u{4ECA}\u{5929}"
            : "Mon, Dec 28 \u{00B7} today"
        let expectedMonAlertDate = language == .simplifiedChinese ? "12\(Self.zhMonth)28\(Self.zhDay)" : "Dec 28"

        let actMon = (await store.tradeDetailViewModel(symbol: "QRNX")).activity
        let monGroup = try #require(actMon.dayGroups.first { $0.title == expectedMonHead })
        let monSatNotice = try #require(monGroup.rows.first { $0.kind == .notification && $0.id == noticeRow.id })
        let monSatAlert = try #require(monGroup.rows.first { $0.kind == .alert && $0.referenceId == "alt.wk" })
        let monFill = try #require(monGroup.rows.first { $0.kind == .fill && $0.referenceId == "fill.mon" })
        let monNotice = try #require(monGroup.rows.first { $0.kind == .notification && $0.id != noticeRow.id })
        let monAlert = try #require(monGroup.rows.first { $0.kind == .alert && $0.referenceId == "alt.mon" })

        #expect(monSatNotice.timeLabel == "\(satPrefix) 11:15 AM", "Mon view Sat notice [\(language)]: got '\(monSatNotice.timeLabel)'")
        #expect(monSatAlert.timeLabel == "\(satPrefix) 11:05 AM", "Mon view Sat alert [\(language)]: got '\(monSatAlert.timeLabel)'")
        #expect(monFill.timeLabel == "9:45 AM", "Mon fill [\(language)]: got '\(monFill.timeLabel)'")
        #expect(monNotice.timeLabel == "9:45 AM", "Mon notice [\(language)]: got '\(monNotice.timeLabel)'")
        #expect(monAlert.timeLabel == expectedMonAlertDate, "Mon alert [\(language)]: got '\(monAlert.timeLabel)'")

        // Point 4 (Monday): under Mon, Dec 28, Sat 11:15 AM notice stands above Sat 11:05 AM alert (and below Monday rows).
        let monFillIdx = try #require(monGroup.rows.firstIndex { $0.id == monFill.id })
        let monSatNoticeIdx = try #require(monGroup.rows.firstIndex { $0.id == monSatNotice.id })
        let monSatAlertIdx = try #require(monGroup.rows.firstIndex { $0.id == monSatAlert.id })
        #expect(monFillIdx < monSatNoticeIdx, "Monday fill must stand above Saturday notice [\(language)]")
        #expect(monSatNoticeIdx < monSatAlertIdx, "Sat 11:15 AM notice must stand above Sat 11:05 AM alert on Monday [\(language)]")
        await store.shutdown()
    }

    // MARK: - 7. Third round (point 3): Weekend session names both weekdays everywhere

    @Test("Weekend session span names both weekdays for normal weekend, Dec 25-27 holiday Friday, and MLK holiday Monday in English and Chinese", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func weekendSessionSpanNamesBothWeekdays(language: AppLanguageChoice) async throws {
        let zhETPrefix = "\u{7F8E}\u{4E1C} "
        let zhTo = " \u{81F3} "
        let expectedFriSun = language == .simplifiedChinese
            ? "\(zhETPrefix)\(Self.zhFri) 8:00 PM\(zhTo)\(Self.zhSun) 9:00 PM"
            : "Fri 8:00 PM to Sun 9:00 PM ET"
        let expectedFriMon = language == .simplifiedChinese
            ? "\(zhETPrefix)\(Self.zhFri) 8:00 PM\(zhTo)\(Self.zhMon) 9:00 PM"
            : "Fri 8:00 PM to Mon 9:00 PM ET"
        let expectedOvernight = language == .simplifiedChinese
            ? "\(zhETPrefix)9:00 PM\(zhTo)4:00 AM"
            : "9:00 PM to 4:00 AM ET"
        let expectedRegular = language == .simplifiedChinese
            ? "\(zhETPrefix)9:30 AM\(zhTo)4:00 PM"
            : "9:30 AM to 4:00 PM ET"

        // 1. Normal weekend (Sat Jan 9, 2027 noon -> Fri Jan 8 8:00 PM to Sun Jan 10 9:00 PM)
        let normalSat = Self.day(2027, 1, 9).easternDate(hour: 12, minute: 0)
        let (storeNorm, _, _, rootNorm) = try await Self.makeStore(now: normalSat, language: language)
        defer { try? FileManager.default.removeItem(at: rootNorm) }
        let normHours = try #require((await storeNorm.tradeDetailViewModel(symbol: "ZZTA")).facts.sections.first { $0.id == "hours" })
        let normWk = try #require(normHours.rows.first { $0.id.contains(":weekend") })
        let normOv = try #require(normHours.rows.first { $0.id.contains(":overnight") })
        let normReg = try #require(normHours.rows.first { $0.id.contains(":regular") })
        #expect(normWk.value == expectedFriSun, "Normal weekend Facts row [\(language)]: got '\(normWk.value)'")
        #expect(normOv.value == expectedOvernight, "Overnight row must stay clock-only [\(language)]: got '\(normOv.value)'")
        #expect(normReg.value == expectedRegular, "Regular row must stay clock-only [\(language)]: got '\(normReg.value)'")
        await storeNorm.shutdown()

        // 2. Holiday Friday weekend (Dec 25-27, 2026) + weekday Monday 10:00 AM check + coverage bar / Peek tooltips
        let dec26 = Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
        let (storeDec, _, _, rootDec) = try await Self.makeStore(now: dec26, language: language)
        defer { try? FileManager.default.removeItem(at: rootDec) }
        let decFacts = (await storeDec.tradeDetailViewModel(symbol: "ZZTA")).facts
        let decHours = try #require(decFacts.sections.first { $0.id == "hours" })
        let decWk = try #require(decHours.rows.first { $0.id.contains(":weekend") })
        #expect(decWk.value == expectedFriSun, "Dec 25-27 Facts row [\(language)]: got '\(decWk.value)'")

        // Coverage bar tooltip (`ticket.hours.segment`) & Peek coverage bar tooltip both carry Fri & Sun
        let phrases = TradingPhrases(localizer: storeDec.localizer, now: dec26)
        let barTip = try #require(phrases.coverageBar(decFacts.tradingHoursCoverageBar).segments.first { $0.kind == .weekend }?.help)
        let friWord = language == .simplifiedChinese ? Self.zhFri : "Fri"
        let sunWord = language == .simplifiedChinese ? Self.zhSun : "Sun"
        let monWord = language == .simplifiedChinese ? Self.zhMon : "Mon"
        let tueWord = language == .simplifiedChinese ? Self.zhTue : "Tue"
        #expect(barTip.contains("\(friWord) 8:00 PM") && barTip.contains("\(sunWord) 9:00 PM"), "Hours bar tip [\(language)]: got '\(barTip)'")

        let peekClock = PeekClockSnapshot(replayMoment: nil, now: dec26, schedule: .usEquities)
        let peekBar = PeekStageBuilder.buildCoverageBar(choice: .always, schedule: .usEquities, clock: peekClock, tradeDate: Self.day(2026, 12, 28))
        let peekTip = try #require(peekBar.segments.first { $0.session == .weekend }?.tooltip)
        let localizedPeekTip = language == .simplifiedChinese ? phrases.line(peekTip) : peekTip
        #expect(localizedPeekTip.contains("\(friWord) 8:00 PM") && localizedPeekTip.contains("\(sunWord) 9:00 PM"), "Peek bar tip [\(language)]: got '\(localizedPeekTip)'")
        await storeDec.shutdown()

        // 3. Holiday Monday weekend (MLK Day Jan 18, 2027: Fri Jan 15 8:00 PM to Mon Jan 18 9:00 PM) + Portfolio Trading hours column
        let mlkWeekend = try HoursInterval(
            start: EasternWallTime(calendarDate: Self.day(2027, 1, 15), minuteOfDay: 1_200),
            end: EasternWallTime(calendarDate: Self.day(2027, 1, 18), minuteOfDay: 1_260)
        )
        let mlkSchedule = SessionSchedule.usEquities.applying(
            aroundTheClock: AroundTheClockHours(intervals: [mlkWeekend])
        )
        let satJan16 = Self.day(2027, 1, 16).easternDate(hour: 12, minute: 0)
        let (storeMlk, _, _, rootMlk) = try await Self.makeStore(now: satJan16, language: language)
        defer { try? FileManager.default.removeItem(at: rootMlk) }
        _ = storeMlk.market.symbolDirectory.take({ meta in
            ContractMetadata(
                contract: meta.contract,
                timeZoneId: meta.timeZoneId,
                tradingHours: meta.tradingHours,
                liquidHours: meta.liquidHours,
                schedule: mlkSchedule,
                priceIncrementRule: meta.priceIncrementRule,
                supportedOrderTypes: meta.supportedOrderTypes,
                validExchanges: meta.validExchanges
            )
        }, of: "ZZTA")
        let mlkFacts = (await storeMlk.tradeDetailViewModel(symbol: "ZZTA")).facts
        let mlkHours = try #require(mlkFacts.sections.first { $0.id == "hours" })
        let mlkWk = try #require(mlkHours.rows.first { $0.id.contains(":weekend") })
        #expect(mlkWk.value == expectedFriMon, "MLK holiday Facts row [\(language)]: got '\(mlkWk.value)'")

        let mlkPhrases = TradingPhrases(localizer: storeMlk.localizer, now: satJan16)
        let mlkBarTip = try #require(mlkPhrases.coverageBar(mlkFacts.tradingHoursCoverageBar).segments.first { $0.kind == .weekend }?.help)
        #expect(mlkBarTip.contains("\(friWord) 8:00 PM") && mlkBarTip.contains("\(monWord) 9:00 PM"), "MLK hours bar tip [\(language)]: got '\(mlkBarTip)'")

        // Portfolio / symbol list Trading hours column across weekend-bearing day names both weekdays; regular Thu stays clock-only
        let zztaMeta = try #require(storeMlk.market.facts("ZZTA").value)
        let position = try Position(
            accountId: OtherMarketBroker.accountId,
            contract: zztaMeta.contract,
            quantity: 10,
            averagePrice: 7.20,
            marketPrice: 7.34,
            dayPnL: 0.50,
            unrealizedPnL: 1.40
        )
        let posRow = try #require(PortfolioCalculator.positionRows(
            positions: [position],
            quotesBySymbol: [:]
        ).first)
        let mlkColVal = posRow.value(of: .tradingHours, from: PositionSources(facts: zztaMeta, today: Self.day(2027, 1, 19)))
        let mlkColText = storeMlk.columnText(mlkColVal, isGain: false, isOption: false).0
        #expect(mlkColText == "\(friWord) 8:00 PM \u{2013} \(tueWord) 8:00 PM", "MLK Portfolio tradingHours cell [\(language)]: got '\(mlkColText)'")

        let thuColVal = posRow.value(of: .tradingHours, from: PositionSources(facts: zztaMeta, today: Self.day(2027, 1, 14)))
        let thuColText = storeMlk.columnText(thuColVal, isGain: false, isOption: false).0
        #expect(thuColText == "8:00 PM \u{2013} 8:00 PM", "Regular Thu Portfolio tradingHours cell [\(language)]: got '\(thuColText)'")
        await storeMlk.shutdown()
    }

    // MARK: - Fourth round: non-breaking times/spans & chronological Trading hours sort order

    @Test("Fourth round 1: Localizer.nonBreakingClock keeps times, weekdays, ET zone, and span connectors unbroken")
    func nonBreakingClockKeepsTimesAndSpanEdgesTogether() {
        let nbsp = "\u{00A0}"
        let wj = "\u{2060}"
        let enWk = Localizer.nonBreakingClock("Fri 8:00 PM to Sun 9:00 PM ET")
        #expect(enWk == "Fri\(nbsp)8:00\(nbsp)PM to\(nbsp)Sun\(nbsp)9:00\(nbsp)PM\(nbsp)ET")
        #expect(Localizer.nonBreakingClock(enWk) == enWk, "nonBreakingClock must be idempotent (EN weekend)")

        let enMlk = Localizer.nonBreakingClock("Fri 8:00 PM to Mon 9:00 PM ET")
        #expect(enMlk == "Fri\(nbsp)8:00\(nbsp)PM to\(nbsp)Mon\(nbsp)9:00\(nbsp)PM\(nbsp)ET")

        let enReg = Localizer.nonBreakingClock("9:30 AM to 4:00 PM ET")
        #expect(enReg == "9:30\(nbsp)AM to\(nbsp)4:00\(nbsp)PM\(nbsp)ET")

        let zhRawWk = "\u{7F8E}\u{4E1C} \u{5468}\u{4E94} 8:00 PM \u{81F3} \u{5468}\u{65E5} 9:00 PM"
        let zhWk = Localizer.nonBreakingClock(zhRawWk)
        let expectedZhWk = "\u{7F8E}\(wj)\u{4E1C}\(nbsp)\u{5468}\(wj)\u{4E94}\(nbsp)8:00\(nbsp)PM \u{81F3}\(nbsp)\u{5468}\(wj)\u{65E5}\(nbsp)9:00\(nbsp)PM"
        #expect(zhWk == expectedZhWk)
        #expect(Localizer.nonBreakingClock(zhWk) == zhWk, "nonBreakingClock must be idempotent (ZH weekend)")

        let zhRawReg = "\u{7F8E}\u{4E1C} 9:30 AM \u{81F3} 4:00 PM"
        #expect(Localizer.nonBreakingClock(zhRawReg) == "\u{7F8E}\(wj)\u{4E1C}\(nbsp)9:30\(nbsp)AM \u{81F3}\(nbsp)4:00\(nbsp)PM")

        let enDashSpan = Localizer.nonBreakingClock("Fri 8:00 PM \u{2013} Mon 8:00 PM")
        #expect(enDashSpan == "Fri\(nbsp)8:00\(nbsp)PM \u{2013}\(nbsp)Mon\(nbsp)8:00\(nbsp)PM")

        let tip = Localizer.nonBreakingClock("Weekend \u{00B7} Fri 8:00 PM to Sun 9:00 PM ET")
        #expect(tip == "Weekend \u{00B7} Fri\(nbsp)8:00\(nbsp)PM to\(nbsp)Sun\(nbsp)9:00\(nbsp)PM\(nbsp)ET")
    }

    @Test("Fourth round 2: Trading hours sortKey orders weekend spans, overnight, pre-market, regular-only, and closed chronologically")
    func tradingHoursColumnSortOrderIsChronologicalAcrossWeekendAndRegularStocks() throws {
        let mon = Self.day(2026, 12, 28)
        let thuHoliday = PortfolioColumnValue.hoursAcrossDays(
            start: EasternWallTime(calendarDate: Self.day(2026, 12, 24), minuteOfDay: 1_200),
            end: EasternWallTime(calendarDate: mon, minuteOfDay: 1_200)
        )
        let friWeekend = PortfolioColumnValue.hoursAcrossDays(
            start: EasternWallTime(calendarDate: Self.day(2026, 12, 25), minuteOfDay: 1_200),
            end: EasternWallTime(calendarDate: mon, minuteOfDay: 1_200)
        )
        let sunOvernight8 = PortfolioColumnValue.hours(from: 1_200, to: 1_200)
        let sunOvernight9 = PortfolioColumnValue.hours(from: 1_260, to: 1_200)
        let monPre = PortfolioColumnValue.hours(from: 240, to: 1_200)
        let monOptExt = PortfolioColumnValue.hours(from: 450, to: 975)
        let monReg = PortfolioColumnValue.hours(from: 570, to: 960)
        let closed = PortfolioColumnValue.word(.closed)

        let ordered = [thuHoliday, friWeekend, sunOvernight8, sunOvernight9, monPre, monOptExt, monReg, closed]
        let keys = try ordered.map { try #require($0.sortKey) }
        for i in 0..<(keys.count - 1) {
            #expect(keys[i] < keys[i + 1], "Expected \(ordered[i]) (\(keys[i])) < \(ordered[i + 1]) (\(keys[i + 1]))")
        }

        // Verify PortfolioCalculator.projectPositions places weekend stock before overnight/pre-market/regular stocks, missing last in both directions.
        let syms = ["REG", "PRE", "WKND", "OVN8", "MISS"]
        let bySymbol: [String: PortfolioColumnValue] = [
            "WKND": friWeekend, "OVN8": sunOvernight8, "PRE": monPre, "REG": monReg, "MISS": .missing
        ]
        let positions = try syms.map { s in
            try Position(accountId: OtherMarketBroker.accountId, contract: try Contract.stock(s), quantity: 10, averagePrice: 100)
        }
        let rows = PortfolioCalculator.positionRows(positions: positions, quotesBySymbol: [:])
        let asc = PortfolioCalculator.projectPositions(
            rows: rows,
            sort: PortfolioSortDescriptor(column: .tradingHours, direction: .ascending)
        ) { row, _ in bySymbol[row.underlyingSymbol] ?? .missing }.groups.map(\.underlyingSymbol)
        let desc = PortfolioCalculator.projectPositions(
            rows: rows,
            sort: PortfolioSortDescriptor(column: .tradingHours, direction: .descending)
        ) { row, _ in bySymbol[row.underlyingSymbol] ?? .missing }.groups.map(\.underlyingSymbol)
        #expect(asc == ["WKND", "OVN8", "PRE", "REG", "MISS"])
        #expect(desc == ["REG", "PRE", "OVN8", "WKND", "MISS"])
    }

    // MARK: - Fifth round: zero-regex single-pass Localizer.nonBreakingClock equivalence across both catalogs

    /// Previous regex implementation kept only inside this equivalence test (`A198` round 5).
    private static func legacyRegexNonBreakingClock(_ text: String) -> String {
        guard text.contains("AM") || text.contains("PM") || text.contains("ET") else { return text }
        var out = text
            .replacingOccurrences(of: " AM", with: "\u{00A0}AM")
            .replacingOccurrences(of: " PM", with: "\u{00A0}PM")
            .replacingOccurrences(of: " ET", with: "\u{00A0}ET")
        out = out.replacing(
            #/(Sun|Mon|Tue|Wed|Thu|Fri|Sat) (\d{1,2}:\d{2})/#,
            with: { "\($0.1)\u{00A0}\($0.2)" }
        )
        out = out.replacing(
            #/\u{5468}\u{2060}?([\u{65E5}\u{4E00}\u{4E8C}\u{4E09}\u{56DB}\u{4E94}\u{516D}]) (\d{1,2}:\d{2})/#,
            with: { "\u{5468}\u{2060}\($0.1)\u{00A0}\($0.2)" }
        )
        out = out.replacing(
            #/\u{7F8E}\u{2060}?\u{4E1C} (\u{5468}\u{2060}|\d{1,2}:\d{2})/#,
            with: { "\u{7F8E}\u{2060}\u{4E1C}\u{00A0}\($0.1)" }
        )
        out = out.replacing(
            #/(^| )(to|\u{81F3}|\u{2013}) ((?:(?:Sun|Mon|Tue|Wed|Thu|Fri|Sat|\u{5468}\u{2060}[\u{65E5}\u{4E00}\u{4E8C}\u{4E09}\u{56DB}\u{4E94}\u{516D}])\u{00A0})?\d{1,2}:\d{2})/#,
            with: { "\($0.1)\($0.2)\u{00A0}\($0.3)" }
        )
        return out
    }

    private static func fillPlaceholders(_ template: String, with samples: [String]) -> String {
        var result = template
        var idx = 0
        func nextSample() -> String {
            defer { idx += 1 }
            return samples[idx % samples.count]
        }
        // Replace positional %1$@..%5$@, plain %@, and {t}/{when}/{until}/{day} placeholders with clock/span samples.
        for pos in 1...5 {
            let token = "%\(pos)$@"
            while let r = result.range(of: token) {
                result.replaceSubrange(r, with: nextSample())
            }
        }
        while let r = result.range(of: "%@") {
            result.replaceSubrange(r, with: nextSample())
        }
        for named in ["{t}", "{when}", "{until}"] {
            while let r = result.range(of: named) {
                result.replaceSubrange(r, with: nextSample())
            }
        }
        return result
    }

    @Test("Fifth round: single-pass Localizer.nonBreakingClock matches legacy regex version letter for letter on all Localizable.strings texts with times (EN & ZH) and all round-4 cases, and skips non-time strings")
    func singlePassNonBreakingClockMatchesLegacyAcrossBothCatalogs() {
        // 1. All round-4 cases + extra edge cases (seconds, en-dash, already-normalized idempotence, partial normalization).
        let round4Cases: [String] = [
            "4:00 PM ET",
            "until 4:00 PM ET",
            "Fri 8:00 PM to Sun 9:00 PM ET",
            "Fri 8:00 PM to Mon 9:00 PM ET",
            "Thu 8:00 PM to Sun 9:00 PM ET",
            "9:30 AM to 4:00 PM ET",
            "4:00 AM\u{2013}8:00 PM ET",
            "Fri 8:00 PM \u{2013} Mon 8:00 PM",
            "Weekend \u{00B7} Fri 8:00 PM to Sun 9:00 PM ET",
            "Weekend session, Fri 8:00 PM to Sun 9:00 PM ET",
            "Sat 11:15:30 AM ET",
            "Outside regular hours too: Sunday 9:00 PM to Friday 8:00 PM ET, with a pause from 8:00 to 9:00 PM.",
            "IBKR must pass it on before the exchange\u{2019}s closing-auction cut-off: Nasdaq 3:55 PM ET; NYSE 3:50 PM ET, which IBKR passes on at 3:45 PM ET.",
            "\u{7F8E}\u{4E1C} \u{5468}\u{4E94} 8:00 PM \u{81F3} \u{5468}\u{65E5} 9:00 PM",
            "\u{7F8E}\u{4E1C} \u{5468}\u{4E94} 8:00 PM \u{81F3} \u{5468}\u{4E00} 9:00 PM",
            "\u{7F8E}\u{4E1C} 9:30 AM \u{81F3} 4:00 PM",
            "\u{7F8E}\u{4E1C} 4:00 AM\u{2013}8:00 PM",
            "\u{5468}\u{4E94} 8:00 PM \u{2013} \u{5468}\u{4E00} 8:00 PM",
            "\u{5468}\u{672B}\u{FF0C}\u{7F8E}\u{4E1C} \u{5468}\u{4E94} 8:00 PM \u{81F3} \u{5468}\u{65E5} 9:00 PM",
            "\u{4E5F}\u{5305}\u{62EC}\u{5E38}\u{89C4}\u{65F6}\u{6BB5}\u{4EE5}\u{5916}\u{FF1A}\u{7F8E}\u{4E1C}\u{5468}\u{65E5} 9:00 PM \u{81F3}\u{5468}\u{4E94} 8:00 PM\u{FF0C}\u{6BCF}\u{665A} 8:00 \u{81F3} 9:00 PM \u{6682}\u{505C}\u{3002}",
            "to 4:00 PM ET",
            "\u{81F3} \u{5468}\u{65E5} 9:00 PM",
            "from 9:00 PM the evening before to 8:00 PM ET",
        ]
        for sample in round4Cases {
            let fast = Localizer.nonBreakingClock(sample)
            let legacy = Self.legacyRegexNonBreakingClock(sample)
            #expect(fast == legacy, "Mismatch on round4 sample '\(sample)':\nfast  ='\(fast)'\nlegacy='\(legacy)'")
            #expect(Localizer.nonBreakingClock(fast) == fast, "Not idempotent on '\(sample)'")
        }

        // 2. Non-time strings (including ETF / plain words / colons without d:dd) must be returned untouched.
        let nonTimeCases = [
            "",
            "NVDA",
            "Buy 100 NVDA @ 184.35",
            "An index cannot be traded. Trade its ETF.",
            "Time ET",
            "IBKR: order rejected with code 201",
            "Ratio 123:456 and 1:234",
            "\u{4ECA}\u{65E5}\u{FF0C}\u{81EA}\u{524D}\u{4E00}\u{665A} 8:00 \u{8D77}\u{7684}\u{5B8C}\u{6574}\u{4EA4}\u{6613}\u{65E5}\u{FF0C}5 \u{5206}\u{949F} K \u{7EBF}",
        ]
        for sample in nonTimeCases {
            #expect(Localizer.nonBreakingClock(sample) == sample, "Non-time string mutated: '\(sample)'")
        }

        // 3. Every string in both Localizable.strings catalogs (EN & ZH) with weekend and regular times put in.
        let langSamples: [(SupportedLanguage, [[String]])] = [
            (.english, [
                ["Fri 8:00 PM", "Sun 9:00 PM", "9:30 AM", "4:00 PM"],
                ["9:30 AM", "4:00 PM", "8:00 PM", "11:15:30 AM"],
            ]),
            (.simplifiedChinese, [
                ["\u{5468}\u{4E94} 8:00 PM", "\u{5468}\u{65E5} 9:00 PM", "9:30 AM", "4:00 PM"],
                ["9:30 AM", "4:00 PM", "8:00 PM", "11:15:30 AM"],
            ]),
        ]

        var checkedTimeTexts = 0
        for (lang, sampleSets) in langSamples {
            let loc = Localizer(language: lang)
            let keys = Localizer.allKeys(for: lang).sorted()
            #expect(keys.count > 1_000)
            for key in keys {
                let raw = loc.string(key)
                let hasPlaceholder = raw.contains("%@") || raw.contains("$@") || raw.contains("{t}") || raw.contains("{when}") || raw.contains("{until}")
                let rawHasTime = raw.contains(#/\d:\d\d/#)
                if !rawHasTime {
                    // Without a d:dd time, single-pass scanner does nothing.
                    #expect(Localizer.nonBreakingClock(raw) == raw, "[\(lang)] raw non-time '\(key)' mutated")
                } else if !hasPlaceholder {
                    let fast = Localizer.nonBreakingClock(raw)
                    let legacy = Self.legacyRegexNonBreakingClock(raw)
                    #expect(fast == legacy, "[\(lang)] raw time '\(key)':\nfast  ='\(fast)'\nlegacy='\(legacy)'")
                    #expect(Localizer.nonBreakingClock(fast) == fast, "[\(lang)] raw '\(key)' not idempotent")
                    checkedTimeTexts += 1
                }

                // Skip substituting times into templates that don't take a time AND contain unrelated " ETF"
                // (legacy naive `.replacingOccurrences(of: " ET", ...)` falsely matched " ETF").
                guard hasPlaceholder else {
                    continue
                }
                guard !raw.contains(" ETF") else { continue }
                for samples in sampleSets {
                    let filled = Self.fillPlaceholders(raw, with: samples)
                    guard filled.contains(#/\d:\d\d/#) else { continue }
                    let fast = Localizer.nonBreakingClock(filled)
                    let legacy = Self.legacyRegexNonBreakingClock(filled)
                    #expect(fast == legacy, "[\(lang)] filled '\(key)' ('\(filled)'):\nfast  ='\(fast)'\nlegacy='\(legacy)'")
                    #expect(Localizer.nonBreakingClock(fast) == fast, "[\(lang)] filled '\(key)' not idempotent")
                    checkedTimeTexts += 1
                }
            }
        }
        #expect(checkedTimeTexts > 1_000, "Expected > 1000 catalog texts with times checked, got \(checkedTimeTexts)")
    }
}
