// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// `PLAN.md` A130: Chinese words, short names, unmet suggested symbols, and catalog checks.
@Suite("KeelCore A130: words, short names and suggested symbols")
@MainActor
struct WordsAndShortNamesTests {
    private typealias Fixture = TradingFixture
    private static let chinese = Localizer(language: .simplifiedChinese)

    // MARK: - PRF-chinese-6 & PRF-fates-15

    @Test("PRF-chinese-6: option contracts use one right word, one strike form, and one word for long positions in Chinese")
    func optionContractConsistencyInChinese() async throws {
        let phrases = TradingPhrases(localizer: Self.chinese, now: Fixture.now)
        let halfStrikeCall = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 192.5, right: .call)
        let callWord = "\u{770B}\u{6DA8}" // call
        let putWord = "\u{770B}\u{8DCC}" // put
        let optionSuffix = "\u{671F}\u{6743}" // option

        // Singular and plural option names in Chinese use the exact same form without switching between call and call-option.
        let singleName = phrases.contractName(halfStrikeCall, isPlural: false)
        let pluralName = phrases.contractName(halfStrikeCall, isPlural: true)
        #expect(singleName == pluralName, "\(singleName) vs \(pluralName)")
        #expect(singleName.hasSuffix(callWord) && !singleName.hasSuffix(optionSuffix), "\(singleName)")

        let halfStrikePut = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 192.5, right: .put)
        #expect(phrases.contractName(halfStrikePut, isPlural: false) == phrases.contractName(halfStrikePut, isPlural: true))
        #expect(phrases.contractName(halfStrikePut, isPlural: true).hasSuffix(putWord))

        // Strike uses one form (192.5, never 192.50 in one place and 192.5 in another).
        let env = try Fixture.environment(halfStrikeCall, quote: Fixture.optionQuote(), language: .simplifiedChinese)
        var ticket = try Fixture.ticket(.limit, side: .sell, environment: env)
        ticket.type("3", in: .size)
        _ = ticket.commitAll()
        let review = OrderReviewViewModel.order(in: ticket)
        let label = phrases.contractLabel(halfStrikeCall)
        let withYear = phrases.contractNameWithYear(halfStrikeCall)
        #expect(label.contains("192.5") && !label.contains("192.50"), "\(label)")
        #expect(withYear.contains("192.5") && !withYear.contains("192.50"), "\(withYear)")
        #expect(ticket.footer.sentence.contains("192.5") && !ticket.footer.sentence.contains("192.50"), "\(ticket.footer.sentence)")
        #expect(review.sentence.contains("192.5") && !review.sentence.contains("192.50"), "\(review.sentence)")

        // Long option positions say the same word ("Long") in the Portfolio table as in the preview.
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: TestClock(), initialSettings: KeelSettings(language: .simplifiedChinese)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let longWord = "\u{505A}\u{591A}" // long
        let shortWord = "\u{505A}\u{7A7A}" // short
        #expect(store.textOfHeld(3, isOption: true) == "\(longWord) 3", "\(store.textOfHeld(3, isOption: true))")
        #expect(store.textOfHeld(-2, isOption: true) == "\(shortWord) 2", "\(store.textOfHeld(-2, isOption: true))")
        await store.shutdown()
    }

    @Test("PRF-chinese-6, -13, fates-15: option fills in Notifications and option positions with 4-digit or half-dollar strikes translate cleanly")
    func optionFillsAndPreviewsInChinese() async throws {
        let phrases = TradingPhrases(localizer: Self.chinese, now: Fixture.now)
        let engine = EngineText(localizer: Self.chinese, now: Fixture.now)
        let callWord = "\u{770B}\u{6DA8}" // call
        let boughtWord = "\u{4E70}\u{5165}" // bought

        // Option fill fact: leading quantity before an option contract must still translate the month and right.
        let fillFact = engine.fact(NotificationFact(label: "Fill", value: "Bought 3 NVDA Jan 15 192.5 C @ 9.18 \u{00B7} NASDAQ"))
        #expect(fillFact.value.contains(boughtWord) && fillFact.value.contains("1\u{6708}15\u{65E5} 192.5 \(callWord)"), "\(fillFact.value)")
        #expect(!fillFact.value.contains("Jan") && !fillFact.value.contains(" C "), "\(fillFact.value)")

        // Option position preview head with a half-dollar strike (192.5) and with a 4-digit strike (1000).
        let otherClock = TestClock(now: OtherMarketBroker.referenceNow)
        let otherBroker = OtherMarketBroker(clock: otherClock)
        let optHalf = try Contract.option(underlying: "VLTX", expiry: "20270618", strike: 192.5, right: .call)
        let optThousand = try Contract.option(underlying: "KLYR", expiry: "20270618", strike: 1_000.0, right: .call)
        let posHalf = try Position(accountId: OtherMarketBroker.accountId, contract: optHalf, quantity: 3, averagePrice: 9.0, marketPrice: 9.5)
        let posThousand = try Position(accountId: OtherMarketBroker.accountId, contract: optThousand, quantity: 1, averagePrice: 12.0, marketPrice: 13.0)
        await otherBroker.setPositions([posHalf, posThousand])
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: otherClock, broker: otherBroker, initialSettings: KeelSettings(language: .simplifiedChinese), seedCanonicalData: false
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        store.openPeek()

        for (pos, expectedTitle) in [
            (posHalf, "VLTX 6\u{6708}18\u{65E5} 192.5 \(callWord)"),
            (posThousand, "KLYR 6\u{6708}18\u{65E5} 1000 \(callWord)")
        ] {
            store.setSelection(.position(id: pos.id))
            let worded = await store.settledPeekPanel()
            #expect(worded.head.eyebrowBold == expectedTitle, "\(worded.head.eyebrowBold)")
            #expect(worded.titleBar.title == expectedTitle, "\(worded.titleBar.title)")
        }
        // Also verify TradingPhrases handles stock fill facts without IB codes.
        #expect(phrases.line("Sold 50 AAPL @ 222.80 \u{00B7} ARCA").hasPrefix("\u{5356}\u{51FA} 50 AAPL"))
        await store.shutdown()
    }

    // MARK: - PRF-chinese-8

    @Test("PRF-chinese-8: Portfolio context menus use the localized Space key name")
    func portfolioContextMenuUsesLocalizedSpaceKey() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: TestClock(), initialSettings: KeelSettings(language: .simplifiedChinese)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let spaceZh = "\u{7A7A}\u{683C}" // Space
        let vm = await store.portfolioViewModel()
        let posMenu = try #require(vm.positionsTab.rows.first(where: { !$0.contextMenuItems.isEmpty })?.contextMenuItems.first)
        #expect(posMenu.id.hasPrefix("key:\(spaceZh):"), "\(posMenu.id)")
        let ordMenu = try #require(vm.ordersTab.workingRows.first(where: { !$0.contextMenuItems.isEmpty })?.contextMenuItems.first)
        #expect(ordMenu.id.hasPrefix("key:\(spaceZh):"), "\(ordMenu.id)")
        await store.shutdown()
    }

    // MARK: - PRF-chinese-10

    @Test("PRF-chinese-10: frozen time shows US Eastern in Chinese across Trade head, Watchlist, and multi-day standing times without ASCII comma")
    func frozenTimeConsistentAcrossAllPlacesInChinese() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, initialSettings: KeelSettings(language: .simplifiedChinese)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.setSimulatedConnection(up: false)
        await store.flushBrokerEvents()

        let etZh = "\u{7F8E}\u{4E1C}" // US Eastern
        let tradeHead = await store.tradeChartViewModel().quoteHeader
        let watchlist = await store.watchlistViewModel()
        let portfolio = await store.portfolioViewModel()
        #expect(tradeHead.frozenText?.contains(etZh) == true && tradeHead.frozenText?.contains("ET") == false, "\(tradeHead.frozenText ?? "nil")")
        #expect(watchlist.frozenText?.contains(etZh) == true && watchlist.frozenText?.contains("ET") == false, "\(watchlist.frozenText ?? "nil")")
        #expect(portfolio.frozenText?.contains(etZh) == true && portfolio.frozenText?.contains("ET") == false, "\(portfolio.frozenText ?? "nil")")

        // Multi-day standing time in Chinese uses no ASCII comma.
        let yesterday = clock.now.addingTimeInterval(-86_400)
        let standing = QuoteStanding(since: yesterday, reason: .farm)
        let mark = Self.chinese.standingMark(standing, now: clock.now)
        #expect(!mark.contains(",") && !mark.contains("ET") && mark.contains(etZh), "\(mark)")
        await store.shutdown()
    }

    // MARK: - Proofs of items repaired in passing (PRF-chinese-7, -12, -18, -23, -26)

    @Test("PRF-chinese-7, -12, -18, -23, -26: already-repaired findings hold end-to-end")
    func proofOfRepairedFindings() async throws {
        // PRF-chinese-7 & fates-15: next dividend date on Trade Info in Chinese.
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, initialSettings: KeelSettings(language: .simplifiedChinese)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.selectSymbol("NVDA", page: .trade)
        store.selectTradeDetailTab(.facts)
        await store.market.settled()
        let detail = store.tradeDetailViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 600, height: 200))
        let divRow = try #require(detail.facts.sections.flatMap(\.rows).first { $0.id == "evt:div" })
        #expect(divRow.value.contains("2027\u{5E74}") && !divRow.value.contains("Mar") && !divRow.value.contains("Wed"), "\(divRow.value)")

        // PRF-chinese-12: attached orders review note separates price from next word without stray spaces.
        var env = try Fixture.environment(Fixture.nvda(), language: .simplifiedChinese)
        env.settings.defaultBracketStopType = .stop
        var draft = OrderTicketViewModel.freshDraft(side: .buy, menuType: .limit, environment: env)
        draft.hasBracket = true
        draft.bracketStopPrice = 180.0
        draft.bracketTargetPrice = 192.0
        let ticket = OrderTicketViewModel(draft: draft, environment: env)
        let review = OrderReviewViewModel.order(in: ticket)
        let bracketNote = try #require(review.notes.first)
        #expect(bracketNote.contains("\u{5356}\u{51FA}\u{6B62}\u{635F} 180.00\u{FF0C}\u{4EE5}\u{53CA}\u{5356}\u{51FA}\u{9650}\u{4EF7} 192.00"), "\(bracketNote)")

        // PRF-chinese-18: waiting order book shows a loading sentence rather than a lone dash.
        let otherClock = TestClock(now: OtherMarketBroker.referenceNow)
        let otherBroker = OtherMarketBroker(clock: otherClock)
        await otherBroker.setSuppressInitialDepthSnapshot(true)
        let (otherStore, otherRoot) = try await KeelStore.makeInMemoryTestStore(
            clock: otherClock, broker: otherBroker, initialSettings: KeelSettings(language: .simplifiedChinese), seedCanonicalData: false
        )
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        try await otherStore.start()
        let vltx = OtherMarketBroker.contract(for: "VLTX")
        #expect(otherStore.bookWaitingText(of: vltx) == Self.chinese.string("detail.book.loading"))
        await otherStore.shutdown()

        // PRF-chinese-23: extended hours badge in Orders uses localized Chinese word rather than EXT.
        let extOrder = try Order(
            id: "ext-1", orderId: 44, permId: 990_044, clientId: 0, contract: try Contract.stock("AMD"),
            side: .buy, orderType: "LMT", totalQuantity: 100, limitPrice: 134.06, tif: .gtc, outsideRth: true, status: .submitted
        )
        await broker.addOrder(ofOtherProgram: extOrder)
        await store.flushBrokerEvents()
        let ordersRow = try #require(await store.portfolioViewModel().ordersTab.workingRows.first { $0.orderId == "ext-1" })
        #expect(ordersRow.hoursBadgeText == "\u{5EF6}\u{957F}", "\(ordersRow.hoursBadgeText ?? "nil")")

        // PRF-chinese-26: History chart names the day when all trades fall on one day.
        let oneDay = TradeDate(year: 2026, month: 12, day: 4)
        let row = StatementWriter.Row(symbol: "NVDA", time: "2026-12-04, 10:15:00", quantity: "-10", price: "185", profit: "50")
        _ = await store.tradeHistory.importStatement(StatementWriter(
            account: "DU0000000", period: "December 4, 2026 - December 4, 2026", generated: "2026-12-04, 16:00:00 EST", rows: [row]
        ).data)
        let historyModel = store.tradeHistory.viewModel(localizer: Self.chinese)
        let ticks = historyModel.ticks(width: 600, spacing: 52)
        #expect(ticks.count == 1 && ticks[0].text == WorkspaceDayNames(language: .simplifiedChinese).date(oneDay), "\(ticks)")
        await store.shutdown()
    }

    // MARK: - A120 follow-up: unmet suggested symbols

    @Test("A120 follow-up: unmet suggested symbol shows symbol alone while broker answers, then fills name and exchange once")
    func unmetSuggestedSymbolAsksBrokerOnce() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock)
        await broker.setPositions([])
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, seedCanonicalData: false
        )
        defer { try? FileManager.default.removeItem(at: root) }
        // Add an active list first (so startup picks ZZTA) and a second unselected list holding unmet BRMX and unknown ZZZZ.
        let active = try await store.watchlistStore.createList(name: "Active", symbols: ["ZZTA"])
        _ = try await store.watchlistStore.createList(name: "Later", symbols: ["BRMX", "ZZZZ"])
        _ = try await store.watchlistStore.selectList(id: active.id)
        try await store.start()
        #expect(store.knownContract(forSymbol: "BRMX") == nil)

        let settingsVM = SettingsViewModel(store: store)
        var updates = 0
        settingsVM.onChange = { updates += 1 }
        let search = settingsVM.lockStocks.search

        // Slow broker replies on TestClock so we can observe the symbol alone while the answer is out.
        await broker.setMode(.slow(.seconds(1)))
        search.open()

        for _ in 0..<30 {
            if await broker.recordedSearchQueries().contains("BRMX") { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        // While the answer is out, BRMX stands with its symbol alone (no name and no exchange yet).
        let beforeRow = try #require(search.state.rows.first { $0.symbol == "BRMX" })
        #expect(beforeRow.name.isEmpty && beforeRow.trailingText.isEmpty, "\(beforeRow)")
        #expect(await broker.recordedSearchQueries().contains("BRMX"), "expected broker search for unmet suggestion BRMX")

        // Deliver BRMX's answer, then ZZZZ's empty answer.
        clock.advance(by: .seconds(1))
        for _ in 0..<50 {
            if let row = search.state.rows.first(where: { $0.symbol == "BRMX" }), !row.name.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let afterRow = try #require(search.state.rows.first { $0.symbol == "BRMX" })
        #expect(afterRow.name == "Brimex Logistics Corp" && afterRow.trailingText == "NYSE", "\(afterRow)")
        #expect(updates > 0)

        for _ in 0..<30 {
            if await broker.recordedSearchQueries().contains("ZZZZ") { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        clock.advance(by: .seconds(1))
        try await Task.sleep(for: .milliseconds(40))

        let queriesAfterFirstOpen = await broker.recordedSearchQueries()
        #expect(queriesAfterFirstOpen.filter { $0 == "BRMX" }.count == 1, "\(queriesAfterFirstOpen)")
        #expect(queriesAfterFirstOpen.filter { $0 == "ZZZZ" }.count == 1, "\(queriesAfterFirstOpen)")

        // Closing and reopening (even in a fresh search view model) never asks the broker again.
        search.close()
        await broker.setMode(.normal)
        let secondSettings = SettingsViewModel(store: store)
        secondSettings.lockStocks.search.open()
        try await Task.sleep(for: .milliseconds(40))
        let reopenedRow = try #require(secondSettings.lockStocks.search.state.rows.first { $0.symbol == "BRMX" })
        #expect(reopenedRow.name == "Brimex Logistics Corp" && reopenedRow.trailingText == "NYSE", "\(reopenedRow)")
        let queriesAfterReopen = await broker.recordedSearchQueries()
        #expect(queriesAfterReopen.filter { $0 == "BRMX" }.count == 1, "\(queriesAfterReopen)")
        #expect(queriesAfterReopen.filter { $0 == "ZZZZ" }.count == 1, "\(queriesAfterReopen)")
        await store.shutdown()
    }

    // MARK: - Localizable.strings audit invariants

    @Test("Localizable.strings: no mixed positional specifiers, no stray ET/px/tick, and consistent Chinese trader vocabulary")
    func localizableStringsAudit() {
        let english = Localizer.english
        let chinese = Self.chinese
        let specRegex = #/%(?:(\d+)\$)?[@dDuUxXoOfeEgGcCsSp]/#

        for localizer in [english, chinese] {
            for key in Localizer.allKeys(for: localizer.language).sorted() {
                let text = localizer.string(key).replacingOccurrences(of: "%%", with: "")
                let matches = text.matches(of: specRegex)
                let positionalCount = matches.count { $0.1 != nil }
                #expect(
                    positionalCount == 0 || positionalCount == matches.count,
                    "Mixed positional and non-positional format specifiers in \(localizer.language.rawValue) '\(key)': \(text)"
                )
            }
        }

        // Formatting the five sample notification templates puts every argument in its right place.
        let tradedBelow = chinese.format("notifications.fact.sample.tradedBelow", "NVDA", "180.00", "10:15 AM")
        #expect(tradedBelow.hasPrefix("NVDA") && tradedBelow.contains("10:15 AM") && tradedBelow.contains("180.00"), "\(tradedBelow)")
        let sellFull = chinese.format("notifications.fact.sample.sellFull", "100", "AAPL", "225.00", "NASDAQ")
        #expect(sellFull.contains("100") && sellFull.contains("AAPL") && sellFull.contains("225.00") && sellFull.contains("NASDAQ"), "\(sellFull)")

        // No stray English ET, px, or tick in zh-Hans, and one word for trailing stop, delayed, and bracket.
        let forbiddenWords: [String] = [
            "\u{79FB}\u{52A8}\u{6B62}\u{635F}\u{5355}", // mobile trailing stop order
            "\u{79FB}\u{52A8}\u{6B62}\u{635F}\u{9650}\u{4EF7}\u{5355}", // mobile trailing stop limit order
            "\u{5EF6}\u{8FDF}", // alternate delayed
            "\u{6B62}\u{635F}\u{548C}\u{6B62}\u{76C8}" // alternate stop and target
        ]
        for key in Localizer.allKeys(for: .simplifiedChinese).sorted() {
            let text = chinese.string(key)
            let withoutSlots = text.replacing(#/\{\w+\}/#, with: "")
            let asciiTokens = Set(withoutSlots.matches(of: #/[A-Za-z]+/#).map { String($0.output) })
            #expect(asciiTokens.isDisjoint(with: ["ET", "px", "tick", "ticks"]), "Stray English token in \(key): \(text)")
            for word in forbiddenWords {
                #expect(!text.contains(word), "Inconsistent Chinese term in \(key): \(text)")
            }
        }
    }
}
