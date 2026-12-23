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

    @Test("Months with their own sums, newest first; the sum of all of them; IBKR's figures to the cent")
    func months() async throws {
        try await Self.withStore { store in
            #expect(await store.tradeHistory.importStatement(Self.statement(Self.someTrades)))
            let model = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(model.months.map(\.title) == ["November 2026", "October 2026", "September 2026"])
            #expect(model.months.map(\.heading.countText) == ["2 trades", "3 trades", "1 trade"])
            #expect(model.months.map(\.heading.realizedText) == [
                "Realized \u{2212}274.68", "Realized +37.65", nil
            ])
            #expect(model.months.map(\.heading.realizedTone) == [.negative, .positive, .neutral])
            #expect(model.total.countText == "6 trades" && model.total.realizedText == "Realized \u{2212}237.03")
            // 0.35 + 0.0125 + 1.30 + 0.35 + 0.01 + 0
            #expect(model.total.commissionText == "Commission 2.02")
            #expect(model.entries.map { if case .month = $0 { "month" } else { "trade" } }
                == ["month", "trade", "trade", "month", "trade", "trade", "trade", "month", "trade"])
            #expect(model.periodText == "Jan 2 \u{2013} Dec 3, 2026" && model.missingText == nil && !model.hasNothing)
        }
    }

    @Test("A row says what IBKR says: fractions, up to four decimals of a price, an option that ended without a price")
    func rows() async throws {
        try await Self.withStore { store in
            await store.tradeHistory.importStatement(Self.statement(Self.someTrades))
            let model = store.tradeHistory.viewModel(localizer: store.localizer)
            let expired = model.row(0), sold = model.row(1), evening = model.row(2), option = model.row(3), fraction = model.row(4)
            #expect(expired.side == "Expired" && expired.instrument == "NVDA Nov 20 200 C" && expired.price == "\u{2013}")
            #expect(expired.amount == "\u{2013}" && expired.commission == "\u{2013}" && expired.realized == "\u{2212}251.30")
            #expect(sold.side == "Sold" && sold.sideTone == .negative && sold.realizedTone == .negative)
            #expect(evening.time == "Oct 5, 8:30 PM" && evening.realized == "+37.65")
            #expect(option.quantity == "2" && option.amount == "250.00" && option.realized.isEmpty)
            #expect(fraction.quantity == "2.3075" && fraction.price == "200.1235" && fraction.amount == "461.78" && fraction.commission == "0.01")
            #expect(expired.noReplayReason == nil)
            #expect(HistoryWords(localizer: store.localizer).sentence(model.trades[0]) == "Expired 2 NVDA Nov 20 200 C")
            #expect(HistoryWords(localizer: store.localizer).sentence(model.trades[4]) == "Bought 2.3075 AAPL @ 200.1235")
        }
    }

    @Test("A tile for each trade date: a trade after 8:00 PM stands in the next one, with its weekday")
    func tiles() async throws {
        try await Self.withStore { store in
            let many = (0..<7).map { Row(symbol: "AAPL", time: "2025-12-01, 10:0\($0):00", quantity: "1", price: "10") }
            await store.tradeHistory.importStatement(Self.statement(Self.someTrades + many, period: "December 1, 2025 - December 3, 2026"))
            let model = store.tradeHistory.viewModel(localizer: store.localizer)
            #expect(model.days.count == 7)
            let evening = model.tile(2, currentYear: 2026)
            #expect(evening.id == TradeDate(year: 2026, month: 10, day: 6) && evening.title == "Tue, Oct 6")
            #expect(evening.lines.map(\.time) == ["Mon 8:30 PM"] && evening.lines[0].place < 0.05)
            let expired = model.tile(0, currentYear: 2026)
            #expect(expired.lines.first?.isEnd == true && expired.lines.first?.value == "expired")
            let older = model.tile(6, currentYear: 2026)
            #expect(older.title == "Mon, Dec 1, 2025" && older.moreText == "+2 more trades" && older.lines.count == 7)
            #expect(older.heading.realizedText == nil && HistoryViewModel.lineCount(of: model.days[6]) == 6)
            // The regular session is drawn from 9:30 AM to 4:00 PM of a trade date that begins at 8:00 PM.
            let regular = try #require(older.regularHours)
            #expect(abs(regular.lowerBound - 13.5 / 24) < 0.001 && abs(regular.upperBound - 20.0 / 24) < 0.001)
        }
    }

    @Test("The search finds one symbol with its options; the sums and the tiles are of it, and the line about days goes")
    func search() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            await history.importStatement(Self.statement(Self.someTrades, period: "January 2, 2026 - November 30, 2026"))
            #expect(history.viewModel(localizer: store.localizer).missingText == "Dec 1 \u{2013} Dec 3 are not imported yet.")
            history.setQuery(" nv")
            let model = history.viewModel(localizer: store.localizer)
            #expect(model.trades.count == 4 && Set(model.trades.map(\.contract.symbol)) == ["NVDA"])
            #expect(model.total.countText == "4 trades" && model.days.count == 4 && model.missingText == nil && model.noMatchText == nil)
            history.setQuery("zz")
            #expect(history.viewModel(localizer: store.localizer).noMatchText == "No trades in ZZ.")
            history.setQuery("")
            #expect(history.viewModel(localizer: store.localizer).trades.count == 6)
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

    @Test("Nothing in the list, the tiles, the notes and the import window is English in Chinese")
    func chinese() async throws {
        try await Self.withStore(settings: KeelSettings(language: .simplifiedChinese)) { store in
            let history = store.tradeHistory, words = store.localizer
            func isEnglish(_ text: String) -> Bool {
                text.replacing(/NVDA|AAPL|IBKR|IB|AM|PM|ET|CSV|PAPER|LIVE|DU|US|Keel|Mac|Client Portal|Forex|EUR|USD|[A-Z]$|[CP]\b/, with: "")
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
            texts += model.months.flatMap { [$0.title, $0.heading.countText, $0.heading.realizedText ?? "", $0.heading.commissionText] }
            texts += model.trades.indices.map { model.row($0).spoken }
            texts += model.days.indices.flatMap { place -> [String] in
                let tile = model.tile(place, currentYear: 2026)
                return [tile.title, tile.stripHelp, tile.noProfitText, tile.moreText ?? ""] + tile.lines.flatMap { [$0.time, $0.text, $0.value] }
            }
            texts += model.statements.flatMap { [$0.period, $0.countText, $0.help] } + [model.periodText]
            #expect(texts.filter(isEnglish).isEmpty, "\(texts.filter(isEnglish))")
        }
    }

    // MARK: - Import

    @Test("The invented trades are there until something is imported, then only what was imported; they are never in the person's database")
    func inventedUntilImported() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            #expect(history.content.isSample && history.content.trades.count == 92)
            #expect(history.viewModel(localizer: store.localizer).missingText == "Dec 1 \u{2013} Dec 3 are not imported yet.")
            let own = TradeHistoryStore(diskStore: store.diskStore, clock: store.clock)
            let accounts1 = try await own.accounts()
            #expect(accounts1.isEmpty)
            // A statement of another account leaves the invented trades of this one where they are.
            #expect(await history.importStatement(Self.statement(Self.someTrades, account: "U0000001")))
            #expect(history.content.isSample && history.content.trades.count == 92 && history.content.account == "DU0000000")
            #expect(await history.importStatement(Self.statement(Self.someTrades)))
            #expect(!history.content.isSample && history.content.trades.count == 6 && history.content.account == "DU0000000")
            let accounts2 = try await own.accounts()
            #expect(Set(accounts2) == ["U0000001", "DU0000000"])
            // The last statement goes: the list is empty, and the invented trades do not come back.
            await history.remove(try #require(history.content.statements.first))
            let model = history.viewModel(localizer: store.localizer)
            #expect(model.hasNothing && history.content.trades.isEmpty)
            await store.performUndo()
            #expect(history.content.trades.count == 6)
            await store.performRedo()
            #expect(history.content.trades.isEmpty)
            await own.close()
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

    @Test("A statement of another account is filed there; the line names it, masked, and its button goes to its History")
    func anotherAccount() async throws {
        try await Self.withStore { store in
            let history = store.tradeHistory
            await history.importStatement(Self.statement(Self.someTrades))
            await history.importStatement(Self.statement(Array(Self.someTrades.prefix(2)), account: "U0001234"))
            let note = try #require(history.noteViewModel(localizer: store.localizer)?.text)
            #expect(note.contains("LIVE U\u{2022}\u{2022}\u{2022}1234") && !note.contains("U0001234"))
            #expect(history.content.account == "DU0000000" && history.content.trades.count == 6, "The list stays where it is.")
            let other = try #require(history.noteViewModel(localizer: store.localizer)?.account)
            // The first import of another account made it one that can be picked.
            #expect(other == "U0001234" && store.accountChoices.map(\.number) == ["DU0000000", other, CanonicalMarket.liveAccountId])
            store.chooseAccount(other, forHistory: true)
            await store.answerConfirmationAlert(buttonIndex: 1)
            await store.settleAccount()
            #expect(store.shownAccount == other && store.portfolioState.activeTab == .history)
            #expect(history.content.account == other && history.content.trades.count == 2 && history.note == nil)
            #expect(store.livePositions.isEmpty && store.liveAccount == nil)
        }
        // A broker with another account: the same.
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        try await Self.withStore(broker: OtherMarketBroker(clock: clock), clock: clock) { store in
            let history = store.tradeHistory
            #expect(history.content.account == OtherMarketBroker.accountId && history.content.trades.isEmpty && !history.content.isSample)
            await history.importStatement(Self.statement(Self.someTrades, account: "U0001234"))
            #expect(history.content.account == OtherMarketBroker.accountId && history.content.trades.isEmpty)
            #expect(history.noteViewModel(localizer: store.localizer)?.text
                == "This statement is of LIVE U\u{2022}\u{2022}\u{2022}1234. 6 new trades are in the History of that account.")
        }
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
            #expect(history.content.isSample && history.content.trades.count == 92 && history.note == nil)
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
            store.selectPortfolioTab(.history)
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

    @Test("Ten thousand trades: read in the background, and the list, a row and a tile without a wait")
    func tenThousand() async throws {
        try await Self.withStore { store in
            var rows: [Row] = []
            var day = TradeDate(year: 2026, month: 1, day: 2)
            while rows.count < 10_000 {
                if SessionSchedule.usEquities.isTradingDay(day) {
                    for number in 0..<50 {
                        let minute = number < 10 ? "0\(number)" : "\(number)"
                        rows.append(Row(
                            symbol: number.isMultiple(of: 3) ? "AAPL" : "NVDA", time: "\(day.isoText), 10:\(minute):07", quantity: "\(number + 1)", price: "100.25"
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
            let scrolled = work { for place in stride(from: 0, to: 10_000, by: 40) { _ = model.row(place) } }
            #expect(built < .seconds(2) && again < .milliseconds(200) && scrolled < .seconds(1), "\(built) \(again) \(scrolled)")
        }
    }
}

private extension TradeDate {
    /// `"2026-01-02"`
    var isoText: String { String(format: "%04d-%02d-%02d", year, month, day) }
}
