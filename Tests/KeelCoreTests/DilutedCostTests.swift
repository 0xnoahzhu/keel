import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

private typealias Row = StatementWriter.Row

/// The diluted cost over invented statements and the fills of today (`PLAN.md` A58).
@Suite("KeelCore A58: the diluted cost")
@MainActor
struct DilutedCostTests {
    @MainActor
    private struct Desk {
        let store: KeelStore
        let broker: SimulatedBroker
        let clock: TestClock

        func say(_ events: BrokerEvent...) async {
            broker.publishForTests(events)
            await store.flushBrokerEvents()
        }

        func hold(_ symbol: String, _ quantity: Decimal, account: AccountNumber = "DU0000000") throws -> Position {
            let known = store.livePositions.first { $0.contract.symbol == symbol && $0.contract.kind != .option }
            return try Position(accountId: account, contract: known?.contract ?? .stock(symbol), quantity: quantity, averagePrice: 100)
        }

        func cost(_ symbol: String) -> DilutedCostViewModel? {
            store.effectivePositions.first { $0.contract.symbol == symbol && $0.contract.kind != .option }
                .flatMap(store.dilutedCostViewModel)
        }

        func fill(
            _ symbol: String, _ side: OrderSide, _ quantity: Decimal, _ price: Double, commission: Double? = 0, id: String, minute: Int = 800
        ) throws -> OrderExecution {
            try OrderExecution(
                execId: id, orderId: 9_000, accountId: "DU0000000", contract: hold(symbol, 1).contract, side: side, quantity: quantity,
                price: price, venue: "SMART", timestamp: store.newYorkDay.easternDate(minuteOfDay: minute), commission: commission
            )
        }
    }

    private static func withDesk(language: AppLanguageChoice = .english, _ body: @MainActor (Desk) async throws -> Void) async throws {
        let clock = TestClock(), broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, initialSettings: KeelSettings(language: language)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        await store.setHoldPrices(true)
        try await body(Desk(store: store, broker: broker, clock: clock))
        await store.shutdown()
    }

    /// The statement with the days at which it ends: the sample day is December 4.
    private static func statement(_ rows: [Row], from first: String = "January 2", through last: String = "December 3") -> Data {
        StatementWriter(
            period: "\(first), 2026 - \(last), 2026", generated: "2026-12-04, 06:00:00 EST", rows: rows,
            stocks: [("NVDA", "4815747"), ("AAPL", "265598"), ("NFLX", "15124833")]
        ).data
    }

    private static func trade(_ symbol: String, _ day: String, _ quantity: String, _ price: String, commission: String = "0") -> Row {
        Row(symbol: symbol, time: "2026-\(day), 10:15:00", quantity: quantity, price: price, commission: commission)
    }

    /// 100 at 100, sold at 150, 100 at 125.
    private static let ownersTrades = [
        trade("NFLX", "03-02", "100", "100"), trade("NFLX", "05-04", "-100", "150"), trade("NFLX", "10-26", "100", "125")
    ]

    // MARK: - The Sample Account

    @Test("As the sample account starts only Nvidia and Apple have a number; the others say why not")
    func atTheStart() async throws {
        try await Self.withDesk { desk in
            #expect(desk.cost("NVDA")?.text == "145.46" && desk.cost("AAPL")?.text == "218.19")
            for symbol in ["MSFT", "META", "SPY", "QQQ", "AMD"] {
                #expect(desk.cost(symbol)?.text == KeelFormat.emDash)
                #expect(desk.cost(symbol)?.reason?.hasSuffix("Dec 1 \u{2013} Dec 3 are not imported yet.") == true, "\(symbol)")
            }
            #expect(desk.cost("SPY")?.reason == "The imported trades add up to 100 shares, not 200. Dec 1 \u{2013} Dec 3 are not imported yet.")
            #expect(desk.store.livePositions.filter { $0.contract.kind == .option }.compactMap(desk.store.dilutedCost).isEmpty)
        }
    }

    @Test("With both statements every stock but SPY has the number of the prototype, and Diluted cost = Avg cost \u{2212} realized \u{00F7} shares")
    func bothStatements() async throws {
        try await Self.withDesk { desk in
            let sample = SampleTradeHistory.statement(through: TradeDate(year: 2026, month: 12, day: 3))
            #expect(sample.trades.count == 104)
            await desk.store.tradeHistory.importStatement(ActivityStatement(
                account: sample.account, period: sample.period, generatedAt: sample.generatedAt,
                trades: sample.trades, dividends: sample.dividends
            ))
            let numbers = ["NVDA": "145.46", "AAPL": "218.19", "MSFT": "407.98", "META": "588.00", "QQQ": "390.33", "AMD": "133.38"]
            for (symbol, number) in numbers { #expect(desk.cost(symbol)?.text == number, "\(symbol)") }
            #expect(desk.cost("SPY")?.reason == "The imported trades add up to 100 shares, not 200. Import earlier statements.")
            #expect(desk.cost("NVDA")?.note == "")

            let fills = desk.store.liveExecutions
            for position in desk.store.livePositions where position.contract.kind != .option && position.contract.symbol != "SPY" {
                let symbol = position.contract.symbol
                let cost = try #require(desk.store.dilutedCost(of: position)?.cost)
                var realized = 0.0
                for trade in sample.trades where trade.contract.symbol == symbol && trade.contract.option == nil {
                    realized += Double(trade.realizedProfit ?? 0)
                }
                for fill in fills where fill.contract.symbol == symbol && fill.contract.kind != .option { realized += fill.realizedPnL ?? 0 }
                let expected = position.averagePrice - realized / Double(position.quantity)
                #expect(abs(Double(cost.perShare) - expected) < 0.011, "\(symbol): \(cost.perShare), \(expected)")
            }
        }
    }

    @Test("The rounds of Nvidia, as the prototype writes them")
    func rounds() async throws {
        try await Self.withDesk { desk in
            let cost = try #require(desk.cost("NVDA"))
            #expect(cost.headText == "Diluted cost 145.46" && cost.groupTitle == "How the diluted cost came about")
            #expect(cost.since == "Since Apr 1, 2026, commissions included")
            #expect(cost.lines.map(\.days) == [
                "Apr 8 \u{2013} Jul 7", "Aug 25 \u{2013} Oct 7", "Since Oct 26", "Diluted cost", "With options and dividends"
            ])
            #expect(cost.lines.map(\.text) == [
                "Bought 400 @ 216.59, sold @ 274.05", "Bought 200 @ 215.55, sold @ 192.88", "Bought 600 @ 176.20",
                "(105,720.25 \u{2212} 18,441.67) \u{00F7} 600 shares", "Options \u{2212}143.90, dividends +127.50"
            ])
            #expect(cost.lines.map(\.value) == ["+22,978.15", "\u{2212}4,536.48", "105,720.25 paid", "145.46", "145.49"])
            #expect(cost.lines.map(\.sign) == [1, -1, 0, 0, 0])
            #expect(cost.lines[1].spoken == "Aug 25 \u{2013} Oct 7: Bought 200 @ 215.55, sold @ 192.88, lost 4,536.48.")
            #expect(cost.lines[4].spoken == "With options and dividends 145.49: Options \u{2212}143.90, dividends +127.50.")
            #expect(cost.note == "Dec 1 \u{2013} Dec 3 are not imported yet.")
        }
    }

    @Test("The same in Chinese")
    func chinese() async throws {
        try await Self.withDesk(language: .simplifiedChinese) { desk in
            let cost = try #require(desk.cost("NVDA"))
            #expect(cost.headText == "\u{644a}\u{8584}\u{6210}\u{672c} 145.46")
            #expect(cost.since == "2026\u{5e74}4\u{6708}1\u{65e5}\u{8d77}\u{ff0c}\u{542b}\u{4f63}\u{91d1}")
            #expect(cost.lines[0].text == "\u{4e70}\u{5165} 400 @ 216.59\u{ff0c}\u{5356}\u{51fa} @ 274.05")
            #expect(cost.lines[2].days == "10\u{6708}26\u{65e5}\u{8d77}")
            #expect(cost.lines[2].value == "\u{5171}\u{4ed8} 105,720.25")
            #expect(cost.lines[3].text.hasSuffix("\u{00F7} 600 \u{80a1}"))
            #expect(desk.cost("SPY")?.reason == "\u{5bfc}\u{5165}\u{7684}\u{4ea4}\u{6613}\u{5408}\u{8ba1} 100 \u{80a1}\u{ff0c}"
                + "\u{4e0d}\u{662f} 200 \u{80a1}\u{3002}12\u{6708}1\u{65e5}\u{81f3}12\u{6708}3\u{65e5}\u{5c1a}\u{672a}\u{5bfc}\u{5165}\u{3002}")
        }
    }

    // MARK: - Statements

    @Test("Import, a second statement that overlaps, Remove and Undo: the number follows")
    func statements() async throws {
        try await Self.withDesk { desk in
            let history = desk.store.tradeHistory
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", 100)]))
            await history.importStatement(Self.statement([Self.ownersTrades[2]], from: "October 1"))
            #expect(desk.cost("NFLX")?.text == "125.00" && desk.cost("NFLX")?.since?.contains("Oct 1, 2026") == true)
            // It has the trade of October too: that one counts once.
            await history.importStatement(Self.statement(Self.ownersTrades))
            #expect(desk.cost("NFLX")?.text == "75.00")
            let statement = try #require(history.content.statements.first { $0.period.lowerBound.month == 1 })
            await history.remove(statement)
            #expect(desk.cost("NFLX")?.text != "75.00")
            await desk.store.performUndo()
            #expect(desk.cost("NFLX")?.text == "75.00")
        }
    }

    @Test("Below zero, short, a fraction, more than five rounds, and a stock whose name or number changed")
    func cases() async throws {
        try await Self.withDesk { desk in
            let history = desk.store.tradeHistory
            @MainActor func shows(_ held: Decimal, _ rows: [Row]) async throws -> DilutedCostViewModel {
                await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", held)]))
                for statement in history.content.statements where !history.content.isSample { await history.remove(statement) }
                #expect(await history.importStatement(Self.statement(rows)))
                return try #require(desk.cost("NFLX"))
            }
            let below = try await shows(100, [
                Self.trade("NFLX", "03-02", "100", "100"), Self.trade("NFLX", "05-04", "-100", "250"), Self.trade("NFLX", "10-26", "100", "125")
            ])
            #expect(below.text == "\u{2212}25.00")
            #expect(below.note == "Below zero: NFLX earned more than these shares cost.")

            let short = try await shows(-50, [
                Self.trade("NFLX", "03-02", "100", "100", commission: "-1"), Self.trade("NFLX", "05-04", "-150", "120", commission: "-1.5")
            ])
            #expect(short.text == "159.95")
            #expect(short.lines.map(\.text) == [
                "Bought 100 @ 100.00, sold @ 120.00", "Sold 50 @ 120.00", "(5,999.50 + 1,998.00) \u{00F7} 50 shares"
            ])
            #expect(short.lines[1].value == "5,999.50 received")

            let part = try await shows(#require(Decimal(string: "1.2345")), [
                Self.trade("NFLX", "03-02", "1", "100"), Self.trade("NFLX", "05-04", "0.2345", "110")
            ])
            #expect(part.text == "101.90" && part.lines.last?.text == "125.80 \u{00F7} 1.2345 shares")

            var rounds: [Row] = []
            for month in 1...7 {
                rounds.append(Self.trade("NFLX", "0\(month)-05", "10", "100"))
                rounds.append(Self.trade("NFLX", "0\(month)-12", "-10", "102"))
            }
            let many = try await shows(10, rounds + [Self.trade("NFLX", "10-26", "10", "100")])
            #expect(many.lines.count == 7 && many.lines[0].text == "3 earlier rounds" && many.lines[0].value == "+60.00")
            #expect(many.lines[0].days == "Jan 5 \u{2013} Mar 12" && many.text == "86.00")

            let wrong = try await shows(1_000, [Self.trade("NFLX", "03-02", "100", "100")])
            #expect(wrong.reason == "The imported trades add up to 100 shares, not 1,000. Import earlier statements." && wrong.lines.isEmpty)
            #expect(wrong.groupTitle == "Diluted cost" && wrong.note == wrong.reason)
        }
    }

    @Test("A round of another year names the year once, a round over two years names both", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func otherYears(language: AppLanguageChoice) async throws {
        try await Self.withDesk(language: language) { desk in
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", 10)]))
            let trades = [("2025-09-15", "10"), ("2025-10-24", "-10"), ("2025-11-13", "10"), ("2026-01-05", "-10"), ("2026-10-26", "10")]
            let data = StatementWriter(
                period: "January 2, 2025 - December 3, 2026", generated: "2026-12-04, 06:00:00 EST",
                rows: trades.map { Row(symbol: "NFLX", time: "\($0.0), 10:15:00", quantity: $0.1, price: "100", commission: "0") },
                stocks: [("NFLX", "15124833")]
            ).data
            #expect(await desk.store.tradeHistory.importStatement(data))
            let days = try #require(desk.cost("NFLX")).lines.map(\.days)
            #expect(days == (language == .english
                ? ["Sep 15 \u{2013} Oct 24, 2025", "Nov 13, 2025 \u{2013} Jan 5", "Since Oct 26", "Diluted cost"]
                : ["2025\u{5E74}9\u{6708}15\u{65E5}\u{81F3}10\u{6708}24\u{65E5}",
                   "2025\u{5E74}11\u{6708}13\u{65E5}\u{81F3}1\u{6708}5\u{65E5}", "10\u{6708}26\u{65E5}\u{8D77}",
                   "\u{644A}\u{8584}\u{6210}\u{672C}"]))
        }
    }

    @Test("The contract number decides where both have one, a name where the statement has none")
    func matching() async throws {
        try await Self.withDesk { desk in
            let account: AccountNumber = "DU0000000", day = TradeDate(year: 2026, month: 5, day: 4)
            func trade(_ contract: RecordedContract, minute: Int) -> RecordedTrade {
                RecordedTrade(
                    account: account, contract: contract, time: day.easternDate(minuteOfDay: minute), tradeDate: day,
                    signedQuantity: 10, price: 50, amount: -500
                )
            }
            @MainActor func held(_ quantity: Decimal) throws -> Position {
                try Position(accountId: account, contract: Contract(conId: 77, symbol: "BRK B", kind: .stock), quantity: quantity, averagePrice: 50)
            }
            await desk.store.tradeHistory.importStatement(ActivityStatement(
                account: account, period: day...TradeDate(year: 2026, month: 12, day: 3), generatedAt: desk.clock.now, trades: [
                    trade(RecordedContract(symbol: "OLD", conId: 77), minute: 600), trade(RecordedContract(symbol: "BRK B"), minute: 601),
                    trade(RecordedContract(symbol: "BRK B", conId: 78), minute: 602)
                ]
            ))
            await desk.say(.positionsUpdated(accountId: account, positions: [try held(20)]))
            #expect(desk.store.dilutedCost(of: try held(20))?.cost?.perShare == 50)
        }
    }

    // MARK: - Today

    @Test("Without a statement: all bought today has a number, shares from before today have none")
    func withoutStatement() async throws {
        try await Self.withDesk { desk in
            for statement in desk.store.tradeHistory.content.statements { await desk.store.tradeHistory.remove(statement) }
            #expect(desk.cost("NVDA")?.reason == "The trades before today are not imported.")
            await desk.say(
                .executionRecorded(try desk.fill("NFLX", .buy, 10, 100, commission: 1, id: "n1")),
                .positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", 10)])
            )
            let cost = try #require(desk.cost("NFLX"))
            #expect(cost.text == "100.10" && cost.since == "Since today, commissions included")
            #expect(cost.lines.map(\.days) == ["Today", "Diluted cost"])
            #expect(cost.note == "Earlier trades are not imported.")

            // Here too the last number stays until the position has followed its fill.
            await desk.say(.executionRecorded(try desk.fill("NFLX", .buy, 10, 110, commission: 1, id: "n2")))
            #expect(desk.cost("NFLX")?.text == "100.10")
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", 20)]))
            #expect(desk.cost("NFLX")?.text == "105.10")
        }
    }

    @Test("A fill that a statement has too counts once; its commission counts when it comes")
    func fillAndStatement() async throws {
        try await Self.withDesk { desk in
            await desk.store.tradeHistory.importStatement(Self.statement(
                [Self.trade("NFLX", "10-26", "100", "125"), Self.trade("NFLX", "12-04", "10", "136")], through: "December 4"
            ))
            await desk.say(
                .executionRecorded(try desk.fill("NFLX", .buy, 10, 136, commission: nil, id: "n1", minute: 615)),
                .positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", 110)])
            )
            #expect(desk.cost("NFLX")?.text == "126.00")
            await desk.say(.executionUpdated(try desk.fill("NFLX", .buy, 10, 136, commission: 11, id: "n1", minute: 615)))
            #expect(desk.cost("NFLX")?.text == "126.10")
        }
    }

    @Test("The last number stays while the position waits for its fill, for two seconds; prices never work it out anew")
    func patience() async throws {
        try await Self.withDesk { desk in
            await desk.store.tradeHistory.importStatement(Self.statement(Self.ownersTrades))
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", 100)]))
            #expect(desk.cost("NFLX")?.text == "75.00")
            let before = desk.store.dilutedCostDesk.calculations
            _ = await desk.store.portfolioViewModel()
            let price = try Position(
                accountId: "DU0000000", contract: desk.hold("NFLX", 100).contract, quantity: 100, averagePrice: 100, marketPrice: 131
            )
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [price]))
            _ = await desk.store.portfolioViewModel()
            #expect(desk.cost("NFLX")?.text == "75.00" && desk.store.dilutedCostDesk.calculations == before)

            // The position first, then its fill.
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", 200)]))
            #expect(desk.cost("NFLX")?.text == "75.00")
            desk.clock.advance(by: .seconds(1))
            #expect(desk.cost("NFLX")?.text == "75.00")
            await desk.say(.executionRecorded(try desk.fill("NFLX", .buy, 100, 125, id: "n1")))
            #expect(desk.cost("NFLX")?.text == "100.00")

            // A fill whose position never comes.
            await desk.say(.executionRecorded(try desk.fill("NFLX", .buy, 100, 125, id: "n2")))
            #expect(desk.cost("NFLX")?.text == "100.00")
            for _ in 0..<50 { await Task.yield() }
            desk.clock.advance(by: .seconds(2))
            for _ in 0..<2_000 where desk.cost("NFLX")?.reason == nil { await Task.yield() }
            #expect(desk.cost("NFLX")?.reason == "The imported trades add up to 300 shares, not 200. Import earlier statements.")
        }
    }

    @Test("A replay of today before and after a fill: the positions and the trades of that moment")
    func replay() async throws {
        try await Self.withDesk { desk in
            let today = desk.store.newYorkDay
            let fill = try #require(desk.store.liveExecutions.first { $0.contract.symbol == "NVDA" && $0.contract.kind != .option })
            let minute = EasternWallTime(date: fill.timestamp).minuteOfDay
            #expect(desk.store.enterReplay(dayOffset: 0, relativeMinuteET: minute - 5))
            await desk.store.market.settled()
            let before = try #require(desk.store.effectivePositions.first { $0.contract.symbol == "NVDA" })
            let cost = try #require(desk.store.dilutedCost(of: before)?.cost)
            #expect(cost.quantity == before.quantity && cost.quantity != 600 && cost.currentRound.lastDay < today)
            #expect(desk.store.enterReplay(dayOffset: 0, relativeMinuteET: minute + 5))
            await desk.store.market.settled()
            #expect(desk.cost("NVDA")?.text == "145.46")
            #expect(desk.store.enterReplay(dayOffset: -1, relativeMinuteET: 700))
            #expect(desk.cost("NVDA") == nil)
        }
    }

    // MARK: - The Column

    @Test("The column stands after Avg cost, its dash says why, and sorting keeps the dashes last in both directions")
    func column() async throws {
        try await Self.withDesk { desk in
            @MainActor func rows() async -> [(symbol: String, text: String, help: String?)] {
                let tab = await desk.store.portfolioViewModel().positionsTab
                let place = tab.headers.firstIndex { $0.columnId == .dilutedCost }.map { $0 - 1 }
                return tab.rows.filter { $0.kind == .position }.compactMap { row in
                    place.map { (row.symbolTitle, row.cells[$0].text, row.cells[$0].tooltip) }
                }
            }
            let headers = await desk.store.portfolioViewModel().positionsTab.headers.map(\.columnId)
            #expect(headers == PortfolioColumnId.defaultVisibleColumns && headers[2...3] == [.averageCost, .dilutedCost])
            let first = await rows()
            #expect(first.first { $0.symbol == "NVDA" }?.text == "145.46" && first.first { $0.symbol == "NVDA" }?.help == nil)
            #expect(first.first { $0.symbol == "SPY" }?.help?.hasPrefix("The imported trades add up to 100 shares") == true)
            desk.store.togglePortfolioSort(column: .dilutedCost)
            #expect(await rows().prefix(3).map(\.text) == ["145.46", "218.19", KeelFormat.emDash])
            desk.store.togglePortfolioSort(column: .dilutedCost)
            #expect(await rows().prefix(3).map(\.text) == ["218.19", "145.46", KeelFormat.emDash])
            await desk.store.setPortfolioColumnVisible(.dilutedCost, isVisible: false)
            #expect(await rows().isEmpty)
            let chooser = await desk.store.portfolioViewModel().columnChooser
            #expect(chooser.addableGroups.flatMap(\.items).contains { $0.id == .dilutedCost && $0.tooltip?.hasPrefix("What the shares cost") == true })
        }
    }

    @Test("Columns written before: the old default gets the new column, chosen ones stay, and hiding it is remembered")
    func keptColumns() throws {
        func read(_ text: String) throws -> PortfolioColumnLayout {
            try JSONDecoder().decode(PortfolioColumnLayout.self, from: Data(text.utf8))
        }
        let old = try read(#"{"customWidths":["avg",80],"visibleColumns":["sym","qty","avg","last","day","unr","mv","pct"]}"#)
        #expect(old.hasDefaultColumns && old.customWidths == [.averageCost: 80])
        let chosen = try read(#"{"customWidths":[],"visibleColumns":["sym","qty","last"]}"#)
        #expect(chosen.visibleColumns == [.symbol, .quantity, .last])
        let hidden = PortfolioColumnLayout().hiding(.dilutedCost)
        let again = try JSONDecoder().decode(PortfolioColumnLayout.self, from: JSONEncoder().encode(hidden))
        #expect(again == hidden && !again.visibleColumns.contains(.dilutedCost))
    }

    // MARK: - A Long History

    @Test("10,000 trades are worked out in a moment")
    func longHistory() async throws {
        try await Self.withDesk { desk in
            let first = TradeDate(year: 2026, month: 1, day: 2), account: AccountNumber = "DU0000000"
            let start = first.easternDate(minuteOfDay: 600)
            func trade(_ symbol: String, _ minute: Int, _ quantity: Decimal) -> RecordedTrade {
                RecordedTrade(
                    account: account, contract: RecordedContract(symbol: symbol), time: start.addingTimeInterval(Double(minute) * 60),
                    tradeDate: first, signedQuantity: quantity, price: 100, amount: quantity * -100
                )
            }
            var trades = [trade("NFLX", -1, 5)]
            for place in 0..<10_000 { trades.append(trade(place < 5_000 ? "NFLX" : "NVDA", place, place % 2 == 0 ? 10 : -10)) }
            await desk.store.tradeHistory.importStatement(ActivityStatement(
                account: account, period: first...TradeDate(year: 2026, month: 12, day: 3), generatedAt: desk.clock.now, trades: trades
            ))
            await desk.say(.positionsUpdated(accountId: account, positions: [try desk.hold("NFLX", 5)]))
            #expect(desk.store.tradeHistory.content.trades.count == 10_001)
            let time = ContinuousClock().measure { #expect(desk.cost("NFLX")?.text == "100.00") }
            #expect(time < .seconds(1), "\(time)")
        }
    }
}
