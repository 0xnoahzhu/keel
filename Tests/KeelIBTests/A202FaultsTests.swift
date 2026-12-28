import Foundation
import Testing
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// A202 fault reproduction and verification tests covering Faults 1–7 from `brief.md`.
@Suite("A202: Index extended hours, UTC ends, >365 D years, refusal loop, disk cache, MockGateway", .serialized, .timeLimit(.minutes(3)))
struct A202FaultsTests {
    private static let apple = try! Contract.stock("AAPL")
    private static let spy = try! Contract.etf("SPY")
    private static let spx = try! Contract.index("SPX", conId: 416_904, name: "S&P 500 Index", exchange: "CBOE", proxyETFSymbol: "SPY")
    private static let vix = try! Contract.index("VIX", conId: 13_455_763, name: "CBOE Volatility Index", exchange: "CBOE")

    private static let wireApple = IBWireContract(conId: 265_598, symbol: "AAPL")
    private static let wireSPX = IBWireContract(conId: 416_904, symbol: "SPX", secType: "IND", exchange: "CBOE")
    private static let wireVIX = IBWireContract(conId: 13_455_763, symbol: "VIX", secType: "IND", exchange: "CBOE")

    /// True iff `raw` is IBKR's UTC history timestamp form `yyyyMMdd-HH:mm:ss` (17 chars, no timezone name).
    private static func isUTCHistoryStamp(_ raw: String) -> Bool {
        guard raw.count == 17 else { return false }
        let chars = Array(raw)
        return chars[8] == "-" && chars[11] == ":" && chars[14] == ":"
            && chars[0..<8].allSatisfy(\.isNumber)
            && chars[9..<11].allSatisfy(\.isNumber)
            && chars[12..<14].allSatisfy(\.isNumber)
            && chars[15..<17].allSatisfy(\.isNumber)
    }

    // MARK: - Fault 7: MockGateway refuses wrong zone (10314), >365 D (321), and serves VIX extended hours

    @Test("Fault 7: MockGateway refuses US/Eastern on CBOE indices with 10314, refuses >365 D with 321, accepts UTC and serves VIX extended bars")
    func mockGatewayRefusesWrongZoneAndOver365DaysAndServesIndexExtendedHours() async throws {
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 720) // Tue Dec 22 12:00 PM ET
        let rig = await MockGatewayRig(scenario)
        try await rig.client.connect()
        _ = try await rig.heard()
        defer { Task { await rig.end() } }

        func askBars(
            _ contract: IBWireContract, end: String, duration: String = "2 D", size: String = "1 hour",
            useRTH: Bool = false, show: String = "TRADES", reqId: Int32
        ) async throws -> (bars: [IBHistoricalDataBar], errors: [Int32]) {
            let heard = try await rig.heard {
                try await rig.client.send(.reqHistoricalData(IBHistoricalDataRequest(
                    reqId: reqId, contract: contract, endDateTime: end, barSizeSetting: size,
                    duration: duration, useRTH: useRTH, whatToShow: show, formatDate: 1
                )))
            }
            let bars = heard.compactMap { event -> [IBHistoricalDataBar]? in
                if case .historicalData(let data) = event { data.bars } else { nil }
            }.first ?? []
            return (bars, heard.errors.map(\.errorCode))
        }

        // 1. US/Eastern on CBOE indices (US/Central) must fail with 10314.
        let spxWrong = try await askBars(Self.wireSPX, end: "20261222 10:00:00 US/Eastern", reqId: 10)
        #expect(spxWrong.bars.isEmpty)
        #expect(spxWrong.errors.contains(10_314))

        let vixWrong = try await askBars(Self.wireVIX, end: "20261222 10:00:00 US/Eastern", reqId: 11)
        #expect(vixWrong.bars.isEmpty)
        #expect(vixWrong.errors.contains(10_314))

        // 2. UTC yyyyMMdd-HH:mm:ss is accepted for SPX, VIX, and AAPL.
        let spxUTC = try await askBars(Self.wireSPX, end: "20261222-15:00:00", reqId: 12)
        #expect(!spxUTC.bars.isEmpty)
        #expect(!spxUTC.errors.contains(10_314))

        let vixUTC = try await askBars(Self.wireVIX, end: "20261222-15:00:00", reqId: 13)
        #expect(!vixUTC.bars.isEmpty)
        #expect(!vixUTC.errors.contains(10_314))

        let aaplUTC = try await askBars(Self.wireApple, end: "20261222-15:00:00", reqId: 14)
        #expect(!aaplUTC.bars.isEmpty)
        #expect(!aaplUTC.errors.contains(10_314))

        // 3. Duration > 365 D is refused with 321 (both bars and SCHEDULE); 365 D and 2 Y succeed.
        let overBars = try await askBars(Self.wireApple, end: "", duration: "366 D", size: "1 day", useRTH: true, reqId: 15)
        #expect(overBars.bars.isEmpty)
        #expect(overBars.errors.contains(321))

        let overSched = try await rig.heard {
            try await rig.client.send(.reqHistoricalData(IBHistoricalDataRequest(
                reqId: 16, contract: Self.wireApple, endDateTime: "", barSizeSetting: "1 day",
                duration: "366 D", useRTH: true, whatToShow: "SCHEDULE", formatDate: 1
            )))
        }
        #expect(overSched.errors.map(\.errorCode).contains(321))

        let exact365 = try await askBars(Self.wireApple, end: "", duration: "365 D", size: "1 day", useRTH: true, reqId: 17)
        #expect(!exact365.bars.isEmpty)
        #expect(!exact365.errors.contains(321))

        let twoYears = try await askBars(Self.wireApple, end: "", duration: "2 Y", size: "1 day", useRTH: true, reqId: 18)
        #expect(!twoYears.bars.isEmpty)
        #expect(!twoYears.errors.contains(321))

        // 4. VIX with useRTH=false includes pre-market (3:15-9:15 ET) and after-hours (16:00-16:15 ET); SPX has regular hours only.
        let vixAll = try await askBars(Self.wireVIX, end: "", duration: "2 D", size: "1 hour", useRTH: false, reqId: 19)
        let vixMinutes = vixAll.bars.compactMap { IBTimeText.moment($0.date).map { EasternWallTime(date: $0).minuteOfDay } }
        #expect(vixMinutes.contains { $0 < 570 }, "VIX must include pre-market/overnight bars before 9:30 AM ET")
        #expect(vixMinutes.contains { $0 >= 960 }, "VIX must include after-hours bar at 4:00 PM ET")

        let spxAll = try await askBars(Self.wireSPX, end: "", duration: "2 D", size: "1 hour", useRTH: false, reqId: 20)
        let spxMinutes = spxAll.bars.compactMap { IBTimeText.moment($0.date).map { EasternWallTime(date: $0).minuteOfDay } }
        #expect(!spxMinutes.isEmpty)
        #expect(spxMinutes.allSatisfy { $0 >= 570 && $0 < 960 }, "SPX in MockGateway has regular hours only")
    }

    // MARK: - Fault 1: Index extended hours requests, schedule upgrade, and night running candle

    @Test("Fault 1: IBBroker requests useRTH=false for VIX and SPX with extendedHours=true, upgrades VIX schedule, and grows VIX running candle at night")
    func indexExtendedHoursRequestsScheduleAndLiveNightUpdates() async throws {
        // Tuesday Dec 22, 2026 at 5:30 AM ET — inside VIX's extended morning session (3:15 AM - 9:15 AM ET), before 9:30 AM regular open.
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 330)
        let rig = try await BrokerRig.connected(scenario)
        defer { Task { await rig.end() } }

        // 1. VIX with extendedHours=true & keepUpToDate=true sends useRTH=false and returns night/pre-market/after-hours bars.
        let beforeVix = await rig.gateway.requests(named: "HistoricalDataRequest").count
        let vixBars = try await rig.broker.bars(
            contract: Self.vix, interval: .hour1, query: BarQuery(durationTradingDays: 2),
            extendedHours: true, keepUpToDate: true
        )
        let vixReqs = Array((await rig.gateway.requests(named: "HistoricalDataRequest")).dropFirst(beforeVix))
        let vixReq = try #require(vixReqs.first { $0.group("contract")?.text("symbol") == "VIX" })
        #expect(vixReq.flag("useRTH") == false, "Broker must request useRTH=false for an index when extendedHours=true")
        #expect(vixBars.contains { EasternWallTime(date: $0.timestamp).minuteOfDay < 570 }, "VIX must contain bars before 9:30 AM ET")
        #expect(vixBars.contains { EasternWallTime(date: $0.timestamp).minuteOfDay >= 960 }, "VIX must contain after-hours bars on prior day")
        #expect(vixBars.allSatisfy { $0.session != SessionKind.closed.rawValue }, "No returned IBKR bar may be tagged closed")

        // 2. Schedule resolved from IBKR ContractDetails for VIX upgrades to extended hours (not forced regularHoursOnly).
        let vixDetails = try #require(try await rig.client.fetchContractDetails(Self.wireVIX).first?.contractDetails)
        let vixWithHours = try Contract(
            conId: Self.vix.conId, symbol: Self.vix.symbol, name: Self.vix.name, kind: .index,
            currency: Self.vix.currency, exchange: Self.vix.exchange, primaryExchange: Self.vix.primaryExchange,
            minTick: Self.vix.minTick, tradingHours: vixDetails.tradingHours, liquidHours: vixDetails.liquidHours
        )
        let vixSchedule = SessionSchedule.schedule(for: vixWithHours, timeZoneId: vixDetails.timeZoneId)
        #expect(vixSchedule.hasExtendedSessions, "VIX schedule must upgrade to extended hours from IBKR ContractDetails")
        let dec22 = TradeDate(year: 2026, month: 12, day: 22)
        #expect(vixSchedule.session(at: dec22.easternDate(hour: 3, minute: 30)) == .overnight)
        #expect(vixSchedule.session(at: dec22.easternDate(hour: 5, minute: 30)) == .pre)
        #expect(vixSchedule.session(at: dec22.easternDate(hour: 9, minute: 30)) == .regular)
        #expect(vixSchedule.session(at: dec22.easternDate(hour: 16, minute: 5)) == .after)
        #expect(vixSchedule.session(at: dec22.easternDate(hour: 9, minute: 20)) == .closed)

        // 3. Running candle of VIX continues growing at night (5:30 AM ET).
        let updated = try await rig.after({
            await rig.gateway.trade("VIX", price: 19.75)
        }) { event -> Bar? in
            if case .liveBarUpdated(let c, let interval, _, let bar) = event, c.symbol == "VIX", interval == .hour1 { return bar }
            return nil
        }
        #expect(updated.close == 19.75)
        #expect(EasternWallTime(date: updated.timestamp).minuteOfDay == 300) // 5:00 AM hour bar

        // 4. SPX with extendedHours=true ALSO sends useRTH=false (never pre-judged by index name).
        let beforeSpx = await rig.gateway.requests(named: "HistoricalDataRequest").count
        let spxBars = try await rig.broker.bars(
            contract: Self.spx, interval: .hour1, query: BarQuery(durationTradingDays: 2),
            extendedHours: true, keepUpToDate: false
        )
        let spxReqs = Array((await rig.gateway.requests(named: "HistoricalDataRequest")).dropFirst(beforeSpx))
        let spxReq = try #require(spxReqs.first { $0.group("contract")?.text("symbol") == "SPX" })
        #expect(spxReq.flag("useRTH") == false, "Broker must request useRTH=false for SPX when extendedHours=true")
        #expect(!spxBars.isEmpty)
    }

    // MARK: - Fault 3: UTC endDateTime for all history and tick requests

    @Test("Fault 3: Older-bar requests for SPX, VIX, AAPL, SPY and historical ticks send UTC yyyyMMdd-HH:mm:ss with no 10314 or day shift")
    func utcEndDateTimeForAllHistoryAndTicks() async throws {
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 720) // Tue Dec 22 12:00 PM ET
        let rig = try await BrokerRig.connected(scenario)
        defer { Task { await rig.end() } }

        let anchor = TradeDate(year: 2026, month: 12, day: 21).easternDate(hour: 15, minute: 0)
        for contract in [Self.spx, Self.vix, Self.apple, Self.spy] {
            let before = await rig.gateway.requests(named: "HistoricalDataRequest").count
            let older = try await rig.broker.bars(
                contract: contract, interval: .hour1, query: .ending(at: anchor, count: 10),
                extendedHours: true, keepUpToDate: false
            )
            #expect(!older.isEmpty, "Older bars for \(contract.symbol) must succeed without 10314")
            let sent = Array((await rig.gateway.requests(named: "HistoricalDataRequest")).dropFirst(before))
            let nonEmptyEnds = sent.map { $0.text("endDateTime") }.filter { !$0.isEmpty }
            #expect(!nonEmptyEnds.isEmpty, "Expected explicit endDateTime for \(contract.symbol)")
            for endRaw in nonEmptyEnds {
                #expect(Self.isUTCHistoryStamp(endRaw), "Expected UTC yyyyMMdd-HH:mm:ss for \(contract.symbol), got '\(endRaw)'")
                #expect(IBTimeText.moment(endRaw) == anchor, "UTC endDateTime must parse back to exact anchor instant for \(contract.symbol)")
            }
        }

        // Historical ticks (`quoteAtFill`) must also send UTC yyyyMMdd-HH:mm:ss.
        let beforeTicks = await rig.gateway.requests(named: "HistoricalTicksRequest").count
        _ = await rig.broker.quoteAtFill(contract: Self.apple, at: anchor)
        let tickReqs = Array((await rig.gateway.requests(named: "HistoricalTicksRequest")).dropFirst(beforeTicks))
        let tickEnd = try #require(tickReqs.first?.text("endDateTime"))
        #expect(Self.isUTCHistoryStamp(tickEnd), "HistoricalTicksRequest.endDateTime must be UTC yyyyMMdd-HH:mm:ss, got '\(tickEnd)'")
        #expect(IBTimeText.moment(tickEnd) == anchor.addingTimeInterval(1))
    }

    // MARK: - Fault 4: Requests over 365 D go out in years rounded up and trim excess

    @Test("Fault 4: Requests over 365 D use rounded-up years (Y) and trim excess days across bars, schedule, and EARLY plan")
    func durationOver365DaysBecomesYearsAndTrimsExcess() async throws {
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 720)
        let rig = try await BrokerRig.connected(scenario)
        defer { Task { await rig.end() } }

        // 1. Intraday bars with durationTradingDays = 400 (e.g. 4h/8h or deep daily) must NOT send >365 D.
        let beforeBars = await rig.gateway.requests(named: "HistoricalDataRequest").count
        let daily400 = try await rig.broker.bars(
            contract: Self.apple, interval: .day1, query: BarQuery(durationTradingDays: 400),
            extendedHours: false, keepUpToDate: false
        )
        let barReqs = Array((await rig.gateway.requests(named: "HistoricalDataRequest")).dropFirst(beforeBars))
        let tradeBarReqs = barReqs.filter { $0.text("whatToShow") == "TRADES" }
        let barDur = try #require(tradeBarReqs.first?.text("duration"))
        #expect(barDur.hasSuffix(" Y"), "400 trading days must be sent in Y, got '\(barDur)'")
        #expect(daily400.count == 400, "Excess days from rounded-up Y must be trimmed to 400, got \(daily400.count)")

        // Intraday plan with durationTradingDays > 365 must also convert to Y (not 400 D).
        let intradayPlan = IBBroker.plan(
            BarQuery(durationTradingDays: 400), interval: .hour8, extendedHours: false,
            schedule: .usEquities, now: scenario.moment
        )
        #expect(intradayPlan.duration.hasSuffix(" Y"), "Intraday >365 D plan must use Y, got '\(intradayPlan.duration)'")

        // Intraday maxCount that would exceed 365 D must also convert to Y.
        let countPlan = IBBroker.plan(
            BarQuery(maxCount: 600), interval: .hour8, extendedHours: false,
            schedule: .usEquities, now: scenario.moment
        )
        #expect(countPlan.duration.hasSuffix(" Y"), "Intraday maxCount exceeding 365 D must use Y, got '\(countPlan.duration)'")

        // 2. tradingSchedule(lastDays: 400) must send Y and trim to 400 days (not fail with 321).
        let beforeSched = await rig.gateway.requests(named: "HistoricalDataRequest").count
        let sched400 = try await rig.broker.tradingSchedule(for: Self.apple, lastDays: 400)
        let schedReqs = Array((await rig.gateway.requests(named: "HistoricalDataRequest")).dropFirst(beforeSched))
        #expect(!schedReqs.isEmpty)
        for req in schedReqs {
            #expect(req.text("duration").hasSuffix(" Y"), "tradingSchedule(400) must send Y, got '\(req.text("duration"))'")
        }
        #expect(sched400.count == 400)

        // 3. earlyVenuePlan with "2 Y" must never emit "> 365 D".
        let earlyFromYears = IBBroker.earlyVenuePlan(
            IBBroker.HistoryPlan(end: nil, duration: "2 Y", tradeDate: nil, count: nil),
            schedule: .usEquities, now: scenario.moment
        )
        #expect(earlyFromYears.duration.hasSuffix(" Y"), "earlyVenuePlan for 2 Y must stay in Y, got '\(earlyFromYears.duration)'")

        // 4. gapDuration over > 365 calendar days must send Y.
        let longAgo = TradeDate(year: 2025, month: 6, day: 1).easternDate(hour: 10, minute: 0)
        let gap = IBBroker.gapDuration(since: longAgo, interval: .day1, schedule: .usEquities, now: scenario.moment)
        #expect(gap.hasSuffix(" Y"), "gapDuration > 365 days must use Y, got '\(gap)'")
    }

    // MARK: - Fault 5: Refusals 321/10314 do not loop on scroll; 162 ends older-bar search cleanly

    @Test("Fault 5: MarketHub does not repeat 321 or 10314 older-bar refusals on scroll, resets on key change, and stops cleanly on 162")
    @MainActor
    func olderBarRefusalDoesNotLoopAnd162EndsSearch() async throws {
        let now = TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 11, minute: 0)
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-refusal")
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = try DiskStore(rootDirectory: folder)
        let hub = MarketHub(broker: broker, clock: clock, diskStore: disk)
        try await broker.connect()
        await hub.start()
        defer {
            Task { @MainActor in
                await hub.stop()
                await broker.disconnect()
            }
        }

        // Seed 20 initial 1h bars for ZZTA (known to OtherMarketBroker), then make older requests fail with 10314.
        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        let initialBars = (0..<20).map { i in
            Bar(
                timestamp: TradeDate(year: 2026, month: 12, day: 21).easternDate(hour: 10, minute: 0).addingTimeInterval(Double(i) * 1_800),
                open: 220, high: 221, low: 219, close: 220.5, volume: 1_000, interval: .minute30, session: "regular"
            )
        }
        await broker.setHistory(initialBars, for: "ZZTA", interval: .minute30)
        let key = MarketBarSeriesKey(contract: zzta, interval: .minute30, extendedHours: true, isLive: true)
        hub.setNeeds([.bars(key, count: 20)], for: .tradeChart)
        await hub.settled()
        #expect(hub.bars(key).value?.count == 20)
        _ = await broker.takeBarQuestions()

        // Now refuse older requests with 10314 (wrong timezone) and scroll left 3 times.
        await broker.failBars(for: "ZZTA", interval: .minute30, with: .gatewayError(code: 10_314, message: "End Date/Time invalid"))
        hub.loadOlder(key, count: 40)
        await hub.settled()
        let afterFirstScroll = await broker.takeBarQuestions()
        #expect(afterFirstScroll.count == 1)

        // Second and third scroll-left calls must NOT fire duplicate refused requests!
        hub.loadOlder(key, count: 40)
        await hub.settled()
        hub.loadOlder(key, count: 40)
        await hub.settled()
        let afterRepeatScrolls = await broker.takeBarQuestions()
        #expect(afterRepeatScrolls.isEmpty, "Repeated scroll after 10314 refusal must not send another request, sent \(afterRepeatScrolls.count)")
        #expect(!hub.mayHaveOlderBars(key), "mayHaveOlderBars must become false after a permanent older-bar refusal")
        #expect(hub.olderBarRefusal(for: key) != nil, "Permanent older-bar refusal must be exposed for the chart note")

        // Leaving and coming back resets the refusal for a new view.
        hub.setNeeds([], for: .tradeChart)
        await broker.failBars(for: "ZZTA", interval: .minute30, with: nil)
        hub.setNeeds([.bars(key, count: 20)], for: .tradeChart)
        await hub.settled()
        #expect(hub.olderBarRefusal(for: key) == nil, "Returning to the series must clear the prior older-bar refusal")

        // Same check with 321 (invalid duration) on 4h.
        let bars20m = (0..<10).map { i in
            Bar(
                timestamp: TradeDate(year: 2026, month: 12, day: 18).easternDate(hour: 10, minute: 0).addingTimeInterval(Double(i) * 1_200),
                open: 220, high: 221, low: 219, close: 220.5, volume: 1_000, interval: .minute20, session: "regular"
            )
        }
        await broker.setHistory(bars20m, for: "ZZTA", interval: .minute20)
        let key20m = MarketBarSeriesKey(contract: zzta, interval: .minute20, extendedHours: true, isLive: true)
        hub.setNeeds([.bars(key20m, count: 10)], for: .tradeChart)
        await hub.settled()
        _ = await broker.takeBarQuestions()

        await broker.failBars(for: "ZZTA", interval: .minute20, with: .gatewayError(code: 321, message: "Historical data query duration is invalid."))
        hub.loadOlder(key20m, count: 40)
        await hub.settled()
        _ = await broker.takeBarQuestions()
        hub.loadOlder(key20m, count: 40)
        await hub.settled()
        #expect(await broker.takeBarQuestions().isEmpty, "Repeated scroll after 321 refusal must not send another request")
        #expect(!hub.mayHaveOlderBars(key20m))
        #expect(hub.olderBarRefusal(for: key20m) != nil)

        // 162 "no data" before first trading day ends older-bar search cleanly WITHOUT showing an error refusal note.
        let bars15m = (0..<10).map { i in
            Bar(
                timestamp: TradeDate(year: 2026, month: 12, day: 21).easternDate(hour: 10, minute: 0).addingTimeInterval(Double(i) * 900),
                open: 220, high: 221, low: 219, close: 220.5, volume: 1_000, interval: .minute15, session: "regular"
            )
        }
        await broker.setHistory(bars15m, for: "ZZTA", interval: .minute15)
        let key15m = MarketBarSeriesKey(contract: zzta, interval: .minute15, extendedHours: true, isLive: true)
        hub.setNeeds([.bars(key15m, count: 10)], for: .tradeChart)
        await hub.settled()
        _ = await broker.takeBarQuestions()

        await broker.failBars(for: "ZZTA", interval: .minute15, with: .gatewayError(code: 162, message: "Historical Market Data Service error message:HMDS query returned no data"))
        hub.loadOlder(key15m, count: 40)
        await hub.settled()
        #expect(hub.hasOldestBar(key15m), "162 no data must mark earliest history reached")
        #expect(hub.olderBarRefusal(for: key15m) == nil, "162 no data must not record a refusal error note")
        #expect(!hub.mayHaveOlderBars(key15m))
    }

    // MARK: - Fault 2: Proven regular-hours-only index rules

    @Test("Fault 2: Index is proven regular-hours-only only after a whole normal-day answer, never on errors/empty/half-day, and resets next trade date")
    @MainActor
    func provenRegularHoursOnlyIndexLifecycle() async throws {
        // Start on Thu Dec 24, 2026 (half day) at 11:30 AM ET.
        let dec24 = TradeDate(year: 2026, month: 12, day: 24)
        let dec23 = TradeDate(year: 2026, month: 12, day: 23)
        let clock = TestClock(now: dec24.easternDate(hour: 11, minute: 30))
        let broker = OtherMarketBroker(clock: clock)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-regonly")
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = try DiskStore(rootDirectory: folder)
        let hub = MarketHub(broker: broker, clock: clock, diskStore: disk)
        try await broker.connect()
        await hub.start()
        defer {
            Task { @MainActor in
                await hub.stop()
                await broker.disconnect()
            }
        }

        let spxKey = MarketBarSeriesKey(contract: Self.spx, interval: .minute30, extendedHours: true, isLive: true)
        // Before any answer: NOT proven regular-hours-only.
        #expect(!hub.isProvenRegularHoursOnly(Self.spx))

        // 1. Pacing violation (162) or farm-away (2105) must NOT prove regular-hours-only.
        await broker.failBars(for: "SPX", interval: .minute30, with: .gatewayError(code: 162, message: "Historical data request pacing violation"))
        hub.setNeeds([.bars(spxKey, count: 20)], for: .tradeChart)
        await hub.settled()
        #expect(!hub.isProvenRegularHoursOnly(Self.spx))

        // Test 2105 farm-away on a separate key (4h) so historySilence is tested cleanly before clearing on reconnect.
        let spx20mKey = MarketBarSeriesKey(contract: Self.spx, interval: .minute20, extendedHours: true, isLive: true)
        await broker.failBars(for: "SPX", interval: .minute20, with: .gatewayError(code: 2_105, message: "HMDS data farm connection is broken:ushmds"))
        hub.setNeeds([.bars(spx20mKey, count: 20)], for: .tradeChart)
        await hub.settled()
        #expect(!hub.isProvenRegularHoursOnly(Self.spx))

        // Recover connection (clears historySilence cleanly) before testing empty, half-day-only, and full normal-day answers.
        await broker.failBars(for: "SPX", interval: .minute30, with: nil)
        await broker.failBars(for: "SPX", interval: .minute20, with: nil)
        hub.setNeeds([], for: .tradeChart)
        await broker.disconnect()
        try await broker.connect()
        await hub.settled()

        // 2. Empty answer must NOT prove regular-hours-only.
        await broker.setBars([], for: "SPX", interval: .minute30)
        hub.setNeeds([.bars(spxKey, count: 20)], for: .tradeChart)
        await hub.settled()
        #expect(!hub.isProvenRegularHoursOnly(Self.spx))

        // 3. Half-day-only answer (Dec 24 alone) must NOT prove regular-hours-only.
        let halfDayBars = [
            Bar(timestamp: dec24.easternDate(hour: 9, minute: 30), open: 6150, high: 6155, low: 6148, close: 6152, volume: 0, interval: .minute30, session: "regular"),
            Bar(timestamp: dec24.easternDate(hour: 10, minute: 0), open: 6152, high: 6160, low: 6150, close: 6158, volume: 0, interval: .minute30, session: "regular"),
            Bar(timestamp: dec24.easternDate(hour: 11, minute: 0), open: 6158, high: 6162, low: 6155, close: 6160, volume: 0, interval: .minute30, session: "regular")
        ]
        await broker.setBars(halfDayBars, for: "SPX", interval: .minute30)
        hub.setNeeds([], for: .tradeChart)
        await broker.disconnect()
        try await broker.connect()
        // The hub hears of the outage before it asks: else an answer can come first and be forgotten with the outage (`A205`).
        await hub.settled()
        hub.setNeeds([.bars(spxKey, count: 20)], for: .tradeChart)
        await hub.settled()
        #expect(!hub.isProvenRegularHoursOnly(Self.spx), "A half-day-only answer must not prove an index regular-hours-only")

        // 4. Whole answer covering normal trading day Dec 23 + Dec 24 with zero extended bars proves SPX regular-hours-only.
        let normalDayBars = (0..<13).map { index in
            let ts = dec23.easternDate(minuteOfDay: 570 + index * 30)
            return Bar(timestamp: ts, open: 6140, high: 6145, low: 6138, close: 6142, volume: 0, interval: .minute30, session: "regular")
        } + halfDayBars
        await broker.setBars(normalDayBars, for: "SPX", interval: .minute30)
        hub.setNeeds([], for: .tradeChart)
        await broker.disconnect()
        try await broker.connect()
        // The hub hears of the outage before it asks: else an answer can come first and be forgotten with the outage (`A205`).
        await hub.settled()
        hub.setNeeds([.bars(spxKey, count: 20)], for: .tradeChart)
        await hub.settled()
        // The running chart asked for its gap alone. A chart that begins now asks for everything.
        let fresh = MarketBarSeriesKey(contract: Self.spx, interval: .minute30, extendedHours: true, isLive: false)
        hub.setNeeds([.bars(fresh, count: 60)], for: .chartsGrid)
        await hub.settled()
        #expect(hub.isProvenRegularHoursOnly(Self.spx), "Whole normal-day regular-only answer must prove SPX regular-hours-only")
        // An outage changes nothing about it.
        await broker.disconnect()
        try await broker.connect()
        await hub.settled()
        #expect(hub.isProvenRegularHoursOnly(Self.spx), "The proof of a trade date outlives an outage")

        // 5. Resets automatically on the next trade date (Mon Dec 28).
        clock.setNow(TradeDate(year: 2026, month: 12, day: 28).easternDate(hour: 9, minute: 0))
        #expect(!hub.isProvenRegularHoursOnly(Self.spx), "Regular-hours-only proof must reset on the next trade date")
    }

    // MARK: - Fault 3 edge cases: NY midnight, DST spring/fall, timezone independence

    @Test("Fault 3 edge cases: IBTimeText.utc has no day shift around NY midnight or across 2026/2027 DST changes")
    func utcFormattingMidnightAndDST() {
        let samples: [(Date, String)] = [
            // Near NY midnight (EST = UTC-5 -> next calendar day in UTC)
            (TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 23, minute: 30), "20261223-04:30:00"),
            // Spring DST 2026 (Mar 8: 01:30 EST = 06:30 UTC, 03:30 EDT = 07:30 UTC)
            (TradeDate(year: 2026, month: 3, day: 8).easternDate(hour: 1, minute: 30), "20260308-06:30:00"),
            (TradeDate(year: 2026, month: 3, day: 8).easternDate(hour: 3, minute: 30), "20260308-07:30:00"),
            // Fall DST 2026 (Nov 1: 09:30 EST = 14:30 UTC; Oct 31 09:30 EDT = 13:30 UTC)
            (TradeDate(year: 2026, month: 10, day: 31).easternDate(hour: 9, minute: 30), "20261031-13:30:00"),
            (TradeDate(year: 2026, month: 11, day: 1).easternDate(hour: 9, minute: 30), "20261101-14:30:00"),
            // Spring DST 2027 (Mar 14: 01:30 EST = 06:30 UTC, 03:30 EDT = 07:30 UTC)
            (TradeDate(year: 2027, month: 3, day: 14).easternDate(hour: 1, minute: 30), "20270314-06:30:00"),
            (TradeDate(year: 2027, month: 3, day: 14).easternDate(hour: 3, minute: 30), "20270314-07:30:00"),
            // Half-day Black Friday 2026 (Nov 27 09:30 EST = 14:30 UTC)
            (TradeDate(year: 2026, month: 11, day: 27).easternDate(hour: 9, minute: 30), "20261127-14:30:00")
        ]
        for (instant, expected) in samples {
            let formatted = IBTimeText.utc(instant)
            #expect(formatted == expected, "Expected \(expected), got \(formatted)")
            #expect(IBTimeText.moment(formatted) == instant, "UTC round-trip must preserve exact instant for \(expected)")
        }
    }

    // MARK: - Fault 6: Saved pre-A202 regular-only disk cache for an index does not hide the night hole

    @Test("Saved pre-A202 regular-only disk rows for VIX under extended=true do not hide night bars and are not deleted")
    @MainActor
    func savedDiskRegularOnlyBarsForIndexDoNotHideNightHole() async throws {
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 11, minute: 0)
        let rig = try await BrokerRig.connected(scenario)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-disk")
        defer {
            Task { await rig.end() }
            try? FileManager.default.removeItem(at: folder)
        }
        let disk = try DiskStore(rootDirectory: folder)
        let candles = CandleStore(diskStore: disk, source: .ibkr, clock: rig.clock)

        // Pre-populate disk with regular-only VIX 30m bars for Mon Dec 21 under `extended: true` (as pre-A202 Keel wrote).
        let dec21 = TradeDate(year: 2026, month: 12, day: 21)
        let oldRegularBars: [Bar] = (0..<13).map { index in
            let ts = dec21.easternDate(minuteOfDay: 570 + index * 30)
            return Bar(timestamp: ts, open: 15.5, high: 15.8, low: 15.4, close: 15.6, volume: 0, interval: .minute30, session: "regular")
        }
        let seriesId = CandleSeriesID(contract: Self.vix, interval: .minute30, extendedHours: true)
        try await candles.keep([
            CandleDay(
                tradeDate: dec21, follows: TradeDate(year: 2026, month: 12, day: 18),
                bars: oldRegularBars
            )
        ], of: seriesId)
        let dbURL = disk.candleDatabaseURL
        #expect(FileManager.default.fileExists(atPath: dbURL.path))

        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: disk, configuration: .ofTheApp, candles: candles)
        await hub.start()
        defer {
            Task { @MainActor in
                await hub.stop()
                await candles.close()
            }
        }

        let key = MarketBarSeriesKey(contract: Self.vix, interval: .minute30, extendedHours: true, isLive: true)
        hub.setNeeds([.bars(key, count: 80)], for: .tradeChart)
        try await rig.until("VIX extended bars loaded from broker over old regular-only disk cache") {
            let loaded = hub.bars(key).value ?? []
            let dec21Bars = loaded.filter { TradeDate(easternCalendarDateOf: $0.timestamp) == dec21 }
            return dec21Bars.contains { EasternWallTime(date: $0.timestamp).minuteOfDay < 570 }
        }
        #expect(FileManager.default.fileExists(atPath: dbURL.path), "Existing candle database must not be deleted")
    }
}
