import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate

/// `PLAN.md` A140 ("The words"): unified frozen-price time across every surface, sub-$1 and option-strike formatting,
/// singular/plural grammar, consistent bilingual terms, Chinese VoiceOver separators, and dead-key removal.
@MainActor
@Suite("KeelCore A140 — The words")
struct StepA140WordsTests {
    // Chinese literals written with escapes per RULES.md (English meaning in comments).
    private static let zhET = "\u{7F8E}\u{4E1C}"                          // ET
    private static let zhFrom = "\u{81EA}"                                // since
    private static let zhFrozenSince152 = "\(zhET) 1:52 PM \u{8D77}\u{51BB}\u{7ED3}" // Frozen since 1:52 PM ET
    private static let zhComma = "\u{3001}"                               // enumeration comma
    private static let zhSemicolon = "\u{FF1B}"                           // fullwidth semicolon

    private func makeStore(language: AppLanguageChoice = .english) async throws -> (KeelStore, SimulatedBroker, TestClock, URL) {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a140-core")
        let disk = try DiskStore(rootDirectory: root)
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        let store = try KeelStore(broker: broker, simulationControl: broker, clock: clock, diskStore: disk, effects: .silent())
        try await store.start()
        if language != .english {
            try await store.setLanguage(language)
        }
        for _ in 0..<25 { await store.flushBrokerEvents() }
        return (store, broker, clock, root)
    }

    // MARK: 1 — Unified frozen-price time (hours & minutes with ET, no seconds, clean ZH spacing)

    @Test("Frozen time uses one format (1:52 PM ET / ET 1:52 PM, no seconds) on every surface", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func unifiedFrozenTime(_ language: AppLanguageChoice) async throws {
        let (store, _, clock, root) = try await makeStore(language: language)
        defer { try? FileManager.default.removeItem(at: root) }

        let isZh = language == .simplifiedChinese
        let expectedTime = isZh ? "\(Self.zhET) 1:52 PM" : "1:52 PM ET"
        let expectedLine = isZh ? Self.zhFrozenSince152 : "Frozen since 1:52 PM ET"
        let badZhSpace = "\(Self.zhFrom) \(Self.zhET)" // "zi <space> meidong" CJK-space-CJK bug

        // Load Trade chart bars and depth while connected before dropping the connection.
        let chartBox = ChartBox(x: 0, y: 0, width: 900, height: 420)
        await store.selectSymbol("NVDA", page: .trade)
        store.selectTradeDetailTab(.book)
        store.setTradeChartVisible(chartBox)
        for _ in 0..<2 {
            store.syncTradeDetailNeeds(isVisible: true)
            await store.market.settled()
        }
        await store.flushBrokerEvents()

        await store.setSimulatedConnection(up: false)
        for _ in 0..<10 { await store.flushBrokerEvents() }
        #expect(!store.connectionState.isConnected)

        // Portfolio tab bar, Account header, Watchlist, Trade detail, Trade header, Trade last-price tag
        let portfolio = await store.portfolioViewModel()
        let header = store.accountHeaderViewModel()
        let watchlist = await store.watchlistViewModel()
        let detail = await store.tradeDetailViewModel()
        let chart = await store.tradeChartViewModel(box: chartBox)

        #expect(portfolio.frozenText == expectedLine, "Portfolio tab row: \(portfolio.frozenText ?? "nil")")
        #expect(header.freshnessStamp == expectedLine, "Account header: \(header.freshnessStamp)")
        #expect(watchlist.frozenText == expectedLine, "Watchlist: \(watchlist.frozenText ?? "nil")")
        #expect(detail.book.bannerNotes.first == expectedLine, "Trade detail: \(detail.book.bannerNotes)")
        #expect(chart.quoteHeader.frozenText == expectedLine, "Trade header: \(chart.quoteHeader.frozenText ?? "nil")")
        let tagTip = try #require(chart.lastPriceTag?.tooltip)
        #expect(tagTip.contains(expectedTime) && !tagTip.contains(":00") && !tagTip.contains(badZhSpace), "Chart tag tip: \(tagTip)")

        // Peek head (single position & multi-position)
        store.openPeek()
        await store.navigate(to: .portfolio)
        store.setSelection(.position(id: "AAPL"))
        let peekCol = try #require(store.peekPanelViewModel().head.quoteColumn)
        #expect(peekCol.timeText == expectedTime, "Peek quote column time: \(peekCol.timeText)")
        store.setT17SelectionAndMulti(selection: .position(id: "AAPL"), multiIds: ["AAPL", "NVDA"])
        #expect(store.peekPanelViewModel().head.eyebrowMuted == expectedLine, "Peek multi eyebrow: \(store.peekPanelViewModel().head.eyebrowMuted)")

        // Market strip frozenTooltip and noPrices.help
        let strip = store.marketStrip
        let stripTip = try #require(strip.frozenTooltip)
        #expect(stripTip.contains(expectedTime) && !stripTip.contains(":00") && !stripTip.contains(badZhSpace), "Strip tip: \(stripTip)")
        let noPriceStrip = MarketStripViewModel.build(
            settings: store.settings, timestamp: clock.now, replayMoment: nil, instruments: [:], isConnected: true,
            noPricesSince: clock.now, schedule: store.marketSchedule, localizer: store.localizer
        )
        let noPriceTip = try #require(noPriceStrip.frozenTooltip)
        #expect(noPriceTip.contains(expectedTime) && !noPriceTip.contains(":00") && !noPriceTip.contains(badZhSpace), "No-prices tip: \(noPriceTip)")

        // Notifications / Alerts frozen line & connection-lost notification body
        let notifVM = NotificationsViewModel(store: store)
        let alertsLine = try #require(notifVM.alertsFrozenText)
        #expect(alertsLine.contains(expectedTime) && !alertsLine.contains(":00") && !alertsLine.contains(badZhSpace), "Alerts frozen: \(alertsLine)")
        let connNotice = try #require(store.notificationEntries.map(\.item).first { $0.kind == .connection })
        let connBody = store.engineText.body(of: connNotice)
        #expect(connBody.contains(expectedTime) && !connBody.contains(":00") && !connBody.contains(badZhSpace), "Outage notice body: \(connBody)")

        // Order ticket frozen mark help
        let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
        let ticketEnv = try #require(store.orderTicketEnvironment(for: nvda))
        let ticketVM = OrderTicketViewModel(draft: OrderTicketViewModel.freshDraft(side: .buy, environment: ticketEnv), environment: ticketEnv)
        let ticketHelp = try #require(ticketVM.header.marks.first { $0.title == store.localizer.string("phrase.frozen") }?.help)
        #expect(ticketHelp.contains(expectedTime) && !ticketHelp.contains(":00") && !ticketHelp.contains(badZhSpace), "Ticket frozen help: \(ticketHelp)")

        // Option chain notice and tooltip (no seconds, no doubled ET / meidong)
        var chainEnv = try OptionsFixture.environment(language: store.localizer.language)
        chainEnv.frozenSince = clock.now
        let chainHeader = OptionChainViewModel(environment: chainEnv).header
        let chainNotice = try #require(chainHeader.notices.first?.text)
        let chainHelp = try #require(chainHeader.noticeHelps[chainNotice])
        #expect(chainNotice == expectedLine, "Option chain notice: \(chainNotice)")
        #expect(chainHelp.contains(expectedTime) && !chainHelp.contains(":00"), "Option chain help: \(chainHelp)")
        #expect(!chainHelp.contains("ET ET") && !chainHelp.contains("\(Self.zhET) \(Self.zhET)"), "Doubled ET in chain help: \(chainHelp)")

        // Standing help in Chinese must not put a space between zi and meidong
        let standingHelp = store.localizer.standingHelp(QuoteStanding(since: clock.now, reason: .otherSession), now: clock.now)
        #expect(standingHelp.contains(expectedTime) && !standingHelp.contains(badZhSpace), "Standing help: \(standingHelp)")

        // Multi-day freeze includes the day and does not double ET
        let nextDay = clock.now.addingTimeInterval(86_400)
        var nextDayEnv = try OptionsFixture.environment(language: store.localizer.language)
        nextDayEnv.now = nextDay
        nextDayEnv.frozenSince = clock.now
        let nextDayNotice = try #require(OptionChainViewModel(environment: nextDayEnv).header.notices.first?.text)
        let nextDayHelp = try #require(OptionChainViewModel(environment: nextDayEnv).header.noticeHelps[nextDayNotice])
        #expect(nextDayNotice.contains(isZh ? "12\u{6708}4\u{65E5}" : "Dec 4"), "Multi-day notice: \(nextDayNotice)")
        #expect(!nextDayHelp.contains("ET ET") && !nextDayHelp.contains("\(Self.zhET) \(Self.zhET)"), "Multi-day help: \(nextDayHelp)")

        await store.shutdown()
    }

    // MARK: 2 — Sub-$1 4-decimal prices & option strike formatting

    @Test("Sub-$1 stock prices keep 4 decimals and option strikes never round or insert commas")
    func subDollarPricesAndStrikes() async throws {
        // AlertEvaluator.stockNearStrike with half-dollar and 4-digit strikes
        let halfStrikeOpt = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 192.5, right: .call)
        let halfRule = try AlertRule(
            id: "strike-half", subject: .option(contract: halfStrikeOpt, position: nil),
            condition: AlertCondition(kind: .stockNearStrike, parameters: [.value: .number(2.0)]),
            repeatRule: .everyTime, hours: .allSessions, createdAt: TestClock.canonicalNow,
            lastEvaluatedValue: 180.0
        )
        let snapHalf = AlertMarketSnapshot(
            timestamp: TestClock.canonicalNow,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 192.0, previousClose: 190.0, feedKind: .live)]
        )
        let afterHalf = AlertEvaluator.evaluate(state: AlertEngineState(rules: [halfRule]), snapshot: snapHalf).state
        let statusHalf = AlertEvaluator.statusLine(for: afterHalf.rules[0], snapshot: snapHalf)
        #expect(statusHalf.contains("192.5") && !statusHalf.contains("193"), "Half strike status: \(statusHalf)")

        let bigStrikeOpt = try Contract.option(underlying: "BKNG", expiry: "20261218", strike: 1_000, right: .call)
        let bigRule = try AlertRule(
            id: "strike-big", subject: .option(contract: bigStrikeOpt, position: nil),
            condition: AlertCondition(kind: .stockNearStrike, parameters: [.value: .number(2.0)]),
            repeatRule: .everyTime, hours: .allSessions, createdAt: TestClock.canonicalNow,
            lastEvaluatedValue: 900.0
        )
        let snapBig = AlertMarketSnapshot(
            timestamp: TestClock.canonicalNow,
            quotesBySymbol: ["BKNG": Quote(symbol: "BKNG", last: 1_005.0, previousClose: 990.0, feedKind: .live)]
        )
        let afterBig = AlertEvaluator.evaluate(state: AlertEngineState(rules: [bigRule]), snapshot: snapBig).state
        let statusBig = AlertEvaluator.statusLine(for: afterBig.rules[0], snapshot: snapBig)
        #expect(statusBig.contains("1000") && !statusBig.contains("1,000"), "4-digit strike status: \(statusBig)")

        // TradingPhrases.legName with quarter-dollar and 4-digit strikes
        let phrases = TradingPhrases(localizer: .english, now: TestClock.canonicalNow)
        let qLeg = StrategyLeg.option(right: .call, strike: 192.25, quantity: 1, expiryId: "20261218", symbol: "NVDA")
        let bigLeg = StrategyLeg.option(right: .put, strike: 1_000, quantity: 1, expiryId: "20261218", symbol: "BKNG")
        #expect(phrases.legName(qLeg).contains("192.25") && !phrases.legName(qLeg).contains("192.3"), "\(phrases.legName(qLeg))")
        #expect(phrases.legName(bigLeg).contains("1000") && !phrases.legName(bigLeg).contains("1,000"), "\(phrases.legName(bigLeg))")

        // MarketStripViewModel sub-$1 stock
        let penny = try Contract.stock("PENN")
        var settings = KeelSettings()
        settings.marketStripSymbols = ["PENN"]
        let strip = MarketStripViewModel.build(
            settings: settings,
            timestamp: TestClock.canonicalNow,
            replayMoment: nil,
            instruments: ["PENN": MarketStripInstrument(
                contract: penny,
                quote: Quote(symbol: "PENN", last: 0.4325, bid: 0.4320, ask: 0.4330, previousClose: 0.4200, feedKind: .live),
                chart: []
            )],
            isConnected: true,
            schedule: .usEquities,
            localizer: .english
        )
        let item = try #require(strip.items.first)
        #expect(item.formattedLast == "0.4325" && item.decimals == 4, "\(item.formattedLast), dp=\(item.decimals)")

        // ComboMarket rows & PeekStageLevel & AlertKindCatalog option mid below $1
        let (store, broker, _, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let combo = ComboMarket(legs: [
            ComboMarket.Leg(contract: penny, side: .buy, ratio: 100, quote: Quote(symbol: "PENN", bid: 0.4325, ask: 0.4375))
        ])
        let legRow = try #require(store.rows(of: combo).last)
        #expect(legRow.value == "0.4325 \u{00D7} 0.4375", "\(legRow.value)")

        let level = PeekRailLevel(id: "p", price: 0.4325, label: "Last")
        #expect(level.priceText == "0.4325", "\(level.priceText)")

        let optMidCtx = AlertSubjectContext(
            subject: .option(contract: halfStrikeOpt, position: nil),
            optionQuote: Quote(symbol: "NVDA", bid: 0.450, ask: 0.460)
        )
        let optHint = AlertKindCatalog().nowText(for: .optionPriceAbove, parameters: AlertParameterValues(), context: optMidCtx)
        #expect(optHint == "midpoint now 0.455", "\(optHint)")

        // SimulatedBroker validation error on sub-$1 stock keeps 4 decimals
        let aapl = try #require(store.equityOrIndexContract(forSymbol: "AAPL"))
        await broker.setPriceOverride(0.4325, for: aapl)
        do {
            _ = try await broker.placeOrder(BrokerOrderRequest(
                contract: aapl, side: .buy, orderType: "STP", quantity: 10, auxPrice: 0.4000
            ))
            Issue.record("Expected buy stop below market to be rejected")
        } catch BrokerError.invalidOrderRequest(let reason) {
            #expect(reason.contains("0.4300"), "\(reason)")
        }

        await store.shutdown()
    }

    // MARK: 3 — Singular / plural grammar & Chinese semicolon

    @Test("Singular and plural wording holds for 1 order, 1 share, and 1 day in English and Chinese")
    func singularPluralWording() async throws {
        // CancelOrderAlerts.all with 1 added order and with 2 added orders in Chinese
        let oneAdded = CancelOrderAlerts.all(count: 2, added: ["Buy 100 NVDA"], localizer: .english)
        #expect(oneAdded.message.contains("has been added") && !oneAdded.message.contains("orders have been added"), "\(oneAdded.message)")
        let twoAddedZh = CancelOrderAlerts.all(
            count: 3, added: ["A", "B"], localizer: Localizer(language: .simplifiedChinese)
        )
        #expect(twoAddedZh.message.contains("A\(Self.zhSemicolon)B") && !twoAddedZh.message.contains("; "), "\(twoAddedZh.message)")

        // OrderTicketPresentation: 1 share in wholeShares, riskSum, displaySize, and shareOfPosition
        let nvda = try Contract.stock("NVDA")
        let quote = Quote(symbol: "NVDA", last: 185.00, bid: 184.99, ask: 185.01, previousClose: 183.00, feedKind: .live)
        let oneHeld = try Position(accountId: .sample, contract: nvda, quantity: 1, averagePrice: 180.00, marketPrice: 185.00)
        let env = OrderTicketEnvironment(
            contract: nvda, quote: quote, position: oneHeld,
            account: try TradingFixture.account(),
            now: TestClock.canonicalNow, localizer: .english
        )

        var dollarDraft = OrderTicketViewModel.freshDraft(side: .buy, menuType: .limit, environment: env)
        dollarDraft.limitPrice = 185.00
        dollarDraft.sizeMode = .dollars
        dollarDraft.dollarAmount = 200.00
        let dollarVM = OrderTicketViewModel(draft: dollarDraft, environment: env)
        let dollarNote = try #require(dollarVM.size.line?.text)
        #expect(dollarNote == "= 1 share. Whole shares only.", "\(dollarNote)")

        var riskDraft = OrderTicketViewModel.freshDraft(side: .buy, menuType: .limit, environment: env)
        riskDraft.limitPrice = 185.00
        riskDraft.sizeMode = .riskDollars
        riskDraft.riskDollars = 10.00
        riskDraft.hasBracket = true
        riskDraft.bracketStopPrice = 175.00
        let riskVM = OrderTicketViewModel(draft: riskDraft, environment: env)
        let riskNote = try #require(riskVM.size.line?.text)
        #expect(riskNote.hasSuffix("= 1 share") && !riskNote.contains("1 shares"), "\(riskNote)")

        var icebergDraft = OrderTicketViewModel.freshDraft(side: .buy, menuType: .limit, environment: env)
        icebergDraft.limitPrice = 185.00
        icebergDraft.quantity = 10
        icebergDraft.displaySize = 1
        let icebergVM = OrderTicketViewModel(draft: icebergDraft, environment: env)
        #expect(icebergVM.more.displaySize.help == "The book shows 1 share at a time.", "\(icebergVM.more.displaySize.help)")

        var pctDraft = OrderTicketViewModel.freshDraft(side: .sell, menuType: .limit, environment: env)
        pctDraft.limitPrice = 185.00
        var pctVM = OrderTicketViewModel(draft: pctDraft, environment: env)
        pctVM.type("100%", in: .size)
        _ = pctVM.commit(.size)
        let pctHelp = pctVM.size.field.help
        #expect(pctHelp == "100% of 1 share" && !pctHelp.contains("1 shares"), "\(pctHelp)")

        // NotificationsViewModel empty state and footer for 1-day retention
        let (store, _, _, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var oneDay = store.settings
        oneDay.notificationRetentionDays = 1
        store.adoptSettings(oneDay)
        let notifVM = NotificationsViewModel(store: store)
        notifVM.chooseCategory(.all)
        #expect(notifVM.pageEmptyText == "No notifications of this kind in the last 1 day.", "\(notifVM.pageEmptyText)")
        #expect(
            notifVM.readerFooter == "Deleting a notification never deletes the trade. Notifications are kept on this Mac for 1 day.",
            "\(notifVM.readerFooter)"
        )

        // became.all.noneOne exists and is singular
        #expect(Localizer.english.string("became.all.noneOne") == "Cancel All: the order does not work any more.")
        await store.shutdown()
    }

    // MARK: 4 — Consistent terminology, Chinese VoiceOver list separators, and zero dead keys

    @Test("Consistent English and Chinese terminology, Chinese VoiceOver separators, and removal of 20 dead keys")
    func terminologyVoiceOverAndDeadKeys() throws {
        let en = Localizer.english
        let zh = Localizer(language: .simplifiedChinese)

        // English consistency
        #expect(en.string("portfolio.resetColumns") == "Reset to Default")

        // Chinese terminology consistency
        #expect(zh.string("notice.statement.done") == "\u{62A5}\u{8868}\u{5DF2}\u{5BFC}\u{5165}")                 // statement imported
        #expect(zh.string("notice.statement.failed") == "\u{62A5}\u{8868}\u{672A}\u{5BFC}\u{5165}")               // statement not imported
        #expect(zh.string("sent.fact.notWrittenDown").contains("\u{201C}\u{6302}\u{5355}\u{201D}"))               // "Orders" tab = guadan
        #expect(zh.string("notice.found.text").contains("\u{201C}\u{6302}\u{5355}\u{201D}"))                      // "Orders" tab = guadan
        #expect(zh.string("portfolio.column.day") == "\u{5F53}\u{65E5}\u{76C8}\u{4E8F}")                          // Day P&L
        #expect(zh.string("portfolio.column.dayp") == "\u{5F53}\u{65E5}\u{76C8}\u{4E8F} %")                       // Day P&L %
        #expect(zh.string("portfolio.column.range") == "\u{65E5}\u{5185}\u{533A}\u{95F4}")                        // Day Range
        #expect(zh.string("portfolio.columnGroup.shortSelling") == "\u{878D}\u{5238}\u{505A}\u{7A7A}")            // Short Selling
        #expect(zh.string("portfolio.column.sht") == "\u{53EF}\u{878D}\u{5238}")                                  // Shortable
        #expect(zh.string("portfolio.column.shs") == "\u{53EF}\u{878D}\u{5238}\u{80A1}\u{6570}")                  // Shortable Shares
        #expect(zh.string("portfolio.column.thr.help").contains("\u{7F8E}\u{4E1C}\u{65F6}\u{95F4}"))              // Eastern Time
        #expect(zh.string("portfolio.column.rhr.help").contains("\u{7F8E}\u{4E1C}\u{65F6}\u{95F4}"))              // Eastern Time
        #expect(zh.string("notice.connection.why.notPaper").contains("\u{6A21}\u{62DF}\u{76D8}"))                 // Paper
        #expect(zh.string("notice.connection.afterReset") == "Keel \u{5DF2}\u{8FD8}\u{539F}")                     // Keel reset
        #expect(zh.string("ticket.change.trailing").contains("\u{8DDF}\u{8E2A}\u{91D1}\u{989D}"))                 // trailing amount
        #expect(zh.string("exercise.lost.text").contains("\u{5BA2}\u{6237}\u{7AEF}") && !zh.string("exercise.lost.text").contains("\u{95E8}\u{6237}"))
        #expect(zh.string("review.warning.closePreviewRefused").contains("\u{64A4}\u{9500}"))                     // cancel order = chexiao
        #expect(zh.string("settings.gateway.client.help").contains("\u{4FEE}\u{6539}\u{548C}\u{64A4}\u{9500}"))   // modify and cancel

        // MarketStripViewModel Chinese VoiceOver separator
        var settings = KeelSettings()
        settings.marketStripSymbols = ["SPX"]
        let stripZh = MarketStripViewModel.build(
            settings: settings,
            timestamp: TestClock.canonicalNow,
            replayMoment: nil,
            instruments: ["SPX": MarketStripInstrument(contract: nil, quote: nil, chart: [], refusal: nil, why: .takenByAnotherSession)],
            isConnected: true,
            schedule: .usEquities,
            localizer: zh
        )
        #expect(stripZh.accessibilityLabel.contains(Self.zhComma) && !stripZh.accessibilityLabel.contains(", "), "\(stripZh.accessibilityLabel)")

        // None of the 20 dead keys remain in either catalog
        let deadKeys = [
            "portfolio.alert.cancelOrderTitle", "portfolio.alert.cancelOrderSuffix", "portfolio.alert.keepOrder",
            "portfolio.alert.cancelAllOneTitle", "portfolio.alert.cancelAllManyTitle", "portfolio.alert.cancelAllBody",
            "portfolio.alert.keepOrders", "portfolio.alert.cancelAllOrders",
            "ticket.ui.sizesTooltip", "ticket.ui.lastPriceTooltip", "ticket.ui.atBidAsk", "ticket.ui.atBidAskLast",
            "ticket.ui.chartChange", "ticket.ui.stepDown", "ticket.ui.stepUp", "ticket.ui.noneWord",
            "tradeDetail.tip.auctionFrom", "a11y.inspectorToggle", "peek.hint.firstUse"
        ]
        let enKeys = Localizer.allKeys(for: .english)
        let zhKeys = Localizer.allKeys(for: .simplifiedChinese)
        for key in deadKeys {
            #expect(!enKeys.contains(key), "Dead key still in en: \(key)")
            #expect(!zhKeys.contains(key), "Dead key still in zh-Hans: \(key)")
        }
    }
}
