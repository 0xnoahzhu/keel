import Foundation
import Testing
@testable import KeelDomain

/// A123: the 114 columns of the positions, what they are called, and how each of their figures comes about.
@Suite("A123: the columns of the positions")
struct PortfolioColumnsTests {
    private static let today = TradeDate(year: 2026, month: 12, day: 4)

    // MARK: - The Table

    private struct Drawn {
        let id: String, group: String, name: String, width: Double
    }

    /// The columns as the prototype writes them, in its order.
    private static func prototype() throws -> (columns: [Drawn], start: [String]) {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appending(path: "design/mockup-src/app/parts/portfolio.js"), encoding: .utf8)
        let short = /(?:^|\W)c\('(\w+)', '([^']+)', '([^']+)', (\d+)/
        let long = /\{id: '(\w+)', label: '([^']+)', g: '([^']+)', w: (\d+)/
        var found: [(place: String.Index, column: Drawn)] = []
        for match in source.matches(of: short) {
            let name = String(match.3)
            // A head is never narrower than its name.
            let least = (Double(name.count) * 5.9).rounded(.up) + 16
            found.append((match.range.lowerBound, Drawn(id: String(match.1), group: String(match.2), name: name, width: max(Double(match.4) ?? 0, least))))
        }
        for match in source.matches(of: long) {
            found.append((match.range.lowerBound, Drawn(id: String(match.1), group: String(match.3), name: String(match.2), width: Double(match.4) ?? 0)))
        }
        let start = try #require(source.firstMatch(of: /const DEF = \[([^\]]+)\]/))
        return (found.sorted { $0.place < $1.place }.map(\.column), start.1.matches(of: /'(\w+)'/).map { String($0.1) })
    }

    @Test("Names, groups, order, widths and the first ten are those of the prototype")
    func asInThePrototype() throws {
        let (drawn, start) = try Self.prototype()
        #expect(drawn.count == 114 && PortfolioColumnId.allCases.count == 114)
        #expect(PortfolioColumnGroup.allCases.count == 9)
        for group in PortfolioColumnGroup.allCases {
            let own = PortfolioColumnId.allCases.filter { $0.group == group }
            let theirs = drawn.filter { $0.group == group.title }
            #expect(own.map(\.rawValue) == theirs.map(\.id), "\(group)")
            #expect(own.map(\.label) == theirs.map(\.name), "\(group)")
            let expectedWidths = zip(own, theirs).map { col, their in
                if col == .symbol { return 162.0 }
                if col == .earnings { return 111.0 }
                return col.isNumeric ? (their.width * 1.16).rounded() : their.width
            }
            #expect(own.map(\.defaultWidth) == expectedWidths, "\(group)")
        }
        #expect(PortfolioColumnId.defaultVisibleColumns.map(\.rawValue) == start)
        #expect(PortfolioColumnId.firstToLeave == [.earnings, .percentOfNetLiq, .marketValue, .dilutedCost])
    }

    @Test("A set of an earlier version: what a person chose stays, and only the untouched start is replaced by the new one")
    func savedSets() throws {
        func read(_ text: String) throws -> PortfolioColumnLayout { try JSONDecoder().decode(PortfolioColumnLayout.self, from: Data(text.utf8)) }
        // Every id that was ever written is still one.
        let old = ["sym", "qty", "last", "chgp", "range", "bid", "ask", "vol", "avg", "cost", "mv", "tc", "day", "unr", "real", "pct", "beta", "bwd", "delta", "gamma", "theta", "mm", "dte", "iv"]
        let list = old.map { "\"\($0)\"" }.joined(separator: ",")
        let all = try read("{\"customWidths\":[\"avg\",120],\"visibleColumns\":[\(list)],\"defaults\":2}")
        #expect(all.visibleColumns.map(\.rawValue) == old && all.customWidths == [.averageCost: 120])
        let first = try read(#"{"customWidths":[],"visibleColumns":["sym","qty","avg","last","day","unr","mv","pct"]}"#)
        let second = try read(#"{"customWidths":["mv",120],"visibleColumns":["sym","qty","avg","tc","last","day","unr","mv","pct"],"defaults":2}"#)
        let clamped = try read(#"{"customWidths":["mv",10],"visibleColumns":["sym","qty","avg","tc","last","day","unr","mv","pct"],"defaults":2}"#)
        #expect(first.hasDefaultColumns && second.hasDefaultColumns && second.customWidths == [.marketValue: 120])
        #expect(clamped.hasDefaultColumns && clamped.customWidths == [.marketValue: PortfolioColumnId.minColumnWidth])
        // Without the earnings since this version: somebody has taken them away.
        let hidden = PortfolioColumnLayout().hiding(.earnings)
        let again = try JSONDecoder().decode(PortfolioColumnLayout.self, from: JSONEncoder().encode(hidden))
        #expect(again == hidden && !again.hasDefaultColumns)

        // A245 P4: optional `leavesRoom` field — old files lack it (defaults false), comparison includes it,
        // Reset clears it, and default/filled JSON omits it so older versions ignore it cleanly.
        #expect(!first.leavesRoom && !second.leavesRoom && !hidden.leavesRoom)
        let filled = PortfolioColumnLayout().settingWidths([.symbol: 162, .averageCost: 72], leavesRoom: false)
        let free = PortfolioColumnLayout().settingWidths([.symbol: 162, .averageCost: 72], leavesRoom: true)
        #expect(filled != free && !free.isDefault)
        let filledJSON = String(decoding: try JSONEncoder().encode(filled), as: UTF8.self)
        let freeJSON = String(decoding: try JSONEncoder().encode(free), as: UTF8.self)
        #expect(!filledJSON.contains("leavesRoom") && freeJSON.contains("leavesRoom"))
        let decodedFilled = try read(filledJSON)
        let decodedFree = try read(freeJSON)
        #expect(decodedFilled == filled && decodedFree == free && decodedFree.leavesRoom)
        #expect(free.moving(.averageCost, to: 1).leavesRoom)
        #expect(free.hiding(.earnings).leavesRoom)
        #expect(free.showing(.beta).leavesRoom)
        #expect(!PortfolioColumnLayout.default.leavesRoom)
    }

    // MARK: - The Figures

    private static func row(
        _ contract: Contract, quantity: Decimal = 100, average: Double = 50, quote: Quote? = nil, day: Double? = nil, unrealized: Double? = nil,
        greeks: OptionGreeks? = nil, mark: Double? = nil
    ) throws -> PositionRow {
        let position = try Position(
            accountId: "DU0000000", contract: contract, quantity: quantity, averagePrice: average, marketPrice: mark, dayPnL: day,
            unrealizedPnL: unrealized, greeks: greeks
        )
        let quotes = contract.kind == .option ? [:] : quote.map { [contract.symbol: $0] } ?? [:]
        let rows = PortfolioCalculator.positionRows(
            positions: [position], quotesBySymbol: quotes, optionQuotesByContractId: contract.kind == .option ? quote.map { [contract.id: $0] } ?? [:] : [:],
            netLiquidationOverride: 100_000, referenceTradeDate: today, usesStoredValuation: mark != nil
        )
        return try #require(rows.first)
    }

    private static let stock = try! Contract.stock("ABCD")

    private static let wholeQuote: Quote = {
        var figures = QuoteStatistics()
        figures.week26High = 70
        figures.week13Low = 41
        figures.callVolume = 400
        figures.putVolume = 100
        figures.callOpenInterest = 2_000
        figures.putOpenInterest = 3_000
        figures.trades = 1_234
        return Quote(
            symbol: "ABCD", last: 55, lastSize: 3, bid: 54.98, ask: 55.02, bidSize: 4, askSize: 6, open: 52, high: 56, low: 51, previousClose: 50,
            regularClose: 49, vwap: 54, volume: 9_000, averageVolume: 8_000, week52High: 80, week52Low: 40, historicalVolatility: 0.25,
            optionImpliedVolatility: 0.3, shortableShares: 5_000, shortableLevel: 3, borrowFeeRate: 0.25,
            lastTradeTimestamp: today.easternDate(hour: 13, minute: 0), optionVolumeAverage: 700
        ).with(QuoteExtras(
            venues: QuoteVenues(bid: ["ARCA"], ask: ["NYSE", "IEX"]), auction: AuctionFigures(matchedShares: 900, price: 55.5, imbalance: -300),
            dividend: DividendReport(
                trailingTwelveMonths: 1, nextTwelveMonths: 1.1,
                next: DividendInfo(
                    trailingTwelveMonths: 1, nextTwelveMonths: 1.1, nextExDate: "Dec 18", nextExTradeDate: TradeDate(year: 2026, month: 12, day: 18),
                    nextAmount: 0.275
                )
            ),
            statistics: figures
        ))
    }()

    private static func near(_ value: PortfolioColumnValue, _ figure: Double) -> Bool {
        guard case .number(let own)? = value.sortKey else { return false }
        return abs(own - figure) < 0.000_1
    }

    @Test("The figures of a stock: each one from what IBKR sent, by the formula of its help")
    func figuresOfAStock() throws {
        let row = try Self.row(Self.stock, quote: Self.wholeQuote, day: 500, unrealized: 500, mark: 55)
        let sources = PositionSources(quote: Self.wholeQuote, today: Self.today)
        let expected: [PortfolioColumnId: Double] = [
            .averageCost: 50, .costBasis: 5_000, .marketValue: 5_500, .percentOfNetLiq: 5.5, .dayPnL: 500, .dayPnLPercent: 10,
            .unrealized: 500, .unrealizedPercent: 10, .last: 55, .change: 5, .changePercent: 10, .changeSinceOpen: 3,
            .changeSinceOpenPercent: 3 / 52.0 * 100, .lastSize: 3, .bid: 54.98, .ask: 55.02, .bidSize: 4, .askSize: 6, .mid: 55, .spread: 0.04,
            .open: 52, .high: 56, .low: 51, .dayRange: 5, .previousClose: 50, .volume: 9_000, .vwap: 54, .lastRegular: 49,
            .nextDividend: 0.275, .dividendsNext12Months: 1.1, .dividendsPast12Months: 1, .dividendYield: 2, .high52Weeks: 80, .low52Weeks: 40,
            .high26Weeks: 70, .low13Weeks: 41, .averageVolume: 8_000, .impliedVolatility30Days: 30, .historicalVolatility30Days: 25,
            .impliedToHistorical: 1.2, .callVolume: 400, .putVolume: 100, .putCallVolume: 0.25, .callOpenInterest: 2_000,
            .putOpenInterest: 3_000, .putCallOpenInterest: 1.5, .averageOptionVolume: 700, .trades: 1_234, .auctionPrice: 55.5,
            .auctionVolume: 900, .imbalance: -300, .shortableShares: 5_000, .borrowFee: 0.25, .delta: 100
        ]
        for (column, figure) in expected {
            let value = row.value(of: column, from: sources)
            #expect(Self.near(value, figure), "\(column): \(value) instead of \(figure)")
        }
        #expect(row.value(of: .shortable, from: sources) == .word(.easyToBorrow))
        #expect(row.value(of: .halted, from: sources) == .word(.no) && row.value(of: .dataKind, from: sources) == .word(.live))
        #expect(row.value(of: .askExchange, from: sources) == .text("NYSE, IEX") && row.value(of: .lastExchange, from: sources) == .missing)
        #expect(row.value(of: .nextDividendDate, from: sources) == .day(TradeDate(year: 2026, month: 12, day: 18)))
        #expect(row.value(of: .type, from: sources) == .word(.stock))
        // A strike, a greek of an option and the value of a fund say nothing about a stock.
        for column in PortfolioColumnId.allCases where column.group == .options || column.group == .fund {
            #expect(row.value(of: column, from: sources) == .meaningless, "\(column)")
        }
    }

    @Test("Nothing was sent: a dash wherever the column means something, and never a zero")
    func nothingSent() throws {
        let contracts = [
            Self.stock, try Contract.etf("EFGH"),
            try Contract.option(underlying: "ABCD", expiry: "20261218", strike: 60, right: .put, multiplier: 100)
        ]
        for contract in contracts {
            let row = try Self.row(contract)
            let known: Set<PortfolioColumnId> = [
                .symbol, .name, .type, .quantity, .averageCost, .costBasis, .underlying, .expiry, .strike, .right, .daysToExpiry, .multiplier,
                .lastTradeDay, .stockType, .exchange, .delta, .tradingClass, .minTick, .tradingHours, .regularHours
            ]
            // A bought option ties up no margin, whatever it costs.
            for column in PortfolioColumnId.allCases where !known.contains(column) && !(contract.kind == .option && column == .maintenanceMargin) {
                let value = row.value(of: column, from: PositionSources(today: Self.today))
                #expect(value == .missing || value == .meaningless, "\(contract.kind) \(column): \(value)")
            }
        }
    }

    @Test("A half of a figure is none: no change without the close, no middle of a crossed quote, no ratio by zero")
    func halves() throws {
        func value(_ column: PortfolioColumnId, _ quote: Quote, day: Double? = nil) throws -> PortfolioColumnValue {
            try Self.row(Self.stock, quote: quote, day: day).value(of: column, from: PositionSources(quote: quote, today: Self.today))
        }
        let trade = Quote(symbol: "ABCD", last: 55, lastTradeTimestamp: Self.today.easternDate(hour: 13, minute: 0))
        for column in [PortfolioColumnId.change, .changePercent, .changeSinceOpen, .changeSinceOpenPercent, .mid, .spread, .dayRange, .dividendYield] {
            #expect(try value(column, trade) == .missing, "\(column)")
        }
        let crossed = Quote(symbol: "ABCD", bid: 55.1, ask: 55)
        #expect(try value(.mid, crossed) == .missing && value(.spread, crossed) == .missing)
        var figures = QuoteStatistics()
        figures.callVolume = 0
        figures.putVolume = 10
        #expect(try value(.putCallVolume, trade.with(QuoteExtras(statistics: figures))) == .missing)
        #expect(try value(.callVolume, trade.with(QuoteExtras(statistics: figures))) == .count(0), "A zero that was sent is one.")
    }

    @Test("The figures of an option come from its own line and its own details")
    func figuresOfAnOption() throws {
        let contract = try Contract.option(underlying: "ABCD", expiry: "20261218", strike: 60, right: .put, multiplier: 100)
        let greeks = OptionGreeks(impliedVolatility: 0.42, delta: -0.6, gamma: 0.031, theta: -0.05, vega: 0.08, optionPrice: 5.2, underlyingPrice: 55)
            .with(presentValueOfDividends: 0.27)
        let quote = Quote(symbol: "ABCD", last: 5.1, bid: 5, ask: 5.4, previousClose: 4.8, openInterest: 321, greeks: greeks)
        let row = try Self.row(contract, quantity: -2, average: 4, quote: quote, greeks: greeks)
        let facts = ContractMetadata(
            contract: contract.with(ContractParticulars(localSymbol: "ABCD  261218P00060000", tradingClass: "ABCD", lastTradeMinute: 960)),
            priceIncrementRule: try PriceIncrementRule(ruleId: 1, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.01)])
        )
        let sources = PositionSources(quote: quote, facts: facts, today: Self.today)
        let expected: [PortfolioColumnId: Double] = [
            .strike: 60, .daysToExpiry: 14, .impliedVolatility: 42, .optionDelta: -0.6, .optionGamma: 0.031, .optionTheta: -0.05, .optionVega: 0.08,
            .underlyingPrice: 55, .modelPrice: 5.2, .presentValueOfDividends: 0.27, .openInterest: 321, .multiplier: 100, .delta: 120
        ]
        for (column, figure) in expected {
            let value = row.value(of: column, from: sources)
            #expect(Self.near(value, figure), "\(column): \(value) instead of \(figure)")
        }
        #expect(row.value(of: .lastTradeDay, from: sources) == .lastTrade(TradeDate(year: 2026, month: 12, day: 18), minute: 960))
        #expect(row.value(of: .localSymbol, from: sources) == .text("ABCD  261218P00060000") && row.value(of: .right, from: sources) == .word(.put))
        for column in PortfolioColumnId.allCases where [.dividends, .statistics, .shortSelling, .fund].contains(column.group) {
            #expect(row.value(of: column, from: sources) == .meaningless, "\(column)")
        }
    }

    @Test("Earnings: the day and how far it is; a day that is over is none, and a fund has none")
    func earnings() throws {
        func facts(_ contract: Contract, _ day: TradeDate) throws -> PositionSources {
            PositionSources(facts: ContractMetadata(
                contract: contract, priceIncrementRule: try PriceIncrementRule(ruleId: 1, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.01)]),
                earnings: EarningsEstimate(tradeDate: day, dateLabel: day.shortLabel, shortLabel: day.shortLabel, daysToEarnings: 0, timing: nil)
            ), today: Self.today)
        }
        let day = TradeDate(year: 2027, month: 2, day: 24), row = try Self.row(Self.stock)
        #expect(row.value(of: .earnings, from: try facts(Self.stock, day)) == .dayAhead(day, days: 82))
        #expect(row.value(of: .earnings, from: try facts(Self.stock, TradeDate(year: 2026, month: 12, day: 3))) == .missing)
        let fund = try Contract.etf("EFGH")
        #expect(try Self.row(fund).value(of: .earnings, from: try facts(fund, day)) == .meaningless)
    }

    @Test("Sorted by a column, the positions without a figure stand last in both directions")
    func sorting() throws {
        let rows = try ["AAAA", "BBBB", "CCCC"].map { try Self.row(Contract.stock($0)) }
        let figures: [String: Double] = ["AAAA": 2, "CCCC": 7]
        func order(_ direction: SortDirection) -> [String] {
            PortfolioCalculator.projectPositions(rows: rows, sort: PortfolioSortDescriptor(column: .trades, direction: direction)) { row, _ in
                figures[row.underlyingSymbol].map { .count($0) } ?? .missing
            }.groups.map(\.underlyingSymbol)
        }
        #expect(order(.ascending) == ["AAAA", "CCCC", "BBBB"] && order(.descending) == ["CCCC", "AAAA", "BBBB"])
    }
}
