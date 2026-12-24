import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain

/// A day that is over, and an order for the next one (`PLAN.md` `A101`).
@Suite("A101: a day that is over", .timeLimit(.minutes(2)))
@MainActor
struct HoursOfAPastDayStoreTests {
    private typealias Fixture = TradingFixture

    private nonisolated static func at(_ day: Int, _ minute: Int, month: Int = 12) -> Date {
        TradeDate(year: 2026, month: month, day: day).easternDate(minuteOfDay: minute)
    }

    /// Tuesday, December 22, 4:17 PM.
    private nonisolated static let afterTheClose = at(22, 977)
    private nonisolated static let saturday = at(26, 720)
    /// Thursday, December 24, 1:01 PM: a half day before a long weekend.
    private nonisolated static let halfDay = at(24, 781)

    // MARK: - Orders

    @Test("The sentence of an order names the session in which it works, with its day", arguments: [
        (at(22, 600), "regular hours (until 4:00 PM ET)", "extended hours (until 8:00 PM ET)"),
        (afterTheClose, "regular hours (tomorrow 9:30 AM to 4:00 PM ET)", "extended hours (until 8:00 PM ET)"),
        (at(22, 1_220), "regular hours (tomorrow 9:30 AM to 4:00 PM ET)", "extended hours (until 8:00 PM ET tomorrow)"),
        (at(23, 120), "regular hours (until 4:00 PM ET)", "extended hours (until 8:00 PM ET)"),
        (at(23, 1_220), "regular hours (tomorrow 9:30 AM to 1:00 PM ET)", "extended hours (until 5:00 PM ET tomorrow)"),
        (halfDay, "regular hours (Monday 9:30 AM to 4:00 PM ET)", "extended hours (until 5:00 PM ET)"),
        (at(24, 1_030), "regular hours (Monday 9:30 AM to 4:00 PM ET)", "extended hours (until Monday 8:00 PM ET)"),
        (saturday, "regular hours (Monday 9:30 AM to 4:00 PM ET)", "extended hours (until Monday 8:00 PM ET)")
    ])
    func hoursOfAnOrder(now: Date, regular: String, extended: String) {
        #expect(HoursSentences.reviewHoursClause(choice: .regular, workingFrom: now) == regular)
        #expect(HoursSentences.reviewHoursClause(choice: .extended, workingFrom: now) == extended)
        let phrases = TradingPhrases(localizer: .english, now: now)
        #expect(phrases.hoursClause(.regular, tif: .day, schedule: .usEquities, now: now) == regular)
        #expect(phrases.hoursClause(.extended, tif: .day, schedule: .usEquities, now: now) == extended)
        // An order that stays says its hours of every day, and one that ends at once waits for no session.
        #expect(HoursSentences.reviewHoursClause(choice: .regular, tif: .gtc, workingFrom: now) == "regular hours (9:30 AM to 4:00 PM ET)")
    }

    @Test("What ends at once outside its hours names no other day")
    func immediateOrCancel() {
        #expect(HoursSentences.reviewHoursClause(choice: .regular, tif: .ioc, workingFrom: Self.afterTheClose) == "regular hours")
        #expect(HoursSentences.reviewHoursClause(choice: .regular, tif: .ioc, workingFrom: Self.at(22, 600)) == "regular hours (until 4:00 PM ET)")
    }

    @Test("In Chinese the clause has no English word, also when the domain wrote it")
    func chinese() {
        for now in [Self.afterTheClose, Self.at(22, 1_220), Self.halfDay, Self.saturday] {
            let phrases = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: now)
            for hours in [TradingHoursChoice.regular, .extended] {
                let clause = phrases.hoursClause(hours, tif: .day, schedule: .usEquities, now: now)
                let translated = phrases.text(HoursSentences.reviewHoursClause(choice: hours, workingFrom: now))
                for text in [clause, translated] {
                    let words = text.replacingOccurrences(of: "AM", with: "").replacingOccurrences(of: "PM", with: "")
                    #expect(!words.contains { $0.isASCII && $0.isLetter }, "\(text)")
                }
            }
        }
    }

    @Test("Form and review: the sentence, the line under DAY and the bar are those of the day in which the order works")
    func formAndReview() throws {
        for (now, sentence, line, day) in [
            (Self.afterTheClose, "regular hours (tomorrow 9:30 AM to 4:00 PM ET)", "Day: Cancelled at the end of tomorrow\u{2019}s session.", 23),
            (Self.halfDay, "regular hours (Monday 9:30 AM to 4:00 PM ET)", "Day: Cancelled at the end of the session on Monday.", 28),
            (Self.at(22, 600), "regular hours (until 4:00 PM ET)", "Day: Cancelled at the end of today\u{2019}s session.", 22)
        ] {
            let ticket = try Fixture.ticket(environment: Fixture.environment(now: now))
            #expect(ticket.timeInForce.note == line)
            let text = TradingPhrases(localizer: .english, now: now).sentence(for: ticket.draft, quantity: 100, schedule: .usEquities, now: now)
            #expect(text.contains(sentence), "\(text)")
            #expect(ticket.hours.tradeDateText.contains("Dec \(day)"), "\(ticket.hours.tradeDateText)")
            let review = OrderReviewViewModel.order(in: ticket)
            #expect(review.hours?.isWaiting == (day != 22))
        }
    }

    @Test("An order that works is not put off to the next day when its hours are over, one that waits names its day")
    func workingAndFinishedOrders() throws {
        func words(_ status: IBOrderStatus) throws -> String {
            let order = try Order(
                id: "1", orderId: 1, clientId: 1, accountId: "DU0000000", contract: Fixture.nvda(), side: .buy, orderType: "LMT",
                totalQuantity: 100, limitPrice: 184, tif: .day, status: status
            )
            let context = OrderDescriptionContext(now: Self.afterTheClose, schedule: .usEquities)
            let sentence = TradingPhrases(localizer: .english, now: context.now).sentence(for: order, schedule: .usEquities, now: context.now)
            let described = OrderDescriber.describe(order, context: context).sentence
            #expect(described.contains("tomorrow") == sentence.contains("tomorrow"))
            return sentence
        }
        #expect(try words(.submitted).contains("(until 4:00 PM ET)"))
        #expect(try words(.filled).contains("(until 4:00 PM ET)"))
        #expect(try words(.preSubmitted).contains("(tomorrow 9:30 AM to 4:00 PM ET)"))
    }

    @Test("The rows of the hours show the day in which the order would work, each its own")
    func hoursOfEachChoice() throws {
        let ticket = try Fixture.ticket(environment: Fixture.environment(now: Self.halfDay))
        // Extended hours still run until 5:00 PM, regular hours begin again on Monday.
        for (choice, isToday) in [(TradingHoursChoice.regular, false), (.extended, true)] {
            let row = try #require(ticket.hours.rows.first { $0.id == choice })
            #expect((row.bar.nowPosition != nil) == isToday, "\(choice)")
        }
    }

    @Test("The preview of an order that waits shows the day in which it works, one that works shows today")
    func previewOfAWaitingOrder() async throws {
        let clock = TestClock()
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        // Friday, December 4, 4:17 PM. The stop for NVDA waits for Monday; the limit for AMD works in extended hours.
        clock.advance(by: .seconds(TradeDate(year: 2026, month: 12, day: 4).easternDate(minuteOfDay: 977).timeIntervalSince(clock.now)))
        store.selectPortfolioTab(.orders)
        store.openPeek()
        for (id, isToday) in [("o1", false), ("o2", true)] {
            store.setSelection(.order(id: id))
            let panel = await store.settledPeekPanel()
            let bar = try #require(panel.detailGroups.first { $0.id == "g-hours" }?.coverageBar)
            #expect((bar.nowPercent != nil) == isToday, "\(id)")
        }
        await store.shutdown()
    }

    @Test("The note of a day order names the day in which it works, in both languages")
    func noteOfTheTimeInForce() {
        let chinese = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: Self.afterTheClose)
        for (now, note) in [
            (Self.at(22, 600), "Cancelled at the end of today\u{2019}s session."),
            (Self.afterTheClose, "Cancelled at the end of tomorrow\u{2019}s session."),
            (Self.halfDay, "Cancelled at the end of the session on Monday.")
        ] {
            let day = SessionSchedule.usEquities.workingDay(for: .regular, from: now)
            #expect(TimeInForce.day.note(workingOn: day, seenFrom: now) == note)
            #expect(TimeInForce.gtc.note(workingOn: day, seenFrom: now) == TimeInForce.gtc.note)
            #expect(!chinese.text(note).contains { $0.isASCII && $0.isLetter }, "\(chinese.text(note))")
        }
    }

    // MARK: - Strategies

    private func builder(at now: Date, expiry: String = "20261224", dte: Int = 0, strike: Double = 180) throws -> StrategyBuilderViewModel {
        let known = try OptionsFixture.environment(chains: [expiry: OptionsFixture.chain(expiry, dte: dte)])
        let environment = OptionChainEnvironment(
            underlying: known.underlying, quote: known.quote, expirations: known.expirations, chains: known.chains, positions: [],
            workingOrders: [], account: known.account, gate: .allowed, serverVersion: 228, now: now, localizer: .english
        )
        var builder = StrategyBuilderViewModel(environment: environment, expiryId: expiry)
        builder.add(.option(right: .call, strike: strike, quantity: 1, expiryId: expiry, symbol: "NVDA"), quantity: 1)
        return builder
    }

    @Test("A strategy names the session in which it works, with its day")
    func strategies() throws {
        func texts(_ now: Date) throws -> [String] {
            let builder = try builder(at: now, expiry: "20270115", dte: 20)
            return [builder.hoursText, builder.timeInForceHelp("DAY")]
        }
        #expect(try texts(Self.at(22, 600)) == ["Regular hours, until 4:00 PM ET", "Works until today\u{2019}s close"])
        #expect(try texts(Self.afterTheClose) == ["Regular hours, tomorrow 9:30 AM to 4:00 PM ET", "Works until tomorrow\u{2019}s close"])
        #expect(try texts(Self.halfDay) == ["Regular hours, Monday 9:30 AM to 4:00 PM ET", "Works until the close on Monday"])
        #expect(try texts(Self.saturday) == ["Regular hours, Monday 9:30 AM to 4:00 PM ET", "Works until the close on Monday"])
    }

    @Test("An option whose time is over: the chance is 0 or 100 percent, no template, no warning of today, no review")
    func expired() throws {
        // A minute before the end nothing is over.
        let before = try builder(at: Self.at(24, 779))
        #expect(before.warnings.contains { $0.hasPrefix("Expires today") } && before.templates.contains { $0.disabledReason == nil })
        // On the day itself and on the morning after it. The stock stands at 184.12.
        for now in [Self.halfDay, Self.at(25, 60)] {
            for (strike, chance) in [(195.0, 0.0), (180.0, 0.0)] {
                let builder = try builder(at: now, strike: strike)
                #expect(builder.summary?.probabilityOfProfit == chance, "the call at \(strike)")
                #expect(builder.summary?.theta == 0 && builder.summary?.vega == 0)
                #expect(builder.warnings == ["Expired at 1:00 PM ET."])
                #expect(builder.templates.allSatisfy { $0.disabledReason == "These options expired at 1:00 PM ET. Choose a later expiry." })
                #expect(builder.reviewDisabledReason == "These options expired at 1:00 PM ET. Choose a later expiry.")
            }
        }
    }

    @Test("The chain of an expiry that is over does not say that it expires today")
    func expiredChain() throws {
        func texts(_ now: Date) throws -> [String] {
            let known = try OptionsFixture.environment(chains: ["20261224": OptionsFixture.chain("20261224", dte: 0)])
            let expiry = OptionsFixture.expiry(12, 24, dte: 0, move: 3)
            let chain = OptionChainViewModel(environment: OptionChainEnvironment(
                underlying: known.underlying, quote: known.quote, expirations: [expiry], chains: known.chains, positions: [],
                workingOrders: [], account: known.account, gate: .allowed, serverVersion: 228, now: now, localizer: .english
            ), expiryId: expiry.id)
            return [chain.expiryLine ?? "", chain.expiryStrip(width: 900).chips.first?.help ?? ""]
        }
        #expect(try texts(Self.at(24, 779)).allSatisfy { $0.contains("expires today") })
        #expect(try texts(Self.halfDay).allSatisfy { $0.contains("expired") && !$0.contains("expires today") })
    }

    @Test("With no time left a strategy that is ahead has a chance of 100 percent")
    func expiredAhead() {
        for (price, chance) in [(2.0, 1.0), (6.0, 0.0)] {
            let leg = StrategyLeg.option(right: .call, strike: 180, quantity: 1, price: price, dte: 0, expiryId: "20261224", symbol: "NVDA")
            let summary = StrategyCalculator.evaluate(legs: [leg], spot: 184, iv: 0.4, dte: 0, currentMinuteET: 781, schedule: .usEquities)
            #expect(summary.probabilityOfProfit == chance)
        }
    }

    // MARK: - Replay

    @Test("A replayed day that has reached its end keeps its session and its last prices")
    func endOfAReplayedDay() throws {
        let day = MadeHistory.date(12, 21)
        let engine = ReplayEngine(now: Self.at(22, 630))
        #expect(engine.enterReplay(tradeDate: day, relativeMinuteET: 1_195))
        #expect(engine.stepMinutes(5))
        let moment = engine.moment
        #expect(moment.relativeMinuteET == 1_200 && moment.formattedTimeET == "8:00 PM ET")
        #expect(SessionSchedule.usEquities.tradeDate(at: moment.timestamp) == day)
        #expect(SessionSchedule.usEquities.session(at: moment.timestamp) == .after)
        #expect(PeekClockSnapshot(replayMoment: moment, now: Self.at(22, 630)).formattedTime == "8:00 PM", "the name of the moment is that of the time line")

        let minutes = MadeHistory.minutes(1, of: [day])
        let daily = MadeHistory.daily(MadeHistory.tradingDays(from: MadeHistory.date(12, 16), count: 4))
        let last = try #require(minutes.last)
        let quote = try #require(MarketHub.pastQuote(symbol: "ZZTA", at: moment.timestamp, minuteBars: minutes, dailyBars: daily))
        #expect(quote.last == last.close, "the close of the minute that ends the day")
        let index = BarPriceIndex(bars: minutes)
        #expect(index.price(at: moment.timestamp) == last.close && index.lastClose(endedBy: moment.timestamp) == last.close)
        let cut = ReplayBars.cut(MadeHistory.minutes(60, of: [day]), at: moment.timestamp, minutes: [], regularHoursOnly: false, schedule: .usEquities)
        #expect(cut.count == MadeHistory.minutes(60, of: [day]).count, "the last candle is whole")
    }

    // MARK: - Lock screen

    @Test("The price of a later hour is a line and a tag on the lock screen, never the close of an older candle")
    func lockScreenPrice() throws {
        let end = Self.at(24, 1_005)
        let bars = (0..<40).map { index in
            Bar(timestamp: end.addingTimeInterval(Double(index - 39) * 900), open: 178, high: 178.6, low: 177.8, close: 178.4, volume: 1)
        }
        let running = LockChart(bars: bars, lastPrice: 184.4, now: end.addingTimeInterval(300), width: 800, height: 400)
        let later = LockChart(bars: bars, lastPrice: 184.4, now: Self.saturday, width: 800, height: 400)
        #expect(later.lastPrice?.text == "184.40" && running.lastPrice?.text == "184.40")
        let (whole, small) = (try #require(running.candles.last), try #require(later.candles.last))
        #expect(whole.bodyBottom - whole.bodyTop > 100)
        #expect(small.bodyBottom - small.bodyTop < 40 && small.bodyTop == later.candles.first?.bodyTop)
    }

    // MARK: - Kept candles

    @Test("Candles that an older Keel kept as closed get their sessions, once and without a question")
    func keptCandles() async throws {
        let days = MadeHistory.tradingDays(from: MadeHistory.date(12, 14), count: 5)
        // As the older version wrote them: only the regular session has its name.
        let old = MadeHistory.minutes(5, of: days).map { bar in
            Bar(
                timestamp: bar.timestamp, open: bar.open, high: bar.high, low: bar.low, close: bar.close, volume: bar.volume,
                interval: bar.interval, session: bar.session == "regular" ? "regular" : "closed"
            )
        }
        let clock = TestClock(now: Self.at(20, 720))
        let broker = OtherMarketBroker(clock: clock)
        let contract = OtherMarketBroker.contract(for: "ZZTA")
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a101")
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = try DiskStore(rootDirectory: folder)
        let candles = CandleStore(diskStore: disk, source: .ibkr, clock: clock)
        let series = CandleSeriesID(contract: contract, interval: .minute5, extendedHours: true)
        try await candles.keep(days.enumerated().map { index, day in
            CandleDay(
                tradeDate: day, follows: index > 0 ? days[index - 1] : nil,
                bars: old.filter { SessionSchedule.usEquities.tradeDate(at: $0.timestamp) == day }
            )
        }, of: series)
        let hub = MarketHub(broker: broker, clock: clock, diskStore: disk, candles: candles)
        try await broker.connect()
        await hub.start()
        let key = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true, tradeDate: days[3])
        hub.setNeeds([.bars(key, count: 400)], for: .replay)
        await hub.settled()
        let bars = try #require(hub.bars(key).value)
        #expect(Set(bars.compactMap(\.session)) == ["early", "overnight", "pre", "regular", "after"])
        #expect(await broker.takeBarQuestions().isEmpty, "nothing was asked for")

        // They are written back: the trade date, what it follows and every price as before.
        let kept = try await candles.days(series, endingWith: days[3], count: 200)
        let written = try #require(kept.last)
        let before = old.filter { SessionSchedule.usEquities.tradeDate(at: $0.timestamp) == days[3] }
        #expect(written.follows == days[2] && written.bars.map(\.close) == before.map(\.close) && written.bars.map(\.volume) == before.map(\.volume))
        #expect(!written.bars.contains { $0.session == "closed" })
        #expect(KeptCandles.namedAgain(kept, interval: .minute5, schedule: .usEquities).isEmpty, "a second time there is nothing to name")
        await hub.stop()
        await candles.close()
        await broker.disconnect()
    }

    @Test("What was closed stays closed, and series of days are left alone")
    func keptClosed() {
        let holiday = MadeHistory.date(12, 25)
        let bar = MadeHistory.bar(holiday.easternDate(minuteOfDay: 600), .minute5, session: "closed", factor: 1)
        let day = CandleDay(tradeDate: MadeHistory.date(12, 28), follows: nil, bars: [bar])
        #expect(KeptCandles.namedAgain([day], interval: .minute5, schedule: SessionSchedule(hasEarlySession: false)).isEmpty)
        #expect(KeptCandles.namedAgain([day], interval: .day1, schedule: .usEquities).isEmpty)
    }

    // MARK: - Candles until

    @Test("Candles until: the time when they are of today, the day before that")
    func candlesUntil() async throws {
        try await OtherMarketChartsAndReplayTests.withStore(mode: .silent) { market in
            let store = market.store
            let now = store.clock.now
            @MainActor func note(_ start: Date) -> String? {
                store.silentHistoryNote(lastBar: Bar(
                    timestamp: start, open: 7, high: 7, low: 7, close: 7, volume: 1, interval: .minute5, session: "regular"
                ), of: nil)
            }
            let wall = EasternWallTime(date: now.addingTimeInterval(-3_600 + 300))
            #expect(note(now.addingTimeInterval(-3_600))?.hasSuffix("Candles until \(wall.timeLabel) ET.") == true, "\(note(now.addingTimeInterval(-3_600)) ?? "")")
            #expect(note(now.addingTimeInterval(-86_400))?.contains(" ET") == false)
        }
    }
}
