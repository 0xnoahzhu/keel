// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A108: a preview says what its notification says, and a gap is a dash.
@Suite("KeelCore A108: what a preview says, and what a gap shows")
@MainActor
struct WhatAPreviewSaysTests {
    private typealias Fixture = TradingFixture
    private static let news = OrderNotice.News.allCases

    private static func withStore(
        _ language: SupportedLanguage, _ work: @MainActor (KeelStore) async throws -> Void
    ) async throws {
        let settings = KeelSettings(language: language == .english ? .english : .simplifiedChinese)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(initialSettings: settings)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.navigate(to: .notifications)
        store.notificationsCategory = .all
        store.openPeek()
        try await work(store)
        await store.shutdown()
    }

    private static func preview(_ item: NotificationItem, in store: KeelStore) async throws -> PeekPanelViewModel {
        if !store.notificationEntries.contains(where: { $0.id == item.id }) {
            await store.deliverCategoryNotification(preferenceKind: .fill, soundCue: .fill, owner: .account(try #require(store.shownAccount)), item: item)
        }
        store.setSelection(.notification(id: item.id))
        let panel = await store.settledPeekPanel()
        guard case .notification(item.id, _) = panel.target else {
            Issue.record("\(item.id): \(panel.target)")
            return panel
        }
        return panel
    }

    /// Everything of a preview that names what happened.
    private static func namesOf(_ panel: PeekPanelViewModel) -> [String] {
        [panel.titleBar.title, panel.head.answerValue, panel.accessibilityLabel] + panel.stage.markers.map(\.label)
    }

    /// Words with Latin letters, without those that Chinese has too.
    private static func leftovers(_ texts: [String]) -> [String] {
        texts.flatMap { EnglishLeftovers.words(in: $0) }
    }

    private static func order(_ type: String = "LMT", _ side: OrderSide = .buy, _ quantity: Int = 100, limit: Double? = 180, stop: Double? = nil) throws -> OrderDraft {
        try OrderDraft(contract: Fixture.nvda(), side: side, orderType: type, quantity: quantity, limitPrice: limit, stopPrice: stop)
    }

    // MARK: 1. What the notice says

    @Test("The preview of an order says what became of it, in the large words, the title bar and on the mark", arguments: SupportedLanguage.allCases)
    func orders(_ language: SupportedLanguage) async throws {
        try await Self.withStore(language) { store in
            let words = store.localizer, placed = words.string("peek.notice.short.placed")
            let when = store.clock.now.addingTimeInterval(-600)
            for news in Self.news {
                let notice = OrderNotice(news, try Self.order(), quote: Fixture.quote())
                let item = NotificationItem(
                    id: "o-\(news.rawValue)", timestamp: when, kind: news == .rejected ? .reject : .order, symbol: "NVDA",
                    title: TradingPhrases(localizer: .english, now: when).title(of: notice), body: "", order: notice
                )
                let panel = try await Self.preview(item, in: store)
                let whole = store.engineText.title(of: item)
                #expect(panel.accessibilityLabel.contains(whole), "\(news): \(panel.accessibilityLabel)")
                #expect(whole.hasPrefix(panel.titleBar.title) || panel.titleBar.title == words.string("peek.notice.short.\(news.rawValue)"), "\(news): \(panel.titleBar.title)")
                if news != .placed {
                    #expect(!Self.namesOf(panel).contains { $0.contains(placed) || $0.contains("Placed") }, "\(news): \(Self.namesOf(panel))")
                }
                if news != .rejected { #expect(!Self.namesOf(panel).contains { $0.contains("Rejected") }) }
                #expect(!panel.stage.markers.isEmpty)
                #expect(Self.namesOf(panel).allSatisfy { !$0.contains("%") && !$0.contains("peek.") })
                if language != .english { #expect(Self.leftovers(Self.namesOf(panel)) == [], "\(news)") }
            }
        }
    }

    @Test("A connection, a warning about the margin and damaged files are named for what they are, and never as a restart of Keel", arguments: SupportedLanguage.allCases)
    func system(_ language: SupportedLanguage) async throws {
        try await Self.withStore(language) { store in
            let english = Localizer.english, when = store.clock.now.addingTimeInterval(-600)
            let said: [(key: String, item: NotificationItem)] = [
                ("notifications.text.belowZero", NotificationItem(
                    id: "s-margin", timestamp: when, kind: .system, title: english.string("notifications.text.belowZero"),
                    body: english.slotted("notifications.text.belowZeroBody", ["v": "\u{2212}1,200.00"])
                )),
                ("notifications.text.noLine", NotificationItem(
                    id: "s-line", timestamp: when, kind: .system, title: english.string("notifications.text.noLine"), body: ""
                )),
                ("notifications.text.files", NotificationItem(
                    id: "s-files", timestamp: when, kind: .system, title: english.string("notifications.text.files"), body: ""
                )),
                ("notifications.text.lost", NotificationItem(
                    id: "s-lost", timestamp: when, kind: .connection, title: english.string("notifications.text.lost"), body: ""
                ))
            ]
            for (key, item) in said {
                let panel = try await Self.preview(item, in: store)
                #expect(panel.accessibilityLabel.contains(store.localizer.string(key)), "\(panel.accessibilityLabel)")
                #expect(!Self.namesOf(panel).contains { $0.lowercased().contains("restart") || $0.contains("\u{91CD}\u{542F}") }, "\(Self.namesOf(panel))")
                #expect(panel.head.fitsAnswerWidthBudget, "\(panel.head.answerValue)")
                if language != .english { #expect(Self.leftovers(Self.namesOf(panel)) == [], "\(key)") }
            }
        }
    }

    // MARK: 2. A level only where the notice names a price of the stock

    @Test("A premium, a percentage and a volume are no price of the stock: no level on its chart")
    func levels() async throws {
        try await Self.withStore(.english) { store in
            let when = store.clock.now.addingTimeInterval(-600), option = try Fixture.call()
            func item(_ id: String, _ kind: NotificationKind, _ title: String, _ level: AlertedLevel?) -> NotificationItem {
                NotificationItem(id: id, timestamp: when, kind: kind, symbol: "NVDA", title: title, body: "", alertedLevel: level)
            }
            let cases: [(NotificationItem, Double?)] = [
                (item("l-1", .fill, "Bought 1 NVDA Dec 11 185 Call at 4.95", AlertedLevel(price: 4.95, optionContract: option)), nil),
                (item("l-2", .fill, "Bought 100 NVDA at 181.20", AlertedLevel(price: 181.20)), 181.20),
                (item("l-3", .priceAlert, "NVDA is up more than 3.0% today", nil), nil),
                (item("l-4", .priceAlert, "NVDA volume goes above 200.00M shares", nil), nil),
                (item("l-5", .priceAlert, "NVDA rises above 183.00", AlertedLevel(price: 183)), 183),
                (item("l-6", .priceAlert, "NVDA Dec 11 185 Call rises above 9.90", AlertedLevel(price: 9.90, optionContract: option)), nil)
            ]
            for (item, price) in cases {
                #expect(item.stockLevel == price, "\(item.title)")
                let panel = try await Self.preview(item, in: store)
                #expect(panel.stage.levels.contains { $0.id == "note-lv" } == (price != nil), "\(item.title): \(panel.stage.levels.map(\.id))")
            }
        }
    }

    // MARK: 3. Read back

    @Test("Every text that an English line is read back with can match, and the notice about the margin is Chinese as a whole")
    func templatesMatch() {
        for key in EngineText.keysReadBySlots {
            #expect(Localizer.english.hasKey(key), "\(key)")
            #expect(!Localizer.english.string(key).contains("%"), "\(key) has a place that is never found")
        }
        let chinese = Localizer(language: .simplifiedChinese), now = Fixture.now
        let item = NotificationItem(
            id: "m", timestamp: now, kind: .system, title: Localizer.english.string("notifications.text.belowZero"),
            body: Localizer.english.slotted("notifications.text.belowZeroBody", ["v": "\u{2212}1,200.00"])
        )
        let engine = EngineText(localizer: chinese, now: now)
        #expect(engine.body(of: item) == chinese.slotted("notifications.text.belowZeroBody", ["v": "\u{2212}1,200.00"]))
        #expect(EnglishLeftovers.words(in: engine.body(of: item)) == [])
    }

    // MARK: 4. Words that are not Keel's

    @Test("A bulletin, a reason of IBKR and a person's own note stay letter for letter in the Chinese app")
    func wordsOfOthers() async throws {
        try await Self.withStore(.simplifiedChinese) { store in
            let when = store.clock.now.addingTimeInterval(-600), engine = store.engineText
            // The words are Keel's own ones too, so that only whose they are can tell.
            let bulletin = NotificationItem(
                id: "x-1", timestamp: when, kind: .system, title: "Alerts", body: "Stop. Market orders wait until today, 9:30 AM.", brokerWrote: .all
            )
            #expect(engine.title(of: bulletin) == bulletin.title && engine.body(of: bulletin) == bulletin.body)
            let shown = try await Self.preview(bulletin, in: store)
            #expect(shown.titleBar.title == "Alerts" && shown.accessibilityLabel.contains("Alerts"))
            // The Gateway sends no title: that one is Keel's.
            let untitled = BulletinNotice.item(for: ExchangeBulletin(
                id: "9", kind: .system, timestamp: when, dayOffset: 0, minuteET: 832, title: "", text: bulletin.body
            ))
            #expect(engine.title(of: untitled) == store.localizer.string("notifications.text.bulletin") && engine.body(of: untitled) == bulletin.body)

            let reason = "Order rejected - reason:The stop price is above the market price."
            #expect(TradingPhrases(localizer: store.localizer, now: when).reason(reason) == reason)

            let note = "Buy the dip at the open, not before 10 AM today"
            let alert = NotificationItem(
                id: "x-2", timestamp: when, kind: .priceAlert, symbol: "NVDA", title: "NVDA rises above 183.00", body: "", lead: note,
                facts: [NotificationFact(label: NotificationFact.noteLabel, value: note)]
            )
            #expect(engine.lead(of: alert) == note)
            #expect(engine.fact(alert.facts[0]).value == note)
            #expect(engine.fact(alert.facts[0]).label != "Note")
        }
    }

    @Test("The name of a company is a name in every preview, whatever words it is made of")
    func names() async throws {
        let settings = KeelSettings(language: .simplifiedChinese)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(initialSettings: settings)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        store.openPeek()
        // `Bank of America Corp` fits a text with two gaps, the others have small words, signs and numbers in them.
        for symbol in ["NVDA", "SPY", "BAC", "DIS", "LLY", "JPM", "TLT", "SOXL", "BRK B"] {
            await store.selectSymbol(symbol, page: .trade)
            await store.market.settled()
            let name = store.companyName(forSymbol: symbol)
            #expect(name != symbol && name.contains(" "), "\(symbol): \(name)")
            store.setSelection(.symbol(symbol))
            let panel = await store.settledPeekPanel()
            #expect(panel.head.eyebrowMuted == name, "\(symbol): \(panel.head.eyebrowMuted)")
        }
        await store.shutdown()
    }

    @Test("A dash in IBKR's words is no number that is missing: the bulletin and the reason stand in the preview as they came", arguments: SupportedLanguage.allCases)
    func dashesOfOthers(_ language: SupportedLanguage) async throws {
        try await Self.withStore(language) { store in
            let when = store.clock.now.addingTimeInterval(-600)
            func texts(_ panel: PeekPanelViewModel) -> [String] {
                panel.detailGroups.flatMap(\.rows).compactMap { row in
                    switch row.kind {
                    case .sentence(let words, _): words
                    case .text(let value, _, _, _, _): value
                    default: nil
                    }
                }
            }
            let words = "NYSE \u{2014} trading halted on all books, except at the close."
            let bulletin = NotificationItem(id: "d-1", timestamp: when, kind: .system, title: "NYSE", body: words, brokerWrote: .all)
            let panel = try await Self.preview(bulletin, in: store), ofBulletin = texts(panel)
            #expect(ofBulletin.contains(words), "\(ofBulletin)")
            #expect(!panel.detailGroups.contains { $0.rows.isEmpty })
            let said = "Margin \u{2014} call the desk"
            let refused = NotificationItem(
                id: "d-2", timestamp: when, kind: .reject, symbol: "NVDA", title: "Order rejected", body: "",
                facts: [NotificationFact(label: "IBKR said", value: said)]
            )
            let ofRefusal = texts(try await Self.preview(refused, in: store))
            #expect(ofRefusal.contains(said), "\(ofRefusal)")
        }
    }

    @Test("Activity on Trade shows a reason of IBKR as it came and one of Keel's own in Chinese")
    func activity() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow), broker = OtherMarketBroker(clock: clock)
        let settings = KeelSettings(language: .simplifiedChinese)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, initialSettings: settings, seedCanonicalData: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        // Words that Keel has too, so that reading them as a line of Keel's would change them.
        let words = "Stop. Market orders wait until today, 9:30 AM"
        #expect(TradingPhrases(localizer: store.localizer, now: clock.now).line(words) != words)
        func ended(_ id: Int, _ why: String) throws -> CompletedOrder {
            CompletedOrder(
                order: try Order(
                    id: "a-\(id)", orderId: id, accountId: OtherMarketBroker.accountId, contract: OtherMarketBroker.contract(for: "ZZTA"), side: .buy,
                    orderType: "LMT", totalQuantity: 100, limitPrice: 7, status: .cancelled
                ),
                completedAt: clock.now.addingTimeInterval(-60), outcome: .cancelled, statusText: why
            )
        }
        await broker.emit(.ordersSnapshot(
            accountId: OtherMarketBroker.accountId, open: [], completed: [try ended(9_001, words), try ended(9_002, "Cancelled by Trader")]
        ))
        for _ in 0..<40 { await store.flushBrokerEvents() }
        await store.selectSymbol("ZZTA", page: .trade)
        let texts = await store.tradeDetailViewModel(symbol: "ZZTA").activity.dayGroups.flatMap(\.rows).map(\.summaryText)
        #expect(texts.contains { $0.hasSuffix(words) }, "\(texts)")
        #expect(!texts.isEmpty && !texts.contains { $0.contains("Cancelled by Trader") }, "\(texts)")
        await store.shutdown()
    }

    // MARK: 6. Orders that did not go through

    @Test("Of a refused stop the preview says which other one still works")
    func refusedStopBesideAWorkingOne() async throws {
        try await Self.withStore(.english) { store in
            let working = try #require(store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.status.isWorking && $0.isProtectiveStopOrder })
            let price = try #require(working.relevantStopPrice)
            let notice = OrderNotice(.rejected, try Self.order("STP", .sell, 100, limit: nil, stop: 250), quote: Fixture.quote(), brokerWords: "Stop price is wrong.")
            let item = NotificationItem(
                id: "r-1", timestamp: store.clock.now.addingTimeInterval(-600), kind: .reject, symbol: "NVDA", title: "Stop rejected", body: "", order: notice
            )
            let panel = try await Self.preview(item, in: store)
            let everything = String(describing: panel)
            #expect(everything.contains("a stop at \(KeelFormat.price(price)) is working at IB"), "\(panel.footer.text)")
            #expect(!everything.contains("without a stop"))
        }
    }

    @Test("The first step of an order that never arrived does not say that IBKR has it", arguments: SupportedLanguage.allCases)
    func firstStep(_ language: SupportedLanguage) async throws {
        try await Self.withStore(language) { store in
            let notice = OrderNotice(.notArrived, try Self.order())
            let item = NotificationItem(id: "t-1", timestamp: store.clock.now.addingTimeInterval(-60), kind: .reject, symbol: "NVDA", title: "NVDA", body: "", order: notice)
            _ = try await Self.preview(item, in: store)
            let model = NotificationsViewModel(store: store)
            await model.select(item.id)
            let steps = try #require(model.reader(width: 1_000)).timeline.map(\.text)
            #expect(steps.first == store.localizer.string("notifications.step.notArrived"), "\(steps)")
        }
    }

    @Test("Every kind of order has a Chinese name, those of the auctions too")
    func orderWords() throws {
        let phrases = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: Fixture.now)
        for type in ["STP", "LMT", "MKT", "STP LMT", "TRAIL", "TRAIL LIMIT", "TRAIL MIT", "MIT", "LIT", "MTL", "MOC", "LOC", "MIDPRICE", "REL", "SNAP MID", "SNAP MKT"] {
            let word = PeekPositionKinds.orderTypeWord(type)
            #expect(EnglishLeftovers.words(in: phrases.line(word)) == [], "\(type): \(phrases.line(word))")
        }
        for word in ["limit on open", "market on open"] { #expect(EnglishLeftovers.words(in: phrases.line(word)) == []) }
    }

    // MARK: 7. Alerts

    @Test("Without a premium there is no breakeven; without an average no usual volume; without a day result no proposal")
    func alertsWithGaps() throws {
        let catalog = AlertKindCatalog(), option = try Fixture.call(), day = TradeDate(year: 2026, month: 12, day: 4)
        let bare = AlertSubjectContext(subject: .option(contract: option, position: nil), quote: Fixture.quote(), currentTradeDate: day)
        #expect(bare.optionBreakevenPrice == nil)
        #expect(catalog.disabledReason(for: .stockCrossesBreakeven, context: bare) != nil)
        let priced = AlertSubjectContext(subject: .option(contract: option, position: nil), quote: Fixture.quote(), optionQuote: Fixture.optionQuote(), currentTradeDate: day)
        #expect(priced.optionBreakevenPrice == 190)
        #expect(catalog.disabledReason(for: .stockCrossesBreakeven, context: priced) == nil)

        var quote = Fixture.quote()
        quote = Quote(symbol: "NVDA", last: quote.last, volume: 1_200_000)
        let stock = AlertSubjectContext(subject: .symbol(try Fixture.nvda()), quote: quote, currentTradeDate: day)
        let now = catalog.nowText(for: .volumeAbove, parameters: [:], context: stock)
        #expect(now.hasPrefix("now ") && !now.contains("usual"), "\(now)")

        let account = try Fixture.account()
        func proposal(_ missing: Set<AccountFigureId>) -> AlertParameterValues {
            catalog.defaultParameters(for: .accountDayPnLAbove, context: AlertSubjectContext(
                subject: .account, account: account.marked(missing: missing, isAccountReady: true), currentTradeDate: day
            ))
        }
        #expect(proposal([]) != [:] && proposal([.dayPnL]) == [:])
    }

    @Test("The window for a new alert does not take a breakeven that nobody knows")
    func breakevenIsNotChosen() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow), broker = OtherMarketBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, seedCanonicalData: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        // No quote comes for the option of the order.
        await broker.setMode(.silent)
        let option = try Contract.option(underlying: "BRMX", expiry: "20270618", strike: 20, right: .call, conId: 880_002)
        await broker.emit(.ordersSnapshot(accountId: OtherMarketBroker.accountId, open: [try Order(
            id: "be", orderId: 7, accountId: OtherMarketBroker.accountId, contract: option, side: .buy, orderType: "LMT", totalQuantity: 1,
            limitPrice: 1, status: .submitted
        )], completed: []))
        for _ in 0..<40 { await store.flushBrokerEvents() }
        let window = try #require(AlertWindowViewModel(request: .option(contractId: option.id), store: store))
        #expect(!window.chooseKind(.stockCrossesBreakeven) && window.kind != .stockCrossesBreakeven)
        await store.shutdown()
    }

    // MARK: 8. Exercise

    @Test("Buying power that IBKR has not sent is not named, and nothing is compared with it")
    func exerciseWithoutBuyingPower() throws {
        let call = try Fixture.call()
        let known = try Fixture.account(buyingPower: 0)
        func warns(_ account: AccountFigures) throws -> Bool {
            let environment = try Fixture.environment(call, quote: Fixture.optionQuote(), held: 2, account: account)
            return try OrderReviewViewModel.exercise(.exercise, environment: environment).get().warnings.contains { $0.id == "exerciseMoney" }
        }
        #expect(try warns(known))
        #expect(try !warns(known.marked(missing: [.buyingPower], isAccountReady: true)))
    }

    @Test("Show in Positions leads to the position the notice is about")
    func showsPosition() async throws {
        try await Self.withStore(.english) { store in
            let held = try #require(store.livePositions.first { $0.contract.kind == .option })
            let item = NotificationItem(
                id: "p-1", timestamp: store.clock.now, kind: .reject, symbol: held.contract.symbol,
                title: "Exercise refused \u{00B7} \(held.contract.displayLabel)", body: "", destination: "positions", actionLabel: "Show in Positions"
            )
            #expect(NotificationDestination(rawValue: item.destination) == .positions)
            await store.showPosition(namedBy: item)
            #expect(store.navigation.page == .portfolio && store.portfolioState.activeTab == .positions)
            guard case .position(let id) = store.selection else { Issue.record("\(String(describing: store.selection))"); return }
            #expect(store.livePositions.first { $0.id == id }?.contract.symbol == held.contract.symbol)
        }
    }

    @Test("The preview of a notice about alerts without a line leads to the lines in the settings")
    func leadsToTheLines() async throws {
        try await Self.withStore(.english) { store in
            let item = NotificationItem(
                id: "p-2", timestamp: store.clock.now, kind: .system, title: Localizer.english.string("notifications.text.noLine"), body: "",
                destination: "settings.budget", actionLabel: "Free a Line\u{2026}"
            )
            _ = try await Self.preview(item, in: store)
            _ = await store.executePeekCommand(.notificationPrimary(notificationId: item.id))
            #expect(store.overlays.auxiliaryWindow?.settingsPane == .dataBudget)
        }
    }

    // MARK: 9. The table of the positions

    @Test("The table of the positions has no English in the Chinese app: the sentences of its orders, its chips and its tips")
    func positionsTable() async throws {
        try await Self.withStore(.simplifiedChinese) { store in
            await store.navigate(to: .portfolio)
            for wording in OrderWordingChoice.allCases {
                try await store.changeSetting(.orderWording(wording))
                let rows = await store.portfolioViewModel().positionsTab.rows
                #expect(!rows.isEmpty)
                var texts = rows.compactMap(\.workingOrderChipText) + rows.flatMap(\.cells).filter(\.isEditable).compactMap(\.tooltip)
                texts += rows.filter { $0.kind == .orderSentenceSubrow }.map(\.symbolTitle)
                #expect(Self.leftovers(texts) == [], "\(wording)")
            }
        }
    }

    // MARK: 10. Figures

    private static func tags(_ extra: [String: String]) -> [RawIBAccountTagValue] {
        ["NetLiquidation": "100000", "InitMarginReq": "30000", "MaintMarginReq": "20000", "AccountReady": "true"].merging(extra) { $1 }
            .map { RawIBAccountTagValue(key: $0.key, value: $0.value, currency: "USD") }
    }

    private static func header(_ extra: [String: String], _ language: SupportedLanguage = .english, expiry: String? = nil) throws -> AccountHeaderViewModel {
        let figures = try AccountProjection.normalizeIBAccountTags(accountId: "DU0000000", tags: tags(extra), postExpirationLabel: expiry).figures
        return AccountHeaderViewModel.build(
            snapshot: figures, upcomingTradingDays: [TradeDate(year: 2026, month: 12, day: 7)], positionRows: [],
            localizer: Localizer(language: language), now: Fixture.now
        )
    }

    @Test("Day trades: a number, unlimited where IBKR says -1, a dash where it says nothing", arguments: SupportedLanguage.allCases)
    func dayTrades(_ language: SupportedLanguage) throws {
        let unlimited = Localizer(language: language).string("account.dayTrades.unlimited")
        for (tag, text) in [("3", "3"), ("-1", unlimited)] {
            let outlook = try Self.header(["DayTradesRemaining": tag], language).marginOutlook
            #expect(outlook.dayTradesLeftText == text && outlook.upcomingDayTrades.map(\.countText) == [text])
        }
        let silent = try Self.header([:], language).marginOutlook
        #expect(silent.dayTradesLeftText == KeelFormat.emDash && silent.upcomingDayTrades.map(\.countText) == [KeelFormat.emDash])
    }

    @Test("Excess liquidity that did not come is a dash without a band; a part of the outlook that did not come is no figure of today")
    func marginGaps() throws {
        let silent = try Self.header([:])
        let tile = try #require(silent.tiles.first { $0.id == .excessLiquidity })
        #expect(tile.formattedValue == KeelFormat.emDash && tile.cushionBand == nil && tile.cushionBarPercent == nil)
        #expect(silent.marginOutlook.cushionText == KeelFormat.emDash)
        let told = try #require(try Self.header(["ExcessLiquidity": "80000"]).tiles.first { $0.id == .excessLiquidity })
        #expect(told.formattedValue == "80,000.00" && told.cushionBand == .comfortable)

        let outlook = try Self.header(["LookAheadMaintMarginReq": "21000", "PostExpirationExcess": "81000"], expiry: "Fri, Jan 15 2027").marginOutlook
        #expect(outlook.lookAheadMaintenanceMarginText == "21,000.00")
        #expect([outlook.lookAheadInitialMarginText, outlook.lookAheadExcessLiquidityText, outlook.lookAheadAvailableFundsText] == Array(repeating: KeelFormat.emDash, count: 3))
        #expect(outlook.postExpirationExcessLiquidityText == "81,000.00" && outlook.postExpirationMarginText == KeelFormat.emDash)
    }

    @Test("A card of a trade whose result has not come says that, and not that the trade closed nothing")
    func cardWithoutAResult() async throws {
        try await Self.withStore(.english) { store in
            let now = store.clock.now
            func fill(_ commission: Double?, _ result: Double?) throws -> OrderExecution {
                try OrderExecution(
                    execId: "c.1", orderId: 1, accountId: "DU0000000", contract: Fixture.nvda(), side: .sell, quantity: 1, price: 180,
                    venue: "SMART", timestamp: now, commission: commission, realizedPnL: result
                )
            }
            let opens = store.localizer.string("cards.refused.opensOnly")
            let said = try [fill(nil, nil), fill(1, nil), fill(1, 0), fill(1, 25)].map(store.cards.refusal(of:))
            #expect(said == ["IBKR has not sent the result of this trade yet.", opens, opens, nil])
        }
    }

    // MARK: 5. A replay of today

    @Test("A replay of today shows every holding with its quantity; one without a price costs only the figures that need it", arguments: SupportedLanguage.allCases)
    func replayWithoutEveryPrice(_ language: SupportedLanguage) async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow), broker = OtherMarketBroker(clock: clock)
        let settings = KeelSettings(language: language == .english ? .english : .simplifiedChinese)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, initialSettings: settings, seedCanonicalData: false)
        defer { try? FileManager.default.removeItem(at: root) }
        // The option is of a stock that has no history of minutes here, as with a contract IBKR has no candles of.
        let option = try Contract.option(underlying: "BRMX", expiry: "20270618", strike: 20, right: .call, conId: 880_002)
        await broker.failBars(for: "BRMX", interval: .minute1, with: .gatewayError(code: 162, message: "No data"))
        try await store.start()
        await broker.setPositions([
            try Position(accountId: OtherMarketBroker.accountId, contract: OtherMarketBroker.contract(for: "ZZTA"), quantity: 400, averagePrice: 7, marketPrice: 7.34, previousClose: 7.10),
            try Position(accountId: OtherMarketBroker.accountId, contract: option, quantity: 2, averagePrice: 1.5, marketPrice: 1.8, previousClose: 1.7)
        ])
        for _ in 0..<40 { await store.flushBrokerEvents() }
        store.setReplayBarVisible(true, showsTrack: true)
        #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: 600))
        await store.market.settled()

        #expect(store.replayEngine.arePositionsKnown && !store.replayEngine.replayedAccount().isKnown)
        let held = store.replayEngine.replayedPositions()
        #expect(held.first { $0.contract.id == option.id }?.quantity == 2 && held.contains { $0.contract.symbol == "ZZTA" })
        #expect(held.first { $0.contract.id == option.id }?.marketPrice == nil)
        #expect(held.first { $0.contract.symbol == "ZZTA" }?.marketPrice != nil)

        await store.navigate(to: .portfolio)
        let page = await store.portfolioViewModel()
        #expect(page.tabs.first { $0.id == .positions }?.countText == "2")
        #expect(page.positionsTab.rows.count >= 2)
        let header = store.accountHeaderViewModel(), now = try #require(store.liveAccount)
        func value(_ id: AccountFigureId) -> String? { header.accountView.allFigures.first { $0.id == id }?.formattedValue }
        for id in [AccountFigureId.netLiquidation, .dayPnL, .unrealizedPnL, .optionValue] { #expect(value(id) == KeelFormat.emDash, "\(id)") }
        #expect(value(.stockValue) != KeelFormat.emDash && value(.realizedPnL) != KeelFormat.emDash)
        #expect(!header.accountView.allFigures.contains { $0.formattedValue == KeelFormat.decimal(now.netLiquidation, decimals: 2) })

        // Its preview: the quantity and what was paid stand there, everything that hangs on the price is a dash.
        store.setSelection(.position(id: try #require(held.first { $0.contract.id == option.id }).id))
        store.openPeek()
        let panel = await store.settledPeekPanel()
        guard case .optionPosition = panel.target else { Issue.record("\(panel.target)"); return }
        #expect(panel.head.answerValue == KeelFormat.emDash, "\(panel.head.answerValue)")
        func detail(_ id: String) -> String? {
            guard case .text(let value, _, _, _, _)? = panel.detailGroups.flatMap(\.rows).first(where: { $0.id == id })?.kind else { return nil }
            return value
        }
        #expect(detail("dp-qty") == store.localizer.format("peek.fact.o.longContracts", "2"))
        #expect(!panel.detailGroups.flatMap(\.rows).contains { String(describing: $0.kind).lowercased().contains("nan") })
        await store.shutdown()
    }

    @Test("What IBKR says for this moment only is not shown under the clock of a replay: volatility and the shares to borrow")
    func noFiguresOfNow() async throws {
        try await Self.withStore(.english) { store in
            await store.selectSymbol("NVDA", page: .trade)
            store.setSelection(.symbol("NVDA"))
            func borrowed(_ panel: PeekPanelViewModel) -> String? {
                guard case .text(let value, _, _, _, _)? = panel.detailGroups.flatMap(\.rows).first(where: { $0.label == "Shortable shares" })?.kind else { return nil }
                return value
            }
            let live = await store.settledPeekPanel()
            #expect(borrowed(live).map { $0 != KeelFormat.emDash } == true, "\(live.detailGroups.flatMap(\.rows).map(\.label))")
            #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: 700))
            let past = await store.settledPeekPanel()
            #expect(borrowed(past) == KeelFormat.emDash, "\(String(describing: borrowed(past)))")
        }
    }

    @Test("An empty replay of today says that nothing was held then, not that there are no positions yet")
    func replayBeforeTheFirstTrade() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow), broker = OtherMarketBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, seedCanonicalData: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await broker.setPositions([])
        for _ in 0..<40 { await store.flushBrokerEvents() }
        #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: 1))
        await store.market.settled()
        #expect(!store.noPositionsText.contains("yet"))
        await store.shutdown()
    }
}
