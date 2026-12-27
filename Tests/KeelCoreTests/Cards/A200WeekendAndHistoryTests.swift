import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

private typealias Row = StatementWriter.Row

/// Step A200 Parts 3 & 4: weekend named days on result cards, and one canonical rule shared by History (`TradePeriod`,
/// `TradeSums`, `TradeHistory`, `HistoryViewModel`) and cards (`CardBook`, `CardWords`, `CardDesk`, `CardFacts`).
@Suite("KeelCore A200: weekend card days and History/card counting parity")
@MainActor
struct A200WeekendAndHistoryTests {
    private static let account: AccountNumber = "DU0000000"

    private static func day(_ y: Int, _ m: Int, _ d: Int) -> TradeDate {
        TradeDate(year: y, month: m, day: d)
    }

    private static func makeStore(
        now: Date,
        language: AppLanguageChoice = .english,
        schedule: SessionSchedule? = nil
    ) async throws -> (KeelStore, OtherMarketBroker, TestClock, URL) {
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock, mode: .normal)
        await broker.setExecutions([])
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a200-wh")
        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: DiskStore(rootDirectory: root),
            effects: .silent(),
            firstStart: FirstStartContent(lists: [Watchlist(id: "mine", name: "Mine", symbols: ["ZZTA"])])
        )
        try await store.start()
        if language != .english {
            try await store.setLanguage(language)
        }
        await store.selectSymbol("ZZTA")
        await store.market.settled()
        if let schedule {
            _ = store.market.symbolDirectory.take({ meta in
                ContractMetadata(
                    contract: meta.contract,
                    timeZoneId: meta.timeZoneId,
                    tradingHours: meta.tradingHours,
                    liquidHours: meta.liquidHours,
                    schedule: schedule,
                    priceIncrementRule: meta.priceIncrementRule,
                    supportedOrderTypes: meta.supportedOrderTypes,
                    validExchanges: meta.validExchanges
                )
            }, of: "ZZTA")
        }
        await store.flushBrokerEvents()
        return (store, broker, clock, root)
    }

    private static func statementData(_ rows: [Row], period: String, generated: String, account: String = OtherMarketBroker.accountId.text) -> Data {
        StatementWriter(
            account: account,
            period: period,
            generated: generated,
            rows: rows,
            stocks: [("AAPL", "265598"), ("NVDA", "4815747"), ("MSFT", "272093"), ("AMD", "4391")]
        ).data
    }

    private static func emitFill(
        broker: OtherMarketBroker,
        store: KeelStore,
        id: String,
        symbol: String,
        side: OrderSide,
        qty: Decimal,
        price: Double,
        at timestamp: Date,
        commission: Double,
        realized: Double?
    ) async throws {
        let contract = try Contract.stock(symbol)
        await broker.emit(.executionRecorded(try OrderExecution(
            execId: id,
            orderId: 800,
            accountId: OtherMarketBroker.accountId,
            contract: contract,
            side: side,
            quantity: qty,
            price: price,
            venue: "IBEOS",
            timestamp: timestamp,
            commission: commission,
            realizedPnL: realized
        )))
        await store.flushBrokerEvents()
    }

    private static func seedPositionAndAccount(
        broker: OtherMarketBroker,
        store: KeelStore,
        symbol: String,
        qty: Decimal,
        averagePrice: Double,
        marketPrice: Double,
        unrealized: Double,
        dayPnL: Double = 250,
        netLiq: Double = 100_250
    ) async throws -> String {
        let contract = try Contract.stock(symbol)
        let pos = try Position(
            id: "pos-\(symbol)",
            accountId: OtherMarketBroker.accountId,
            contract: contract,
            quantity: qty,
            averagePrice: averagePrice,
            marketPrice: marketPrice,
            previousClose: averagePrice,
            dayPnL: dayPnL,
            unrealizedPnL: unrealized
        )
        await broker.emit(.positionsUpdated(accountId: OtherMarketBroker.accountId, positions: [pos]))
        await broker.emit(.accountUpdated(try AccountFigures(
            accountId: OtherMarketBroker.accountId,
            netLiquidation: netLiq,
            dayPnL: dayPnL,
            unrealizedPnL: unrealized,
            realizedPnL: 0,
            excessLiquidity: netLiq * 0.5,
            buyingPower: netLiq,
            initialMargin: 0,
            maintenanceMargin: 0,
            cash: netLiq,
            stockMarketValue: 0,
            optionMarketValue: 0,
            equityWithLoan: netLiq,
            availableFunds: netLiq,
            leverage: 0,
            dayTradesRemaining: 3
        )))
        await store.flushBrokerEvents()
        return pos.id
    }

    // MARK: - Part 3: 9 moments x 7 card kinds table (EN & ZH) + unchanged totals/curves + replay moment

    @Test("A200 part 3: hand-typed weekend & weekday table across 9 moments and 7 card kinds, both languages", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func part3WeekendCardDatesTable(language: AppLanguageChoice) async throws {
        let isZh = language == .simplifiedChinese
        let zhMonth = "\u{6708}"
        let zhDay = "\u{65E5}"
        let zhTradeDate = "\u{4EA4}\u{6613}\u{65E5}" // "Trade date"
        let zhDec = "12 \(zhMonth)"
        let zhJan = "1 \(zhMonth)"
        let zhHeld1 = "1 \u{5929}" // "1 day"

        struct MomentExpectation {
            let label: String
            let now: Date
            let expectedNamedEN: String
            let expectedNamedZH: String
            let expectedYear: String
            let expectedMonthEN: String
            let expectedMonthZH: String
            let expectedTodayDateEN: String
            let expectedTodayDateZH: String
            let expectedTodaySubEN: String
            let expectedTodaySubZH: String
            let isJan2027: Bool
        }

        let table: [MomentExpectation] = [
            MomentExpectation(
                label: "Fri Dec 18 3:00 PM",
                now: Self.day(2026, 12, 18).easternDate(hour: 15, minute: 0),
                expectedNamedEN: "Dec 18, 2026", expectedNamedZH: "2026/12/18",
                expectedYear: "2026", expectedMonthEN: "December", expectedMonthZH: zhDec,
                expectedTodayDateEN: "Dec 18, 2026", expectedTodayDateZH: "2026/12/18",
                expectedTodaySubEN: "Friday, December 18", expectedTodaySubZH: "12 \(zhMonth) 18 \(zhDay) \u{661F}\u{671F}\u{4E94}",
                isJan2027: false
            ),
            MomentExpectation(
                label: "Fri Dec 18 8:30 PM (weekend begins)",
                now: Self.day(2026, 12, 18).easternDate(hour: 20, minute: 30),
                expectedNamedEN: "Dec 18, 2026", expectedNamedZH: "2026/12/18",
                expectedYear: "2026", expectedMonthEN: "December", expectedMonthZH: zhDec,
                expectedTodayDateEN: "Dec 18, 2026", expectedTodayDateZH: "2026/12/18",
                expectedTodaySubEN: "Trade date Dec 21", expectedTodaySubZH: "\(zhTradeDate) 12\(zhMonth)21\(zhDay)",
                isJan2027: false
            ),
            MomentExpectation(
                label: "Holiday Fri Dec 25 11:00 AM (Christmas, before weekend)",
                now: Self.day(2026, 12, 25).easternDate(hour: 11, minute: 0),
                expectedNamedEN: "Dec 28, 2026", expectedNamedZH: "2026/12/28",
                expectedYear: "2026", expectedMonthEN: "December", expectedMonthZH: zhDec,
                expectedTodayDateEN: "Dec 25, 2026", expectedTodayDateZH: "2026/12/25",
                expectedTodaySubEN: "Trade date Dec 28", expectedTodaySubZH: "\(zhTradeDate) 12\(zhMonth)28\(zhDay)",
                isJan2027: false
            ),
            MomentExpectation(
                label: "Sat Dec 26 2:00 PM (weekend)",
                now: Self.day(2026, 12, 26).easternDate(hour: 14, minute: 0),
                expectedNamedEN: "Dec 26, 2026", expectedNamedZH: "2026/12/26",
                expectedYear: "2026", expectedMonthEN: "December", expectedMonthZH: zhDec,
                expectedTodayDateEN: "Dec 26, 2026", expectedTodayDateZH: "2026/12/26",
                expectedTodaySubEN: "Trade date Dec 28", expectedTodaySubZH: "\(zhTradeDate) 12\(zhMonth)28\(zhDay)",
                isJan2027: false
            ),
            MomentExpectation(
                label: "Sun Dec 27 8:30 PM (weekend)",
                now: Self.day(2026, 12, 27).easternDate(hour: 20, minute: 30),
                expectedNamedEN: "Dec 27, 2026", expectedNamedZH: "2026/12/27",
                expectedYear: "2026", expectedMonthEN: "December", expectedMonthZH: zhDec,
                expectedTodayDateEN: "Dec 27, 2026", expectedTodayDateZH: "2026/12/27",
                expectedTodaySubEN: "Trade date Dec 28", expectedTodaySubZH: "\(zhTradeDate) 12\(zhMonth)28\(zhDay)",
                isJan2027: false
            ),
            MomentExpectation(
                label: "Sun Dec 27 9:30 PM (after weekend, overnight Mon)",
                now: Self.day(2026, 12, 27).easternDate(hour: 21, minute: 30),
                expectedNamedEN: "Dec 28, 2026", expectedNamedZH: "2026/12/28",
                expectedYear: "2026", expectedMonthEN: "December", expectedMonthZH: zhDec,
                expectedTodayDateEN: "Dec 27, 2026", expectedTodayDateZH: "2026/12/27",
                expectedTodaySubEN: "Trade date Dec 28", expectedTodaySubZH: "\(zhTradeDate) 12\(zhMonth)28\(zhDay)",
                isJan2027: false
            ),
            MomentExpectation(
                label: "Mon Dec 28 11:00 AM",
                now: Self.day(2026, 12, 28).easternDate(hour: 11, minute: 0),
                expectedNamedEN: "Dec 28, 2026", expectedNamedZH: "2026/12/28",
                expectedYear: "2026", expectedMonthEN: "December", expectedMonthZH: zhDec,
                expectedTodayDateEN: "Dec 28, 2026", expectedTodayDateZH: "2026/12/28",
                expectedTodaySubEN: "Monday, December 28", expectedTodaySubZH: "12 \(zhMonth) 28 \(zhDay) \u{661F}\u{671F}\u{4E00}",
                isJan2027: false
            ),
            MomentExpectation(
                label: "Mon Dec 28 9:00 PM (weekday evening -> Tue Dec 29)",
                now: Self.day(2026, 12, 28).easternDate(hour: 21, minute: 0),
                expectedNamedEN: "Dec 29, 2026", expectedNamedZH: "2026/12/29",
                expectedYear: "2026", expectedMonthEN: "December", expectedMonthZH: zhDec,
                expectedTodayDateEN: "Dec 28, 2026", expectedTodayDateZH: "2026/12/28",
                expectedTodaySubEN: "Trade date Dec 29", expectedTodaySubZH: "\(zhTradeDate) 12\(zhMonth)29\(zhDay)",
                isJan2027: false
            ),
            MomentExpectation(
                label: "Sat Jan 30, 2027 2:00 PM (month turn)",
                now: Self.day(2027, 1, 30).easternDate(hour: 14, minute: 0),
                expectedNamedEN: "Jan 30, 2027", expectedNamedZH: "2027/01/30",
                expectedYear: "2027", expectedMonthEN: "January", expectedMonthZH: zhJan,
                expectedTodayDateEN: "Jan 30, 2027", expectedTodayDateZH: "2027/01/30",
                expectedTodaySubEN: "Trade date Feb 1", expectedTodaySubZH: "\(zhTradeDate) 2\(zhMonth)1\(zhDay)",
                isJan2027: true
            )
        ]

        // Trades: Dec 1-2 AAPL round-trip, Fri Dec 18 15:00 buy NVDA -> Sat Dec 19 14:00 sell NVDA (+198),
        // Sat Dec 19 11:00 buy MSFT (open position), plus Jan 5-8 2027 AAPL round-trip for the Jan 30, 2027 case.
        let dec18Rows: [Row] = [
            Row(symbol: "AAPL", time: "2026-12-01, 10:00:00", quantity: "10", price: "200", commission: "-1"),
            Row(symbol: "AAPL", time: "2026-12-02, 11:00:00", quantity: "-10", price: "210", commission: "-1", profit: "98", code: "C"),
            Row(symbol: "NVDA", time: "2026-12-18, 15:00:00", quantity: "10", price: "100", commission: "-1")
        ]
        let dec18EveBuy = Row(symbol: "MSFT", time: "2026-12-18, 20:15:00", quantity: "10", price: "400", commission: "-1")
        let baseRows2026: [Row] = dec18Rows + [
            Row(symbol: "NVDA", time: "2026-12-19, 14:00:00", quantity: "-10", price: "120", commission: "-1", profit: "198", code: "C"),
            Row(symbol: "MSFT", time: "2026-12-19, 11:00:00", quantity: "10", price: "400", commission: "-1")
        ]
        let extraRows2027: [Row] = [
            Row(symbol: "AAPL", time: "2027-01-05, 10:00:00", quantity: "10", price: "220", commission: "-1"),
            Row(symbol: "AAPL", time: "2027-01-08, 11:00:00", quantity: "-10", price: "230", commission: "-1", profit: "98", code: "C")
        ]

        let friStr = isZh ? "2026/12/18" : "Dec 18, 2026"
        let sat19Str = isZh ? "2026/12/19" : "Dec 19, 2026"

        for entry in table {
            let (store, broker, _, root) = try await Self.makeStore(now: entry.now, language: language)
            defer { try? FileManager.default.removeItem(at: root) }
            let isDec18 = entry.now < Self.day(2026, 12, 19).easternDate(hour: 0, minute: 0)
            let isDec18Eve = isDec18 && entry.now >= Self.day(2026, 12, 18).easternDate(hour: 20, minute: 0)
            let rows: [Row] = if entry.isJan2027 {
                baseRows2026 + extraRows2027
            } else if isDec18Eve {
                dec18Rows + [dec18EveBuy]
            } else if isDec18 {
                dec18Rows + [Row(symbol: "MSFT", time: "2026-12-18, 10:00:00", quantity: "10", price: "400", commission: "-1")]
            } else {
                baseRows2026
            }
            let periodStr = entry.isJan2027 ? "December 1, 2026 - January 29, 2027"
                : isDec18 ? "December 1, 2026 - December 18, 2026" : "December 1, 2026 - December 28, 2026"
            let genStr = entry.isJan2027 ? "2027-01-30, 06:00:00 EST" : "2026-12-28, 06:00:00 EST"
            #expect(await store.tradeHistory.importStatement(Self.statementData(rows, period: periodStr, generated: genStr)))
            let posId = try await Self.seedPositionAndAccount(
                broker: broker, store: store, symbol: "MSFT", qty: 10, averagePrice: 400, marketPrice: 415, unrealized: 150
            )

            let wantNamed = isZh ? entry.expectedNamedZH : entry.expectedNamedEN
            let wantMonth = isZh ? entry.expectedMonthZH : entry.expectedMonthEN
            let wantTodayDate = isZh ? entry.expectedTodayDateZH : entry.expectedTodayDateEN
            let wantTodaySub = isZh ? entry.expectedTodaySubZH : entry.expectedTodaySubEN

            @MainActor func card(for subject: CardSubject) throws -> CardWindowModel {
                store.cards.open(about: subject)
                defer { store.cards.close() }
                guard let m = store.cards.model() else {
                    Issue.record("\(entry.label) [\(language)] no card model for \(subject)")
                    throw CancellationError()
                }
                #expect(m.subject == subject, "\(entry.label) [\(language)] wanted \(subject), got \(m.subject)")
                return m
            }

            // 1. All time: named day at end, amounts/count/curve unchanged.
            let allTime = try card(for: .allTime)
            #expect(allTime.page.card.date == wantNamed, "\(entry.label) All time date [\(language)]: got '\(allTime.page.card.date)'")
            #expect(allTime.page.card.to == wantNamed, "\(entry.label) All time to [\(language)]: got '\(allTime.page.card.to)'")
            #expect(allTime.page.card.span.hasSuffix(wantNamed), "\(entry.label) All time span [\(language)]: got '\(allTime.page.card.span)'")
            #expect(allTime.page.card.sub.hasSuffix(wantNamed), "\(entry.label) All time sub [\(language)]: got '\(allTime.page.card.sub)'")
            #expect(allTime.page.options.alt.contains(wantNamed), "\(entry.label) All time alt [\(language)]: got '\(allTime.page.options.alt)'")
            let expectedAllTimeAmt = entry.isJan2027 ? 394.0 : isDec18 ? 98.0 : 296.0
            let expectedAllTimeTrades = entry.isJan2027 ? "7" : isDec18 ? "4" : "5"
            let expectedAllTimeCum = entry.isJan2027 ? [0.0, 98.0, 296.0, 394.0] : isDec18 ? [0.0, 98.0] : [0.0, 98.0, 296.0]
            #expect(allTime.page.card.amt == expectedAllTimeAmt, "\(entry.label) All time amt")
            #expect(allTime.page.card.v1 == expectedAllTimeTrades, "\(entry.label) All time trades")
            #expect(allTime.page.card.cum == expectedAllTimeCum, "\(entry.label) All time curve")

            // 2. This year
            let yearNum = Int(entry.expectedYear)!
            let thisYear = try card(for: .year(yearNum))
            #expect(thisYear.page.card.title == entry.expectedYear)
            #expect(thisYear.page.card.date == wantNamed, "\(entry.label) This year date [\(language)]: got '\(thisYear.page.card.date)'")
            #expect(thisYear.page.card.to == wantNamed, "\(entry.label) This year to [\(language)]: got '\(thisYear.page.card.to)'")
            #expect(thisYear.page.card.span.hasSuffix(wantNamed), "\(entry.label) This year span [\(language)]: got '\(thisYear.page.card.span)'")
            if entry.isJan2027 {
                #expect(thisYear.page.card.amt == 98.0 && thisYear.page.card.v1 == "2" && thisYear.page.card.cum == [0.0, 98.0])
            } else if isDec18 {
                #expect(thisYear.page.card.amt == 98.0 && thisYear.page.card.v1 == "4" && thisYear.page.card.cum == [0.0, 98.0])
            } else {
                #expect(thisYear.page.card.amt == 296.0 && thisYear.page.card.v1 == "5" && thisYear.page.card.cum == [0.0, 98.0, 296.0])
            }

            // 3. This month
            let thisMonth = try card(for: .month)
            #expect(thisMonth.page.card.title == wantMonth, "\(entry.label) This month title [\(language)]: got '\(thisMonth.page.card.title)'")
            #expect(thisMonth.page.card.sub == entry.expectedYear, "\(entry.label) This month sub [\(language)]: got '\(thisMonth.page.card.sub)'")
            #expect(thisMonth.page.card.date == wantNamed, "\(entry.label) This month date [\(language)]: got '\(thisMonth.page.card.date)'")
            #expect(thisMonth.page.card.to == wantNamed, "\(entry.label) This month to [\(language)]: got '\(thisMonth.page.card.to)'")
            #expect(thisMonth.page.card.span.hasSuffix(wantNamed), "\(entry.label) This month span [\(language)]: got '\(thisMonth.page.card.span)'")

            // 4 & 5. Stock with trades on Fri Dec 18 & Sat Dec 19, and single trade bought Fri Dec 18 & sold Sat Dec 19:
            // written Fri Dec 18 -> Sat Dec 19, Over/Held 1 day, amounts & curve unchanged.
            let stockPage: CardPage
            let tradePage: CardPage
            if let nvdaSale = store.tradeHistory.content.trades.first(where: { $0.contract.symbol == "NVDA" && $0.realizedProfit != nil }) {
                stockPage = try card(for: .stock("NVDA")).page
                tradePage = try card(for: .trade(nvdaSale.id)).page
            } else {
                let stmt = try ActivityStatementReader.read(Self.statementData(
                    baseRows2026, period: "December 1, 2026 - December 28, 2026", generated: "2026-12-28, 06:00:00 EST"
                ))
                let nvdaSale = try #require(stmt.trades.first { $0.contract.symbol == "NVDA" && $0.realizedProfit != nil })
                let book = CardBook(trades: stmt.trades, now: entry.now)
                let words = CardWords(
                    localizer: store.localizer, today: SessionSchedule.usEquities.tradeDate(at: entry.now),
                    namedDay: SessionSchedule.usEquities.namedDay(at: entry.now)
                ) { "\($0) Inc." }
                stockPage = words.page(try book.facts(.stock("NVDA")).get(), style: .chart, choices: CardChoices(), isPaper: false, now: entry.now)
                tradePage = words.page(try book.facts(.trade(nvdaSale.id)).get(), style: .chart, choices: CardChoices(), isPaper: false, now: entry.now)
            }
            #expect(stockPage.card.from == friStr && stockPage.card.to == sat19Str && stockPage.card.date == sat19Str,
                    "\(entry.label) NVDA stock [\(language)]: from='\(stockPage.card.from)' to='\(stockPage.card.to)' date='\(stockPage.card.date)'")
            #expect(stockPage.card.v3 == (isZh ? zhHeld1 : "1 day"), "\(entry.label) NVDA Over [\(language)]: got '\(stockPage.card.v3)'")
            #expect(stockPage.card.amt == 198.0 && stockPage.card.v1 == "2" && stockPage.card.cum == [0.0, 198.0])

            #expect(tradePage.card.from == friStr && tradePage.card.to == sat19Str && tradePage.card.date == sat19Str,
                    "\(entry.label) NVDA trade [\(language)]: from='\(tradePage.card.from)' to='\(tradePage.card.to)'")
            #expect(tradePage.card.v3 == (isZh ? zhHeld1 : "1 day"), "\(entry.label) NVDA Held [\(language)]: got '\(tradePage.card.v3)'")

            // 6. Open position bought during weekend (Sat Dec 19; Fri Dec 18 8:15 PM for Fri Eve):
            // to/date is namedDay (including weekday evening Mon Dec 28 9:00 PM -> Dec 29!).
            let posCard = try card(for: .position(posId))
            let expectedPosFrom = isDec18 ? friStr : sat19Str
            #expect(posCard.page.card.from == expectedPosFrom, "\(entry.label) pos from [\(language)]: got '\(posCard.page.card.from)'")
            #expect(posCard.page.card.to == wantNamed && posCard.page.card.date == wantNamed,
                    "\(entry.label) pos to/date [\(language)]: to='\(posCard.page.card.to)' date='\(posCard.page.card.date)'")

            // 7. Today: real New York calendar day + clock time + trade date subtitle (A189 preserved).
            let todayCard = try card(for: .today)
            #expect(todayCard.page.card.date == wantTodayDate, "\(entry.label) Today date [\(language)]: got '\(todayCard.page.card.date)'")
            #expect(todayCard.page.card.sub == wantTodaySub, "\(entry.label) Today sub [\(language)]: got '\(todayCard.page.card.sub)'")
            #expect(todayCard.page.card.span.hasPrefix(wantTodayDate), "\(entry.label) Today span [\(language)]: got '\(todayCard.page.card.span)'")

            await store.shutdown()
        }

        // Verify "today" in CardWords.name(of: .trade) compares named days (Sat Dec 26 sale is "sold today" on Sat Dec 26,
        // "sold Dec 26, 2026" on Sun Dec 27 and Mon Dec 28).
        let satSaleRows: [Row] = [
            Row(symbol: "NVDA", time: "2026-12-25, 20:30:00", quantity: "10", price: "100", commission: "-1"),
            Row(symbol: "NVDA", time: "2026-12-26, 14:00:00", quantity: "-10", price: "120", commission: "-1", profit: "198", code: "C")
        ]
        for (moment, expectTodayWord) in [
            (Self.day(2026, 12, 26).easternDate(hour: 15, minute: 0), true),
            (Self.day(2026, 12, 27).easternDate(hour: 20, minute: 30), false),
            (Self.day(2026, 12, 28).easternDate(hour: 11, minute: 0), false)
        ] {
            let (store, _, _, root) = try await Self.makeStore(now: moment, language: language)
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(await store.tradeHistory.importStatement(Self.statementData(satSaleRows, period: "December 25, 2026 - December 28, 2026", generated: "2026-12-28, 06:00:00 EST")))
            let sale = try #require(store.tradeHistory.content.trades.first { $0.realizedProfit != nil })
            store.cards.open(about: .trade(sale.id))
            let m = try #require(store.cards.model())
            let todayWord = store.localizer.string("cards.about.today")
            let dateWord = isZh ? "2026/12/26" : "Dec 26, 2026"
            if expectTodayWord {
                #expect(m.name.contains(todayWord), "at \(moment) [\(language)] expected '\(todayWord)' in '\(m.name)'")
            } else {
                #expect(m.name.contains(dateWord) && !m.name.contains(todayWord), "at \(moment) [\(language)] expected '\(dateWord)' in '\(m.name)'")
            }
            store.cards.close()
            await store.shutdown()
        }

        // Verify Part 3 point 6 (firstDay/lastDay keep trade dates while writtenFirstDay/writtenLastDay hold written days)
        // and point 7 (replay on another page than History uses replay moment as "now").
        let satDec26 = Self.day(2026, 12, 26).easternDate(hour: 14, minute: 0)
        let monDec28 = Self.day(2026, 12, 28).easternDate(hour: 11, minute: 0)
        let (repStore, _, _, repRoot) = try await Self.makeStore(now: monDec28, language: language)
        defer { try? FileManager.default.removeItem(at: repRoot) }
        #expect(await repStore.tradeHistory.importStatement(Self.statementData(
            baseRows2026, period: "December 1, 2026 - December 28, 2026", generated: "2026-12-28, 06:00:00 EST"
        )))
        let nvdaSaleRep = try #require(repStore.tradeHistory.content.trades.first { $0.contract.symbol == "NVDA" && $0.realizedProfit != nil })
        let tradeFacts = try repStore.cards.book.facts(.trade(nvdaSaleRep.id)).get()
        #expect(tradeFacts.firstDay == Self.day(2026, 12, 18) && tradeFacts.lastDay == Self.day(2026, 12, 21), "tradeDate kept for candles")
        #expect(tradeFacts.writtenFirstDay == Self.day(2026, 12, 18) && tradeFacts.writtenLastDay == Self.day(2026, 12, 19), "written days use calendar day for weekend")

        // Replay Sat Dec 26 2:00 PM on Trade page -> card "All time" uses replay moment's named day (Dec 26, not live Dec 28).
        await repStore.navigate(to: .trade)
        #expect(repStore.enterReplay(at: satDec26))
        repStore.cards.open(about: .allTime)
        let replayCard = try #require(repStore.cards.model())
        let dec26Word = isZh ? "2026/12/26" : "Dec 26, 2026"
        #expect(replayCard.page.card.date == dec26Word, "Replay on Trade page [\(language)]: got '\(replayCard.page.card.date)'")
        repStore.cards.close()
        await repStore.shutdown()
    }

    // MARK: - Part 4 Test 1: Month turn (Sat Jan 30, 2027 1:00 PM fill) across 4 moments

    @Test("A200 part 4 test 1: Sat Jan 30, 2027 1 PM fill across 4 moments — page and card agree on IDs, count, realized, commission, and last day", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func part4Test1MonthTurnJan30(language: AppLanguageChoice) async throws {
        let isZh = language == .simplifiedChinese
        let baseRows: [Row] = [
            Row(symbol: "AAPL", time: "2026-12-10, 10:00:00", quantity: "10", price: "200", commission: "-1"),
            Row(symbol: "AAPL", time: "2026-12-15, 11:00:00", quantity: "-10", price: "210", commission: "-1", profit: "98", code: "C"),
            Row(symbol: "NVDA", time: "2027-01-12, 10:00:00", quantity: "10", price: "100", commission: "-1.5"),
            Row(symbol: "NVDA", time: "2027-01-20, 14:00:00", quantity: "-10", price: "120", commission: "-1.5", profit: "197", code: "C"),
            Row(symbol: "MSFT", time: "2027-01-28, 10:00:00", quantity: "20", price: "400", commission: "-2")
        ]
        let satFillTime = Self.day(2027, 1, 30).easternDate(hour: 13, minute: 0)
        let monTradeTime = Self.day(2027, 2, 1).easternDate(hour: 10, minute: 0)

        struct ExpectedPeriod {
            let period: TradePeriod
            let subject: CardSubject
            let count: Int
            let realized: Decimal
            let commission: Decimal
            let lastDay: TradeDate
            let cardTitleEN: String?
            let cardTitleZH: String?
            let includesSatFill: Bool
        }
        struct MomentCase {
            let label: String
            let now: Date
            let hasMonTrade: Bool
            let periods: [ExpectedPeriod]
        }

        let cases: [MomentCase] = [
            MomentCase(
                label: "Sat Jan 30 2:00 PM",
                now: Self.day(2027, 1, 30).easternDate(hour: 14, minute: 0),
                hasMonTrade: false,
                periods: [
                    ExpectedPeriod(period: .thisMonth, subject: .month, count: 3, realized: 197, commission: 5, lastDay: Self.day(2027, 1, 30), cardTitleEN: "January", cardTitleZH: "1 \u{6708}", includesSatFill: false),
                    ExpectedPeriod(period: .year(2027), subject: .year(2027), count: 4, realized: 295, commission: 6, lastDay: Self.day(2027, 1, 30), cardTitleEN: "2027", cardTitleZH: "2027", includesSatFill: true),
                    ExpectedPeriod(period: .allTime, subject: .allTime, count: 6, realized: 393, commission: 8, lastDay: Self.day(2027, 1, 30), cardTitleEN: nil, cardTitleZH: nil, includesSatFill: true)
                ]
            ),
            MomentCase(
                label: "Sun Jan 31 8:50 PM",
                now: Self.day(2027, 1, 31).easternDate(hour: 20, minute: 50),
                hasMonTrade: false,
                periods: [
                    ExpectedPeriod(period: .thisMonth, subject: .month, count: 3, realized: 197, commission: 5, lastDay: Self.day(2027, 1, 31), cardTitleEN: "January", cardTitleZH: "1 \u{6708}", includesSatFill: false),
                    ExpectedPeriod(period: .year(2027), subject: .year(2027), count: 4, realized: 295, commission: 6, lastDay: Self.day(2027, 1, 31), cardTitleEN: "2027", cardTitleZH: "2027", includesSatFill: true),
                    ExpectedPeriod(period: .allTime, subject: .allTime, count: 6, realized: 393, commission: 8, lastDay: Self.day(2027, 1, 31), cardTitleEN: nil, cardTitleZH: nil, includesSatFill: true)
                ]
            ),
            MomentCase(
                label: "Sun Jan 31 9:10 PM",
                now: Self.day(2027, 1, 31).easternDate(hour: 21, minute: 10),
                hasMonTrade: false,
                periods: [
                    ExpectedPeriod(period: .thisMonth, subject: .month, count: 1, realized: 98, commission: 1, lastDay: Self.day(2027, 2, 1), cardTitleEN: "February", cardTitleZH: "2 \u{6708}", includesSatFill: true),
                    ExpectedPeriod(period: .year(2027), subject: .year(2027), count: 4, realized: 295, commission: 6, lastDay: Self.day(2027, 2, 1), cardTitleEN: "2027", cardTitleZH: "2027", includesSatFill: true),
                    ExpectedPeriod(period: .allTime, subject: .allTime, count: 6, realized: 393, commission: 8, lastDay: Self.day(2027, 2, 1), cardTitleEN: nil, cardTitleZH: nil, includesSatFill: true)
                ]
            ),
            MomentCase(
                label: "Mon Feb 1 11:00 AM",
                now: Self.day(2027, 2, 1).easternDate(hour: 11, minute: 0),
                hasMonTrade: true,
                periods: [
                    ExpectedPeriod(period: .thisMonth, subject: .month, count: 2, realized: 296, commission: 2, lastDay: Self.day(2027, 2, 1), cardTitleEN: "February", cardTitleZH: "2 \u{6708}", includesSatFill: true),
                    ExpectedPeriod(period: .year(2027), subject: .year(2027), count: 5, realized: 493, commission: 7, lastDay: Self.day(2027, 2, 1), cardTitleEN: "2027", cardTitleZH: "2027", includesSatFill: true),
                    ExpectedPeriod(period: .allTime, subject: .allTime, count: 7, realized: 591, commission: 9, lastDay: Self.day(2027, 2, 1), cardTitleEN: nil, cardTitleZH: nil, includesSatFill: true)
                ]
            )
        ]

        for item in cases {
            let (store, broker, _, root) = try await Self.makeStore(now: item.now, language: language)
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(await store.tradeHistory.importStatement(Self.statementData(
                baseRows, period: "December 1, 2026 - January 29, 2027", generated: "2027-01-30, 06:00:00 EST"
            )))
            try await Self.emitFill(
                broker: broker, store: store, id: "sat.jan30", symbol: "MSFT", side: .sell,
                qty: 10, price: 410, at: satFillTime, commission: 1, realized: 98
            )
            if item.hasMonTrade {
                try await Self.emitFill(
                    broker: broker, store: store, id: "mon.feb1", symbol: "MSFT", side: .sell,
                    qty: 10, price: 420, at: monTradeTime, commission: 1, realized: 198
                )
            }
            await store.navigate(to: .history)
            let words = CardWords(localizer: store.localizer, today: SessionSchedule.usEquities.tradeDate(at: item.now)) { "\($0) Inc." }

            for exp in item.periods {
                store.tradeHistory.choose(exp.period)
                let page = store.tradeHistory.viewModel(localizer: store.localizer)
                let pageIDs = Set((0..<page.rowCount).map { page.trade($0).id })
                let satInPage = (0..<page.rowCount).contains { page.trade($0).time == satFillTime }
                #expect(satInPage == exp.includesSatFill, "\(item.label) \(exp.period) satFill presence on page")
                #expect(page.rowCount == exp.count, "\(item.label) \(exp.period) page count=\(page.rowCount) expected \(exp.count)")
                #expect(page.tiles[0].value == KeelFormat.money(exp.realized, signed: true), "\(item.label) \(exp.period) page realized=\(page.tiles[0].value)")
                #expect(page.tiles[1].value == KeelFormat.money(exp.commission), "\(item.label) \(exp.period) page comm=\(page.tiles[1].value)")
                #expect(page.days.upperBound == exp.lastDay, "\(item.label) \(exp.period) page lastDay=\(page.days.upperBound) expected \(exp.lastDay)")

                // Card made directly from History page
                store.setSelection(nil)
                store.cards.open()
                let cardModel = try #require(store.cards.model(), "\(item.label) \(exp.period) card nil")
                defer { store.cards.close() }
                #expect(cardModel.subject == exp.subject, "\(item.label) \(exp.period) card subject=\(cardModel.subject)")
                #expect(cardModel.page.card.v1 == "\(exp.count)", "\(item.label) \(exp.period) card count=\(cardModel.page.card.v1)")
                #expect(Decimal(string: String(cardModel.page.card.amt)) == exp.realized, "\(item.label) \(exp.period) card realized=\(cardModel.page.card.amt)")
                let expectedDateText = words.day(exp.lastDay)
                #expect(cardModel.page.card.date == expectedDateText, "\(item.label) \(exp.period) card date='\(cardModel.page.card.date)' expected '\(expectedDateText)'")
                if let wantTitle = isZh ? exp.cardTitleZH : exp.cardTitleEN {
                    #expect(cardModel.page.card.title == wantTitle, "\(item.label) \(exp.period) card title='\(cardModel.page.card.title)' expected '\(wantTitle)'")
                }

                // Compare exact trade IDs counted by CardBook vs History page
                let book = store.cards.book
                let pageSum = TradeSum((0..<page.rowCount).map { page.trade($0) })
                let cardFacts = try book.facts(exp.subject).get()
                let cardRange = cardFacts.firstDay!...cardFacts.lastDay
                let cardTrades = book.trades.filter { cardRange.contains($0.tradeDate) }
                let cardIDs = Set(cardTrades.map(\.id))
                let cardSum = TradeSum(cardTrades)
                #expect(cardIDs == pageIDs, "\(item.label) \(exp.period) trade IDs mismatch: card=\(cardIDs.count) page=\(pageIDs.count)")
                #expect(cardSum.count == pageSum.count && cardSum.realized == pageSum.realized && cardSum.commission == pageSum.commission,
                        "\(item.label) \(exp.period) sum mismatch")
            }
            await store.shutdown()
        }
    }

    // MARK: - Part 4 Test 2: Year turn (weekend Dec 30-31, 2028 w/ NYD holiday + weekday evening Dec 31, 2026 8:30 PM)

    @Test("A200 part 4 test 2: year-end weekend (Dec 30-31, 2028 -> Jan 2, 2029) and weekday evening (Dec 31, 2026 8:30 PM -> Jan 4, 2027)")
    func part4Test2YearTurnWeekendAndWeekdayEvening() async throws {
        // (a) Dec 30-31, 2028 weekend with Mon Jan 1, 2029 New Year's Day holiday -> trade date Tue Jan 2, 2029.
        let holiday2029Weekend = try AroundTheClockHours(tradingHours: "20281229:2000-20290101:2100")
        let schedule2028 = SessionSchedule.usEquities.applying(aroundTheClock: holiday2029Weekend)
        let satDec30 = Self.day(2028, 12, 30).easternDate(hour: 13, minute: 0)
        #expect(schedule2028.tradeDate(at: satDec30) == Self.day(2029, 1, 2))
        #expect(ChartDayBlock.of(wallTime: EasternWallTime(date: satDec30), schedule: schedule2028).isWeekend)

        let rows2028: [Row] = [
            Row(symbol: "NVDA", time: "2028-12-10, 10:00:00", quantity: "10", price: "100", commission: "-1"),
            Row(symbol: "NVDA", time: "2028-12-20, 14:00:00", quantity: "-10", price: "115", commission: "-1", profit: "148", code: "C"),
            Row(symbol: "AAPL", time: "2028-12-28, 10:00:00", quantity: "10", price: "200", commission: "-1")
        ]
        let moments2028: [(String, Date, Bool, Int, TradeDate)] = [
            ("Sat Dec 30, 2028 2:00 PM", Self.day(2028, 12, 30).easternDate(hour: 14, minute: 0), false, 2028, Self.day(2028, 12, 30)),
            ("Sun Dec 31, 2028 8:50 PM", Self.day(2028, 12, 31).easternDate(hour: 20, minute: 50), false, 2028, Self.day(2028, 12, 31)),
            ("Mon Jan 1, 2029 9:10 PM", Self.day(2029, 1, 1).easternDate(hour: 21, minute: 10), true, 2029, Self.day(2029, 1, 2)),
            ("Tue Jan 2, 2029 11:00 AM", Self.day(2029, 1, 2).easternDate(hour: 11, minute: 0), true, 2029, Self.day(2029, 1, 2))
        ]
        for (label, now, satInCurrentYear, runningYear, expectedLast) in moments2028 {
            let (store, broker, _, root) = try await Self.makeStore(now: now, schedule: schedule2028)
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(await store.tradeHistory.importStatement(Self.statementData(
                rows2028, period: "December 1, 2028 - December 29, 2028", generated: "2028-12-30, 06:00:00 EST"
            )))
            try await Self.emitFill(
                broker: broker, store: store, id: "sat.dec30.2028", symbol: "AAPL", side: .sell,
                qty: 10, price: 210, at: satDec30, commission: 1, realized: 98
            )
            await store.navigate(to: .history)

            // This month & This year
            for period in [TradePeriod.thisMonth, .year(runningYear), .allTime] {
                store.tradeHistory.choose(period)
                let page = store.tradeHistory.viewModel(localizer: store.localizer)
                let wantCount: Int
                let wantRealized: Decimal
                switch period {
                case .allTime:
                    wantCount = 4; wantRealized = 246
                default:
                    wantCount = satInCurrentYear ? 1 : 3
                    wantRealized = satInCurrentYear ? 98 : 148
                }
                #expect(page.rowCount == wantCount, "\(label) \(period) page count=\(page.rowCount) expected \(wantCount)")
                #expect(page.tiles[0].value == KeelFormat.money(wantRealized, signed: true), "\(label) \(period) page realized=\(page.tiles[0].value)")
                #expect(page.days.upperBound == expectedLast, "\(label) \(period) page last=\(page.days.upperBound)")

                store.setSelection(nil)
                store.cards.open()
                let card = try #require(store.cards.model())
                #expect(card.page.card.v1 == "\(wantCount)", "\(label) \(period) card count=\(card.page.card.v1)")
                #expect(Decimal(string: String(card.page.card.amt)) == wantRealized, "\(label) \(period) card amt=\(card.page.card.amt)")
                store.cards.close()
            }
            // Years list from trade dates on both sides: [2029, 2028]
            let yearChoiceIDs = store.tradeHistory.viewModel(localizer: store.localizer).choices.compactMap {
                if case .year(let y) = $0.period { y } else { nil }
            }
            #expect(yearChoiceIDs == [2029, 2028] && store.cards.book.years == [2029, 2028], "\(label) years mismatch: page=\(yearChoiceIDs) card=\(store.cards.book.years)")
            await store.shutdown()
        }

        // (b) Weekday evening Dec 31, 2026 8:30 PM ET -> trade date Mon Jan 4, 2027 (Fri Jan 1 is holiday), NOT a weekend session!
        let thuEve = Self.day(2026, 12, 31).easternDate(hour: 20, minute: 30)
        let (store2, broker2, _, root2) = try await Self.makeStore(now: thuEve)
        defer { try? FileManager.default.removeItem(at: root2) }
        let rows2026: [Row] = [
            Row(symbol: "NVDA", time: "2026-12-10, 10:00:00", quantity: "10", price: "100", commission: "-1"),
            Row(symbol: "NVDA", time: "2026-12-15, 14:00:00", quantity: "-10", price: "110", commission: "-1", profit: "98", code: "C"),
            Row(symbol: "AAPL", time: "2026-12-30, 10:00:00", quantity: "10", price: "200", commission: "-1")
        ]
        #expect(await store2.tradeHistory.importStatement(Self.statementData(
            rows2026, period: "December 1, 2026 - December 30, 2026", generated: "2026-12-31, 06:00:00 EST"
        )))
        try await Self.emitFill(
            broker: broker2, store: store2, id: "thu.dec31.eve", symbol: "AAPL", side: .sell,
            qty: 10, price: 205, at: thuEve, commission: 1, realized: 48
        )
        await store2.navigate(to: .history)
        // Named day & trade date are BOTH Jan 4, 2027!
        store2.tradeHistory.choose(.thisMonth)
        let janPage = store2.tradeHistory.viewModel(localizer: store2.localizer)
        #expect(janPage.rowCount == 1 && janPage.tiles[0].value == "+48.00" && janPage.days.upperBound == Self.day(2027, 1, 4))
        store2.cards.open()
        let janCard = try #require(store2.cards.model())
        #expect(janCard.page.card.title == "January" && janCard.page.card.sub == "2027" && janCard.page.card.v1 == "1" && janCard.page.card.amt == 48 && janCard.page.card.date == "Jan 4, 2027")
        store2.cards.close()

        store2.tradeHistory.choose(.year(2026))
        let y2026Page = store2.tradeHistory.viewModel(localizer: store2.localizer)
        #expect(y2026Page.rowCount == 3 && y2026Page.tiles[0].value == "+98.00")
        store2.cards.open()
        let y2026Card = try #require(store2.cards.model())
        #expect(y2026Card.page.card.v1 == "3" && y2026Card.page.card.amt == 98 && y2026Card.page.card.date == "Dec 31, 2026")
        store2.cards.close()
        await store2.shutdown()
    }

    // MARK: - Part 4 Test 3: Ordinary weekday evening (Mon Dec 7, 2026 8:30 PM fill at Mon 9 PM and Tue 10 AM)

    @Test("A200 part 4 test 3: Mon Dec 7 8:30 PM fill on Mon 9 PM and Tue 10 AM — Today, This month, row time, curve left edge, and card")
    func part4Test3WeekdayEveningMonDec7() async throws {
        let monFillAt = Self.day(2026, 12, 7).easternDate(hour: 20, minute: 30)
        let rows: [Row] = [
            Row(symbol: "NVDA", time: "2026-12-03, 10:00:00", quantity: "10", price: "100", commission: "-1"),
            Row(symbol: "NVDA", time: "2026-12-04, 14:00:00", quantity: "-10", price: "110", commission: "-1", profit: "98", code: "C"),
            Row(symbol: "AAPL", time: "2026-12-07, 10:00:00", quantity: "10", price: "200", commission: "-1")
        ]
        for (label, now, expectedRowTime) in [
            ("Mon Dec 7 9:00 PM", Self.day(2026, 12, 7).easternDate(hour: 21, minute: 0), "Today, 8:30 PM"),
            ("Tue Dec 8 10:00 AM", Self.day(2026, 12, 8).easternDate(hour: 10, minute: 0), "Dec 7, 8:30 PM")
        ] {
            let (store, broker, _, root) = try await Self.makeStore(now: now)
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(await store.tradeHistory.importStatement(Self.statementData(
                rows, period: "December 1, 2026 - December 7, 2026", generated: "2026-12-07, 18:00:00 EST"
            )))
            try await Self.emitFill(
                broker: broker, store: store, id: "mon.eve", symbol: "AAPL", side: .sell,
                qty: 10, price: 206, at: monFillAt, commission: 1, realized: 58
            )
            _ = try await Self.seedPositionAndAccount(
                broker: broker, store: store, symbol: "NVDA", qty: 10, averagePrice: 100, marketPrice: 102, unrealized: 20, dayPnL: 58, netLiq: 100_058
            )
            await store.navigate(to: .history)

            // Today: counts tradeDate = Dec 8 -> holds the Mon 8:30 PM fill at BOTH moments!
            store.tradeHistory.choose(.today)
            let todayPage = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(todayPage.rowCount == 1 && todayPage.tiles[0].value == "+58.00", "\(label) Today page rows=\(todayPage.rowCount)")
            #expect(todayPage.row(0).time == expectedRowTime, "\(label) Today row time='\(todayPage.row(0).time)' expected '\(expectedRowTime)'")
            // Curve: evening-before trade stands at left edge (x == 0), never outside [0, 1].
            #expect(todayPage.steps.count == 1 && todayPage.steps[0].x == 0.0, "\(label) Today curve x=\(todayPage.steps.map(\.x))")

            store.cards.open()
            let todayCard = try #require(store.cards.model())
            #expect(todayCard.subject == .today && todayCard.page.card.v1 == "1", "\(label) Today card trades=\(todayCard.page.card.v1)")
            store.cards.close()

            // This month: Dec 1 ... Dec 8, counts all 4 trades (+156.00), curve in [0, 1], marking Dec 8 gives fill, marking Dec 7 gives only Dec 7 buy.
            store.tradeHistory.choose(.thisMonth)
            let monthPage = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(monthPage.rowCount == 4 && monthPage.tiles[0].value == "+156.00" && monthPage.days.upperBound == Self.day(2026, 12, 8),
                    "\(label) This month page rows=\(monthPage.rowCount) last=\(monthPage.days.upperBound)")
            #expect(monthPage.row(0).time == expectedRowTime, "\(label) This month row 0 time='\(monthPage.row(0).time)'")
            #expect(monthPage.steps.allSatisfy { $0.x >= 0 && $0.x <= 1 }, "\(label) This month curve out of bounds: \(monthPage.steps.map(\.x))")

            store.cards.open()
            let monthCard = try #require(store.cards.model())
            #expect(monthCard.subject == .month && monthCard.page.card.v1 == "4" && monthCard.page.card.amt == 156 && monthCard.page.card.date == "Dec 8, 2026")
            store.cards.close()

            // Marking Dec 8 gives the Mon 8:30 PM fill; marking Dec 7 does NOT.
            store.tradeHistory.mark(Self.day(2026, 12, 8)...Self.day(2026, 12, 8))
            let mark8 = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(mark8.rowCount == 1 && mark8.trade(0).time == monFillAt, "\(label) marked Dec 8 rows=\(mark8.rowCount)")
            store.tradeHistory.mark(Self.day(2026, 12, 7)...Self.day(2026, 12, 7))
            let mark7 = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(mark7.rowCount == 1 && mark7.trade(0).time != monFillAt, "\(label) marked Dec 7 should exclude Mon 8:30 PM fill")
            await store.shutdown()
        }
    }

    // MARK: - Part 4 Test 4: Fixed-seed 200 trades over 2 years x 60 moments across every period

    @Test("A200 part 4 test 4: 200 fixed-seed trades over 2 years x 60 moments — page and card agree for every period", .timeLimit(.minutes(2)))
    func part4Test4FixedSeed200Trades60Moments() throws {
        // Deterministic LCG with fixed seed so the 200 trades and 60 moments are 100% reproducible.
        struct Seeded {
            var state: UInt64 = 0xA200_2026_1227_0001
            mutating func next() -> UInt64 {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return state >> 16
            }
            mutating func int(in range: ClosedRange<Int>) -> Int {
                range.lowerBound + Int(next() % UInt64(range.count))
            }
        }
        var rng = Seeded()
        let schedule = SessionSchedule.usEquities
        let symbols = ["AAPL", "NVDA", "MSFT", "AMD", "TSLA"]
        let startDay = Self.day(2026, 1, 2)
        var trades: [RecordedTrade] = []
        var openQty: [String: Decimal] = [:]

        // 200 trades spread across 2026-01-02 .. 2028-02-28 with regular hours, weekday evenings (20:05..23:30), and weekends (after Dec 18, 2026).
        for idx in 0..<200 {
            let dayOffset = (idx * 780) / 200 + rng.int(in: 0...3)
            let calDay = startDay.addingCalendarDays(dayOffset)
            let bucket = rng.int(in: 0...9)
            let minute: Int = if calDay >= Self.day(2026, 12, 18), calDay.weekday == .saturday || calDay.weekday == .sunday {
                rng.int(in: 540...1_250)
            } else if bucket < 3 {
                rng.int(in: 1_205...1_410) // evening after 8:00 PM ET
            } else {
                rng.int(in: 575...955) // regular hours
            }
            let moment = calDay.easternDate(minuteOfDay: minute, second: idx % 60)
            let td = schedule.tradeDate(at: moment)
            let sym = symbols[rng.int(in: 0...(symbols.count - 1))]
            let held = openQty[sym, default: 0]
            let isSell = held > 0 && rng.int(in: 0...1) == 1
            let qty = Decimal(isSell ? -10 : 10)
            let price = Decimal(100 + rng.int(in: 0...80))
            let profit: Decimal? = isSell ? Decimal(rng.int(in: -150...250)) : nil
            openQty[sym] = held + qty
            trades.append(RecordedTrade(
                account: Self.account,
                contract: RecordedContract(symbol: sym),
                time: moment,
                tradeDate: td,
                signedQuantity: qty,
                price: price,
                amount: -qty * price,
                commission: Decimal(-1),
                realizedProfit: profit,
                codes: [isSell ? "C" : "O"],
                number: idx
            ))
        }

        // 60 moments spanning regular days, weekday evenings, weekends, holidays, month turns, and year turns.
        var moments: [Date] = [
            Self.day(2026, 12, 7).easternDate(hour: 21, minute: 0),
            Self.day(2026, 12, 18).easternDate(hour: 20, minute: 30),
            Self.day(2026, 12, 25).easternDate(hour: 11, minute: 0),
            Self.day(2026, 12, 26).easternDate(hour: 14, minute: 0),
            Self.day(2026, 12, 27).easternDate(hour: 20, minute: 30),
            Self.day(2026, 12, 27).easternDate(hour: 21, minute: 30),
            Self.day(2026, 12, 31).easternDate(hour: 20, minute: 30),
            Self.day(2027, 1, 30).easternDate(hour: 14, minute: 0),
            Self.day(2027, 1, 31).easternDate(hour: 20, minute: 50),
            Self.day(2027, 1, 31).easternDate(hour: 21, minute: 10),
            Self.day(2027, 12, 31).easternDate(hour: 20, minute: 30),
            Self.day(2028, 1, 1).easternDate(hour: 14, minute: 0)
        ]
        while moments.count < 60 {
            let off = rng.int(in: 30...790)
            let min = rng.int(in: 0...1_435)
            moments.append(startDay.addingCalendarDays(off).easternDate(minuteOfDay: min))
        }

        let localizer = Localizer(language: .english)
        let dummyAccount = CardAccount(positions: [], dayResult: 10, netLiquidation: 10_010)
        let sortedAll = trades.sorted { $0.time > $1.time }

        for moment in moments {
            let soFar = sortedAll.filter { $0.time <= moment }
            guard !soFar.isEmpty else { continue }
            var content = TradeHistory.Content()
            content.account = Self.account
            content.trades = soFar
            let htKey = HistoryTradesKey(revision: 1, fills: [])
            let ht = HistoryTrades(content: content, key: htKey)
            let td = schedule.tradeDate(at: moment)
            let named = schedule.namedDay(at: moment)
            let calDay = EasternWallTime(date: moment).calendarDate
            let book = CardBook(trades: soFar, now: moment, schedule: schedule)
            let words = CardWords(localizer: localizer, today: td, namedDay: named, schedule: schedule) { "\($0) Inc." }

            // Check every period: allTime, today, thisMonth, lastThreeMonths, every year in book, and a chosen dates range.
            var periods: [TradePeriod] = [.allTime, .today, .thisMonth, .lastThreeMonths]
            periods += book.years.map { .year($0) }
            let dEnd = named
            let dStart = dEnd.addingCalendarDays(-45)
            periods.append(.dates(dStart...dEnd))

            // Verify years list matches on both sides.
            #expect(ht.sums.years.map(\.year) == book.years, "moment \(moment): years mismatch page=\(ht.sums.years.map(\.year)) card=\(book.years)")

            for period in periods {
                var state = HistoryPageState()
                state.period = period
                let vmKey = HistoryViewModelKey(
                    trades: htKey, query: "", state: state, tradeDate: td, today: named, localToday: calDay, calendarDay: calDay,
                    holdings: .notConnected, cost: nil, localizer: localizer
                )
                let vm = HistoryViewModel(content: content, trades: ht, key: vmKey, localizer: localizer)
                #expect(vm.steps.allSatisfy { $0.x >= 0 && $0.x <= 1 }, "moment \(moment) \(period): step x out of bounds")

                let pageTrades = (0..<vm.rowCount).map { vm.trade($0) }
                let pageSum = TradeSum(pageTrades)
                let pageIDs = Set(pageTrades.map(\.id))

                let result = book.facts(period: period, account: dummyAccount)
                if period == .today {
                    let facts = try result.get()
                    if case .trades(let cardCount) = facts.lines[0] {
                        #expect(cardCount == pageSum.count, "moment \(moment) today count card=\(cardCount) page=\(pageSum.count)")
                    }
                } else if pageSum.count == 0 {
                    #expect(result == .failure(.noTrades), "moment \(moment) \(period) expected noTrades on card")
                } else {
                    let facts = try result.get()
                    let cardPage = words.page(facts, style: .chart, choices: CardChoices(), isPaper: false, now: moment)
                    #expect(cardPage.card.v1 == "\(pageSum.count)", "moment \(moment) \(period) count card=\(cardPage.card.v1) page=\(pageSum.count)")
                    #expect(facts.amount == (pageSum.realized ?? 0), "moment \(moment) \(period) realized card=\(facts.amount) page=\(pageSum.realized ?? 0)")
                    #expect(cardPage.card.date == words.day(vm.days.upperBound), "moment \(moment) \(period) lastDay card='\(cardPage.card.date)' page='\(words.day(vm.days.upperBound))'")
                    let countedRange = facts.firstDay!...facts.lastDay
                    let cardIDs = Set(book.trades.filter { countedRange.contains($0.tradeDate) }.map(\.id))
                    #expect(cardIDs == pageIDs, "moment \(moment) \(period) IDs mismatch")
                }

                // Single-day marking on the curve matches the rows below for the last trade day in the period.
                if let markDay = vm.tradeDays.last, vm.days.lowerBound < vm.days.upperBound {
                    var markedState = state
                    markedState.marked = markDay...markDay
                    let markedVM = HistoryViewModel(
                        content: content, trades: ht,
                        key: HistoryViewModelKey(
                            trades: htKey, query: "", state: markedState, tradeDate: td, today: named, localToday: calDay, calendarDay: calDay,
                            holdings: .notConnected, cost: nil, localizer: localizer
                        ),
                        localizer: localizer
                    )
                    let expectedMarked = pageTrades.filter { min(vm.days.upperBound, max(vm.days.lowerBound, $0.tradeDate)) == markDay }
                    let markedIDs = Set((0..<markedVM.rowCount).map { markedVM.trade($0).id })
                    #expect(markedIDs == Set(expectedMarked.map(\.id)), "moment \(moment) \(period) mark \(markDay) mismatch")
                }
            }
        }
    }

    // MARK: - Addition to Part 4: Today is always the running trade date; 4-place parity on Sat Dec 26 + Fri 8:30 PM vs Filled

    @Test("A200 part 4 addition: Sat Dec 26 1 PM closing sale matches across History Today, cards, Filled tab, and Realized today; Fri 8:30 PM fill is in History Today and Card Today on Saturday but not in Filled", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func part4AdditionWeekendTodayAndFilled(language: AppLanguageChoice) async throws {
        let satDec26_2PM = Self.day(2026, 12, 26).easternDate(hour: 14, minute: 0)
        let satDec26_1PM = Self.day(2026, 12, 26).easternDate(hour: 13, minute: 0)
        let friDec25_830PM = Self.day(2026, 12, 25).easternDate(hour: 20, minute: 30)
        let sunDec27_830PM = Self.day(2026, 12, 27).easternDate(hour: 20, minute: 30)

        // Part A: Saturday Dec 26, 2026 2:00 PM — a 1:00 PM sale closes a position.
        // Compare trade count and realized result across all four places:
        // (1) History with Today, (2) Card Today (trades) + Card This month / All time (realized amount),
        // (3) Portfolio tab Filled, (4) Realized today in the head of Portfolio.
        do {
            let (store, broker, _, root) = try await Self.makeStore(now: satDec26_2PM, language: language)
            defer { try? FileManager.default.removeItem(at: root) }
            try await Self.emitFill(
                broker: broker, store: store, id: "sat.close", symbol: "NVDA", side: .sell,
                qty: 10, price: 120, at: satDec26_1PM, commission: 1, realized: 198
            )
            await broker.emit(.positionsUpdated(accountId: OtherMarketBroker.accountId, positions: []))
            await broker.emit(.accountUpdated(try AccountFigures(
                accountId: OtherMarketBroker.accountId,
                netLiquidation: 100_250,
                dayPnL: 250,
                unrealizedPnL: 52,
                realizedPnL: 198,
                excessLiquidity: 50_000,
                buyingPower: 100_250,
                initialMargin: 0,
                maintenanceMargin: 0,
                cash: 100_250,
                stockMarketValue: 0,
                optionMarketValue: 0,
                equityWithLoan: 100_250,
                availableFunds: 100_250,
                leverage: 0,
                dayTradesRemaining: 3
            )))
            await store.flushBrokerEvents()

            // (1) History with Today
            await store.navigate(to: .history)
            store.tradeHistory.choose(.today)
            let historyToday = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(historyToday.rowCount == 1, "[\(language)] History Today count=\(historyToday.rowCount)")
            #expect(historyToday.tiles[0].value == "+198.00", "[\(language)] History Today realized='\(historyToday.tiles[0].value)'")
            #expect(historyToday.tiles[3].value == "1", "[\(language)] History Today tile trades='\(historyToday.tiles[3].value)'")

            // (2) Card Today (count = 1, amount = day result +250.00) and Card This month / All time (count = 1, realized = +198.00)
            store.cards.open(about: .today)
            let todayCard = try #require(store.cards.model())
            #expect(todayCard.subject == .today)
            #expect(todayCard.page.card.v1 == "1", "[\(language)] Card Today trades='\(todayCard.page.card.v1)'")
            #expect(todayCard.page.card.amt == 250.0, "[\(language)] Card Today day result=\(todayCard.page.card.amt)")
            store.cards.close()

            for periodSubject in [CardSubject.month, .allTime] {
                store.cards.open(about: periodSubject)
                let periodCard = try #require(store.cards.model())
                #expect(periodCard.subject == periodSubject)
                #expect(periodCard.page.card.v1 == "1", "[\(language)] Card \(periodSubject) trades='\(periodCard.page.card.v1)'")
                #expect(periodCard.page.card.amt == 198.0 && periodCard.page.card.num.joined() == "+198.00",
                        "[\(language)] Card \(periodSubject) realized='\(periodCard.page.card.num.joined())'")
                store.cards.close()
            }

            // (3) Portfolio tab Filled
            await store.navigate(to: .portfolio)
            store.selectPortfolioTab(.filled)
            let pf = await store.portfolioViewModel()
            #expect(pf.filledTab.daySections.count == 1 && pf.filledTab.daySections[0].rows.count == 1,
                    "[\(language)] Filled rows=\(pf.filledTab.daySections.flatMap(\.rows).count)")
            #expect(store.shownFillGroups.count == 1 && store.shownFillGroups[0].rows.count == 1)
            #expect(store.shownFillGroups[0].totalRealizedPnL == 198.0)
            #expect(pf.filledTab.daySections[0].realizedSubtotalText.contains("+198.00"),
                    "[\(language)] Filled realizedSubtotal='\(pf.filledTab.daySections[0].realizedSubtotalText)'")

            // (4) Realized today in the head of Portfolio
            let header = store.accountHeaderViewModel()
            let realizedTile = try #require(header.tiles.first { $0.id == .realizedPnL })
            #expect(realizedTile.caption == store.localizer.string("account.realizedToday"),
                    "[\(language)] Header caption='\(realizedTile.caption)'")
            #expect(realizedTile.formattedValue == "+198.00",
                    "[\(language)] Header Realized today='\(realizedTile.formattedValue)'")

            await store.shutdown()
        }

        // Part B: Friday 8:30 PM fill (tradeDate = Mon Dec 28) looked at on Saturday Dec 26 2:00 PM
        // and Sunday Dec 27 8:30 PM: History Today and Card Today count it (running trade date),
        // while Portfolio tab Filled does NOT (Filled resets at midnight New York).
        do {
            let (store, broker, clock, root) = try await Self.makeStore(now: satDec26_2PM, language: language)
            defer { try? FileManager.default.removeItem(at: root) }
            try await Self.emitFill(
                broker: broker, store: store, id: "fri.eve.fill", symbol: "AAPL", side: .sell,
                qty: 10, price: 210, at: friDec25_830PM, commission: 1, realized: 75
            )
            await broker.emit(.accountUpdated(try AccountFigures(
                accountId: OtherMarketBroker.accountId,
                netLiquidation: 100_075,
                dayPnL: 75,
                unrealizedPnL: 0,
                realizedPnL: 75,
                excessLiquidity: 50_000,
                buyingPower: 100_075,
                initialMargin: 0,
                maintenanceMargin: 0,
                cash: 100_075,
                stockMarketValue: 0,
                optionMarketValue: 0,
                equityWithLoan: 100_075,
                availableFunds: 100_075,
                leverage: 0,
                dayTradesRemaining: 3
            )))
            await store.flushBrokerEvents()

            await store.navigate(to: .history)
            store.tradeHistory.choose(.today)
            let satHistoryToday = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(satHistoryToday.rowCount == 1 && satHistoryToday.tiles[0].value == "+75.00" && satHistoryToday.trade(0).time == friDec25_830PM,
                    "[\(language)] Sat History Today must include Fri 8:30 PM fill: rows=\(satHistoryToday.rowCount)")
            store.cards.open(about: .today)
            #expect(store.cards.model()?.page.card.v1 == "1", "[\(language)] Sat Card Today must include Fri 8:30 PM fill")
            store.cards.close()

            // Filled tab does NOT include Friday 8:30 PM on Saturday (begins anew at midnight New York).
            #expect(store.shownFills.isEmpty, "[\(language)] Sat Filled must exclude Fri 8:30 PM fill")
            let satPF = await store.portfolioViewModel()
            #expect(satPF.filledTab.daySections.isEmpty, "[\(language)] Sat Filled tab sections must be empty")

            // Add a Saturday 1:00 PM fill too: History Today & Card Today hold both (2, +273.00); Filled holds only Saturday's (1, +198.00).
            try await Self.emitFill(
                broker: broker, store: store, id: "sat.afternoon.fill", symbol: "NVDA", side: .sell,
                qty: 10, price: 120, at: satDec26_1PM, commission: 1, realized: 198
            )
            let satHistoryBoth = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(satHistoryBoth.rowCount == 2 && satHistoryBoth.tiles[0].value == "+273.00",
                    "[\(language)] Sat History Today both fills: rows=\(satHistoryBoth.rowCount) realized='\(satHistoryBoth.tiles[0].value)'")
            store.cards.open(about: .today)
            #expect(store.cards.model()?.page.card.v1 == "2", "[\(language)] Sat Card Today both fills")
            store.cards.close()
            #expect(store.shownFills.count == 1 && store.shownFillGroups[0].totalRealizedPnL == 198.0,
                    "[\(language)] Sat Filled holds only Sat 1 PM fill")

            // Advance to Sunday Dec 27 8:30 PM (still weekend session, tradeDate still Mon Dec 28):
            // History Today & Card Today still hold both weekend fills (2, +273.00); Filled is empty (newYorkDay = Dec 27).
            clock.advance(by: .seconds(sunDec27_830PM.timeIntervalSince(clock.now)))
            let sunHistoryToday = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(sunHistoryToday.rowCount == 2 && sunHistoryToday.tiles[0].value == "+273.00",
                    "[\(language)] Sun 8:30 PM History Today holds both weekend fills: rows=\(sunHistoryToday.rowCount)")
            store.cards.open(about: .today)
            #expect(store.cards.model()?.page.card.v1 == "2", "[\(language)] Sun 8:30 PM Card Today holds both weekend fills")
            store.cards.close()
            #expect(store.shownFills.isEmpty, "[\(language)] Sun 8:30 PM Filled is empty after midnight")

            await store.shutdown()
        }
    }
}
