import Foundation
import KeelTestSupport
import Synchronization
import Testing
@testable import KeelCore
@testable import KeelDomain
import KeelSimulate
@testable import KeelStorage

private typealias Row = StatementWriter.Row

/// The tab History over invented statements (`PLAN.md` A42).
@Suite("KeelCore A42: the history of trades")
@MainActor
struct TradeHistoryTests {
    private static func withStore(
        settings: KeelSettings? = nil, broker: (any KeelBroker)? = nil, clock: TestClock = TestClock(),
        _ body: @MainActor (KeelStore) async throws -> Void
    ) async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, initialSettings: settings)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        try await body(store)
        await store.shutdown()
    }

    private static func statement(
        _ rows: [Row], period: String = "January 2, 2026 - December 3, 2026", generated: String = "2026-12-04, 06:00:00 EST",
        account: String = "DU0000000"
    ) -> Data {
        StatementWriter(
            account: account, period: period, generated: generated, rows: rows,
            options: [["NVDA 20NOV26 200 C", "700100", "NVDA", "100", "2026-11-20", "C", "200"]]
        ).data
    }

    /// Three months, a fraction of a share, an evening, an option that expired, and Nvidia bought twice.
    private static let someTrades: [Row] = [
        Row(symbol: "NVDA", time: "2026-09-30, 10:15:00", quantity: "10", price: "100.5", commission: "-0.35"),
        Row(symbol: "AAPL", time: "2026-10-01, 09:40:00", quantity: "2.3075", price: "200.123456", commission: "-0.0125"),
        .option("NVDA 20NOV26 200 C", "2026-10-02, 11:00:00", "2", "1.25", commission: "-1.3"),
        Row(symbol: "NVDA", time: "2026-10-05, 20:30:00", quantity: "-4", price: "110", commission: "-0.35", profit: "37.65", code: "C"),
        Row(symbol: "AAPL", time: "2026-11-03, 15:00:00", quantity: "-2.3075", price: "190", commission: "-0.01", profit: "-23.38", code: "C"),
        .option("NVDA 20NOV26 200 C", "2026-11-20, 16:20:00", "-2", "0", commission: "0", profit: "-251.3", code: "C;Ep")
    ]

    // MARK: - The List

    /// Without the fills of today, December 4.
    private static let beforeToday = TradeDate(year: 2026, month: 1, day: 2)...TradeDate(year: 2026, month: 12, day: 3)

    @Test("Each stock with its own sums, the best result first, below the sums of all; IBKR's figures to the cent")
    func stocksAndTiles() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            #expect(await history.importStatement(Self.statement(Self.someTrades)))
            // The three fills of today stand among them.
            #expect(history.viewModel(localizer: store.localizer).rowCount == 6 + store.shownFills.count && store.shownFills.count == 3)
            history.choose(.dates(Self.beforeToday))
            let model = history.viewModel(localizer: store.localizer)
            // Commissions: 0.35 + 0.0125 + 1.30 + 0.35 + 0.01 + 0. Realized: 37.65 - 23.38 - 251.30.
            #expect(model.stocks.map(\.spoken) == [
                "All 2, 6, 2.02, \u{2212}237.03", "AAPL, 2, 0.02, \u{2212}23.38", "NVDA, 4, 2.00, \u{2212}213.65"
            ])
            #expect(model.stocks.map(\.tone) == [.negative, .negative, .negative])
            #expect(model.tiles.map(\.title) == ["Realized P&L", "Commission", "Bought and sold", "Trades", "Still held"])
            #expect(model.tiles.prefix(4).map(\.value) == ["\u{2212}237.03", "2.02", "2,595.21", "6"], "\(model.tiles.map(\.value))")
            #expect(model.steps.map { ($0.total * 100).rounded() } == [3_765, 1_427, -23_703] && model.steps.map(\.isLoss) == [false, true, true])
            #expect(model.missingText == nil && !model.hasNothing && model.emptyText == nil)

            history.choose(stock: "AAPL")
            let apple = history.viewModel(localizer: store.localizer)
            #expect(apple.rowCount == 2 && apple.tiles[0].value == "\u{2212}23.38" && apple.stocks.count == 3, "the list of stocks stays")
            // The same click again leaves it; All shows all of them.
            history.choose(stock: nil)
            #expect(history.viewModel(localizer: store.localizer).rowCount == 6)
        }
    }

    @Test("A head sorts; another click turns it round; a buy has no result and stands last either way")
    func sorting() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            await history.importStatement(Self.statement(Self.someTrades))
            history.choose(.dates(Self.beforeToday))
            @MainActor func stocks() -> [String] { history.viewModel(localizer: store.localizer).stocks.dropFirst().map(\.name) }
            @MainActor func results() -> [String] {
                let model = history.viewModel(localizer: store.localizer)
                return (0..<model.rowCount).map { model.row($0).realized }
            }
            #expect(stocks() == ["AAPL", "NVDA"])
            history.sort(stocksBy: .realized)
            #expect(stocks() == ["NVDA", "AAPL"])
            history.sort(stocksBy: .symbol)
            #expect(stocks() == ["AAPL", "NVDA"])
            history.sort(stocksBy: .commission)
            #expect(stocks() == ["NVDA", "AAPL"])
            history.sort(tradesBy: .realized)
            let none = results().last ?? "?"
            #expect(results() == ["+37.65", "\u{2212}23.38", "\u{2212}251.30", none, none, none])
            history.sort(tradesBy: .realized)
            #expect(results() == ["\u{2212}251.30", "\u{2212}23.38", "+37.65", none, none, none])
        }
    }

    @Test("A row says what IBKR says: fractions, up to four decimals of a price, an option that ended without a price")
    func rows() async throws {
        try await Self.withStore { store in
            await store.tradeHistory.importStatement(Self.statement(Self.someTrades))
            store.tradeHistory.choose(.dates(Self.beforeToday))
            let model = store.tradeHistory.viewModel(localizer: store.localizer)
            let expired = model.row(0), sold = model.row(1), evening = model.row(2), option = model.row(3), fraction = model.row(4)
            #expect(expired.side == "Expired" && expired.price == KeelFormat.emDash && expired.instrument == "NVDA Nov 20 200 C" && expired.realized == "\u{2212}251.30", "\(expired)")
            #expect(expired.amount == KeelFormat.emDash && expired.commission == KeelFormat.emDash)
            #expect(sold.side == "Sold" && sold.realizedTone == .negative)
            #expect(evening.time.contains("8:30 PM") && evening.realized == "+37.65")
            #expect(option.quantity == "2" && option.amount == "250.00")
            #expect(fraction.quantity == "2.3075" && fraction.price == "200.12" && fraction.amount == "461.78" && fraction.commission == "0.01")
            #expect(expired.noReplayReason == nil)
            #expect(HistoryWords(localizer: store.localizer).sentence(model.trade(0)) == "Expired 2 NVDA Nov 20 200 C")
            #expect(HistoryWords(localizer: store.localizer).sentence(model.trade(4)) == "Bought 2.3075 AAPL @ 200.12")
        }
    }

    @Test("The menu with the periods has only the years with trades, each with its result", arguments: [
        (years: [2026], titles: ["2026"]), (years: [2020, 2022, 2023, 2025, 2026], titles: ["2026", "2025", "2023", "2022", "2020"])
    ])
    func years(_ input: (years: [Int], titles: [String])) async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            await history.importStatement(Self.statement(input.years.flatMap { year in
                [
                    Row(symbol: "AAPL", time: "\(year)-03-03, 10:00:00", quantity: "1", price: "100"),
                    Row(symbol: "AAPL", time: "\(year)-03-04, 10:00:00", quantity: "-1", price: "101", profit: "\(year - 2000)", code: "C")
                ]
            }, period: "January 2, 2020 - December 3, 2026"))
            let model = history.viewModel(localizer: store.localizer)
            #expect(model.choices.map(\.title)
                == ["All Time", "Today", "This Month", "Last 3 Months"] + input.titles + ["Choose Dates\u{2026}"], "\(model.choices.map(\.title))")
            let years = model.choices.filter { if case .year = $0.period { true } else { false } }
            #expect(years.allSatisfy { $0.result == "+\((Int($0.title) ?? 0) - 2000).00" } || years.first?.title == "2026", "\(years.map(\.result))")
            #expect(model.choices.filter(\.isChosen).map(\.title) == ["All Time"] && model.choices.filter(\.beginsGroup).count == 2)
            history.choose(.year(input.years[0]))
            let year = history.viewModel(localizer: store.localizer)
            #expect(year.periodTitle == "\(input.years[0])" && year.stocks.first { $0.symbol == "AAPL" }?.trades == (input.years[0] == 2026 ? "3" : "2"), "with the fill of today")
        }
    }

    @Test("Without a trade the menu names no year, and the page is one sentence")
    func noYears() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        try await Self.withStore(broker: OtherMarketBroker(clock: clock), clock: clock) { store in
            let history = store.tradeHistory
            guard store.shownFills.isEmpty else { return #expect(!history.viewModel(localizer: store.localizer).hasNothing) }
            let model = history.viewModel(localizer: store.localizer)
            #expect(model.hasNothing && model.choices.count == 5 && model.steps.isEmpty && model.rowCount == 0)
        }
    }

    @Test("Marked days narrow the figures, the stocks and the trades; the curve stays; another period takes the mark away")
    func mark() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            await history.importStatement(Self.statement(Self.someTrades))
            history.choose(.dates(Self.beforeToday))
            let whole = history.viewModel(localizer: store.localizer)
            history.mark(TradeDate(year: 2026, month: 10, day: 1)...TradeDate(year: 2026, month: 10, day: 31))
            let marked = history.viewModel(localizer: store.localizer)
            #expect(marked.rowCount == 3 && marked.tiles[0].value == "+37.65" && marked.stocks[0].trades == "3")
            #expect(marked.steps == whole.steps && marked.markedText == "Oct 1 \u{2013} Oct 31, 2026", "\(marked.markedText ?? "")")
            // Where the pointer stands: the day and what had been earned until then.
            #expect(marked.reading(at: 1).text == "Dec 3: \u{2212}237.03", "\(marked.reading(at: 1).text)")
            #expect(marked.reading(at: 0).text.hasSuffix("0.00"))
            history.choose(.thisMonth)
            let month = history.viewModel(localizer: store.localizer)
            #expect(month.marked == nil && month.rowCount == 3, "only the fills of today")
            history.choose(.dates(TradeDate(year: 2026, month: 2, day: 2)...TradeDate(year: 2026, month: 2, day: 27)))
            #expect(history.viewModel(localizer: store.localizer).emptyText == "No trades here in this period.")
        }
    }

    @Test("The two dates of Choose Dates\u{2026}: a first day after the last one changes nothing in the other field, and the days between them count")
    func chosenDates() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            await history.importStatement(Self.statement(Self.someTrades))
            let choose = try #require(history.viewModel(localizer: store.localizer).choices.last)
            history.choose(choose.period)
            #expect(history.viewModel(localizer: store.localizer).dates != nil)
            history.chooseLastDay(TradeDate(year: 2026, month: 10, day: 2))
            history.chooseFirstDay(TradeDate(year: 2026, month: 11, day: 3))
            let model = history.viewModel(localizer: store.localizer), dates = try #require(model.dates)
            #expect(dates.first == TradeDate(year: 2026, month: 11, day: 3) && dates.last == TradeDate(year: 2026, month: 10, day: 2))
            #expect(model.days == TradeDate(year: 2026, month: 10, day: 2)...TradeDate(year: 2026, month: 11, day: 3))
            #expect(model.choices.filter(\.isChosen).map(\.id) == [choose.id])
        }
    }

    @Test("The search finds one symbol with its options, the figures are of it, and the line about days goes")
    func search() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            await history.importStatement(Self.statement(Self.someTrades, period: "January 2, 2026 - November 30, 2026"))
            history.choose(.dates(Self.beforeToday))
            #expect(history.viewModel(localizer: store.localizer).missingText == "Dec 1 \u{2013} Dec 3 are not imported yet.")
            history.setQuery(" nv")
            let model = history.viewModel(localizer: store.localizer)
            #expect(model.rowCount == 4 && (0..<4).allSatisfy { model.trade($0).contract.symbol == "NVDA" })
            #expect(model.tiles[3].value == "4" && model.missingText == nil && model.emptyText == nil)
            history.setQuery("zz")
            #expect(history.viewModel(localizer: store.localizer).emptyText == "No trades in ZZ.")
            history.setQuery("")
            #expect(history.viewModel(localizer: store.localizer).rowCount == 6)
        }
    }

    @Test("Days that no statement covers are named, the latest ones when there are many", arguments: [
        (periods: ["January 2, 2026 - December 2, 2026"], text: "Dec 3 is not imported yet."),
        (periods: ["January 2, 2026 - May 29, 2026", "June 8, 2026 - November 30, 2026"],
         text: "Jun 1 \u{2013} Jun 5, Dec 1 \u{2013} Dec 3 are not imported yet."),
        (periods: ["January 2, 2026 - January 30, 2026", "March 2, 2026 - March 31, 2026", "May 1, 2026 - May 29, 2026",
                   "July 1, 2026 - July 31, 2026", "September 1, 2026 - December 3, 2026"],
         text: "1 earlier gap, Apr 1 \u{2013} Apr 30, Jun 1 \u{2013} Jun 30, Aug 3 \u{2013} Aug 31 are not imported yet.")
    ])
    func gaps(_ input: (periods: [String], text: String)) async throws {
        try await Self.withStore { store in
            for period in input.periods {
                #expect(await store.tradeHistory.importStatement(Self.statement([], period: period)))
            }
            let model = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(model.missingText == input.text)
            #expect(model.statements.count == input.periods.count && !model.hasNothing)
        }
    }

    @Test("Nothing in the lists, the figures, the menu, the notes and the import window is English in Chinese")
    func chinese() async throws {
        try await Self.withStore(settings: KeelSettings(language: .simplifiedChinese)) { store in
            let history = store.tradeHistory, words = store.localizer
            func isEnglish(_ text: String) -> Bool {
                text.replacing(/NVDA|AAPL|AMD|IBKR|IB|AM|PM|ET|CSV|PAPER|LIVE|DU|US|Keel|Mac|Client Portal|Forex|EUR|USD|[A-Z]$|[CP]\b/, with: "")
                    .contains { $0.isASCII && $0.isLetter }
            }
            var texts: [String] = []
            await history.importStatement(Self.statement(Self.someTrades + [
                Row(currency: "EUR", symbol: "SAP", time: "2026-11-04, 10:00:00", quantity: "1", price: "1")
            ], period: "January 2, 2026 - June 5, 2026"))
            texts += [try #require(history.noteViewModel(localizer: words)).text]
            await history.importStatement(Self.statement(Self.someTrades))
            texts += [try #require(history.noteViewModel(localizer: words)).text]
            let model = history.viewModel(localizer: words)
            texts += (0..<model.rowCount).flatMap { [model.row($0).spoken, model.row($0).wholeTime ?? ""] }
            texts += model.stocks.map(\.spoken) + model.tiles.flatMap { [$0.title, $0.value, $0.help ?? ""] }
            texts += model.choices.flatMap { [$0.title, $0.result ?? ""] } + [model.periodTitle, model.reading(at: 0.5).text]
            texts += model.ticks(width: 600, spacing: 52).map(\.text)
            history.mark(TradeDate(year: 2026, month: 10, day: 1)...TradeDate(year: 2026, month: 10, day: 31))
            texts += [try #require(history.viewModel(localizer: words).markedText)]
            history.choose(.dates(TradeDate(year: 2026, month: 2, day: 2)...TradeDate(year: 2026, month: 2, day: 27)))
            texts += [try #require(history.viewModel(localizer: words).emptyText)]
            texts += model.statements.flatMap { [$0.period, $0.countText, $0.help] } + [model.periodText]
            #expect(texts.filter(isEnglish).isEmpty, "\(texts.filter(isEnglish))")
        }
    }

    // MARK: - Import

    @Test("The invented trades are there until something is imported, then only what was imported; they are never in the person's database")
    func inventedUntilImported() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            #expect(history.content.isSample && history.content.trades.count == 99)
            #expect(history.viewModel(localizer: store.localizer).missingText == "Dec 1 \u{2013} Dec 3 are not imported yet.")
            let own = TradeHistoryStore(diskStore: store.diskStore, clock: store.clock)
            let accounts1 = try await own.accounts()
            #expect(accounts1.isEmpty)
            // A statement of another account leaves the invented trades of this one where they are.
            #expect(await history.importStatement(Self.statement(Self.someTrades, account: "U0000001")))
            #expect(history.content.isSample && history.content.trades.count == 99 && history.content.account == "DU0000000")
            #expect(await history.importStatement(Self.statement(Self.someTrades)))
            #expect(!history.content.isSample && history.content.trades.count == 6 && history.content.account == "DU0000000")
            let accounts2 = try await own.accounts()
            #expect(Set(accounts2) == ["U0000001", "DU0000000"])
            // The last statement goes: the list is empty, and the invented trades do not come back.
            await history.remove(try #require(history.content.statements.first))
            let model = history.viewModel(localizer: store.localizer)
            #expect(model.rowCount == store.shownFills.count && history.content.trades.isEmpty)
            await store.performUndo()
            #expect(history.content.trades.count == 6)
            await store.performRedo()
            #expect(history.content.trades.isEmpty)
            await own.close()
        }
    }

    @Test("A207: ⌘Z while a statement is being removed brings it back, and leaves the change before it alone")
    func undoWhileRemoving() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory, theme = store.settings.theme
            #expect(await history.importStatement(Self.statement(Self.someTrades)))
            try await store.setTheme(theme == .dark ? .light : .dark)
            let changed = store.settings.theme, statement = try #require(history.content.statements.first)
            let disk = HeldDisk()
            await disk.hold(history.database)
            let removing = Task { await history.remove(statement) }
            for _ in 0..<50 { await Task.yield() }
            let undoing = Task { await store.dispatchCommand(.undo) }
            for _ in 0..<50 { await Task.yield() }
            disk.goOn()
            await removing.value
            #expect(await undoing.value)
            #expect(history.content.trades.count == 6)
            #expect(store.settings.theme == changed)
        }
    }

    @Test("The line above the list says what an import brought: new, already there, left out")
    func notes() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            @MainActor func note() -> String? { history.noteViewModel(localizer: store.localizer)?.text }
            await history.importStatement(Self.statement(Array(Self.someTrades.prefix(4)), period: "January 2, 2026 - October 30, 2026"))
            #expect(note() == "4 new trades.")
            await history.importStatement(Self.statement(Self.someTrades))
            #expect(note() == "2 new trades. 4 were already here.")
            await history.importStatement(Self.statement(Self.someTrades))
            #expect(note() == "Nothing new. All 6 trades were already here.")
            await history.importStatement(Self.statement(Self.someTrades + [
                Row(currency: "EUR", symbol: "SAP", time: "2026-11-04, 10:00:00", quantity: "1", price: "1"),
                Row(category: "Forex", symbol: "EUR.USD", time: "2026-11-04, 10:00:00", quantity: "1", price: "1"),
                Row(symbol: "NVDA", time: "2026-11-05, 10:00:00", quantity: "1", price: "101")
            ]))
            #expect(note() == "1 new trade. 6 were already here. 2 lines were left out: EUR, Forex.")
            await history.remove(try #require(history.content.statements.first))
            #expect(note()?.hasSuffix("was removed.") == true && history.noteViewModel(localizer: store.localizer)?.undo != nil)
            history.closeNote()
            #expect(note() == nil)
        }
    }

    @Test("A statement of another account: the page shows it, All Time, one line names the login, today's fills are not in it, and the choice leads back")
    func anotherAccount() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(gatewayRun: .likeGateway, isLikeGateway: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let history = store.tradeHistory, words = store.localizer
        await history.importStatement(Self.statement(Self.someTrades))
        let own = history.shown.trades.count, paper: AccountNumber = "DU0000000", live: AccountNumber = "U0001234"
        #expect(history.accountViewModel(localizer: words) == HistoryAccountViewModel(choices: [], line: nil), "One account has trades: no menu.")
        history.choose(.today)
        await history.importStatement(Self.statement(Self.someTrades.dropLast(4), account: live.text))
        #expect(history.shown.account == live && history.shown.trades.count == 2 && history.page.period == .allTime)
        #expect(store.shownAccount == paper && !store.livePositions.isEmpty, "Only the page has changed.")
        var account = history.accountViewModel(localizer: words)
        #expect(account.choices.map(\.number) == [paper, live] && account.choices.map(\.isShown) == [false, true])
        #expect(account.choices.map(\.title) == ["PAPER \(paper.masked)", "LIVE \(live.masked)"])
        #expect(account.line == "Trades of LIVE \(live.masked). Signed in now: PAPER \(paper.masked).")
        let page = history.viewModel(localizer: words)
        #expect(page.tiles.contains { "\($0)".contains("this account is not signed in") }, "\(page.tiles)")

        // A card made here is one of the account that the page shows: no tag of the login, none of its positions, nothing of today.
        await store.navigate(to: .history)
        store.cards.open()
        let card = try #require(store.cards.model())
        #expect(card.page.options.paper.isEmpty && !card.choices.joined().contains { if case .position = $0.subject { true } else { $0.subject == .today } })
        store.cards.close()

        await history.look(at: paper)
        account = history.accountViewModel(localizer: words)
        #expect(history.shown.account == paper && history.shown.trades.count == own && account.line == nil && account.choices.count == 2)
        await history.look(at: live)
        // Removing the statement takes the menu away, and the page is at the account of the login.
        await history.remove(try #require(history.shown.statements.first))
        #expect(history.accountViewModel(localizer: words) == HistoryAccountViewModel(choices: [], line: nil))
        #expect(history.shown.account == paper && history.shown.trades.count == own)

        // Another login puts the choice back; without a connection the line names no login.
        await history.importStatement(Self.statement(Self.someTrades.dropLast(4), account: live.text))
        await store.gatewaySignsIn(to: [live])
        #expect(history.shown.account == live && history.accountViewModel(localizer: words).line == nil)
        await history.look(at: paper)
        #expect(history.accountViewModel(localizer: words).line?.hasSuffix("Signed in now: LIVE \(live.masked).") == true)
        await (store.broker as? SimulatedBroker)?.setConnectionUp(false)
        await store.flushBrokerEvents()
        #expect(history.accountViewModel(localizer: words).line == "Trades of PAPER \(paper.masked). Not connected.")
        await store.shutdown()
    }

    @Test("The account of the login has no trades and one other has: that one is shown, with its line and without a menu")
    func onlyTheOtherHasTrades() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(gatewayRun: .likeGateway, isLikeGateway: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.gatewaySignsIn(to: [CanonicalMarket.liveAccountId])
        let history = store.tradeHistory
        #expect(history.shown.account == CanonicalMarket.liveAccountId && history.shown.trades.isEmpty && !history.content.isSample)
        await history.importStatement(Self.statement(Self.someTrades, account: "U0001234"))
        await history.load()
        #expect(history.shown.account == "U0001234" && history.shown.trades.count == 6)
        let account = history.accountViewModel(localizer: store.localizer)
        #expect(account.choices.isEmpty, "\(account.choices)")
        #expect(account.line?.hasPrefix("Trades of LIVE U\u{2022}\u{2022}\u{2022}1234. Signed in now: ") == true)
        await store.shutdown()
    }

    @Test("A wrong file brings nothing, is named, and the step that helps is marked", arguments: [
        (title: "Transaction History", baseCurrency: "USD", step: 2 as Int?, says: "Transactions export"),
        (title: "Realized Summary", baseCurrency: "USD", step: 2, says: "another report (Realized Summary)"),
        (title: "Activity Statement", baseCurrency: "EUR", step: nil, says: "base currency of this statement is EUR")
    ])
    func wrongFile(_ input: (title: String, baseCurrency: String, step: Int?, says: String)) async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            let data = StatementWriter(title: input.title, baseCurrency: input.baseCurrency, rows: Self.someTrades).data
            #expect(await !history.importStatement(data))
            var shown = history.importViewModel(localizer: store.localizer)
            #expect(shown.markedStep == input.step && shown.problem?.contains(input.says) == true, "\(shown.problem ?? "")")
            #expect(history.content.isSample && history.content.trades.count == 99 && history.note == nil)
            #expect(await !history.importStatement(Data("Name,Amount\na,1\n".utf8)))
            #expect(history.importViewModel(localizer: store.localizer).markedStep == 3)
            #expect(await !history.importFile(store.diskStore.rootDirectory.appendingPathComponent("nothing.csv")))
            #expect(history.importViewModel(localizer: store.localizer).problem == "The file cannot be read. Choose it again, or download it once more.")
            history.beginImport()
            shown = history.importViewModel(localizer: store.localizer)
            #expect(shown.problem == nil && !shown.isReading)
        }
    }

    @Test("Reset Keel takes the imported trades away, on the disk as well")
    func reset() async throws {
        try await Self.withStore { store in
            await store.tradeHistory.importStatement(Self.statement(Self.someTrades))
            await store.navigate(to: .history)
            #expect(await store.lockWorkspace())
            let lock = LockScreenViewModel(store: store)
            await lock.openReset()
            await lock.typeResetText("RESET")
            #expect(await lock.confirmReset())
            #expect(store.tradeHistory.note == nil && !store.tradeHistory.content.trades.contains { $0.account != "DU0000000" })
            let own = TradeHistoryStore(diskStore: store.diskStore, clock: store.clock)
            let accounts3 = try await own.accounts()
            #expect(accounts3.isEmpty)
            await own.close()
        }
    }

    @Test("Ten thousand trades of four hundred stocks: read in the background, and the sums, a mark and the rows without a wait")
    func tenThousand() async throws {
        try await Self.withStore { store in
            var rows: [Row] = []
            var day = TradeDate(year: 2026, month: 1, day: 2)
            while rows.count < 10_000 {
                if SessionSchedule.usEquities.isTradingDay(day) {
                    for number in 0..<50 {
                        let minute = number < 10 ? "0\(number)" : "\(number)"
                        rows.append(Row(
                            symbol: "S\(rows.count % 400)", time: "\(day.isoText), 10:\(minute):07", quantity: "\(number + 1)", price: "100.25"
                        ))
                    }
                }
                day = day.addingCalendarDays(1)
            }
            let history = store.tradeHistory
            // The file cannot be read before this test lets it go on. Whoever reads it on the main actor keeps the test from doing so.
            let isLetGo = DispatchSemaphore(value: 0), wasLetGo = Mutex(false), data = Self.statement(rows)
            history.readFile = { _ in
                let answer = isLetGo.wait(timeout: .now() + 60) == .success
                wasLetGo.withLock { $0 = answer }
                return data
            }
            let importing = Task { await history.importFile(URL(fileURLWithPath: "/statement.csv")) }
            while !history.isReading { await Task.yield() }
            #expect(history.importViewModel(localizer: store.localizer).isReading)
            isLetGo.signal()
            #expect(await importing.value && wasLetGo.withLock { $0 })
            #expect(!history.isReading)
            #expect(history.content.trades.count == 10_000)
            // The time this thread worked: a busy machine must not decide the result.
            func work(_ body: () -> Void) -> Duration {
                let begin = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                body()
                return .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - begin))
            }
            let built = work { _ = history.viewModel(localizer: store.localizer) }
            let model = history.viewModel(localizer: store.localizer)
            let again = work { for _ in 0..<1_000 { _ = history.viewModel(localizer: store.localizer) } }
            let scrolled = work { for place in stride(from: 0, to: model.rowCount, by: 40) { _ = model.row(place) } }
            #expect(model.stocks.count >= 401)
            // What each move of the pointer costs while days are marked.
            let marked = work {
                for days in 1...10 {
                    history.mark(TradeDate(year: 2026, month: 2, day: 2)...TradeDate(year: 2026, month: 3, day: days), isMoving: true)
                    _ = history.viewModel(localizer: store.localizer)
                }
            }
            #expect(built < .seconds(2) && again < .milliseconds(200) && scrolled < .seconds(1), "\(built) \(again) \(scrolled)")
            #expect(marked < .seconds(2), "\(marked)")
        }
    }
}

private extension TradeDate {
    /// `"2026-01-02"`
    var isoText: String { String(format: "%04d-%02d-%02d", year, month, day) }
}
