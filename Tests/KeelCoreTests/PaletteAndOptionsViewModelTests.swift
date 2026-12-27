// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

// MARK: - The Search of the Toolbar

@Suite("KeelCore A60: the search of the toolbar finds symbols and companies, and nothing else")
struct CommandPaletteTests {
    typealias Fixture = TradingFixture

    private func environment(
        held: [String] = [], recent: [String] = [], isAccountKnown: Bool = true, language: SupportedLanguage = .english
    ) throws -> PaletteEnvironment {
        let nvda = try Contract.stock("NVDA", name: "NVIDIA Corporation")
        let aapl = try Contract.stock("AAPL", name: "Apple Inc.")
        let spy = try Contract.etf("SPY", name: "SPDR S&P 500 ETF Trust")
        let spx = try Contract.index("SPX", name: "S&P 500 Index", proxyETFSymbol: "SPY")
        let call = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 180, right: .call)
        return PaletteEnvironment(
            contracts: [nvda, aapl, spy, spx, call],
            quotes: [
                nvda.id: Quote(symbol: "NVDA", last: 184.35, previousClose: 178.39),
                aapl.id: Quote(symbol: "AAPL", last: 220.50, previousClose: 225)
            ],
            heldSymbols: Set(held),
            recentSymbols: recent,
            isAccountKnown: isAccountKnown,
            now: Fixture.now,
            localizer: Localizer(language: language)
        )
    }

    private func search(_ query: String, _ environment: PaletteEnvironment) -> CommandPaletteViewModel {
        CommandPaletteViewModel(environment: environment, query: query)
    }

    @Test("Symbols are found by ticker and by company name, with their price and what is held")
    func symbols() throws {
        let environment = try environment(held: ["NVDA"])
        let row = try #require(search("nv", environment).highlightedRow)
        #expect(row.symbol == "NVDA" && row.name == "NVIDIA Corporation")
        #expect(row.heldText == "Held" && row.kindText == nil)
        #expect(row.lastText == "184.35" && row.changeText == "+3.34%" && row.changeTone == .up)
        #expect(row.spokenText == "NVDA, NVIDIA Corporation, Held, 184.35, +3.34%")
        let apple = try #require(search("apple", environment).highlightedRow)
        #expect(apple.symbol == "AAPL" && apple.changeTone == .down && apple.heldText == nil)
        #expect(search("sp", environment).rows.map(\.symbol) == ["SPX", "SPY"] || search("sp", environment).rows.map(\.symbol) == ["SPY", "SPX"])
        #expect(search("spy", environment).rows.first { $0.symbol == "SPY" }?.kindText == "ETF")
        #expect(search("spx", environment).rows.first { $0.symbol == "SPX" }?.kindText == "Index")
        #expect(!search("nvda", environment).rows.contains { $0.contract?.kind == .option }, "An option is found through its stock.")
    }

    @Test("Orders, commands, lists, times and paths are not understood", arguments: [
        "buy 10 mu 110", "buy nvda 100 @ 184 stop 180", "sell nvda 50 stp 170", "close nvda", "alert nvda", "nvda alert",
        "my list", "replay 10:15", "yesterday", "today", "nvda/options", "nvda/charts"
    ])
    func nothingElse(text: String) throws {
        var search = search(text, try environment())
        #expect(search.rows.isEmpty && search.highlighted == nil, "\(search.rows.map(\.symbol))")
        #expect(search.emptyText == "Nothing matches \u{201C}\(text)\u{201D}.")
        #expect(search.handleKey(KeyInputEvent(key: .return)) == .handled)
    }

    @Test("The empty field shows the four symbols looked at last and Go To; Return opens one only after an arrow key")
    func recents() throws {
        var search = search("", try environment(recent: ["SPX", "AAPL", "GONE", "NVDA", "SPY", "TSLA"]))
        #expect(search.sections.first?.rows.map(\.symbol) == ["SPX", "AAPL", "NVDA"], "One that Keel no longer knows is left out; only first four recents are inspected.")
        #expect(search.caption == "Recent" && search.highlighted == nil && search.emptyText == nil)
        #expect(search.handleKey(KeyInputEvent(key: .return)) == .handled)
        #expect(search.handleKey(KeyInputEvent(key: .arrowDown)) == .handled)
        #expect(search.handleKey(KeyInputEvent(key: .arrowDown)) == .handled)
        guard case .open(let contract) = search.handleKey(KeyInputEvent(key: .return)) else { Issue.record("nothing opened"); return }
        #expect(contract.symbol == "AAPL")
        search.type("n")
        #expect(search.caption == nil && search.highlightedRow?.symbol == "NVDA")
        #expect(self.search("", try environment()).sections.map(\.id) == ["goTo"])
    }

    @Test("Arrows go round, Esc closes, typing starts at the first row again")
    func keys() throws {
        var search = search("s", try environment())
        let count = search.rows.count
        try #require(count >= 2)
        #expect(search.highlighted == 0)
        _ = search.handleKey(KeyInputEvent(key: .arrowUp))
        #expect(search.highlighted == count - 1)
        _ = search.handleKey(KeyInputEvent(key: .arrowDown))
        #expect(search.highlighted == 0)
        _ = search.handleKey(KeyInputEvent(key: .arrowDown))
        search.type("sp")
        #expect(search.highlighted == 0)
        #expect(search.handleKey(KeyInputEvent(key: .escape)) == .close)
        #expect(search.handleKey(KeyInputEvent(key: .return, modifiers: [.command])) == .ignored)
    }

    @Test("What IB finds joins the known symbols; Return waits for it, and an answer for an older text is dropped")
    func foundByIB() throws {
        var search = search("nvd", try environment())
        #expect(search.searchText == "nvd")
        search.receive(.waiting, for: "nvd")
        #expect(search.handleKey(KeyInputEvent(key: .return)) == .wait)
        let found = SymbolSearchMatch(contract: try Contract.stock("NVDL", name: "GraniteShares 2x Long NVDA"))
        search.receive(matches: [found], for: "nv")
        #expect(!search.rows.contains { $0.symbol == "NVDL" })
        search.receive(matches: [found], for: "nvd")
        #expect(search.rows.map(\.symbol).contains("NVDL"))
        #expect(search.rows.first { $0.symbol == "NVDL" }?.lastText == KeelFormat.price(nil))
        guard case .open(let contract) = search.handleKey(KeyInputEvent(key: .return)) else { Issue.record("nothing opened"); return }
        #expect(contract.symbol == "NVDA")
    }

    @Test("Before IB Gateway has named an account the search says that Keel is not connected")
    func notConnected() throws {
        let text = search("zzz", try environment(isAccountKnown: false)).emptyText
        #expect(text == Localizer.english.string("market.notConnected"))
    }

    @Test("In Chinese the search speaks Chinese")
    func chinese() throws {
        let search = search("zzz", try environment(language: .simplifiedChinese))
        // "Search symbols, pages, settings"
        #expect(search.placeholder == "\u{641C}\u{7D22}\u{80A1}\u{7968}\u{3001}\u{9875}\u{9762}\u{3001}\u{8BBE}\u{7F6E}")
        #expect(search.emptyText?.contains("zzz") == true && search.emptyText?.contains("Try") == false)
    }
}

// MARK: - Option Chain and Strategy Builder

/// NVDA at 184.12 with strikes from 150 to 220 and prices that are easy to add up.
enum OptionsFixture {
    typealias Trading = TradingFixture

    static let calls: [Double: Double] = [
        150: 34.20, 155: 29.30, 160: 24.40, 165: 19.60, 170: 15.00, 175: 10.80, 180: 7.60, 185: 5.00,
        190: 3.00, 195: 1.50, 200: 0.80, 205: 0.40, 210: 0.20, 215: 0.10, 220: 0.10
    ]
    static let puts: [Double: Double] = [
        150: 0.10, 155: 0.20, 160: 0.30, 165: 0.50, 170: 0.90, 175: 1.70, 180: 3.40, 185: 5.80,
        190: 8.80, 195: 12.30, 200: 16.60, 205: 21.20, 210: 26.00, 215: 30.90, 220: 35.90
    ]

    static func quote(_ mid: Double, strike: Double, right: OptionRight, isAdjusted: Bool = false) -> OptionChainQuote {
        let half = mid >= 1 ? 0.10 : 0.05
        let delta = min(0.95, max(0.05, 0.5 - (strike - 185) * 0.02))
        return OptionChainQuote(
            bid: mid - half,
            ask: mid + half,
            last: mid + 0.01,
            mark: mid,
            impliedVolatility: isAdjusted ? nil : 0.488,
            delta: isAdjusted ? nil : right == .call ? delta : delta - 1,
            gamma: isAdjusted ? nil : 0.0312,
            theta: isAdjusted ? nil : -0.214,
            vega: isAdjusted ? nil : max(0.01, 0.10 - abs(strike - 185) * 0.003),
            openInterest: strike == 185 ? 18_120 : 8_120,
            volume: strike == 185 ? 9_999 : nil,
            isAdjustedNonStandard: isAdjusted
        )
    }

    static func chain(_ id: String = "20261211", dte: Int = 7, strikes: ClosedRange<Double> = 150...220) -> OptionChainSnapshot {
        let rows = calls.keys.sorted().filter(strikes.contains).map { strike in
            OptionChainRow(
                strike: strike,
                call: quote(calls[strike] ?? 0, strike: strike, right: .call),
                put: quote(puts[strike] ?? 0, strike: strike, right: .put, isAdjusted: strike == 170),
                spot: 184.12,
                expectedMove: 12.33,
                isAdjustedNonStandard: strike == 170
            )
        }
        return OptionChainSnapshot(
            chain: OptionChain(
                symbol: "NVDA", expiryId: id, expiryLabel: "Dec 11", dte: dte, spot: 184.12, impliedVolatility: 0.488,
                ivRank: 62, expectedMove: 12.33, strikeStep: 5, rows: rows
            ),
            historicalVolatility: 0.421
        )
    }

    static func expiry(_ month: Int, _ day: Int, year: Int = 2026, dte: Int, move: Double, earnings: Bool = false) -> OptionExpirationSpec {
        let date = TradeDate(year: year, month: month, day: day)
        return OptionExpirationSpec(
            tradeDate: date,
            dte: dte,
            kind: OptionExpiryKind.classify(date),
            expectedMove: move,
            expectedMovePercent: move / 1.8412,
            spansEarnings: earnings,
            lastTradeMinuteET: 960
        )
    }

    static func environment(
        _ underlying: Contract? = nil,
        held: Int = 0,
        options: [Position] = [],
        orders: [Order] = [],
        gate: TradeActionGate = .allowed,
        serverVersion: Int? = 228,
        chains: [String: OptionChainSnapshot]? = nil,
        language: SupportedLanguage = .english
    ) throws -> OptionChainEnvironment {
        let contract = try underlying ?? Trading.nvda()
        return OptionChainEnvironment(
            underlying: contract,
            quote: Trading.quote(),
            expirations: [
                expiry(12, 4, dte: 0, move: 3.10),
                expiry(12, 7, dte: 3, move: 8.20),
                expiry(12, 11, dte: 7, move: 12.33),
                expiry(12, 18, dte: 14, move: 17.45),
                expiry(1, 15, year: 2027, dte: 42, move: 30.20, earnings: true)
            ],
            chains: chains ?? ["20261211": chain(), "20261218": chain("20261218", dte: 14)],
            positions: (held == 0 ? [] : [try Position(contract: contract, quantity: Decimal(held), averagePrice: 176.20)]) + options,
            workingOrders: orders,
            account: try Trading.account(),
            gate: gate,
            serverVersion: serverVersion,
            now: Trading.now,
            localizer: Localizer(language: language)
        )
    }

    static func option(_ strike: Double, _ right: OptionRight = .call, expiry: String = "20261211") throws -> Contract {
        try Contract.option(underlying: "NVDA", expiry: expiry, strike: strike, right: right)
    }
}

@Suite("KeelCore T18 — option chain")
struct OptionChainTests {
    typealias Fixture = OptionsFixture

    private func model(_ environment: OptionChainEnvironment? = nil) throws -> OptionChainViewModel {
        var model = OptionChainViewModel(environment: try environment ?? Fixture.environment())
        model.setFocused(true)
        return model
    }

    private func strikes(_ model: OptionChainViewModel, width: Double = 2_000) -> [OptionStrikeRow] {
        model.rows(width: width).compactMap { if case .strike(let row) = $0 { row } else { nil } }
    }

    private func spot(_ model: OptionChainViewModel) throws -> OptionSpotRow {
        try #require(model.rows(width: 2_000).compactMap { if case .spot(let row) = $0 { row } else { nil } }.first)
    }

    private func cell(_ model: OptionChainViewModel, _ strike: Double, _ right: OptionRight, _ column: OptionChainColumn) throws -> OptionCell {
        let row = try #require(strikes(model).first { $0.id == strike })
        return try #require((right == .call ? row.calls : row.puts).first { $0.id == column })
    }

    // MARK: Header and Expiries

    @Test("The chain opens at the first expiry with five days left and says what the options expect")
    func header() throws {
        var environment = try Fixture.environment()
        let model = try model(environment)
        #expect(model.expiryId == "20261211")
        #expect(model.phase == .chain)
        #expect(model.header.lastText == "184.12")
        #expect(model.header.changeText == "+3.11 (+1.72%)")
        #expect(model.header.changeTone == .up)
        #expect(model.header.impliedVolatilityText == "IV 48.8%")
        #expect(model.header.historicalVolatilityText == "HV 42.1%")
        #expect(model.header.impliedVolatilityRank == 62)
        #expect(model.header.rankText == "IV rank 62 high")
        #expect(model.header.expectedMoveText == "Expected move \u{00B1}$12.33 by Dec 11")
        #expect(model.header.volumeText == nil)
        #expect(model.header.notices.isEmpty)
        #expect(model.expiryLine == "Dec 11 2026 \u{00B7} 7 days \u{00B7} Last trade 4:00 PM ET")
        environment.optionVolumeToday = 182_000
        environment.optionVolumeAverage = 140_000
        #expect(try self.model(environment).header.volumeText == "Options volume today 182K \u{00B7} avg 140K")
    }

    @Test("Shares are traded in the order window, and only while the gate is open")
    func shares() throws {
        let open = try model()
        #expect(try open.tradeShares(.buy) == .openTicket(TradingFixture.nvda(), side: .buy))
        let closed = try model(Fixture.environment(gate: TradingFixture.disconnected))
        #expect(closed.tradeShares(.sell) == nil)
        #expect(closed.header.tradeDisabledReason == TradingFixture.disconnected.reason)
    }

    @Test("Arrow keys walk through the expiries and stop at both ends")
    func expiryKeys() throws {
        var model = try model()
        #expect(model.handleKey(KeyInputEvent(key: .arrowRight)) == .handled)
        #expect(model.expiryId == "20261218")
        #expect(model.stepExpiry(by: 1) == true)
        #expect(model.expiryId == "20270115")
        #expect(model.missingExpiryId == "20270115")
        #expect(model.phase == .loading(text: "Loading the option chain\u{2026}"))
        #expect(model.stepExpiry(by: 1) == false)
        for _ in 0..<6 { model.stepExpiry(by: -1) }
        #expect(model.expiryId == "20261204")
        #expect(model.stepExpiry(by: -1) == false)
        // Typing in a field is not a command, and neither is a key while the chain has no focus.
        #expect(model.handleKey(KeyInputEvent(key: .arrowRight, isEditingText: true)) == .ignored)
        model.setFocused(false)
        #expect(model.handleKey(KeyInputEvent(key: .arrowRight)) == .ignored)
    }

    @Test("The row of expiries shows what fits, scrolls, and brings the chosen one into view")
    func expiryStrip() throws {
        var model = try model()
        let all = model.expiryStrip(width: 2_000)
        #expect(all.chips.map(\.title) == ["Dec 4", "Dec 7", "Dec 11", "Dec 18", "Jan 15"])
        #expect(all.chips.map(\.daysText) == ["Today", "3d", "7d", "14d", "42d"])
        #expect(all.chips[2].moveText == "\u{00B1}12.33")
        #expect(all.chips.filter(\.isSelected).map(\.id) == ["20261211"])
        #expect(all.chips.map(\.kindText) == ["Weekly", "Weekly", "Weekly", "Monthly", "Monthly"])
        #expect(all.chips.filter(\.hasEarnings).map(\.id) == ["20270115"])
        #expect(all.chips[2].help
            == "Dec 11 2026: 7 days left, expected move \u{00B1}$12.33 (\u{00B1}6.7%). Last trade 4:00 PM ET.")
        #expect(all.chips.map(\.earningsHelp) == [nil, nil, nil, nil, "Earnings (est.) fall before this expiry"])
        #expect(!all.canGoBack && !all.canGoOn)

        #expect(model.expiryStrip(width: 500).chips.count == 2)
        #expect(model.expiryStrip(width: 500).canGoOn)
        model.scrollExpiries(by: 1, width: 500)
        #expect(model.expiryStrip(width: 500).chips.first?.id == "20261207")
        model.scrollExpiries(by: 9, width: 500)
        #expect(model.expiryStrip(width: 500).chips.last?.id == "20270115")
        #expect(!model.expiryStrip(width: 500).canGoOn)
        for _ in 0..<2 { model.stepExpiry(by: -1) }
        model.revealExpiry(width: 500)
        #expect(model.expiryStrip(width: 500).chips.first?.id == "20261204")
        // Arrows are 28 where there is room, yield to 24 to preserve 3+ expiries, then drop days with arrows 28,
        // then arrows yield to 24 and 20 to keep 2 expiries, then 1 expiry with days and arrows 28 again (A158, A159).
        #expect(model.expiryStrip(width: 516).chips.count == 3)
        #expect(model.expiryStrip(width: 516).showsDays && model.expiryStrip(width: 516).arrowSize == 28)
        #expect(model.expiryStrip(width: 515).chips.count == 3)
        #expect(model.expiryStrip(width: 515).showsDays && model.expiryStrip(width: 515).arrowSize == 24)
        #expect(model.expiryStrip(width: 508).chips.count == 3)
        #expect(model.expiryStrip(width: 508).showsDays && model.expiryStrip(width: 508).arrowSize == 24)
        #expect(model.expiryStrip(width: 376).chips.count == 2)
        #expect(model.expiryStrip(width: 376).showsDays && model.expiryStrip(width: 376).arrowSize == 28)
        #expect(model.expiryStrip(width: 375).chips.count == 2)
        #expect(!model.expiryStrip(width: 375).showsDays && model.expiryStrip(width: 375).arrowSize == 28)
        #expect(model.expiryStrip(width: 328).chips.count == 2)
        #expect(!model.expiryStrip(width: 328).showsDays && model.expiryStrip(width: 328).arrowSize == 28)
        #expect(model.expiryStrip(width: 327).chips.count == 2)
        #expect(!model.expiryStrip(width: 327).showsDays && model.expiryStrip(width: 327).arrowSize == 24)
        #expect(model.expiryStrip(width: 320).chips.count == 2)
        #expect(!model.expiryStrip(width: 320).showsDays && model.expiryStrip(width: 320).arrowSize == 24)
        #expect(model.expiryStrip(width: 319).chips.count == 2)
        #expect(!model.expiryStrip(width: 319).showsDays && model.expiryStrip(width: 319).arrowSize == 20)
        #expect(model.expiryStrip(width: 312).chips.count == 2)
        #expect(!model.expiryStrip(width: 312).showsDays && model.expiryStrip(width: 312).arrowSize == 20)
        #expect(model.expiryStrip(width: 311).chips.count == 1)
        #expect(model.expiryStrip(width: 311).showsDays && model.expiryStrip(width: 311).arrowSize == 28)
        #expect(model.expiryStrip(width: 100).chips.count == 1)
        #expect(model.expiryStrip(width: 100).showsDays && model.expiryStrip(width: 100).arrowSize == 20)
        #expect(model.expiryStrip(width: 500, chipWidth: 170).chips.count == 2)
        #expect(model.expiryStrip(width: 500, chipWidth: 170).showsDays && model.expiryStrip(width: 500, chipWidth: 170).arrowSize == 28)
        #expect(model.expiryStrip(width: 420, chipWidth: 170).chips.count == 2)
        #expect(!model.expiryStrip(width: 420, chipWidth: 170).showsDays && model.expiryStrip(width: 420, chipWidth: 170).arrowSize == 28)
        #expect(model.expiryStrip(width: 340, chipWidth: 170, compactChipWidth: 126).chips.count == 2)
        #expect(!model.expiryStrip(width: 340, chipWidth: 170, compactChipWidth: 126).showsDays
            && model.expiryStrip(width: 340, chipWidth: 170, compactChipWidth: 126).arrowSize == 24)
        #expect(model.expiryStrip(width: 332, chipWidth: 170, compactChipWidth: 126).chips.count == 2)
        #expect(!model.expiryStrip(width: 332, chipWidth: 170, compactChipWidth: 126).showsDays
            && model.expiryStrip(width: 332, chipWidth: 170, compactChipWidth: 126).arrowSize == 20)
        #expect(model.expiryStrip(width: 331, chipWidth: 170, compactChipWidth: 126).chips.count == 1)
        #expect(model.expiryStrip(width: 331, chipWidth: 170, compactChipWidth: 126).showsDays
            && model.expiryStrip(width: 331, chipWidth: 170, compactChipWidth: 126).arrowSize == 28)
    }

    // MARK: Columns

    @Test("Nine columns can be chosen beside Bid and Ask; calls mirror the puts")
    func columns() throws {
        var model = try model()
        #expect(model.columnChoices.filter { $0.lockedReason == nil }.count == 9)
        #expect(model.columnChoices.filter(\.isChosen).map(\.id) == [.bid, .ask, .last, .iv, .delta, .openInterest, .volume])
        #expect(model.toggleColumn(.bid) == false)
        #expect(model.columnChoices.first?.lockedReason == "Bid and Ask are always shown.")
        let heads = model.columnHeads(width: 2_000)
        #expect(heads.puts.map(\.title) == ["Bid", "Ask", "Last", "IV", "Delta", "Open int.", "Volume"])
        #expect(heads.calls.map(\.title) == ["Volume", "Open int.", "Delta", "IV", "Last", "Bid", "Ask"])
        #expect(heads.strike == "Strike")
        #expect(heads.puts.map(\.help) == [
            "Click to add a sale of one contract to the strategy", "Click to add a purchase of one contract to the strategy", "Last trade price",
            "Implied volatility (IB model)", "Delta (IB model)", "Open interest (yesterday, from IB)", "Volume today"
        ])
        #expect(model.toggleColumn(.gamma) == true)
        #expect(model.toggleColumn(.openInterest) == true)
        // A column keeps its place, however late it was chosen.
        #expect(model.columnHeads(width: 2_000).puts.map(\.id) == [.bid, .ask, .last, .iv, .delta, .gamma, .volume])
    }

    @Test("A narrow chain drops the outer columns first and says so")
    func fittingColumns() throws {
        let model = try model()
        #expect(model.droppedColumnsText(width: 2_000) == nil)
        let narrow = model.visibleColumns(width: 420)
        #expect(narrow.count < 7)
        #expect(Array(narrow.prefix(2)) == [.bid, .ask])
        #expect(narrow == Array(OptionChainColumn.defaultColumns.prefix(narrow.count)))
        #expect(model.droppedColumnsText(width: 420)?.hasPrefix("No room at this width for: ") == true)
        #expect(model.columnHeads(width: 420).calls.map(\.id).suffix(2) == [.bid, .ask])
        #expect(model.visibleColumns(width: 0) == [.bid, .ask])
    }

    // MARK: Rows

    @Test("Strikes, the line of the price, the shaded side and the expected move")
    func rows() throws {
        let model = try model()
        let items = model.rows(width: 2_000)
        #expect(items.count == 16)
        guard case .spot(let spot) = items[7] else {
            Issue.record("The price stands between 180 and 185")
            return
        }
        #expect(spot.priceText == "184.12")
        #expect(spot.legText == nil)
        let strikes = strikes(model)
        #expect(strikes.first?.strikeText == "150")
        #expect(strikes.filter(\.isAtTheMoney).map(\.id) == [185])
        #expect(strikes.filter(\.isInsideExpectedMove).map(\.id) == [175, 180, 185, 190, 195])
        #expect(strikes.filter(\.isFirstInside).map(\.id) == [175])
        #expect(strikes.filter(\.isLastInside).map(\.id) == [195])
        #expect(strikes.first { $0.id == 185 }?.help == "Inside the expected move (\u{00B1}1\u{03C3}) by Dec 11")
        #expect(strikes.first { $0.id == 200 }?.help == nil)
        #expect(try cell(model, 180, .call, .bid).isInTheMoney)
        #expect(try !cell(model, 180, .put, .bid).isInTheMoney)
        #expect(try cell(model, 190, .put, .bid).isInTheMoney)
    }

    @Test("Third round: widest price text handles mixed 2 and 4 decimals, missing bid, no quotes, and highest price out of view")
    func widestPriceBounds() throws {
        // Exact character count matches KeelFormat.decimal across rounding, commas, signs, and 0..4 decimals.
        let samples: [(Double, Int)] = [
            (0.0, 2), (-0.001, 2), (-1.25, 2), (0.05, 2), (0.0525, 4), (0.455, 3),
            (9.995, 2), (99.995, 2), (117.27, 2), (999.995, 2), (1_117.27, 2),
            (6_150, 0), (167.5, 1), (12_345.67, 2)
        ]
        for (value, decimals) in samples {
            let formatted = KeelFormat.decimal(value, decimals: decimals)
            #expect(
                OptionChainFigureCandidate.characterCount(of: value, decimals: decimals) == formatted.count,
                "charCount mismatch for \(value) (d=\(decimals)): formatted='\(formatted)'"
            )
        }

        func makeRow(strike: Double, call: OptionChainQuote, put: OptionChainQuote = OptionChainQuote(bid: nil, ask: nil)) -> OptionChainRow {
            OptionChainRow(strike: strike, call: call, put: put, spot: 184.0, expectedMove: 10)
        }

        // 1. Mixed 2 and 4 decimals: 0.0550 (6 chars at 4 decimals) beats 17.57 (5 chars at 2 decimals),
        //    while 1,117.27 (8 chars at 2 decimals) beats 0.0550.
        let mixedRows = [
            makeRow(strike: 170, call: OptionChainQuote(bid: 0.0525, ask: 0.0550)),
            makeRow(strike: 185, call: OptionChainQuote(bid: 17.27, ask: 17.57))
        ]
        let mixedWinner = try #require(OptionChainFigureBounds.widestPrice(
            in: mixedRows, columns: [.bid, .ask], decimalsForPrice: { KeelFormat.priceDecimals($0) }
        ))
        #expect(mixedWinner.formatted() == "0.0550" && mixedWinner.characterCount == 6)

        let mixedWithLarge = mixedRows + [makeRow(strike: 100, call: OptionChainQuote(bid: 1_117.00, ask: 1_117.27))]
        let largeWinner = try #require(OptionChainFigureBounds.widestPrice(
            in: mixedWithLarge, columns: [.bid, .ask], decimalsForPrice: { KeelFormat.priceDecimals($0) }
        ))
        #expect(largeWinner.formatted() == "1,117.27" && largeWinner.characterCount == 8)

        // 2. Missing bid: skips nil bid, uses ask; ignores hidden Last until Last is shown.
        let missingBidRows = [makeRow(strike: 185, call: OptionChainQuote(bid: nil, ask: 17.27, last: 117.27))]
        let bidAskOnly = try #require(OptionChainFigureBounds.widestPrice(in: missingBidRows, columns: [.bid, .ask]))
        #expect(bidAskOnly.formatted() == "17.27")
        let withLast = try #require(OptionChainFigureBounds.widestPrice(in: missingBidRows, columns: [.bid, .ask, .last]))
        #expect(withLast.formatted() == "117.27")

        // 3. Chain without quotes: widestPrice is nil; OptionChainRows still keeps strike & spot bounds.
        let emptyQuoteRows = [
            makeRow(strike: 180, call: OptionChainQuote(bid: nil, ask: nil)),
            makeRow(strike: 185, call: OptionChainQuote(bid: nil, ask: nil))
        ]
        #expect(OptionChainFigureBounds.widestPrice(in: emptyQuoteRows, columns: [.bid, .ask, .last, .mark]) == nil)

        var env = try Fixture.environment()
        let expId = try #require(env.expirations.first?.id)
        let emptyChain = OptionChain(
            symbol: "NVDA", expiryId: expId, expiryDate: TradeDate(yyyymmdd: expId),
            expiryLabel: "Dec 11", dte: 7, spot: 184.35, impliedVolatility: 0.45, ivRank: 38,
            expectedMove: 10, strikeStep: 5, rows: emptyQuoteRows
        )
        env.chains[expId] = OptionChainSnapshot(chain: emptyChain)
        var emptyVM = OptionChainViewModel(environment: env)
        _ = emptyVM.chooseExpiry(expId)
        let emptyBounds = try #require(emptyVM.rows(width: 260).figureBounds)
        #expect(emptyBounds.price == nil)
        #expect(emptyBounds.strike?.formatted() == "185")
        #expect(emptyBounds.spotText == "184.35")

        // 4. Highest price far out of view (row 0 of 165 strikes): found without materializing any strikeRow.
        let longRows = (0..<165).map { idx in
            let strike = 100.0 + Double(idx)
            let p = idx == 0 ? 1_117.27 : 4.72
            return makeRow(strike: strike, call: OptionChainQuote(bid: p, ask: p + 0.10), put: OptionChainQuote(bid: 3.10, ask: 3.20))
        }
        let longChain = OptionChain(
            symbol: "NVDA", expiryId: expId, expiryDate: TradeDate(yyyymmdd: expId),
            expiryLabel: "Dec 11", dte: 7, spot: 184.35, impliedVolatility: 0.45, ivRank: 38,
            expectedMove: 10, strikeStep: 1, rows: longRows
        )
        env.chains[expId] = OptionChainSnapshot(chain: longChain)
        var longVM = OptionChainViewModel(environment: env)
        _ = longVM.chooseExpiry(expId)
        final class Counter: @unchecked Sendable { var count = 0 }
        let counter = Counter()
        let observed = longVM.rows(width: 260).observingRowBuilds { _ in counter.count += 1 }
        #expect(observed.figureBounds?.price?.formatted() == "1,117.37")
        #expect(counter.count == 0)
    }

    @Test("Figures have the decimals of their kind, and a missing Greek says why")
    func cells() throws {
        var model = try model()
        for column in [OptionChainColumn.gamma, .theta, .vega, .mark] { model.toggleColumn(column) }
        func text(_ column: OptionChainColumn) throws -> String { try cell(model, 185, .call, column).text }
        #expect(try text(.bid) == "4.90")
        #expect(try text(.ask) == "5.10")
        #expect(try text(.last) == "5.01")
        #expect(try text(.mark) == "5.00")
        #expect(try text(.iv) == "48.8")
        #expect(try text(.delta) == "0.50")
        #expect(try text(.gamma) == "0.0312")
        #expect(try text(.theta) == "\u{2212}0.214")
        #expect(try text(.vega) == "0.100")
        #expect(try text(.openInterest) == "18.1K")
        #expect(try text(.volume) == "9,999")
        #expect(try cell(model, 190, .call, .openInterest).text == "8,120")
        #expect(try cell(model, 190, .call, .volume).text == KeelFormat.emDash)
        let missing = try cell(model, 170, .put, .delta)
        #expect(missing.text == KeelFormat.emDash)
        #expect(missing.help == "Not offered by IBKR for this contract")
        #expect(try cell(model, 185, .call, .ask).help == "Add to the strategy: buy one NVDA Dec 11 185 Call at 5.10")
        #expect(try cell(model, 185, .put, .bid).help == "Add to the strategy: sell one NVDA Dec 11 185 Put at 5.70")
    }

    @Test("A strike carries what the user holds, a working order and a non-standard contract")
    func tags() throws {
        let working = try TradingFixture.workingOrder(side: .buy, type: "LMT", quantity: 1, aux: nil, limit: 3, contract: Fixture.option(190))
        let model = try model(Fixture.environment(
            options: [
                try Position(contract: Fixture.option(185), quantity: 5, averagePrice: 4),
                try Position(contract: Fixture.option(185, .put), quantity: -2, averagePrice: 6),
                try Position(contract: Fixture.option(185, expiry: "20261218"), quantity: 9, averagePrice: 6)
            ],
            orders: [working]
        ))
        let atMoney = try #require(strikes(model).first { $0.id == 185 })
        #expect(atMoney.tags.map(\.text) == ["+5C", "\u{2212}2P"])
        #expect(atMoney.tags.map(\.help) == ["You hold 5 NVDA Dec 11 185 Call", "You are short 2 NVDA Dec 11 185 Put"])
        #expect(strikes(model).first { $0.id == 190 }?.tags.map(\.help) == ["A working order includes this strike"])
        #expect(strikes(model).first { $0.id == 170 }?.tags.map(\.text) == ["Adj"])
        #expect(strikes(model).first { $0.id == 195 }?.tags.isEmpty == true)
    }

    // MARK: Clicks

    @Test("Ask buys a leg, Bid sells one: the same cell stacks, the other nets, and at zero the leg is gone")
    func stacking() throws {
        var model = try model()
        model.clickCell(strike: 185, right: .call, side: .buy)
        model.clickCell(strike: 185, right: .call, side: .buy)
        #expect(model.builder.legs.map(\.quantity) == [2])
        #expect(try cell(model, 185, .call, .ask).legText == "+2")
        #expect(try cell(model, 185, .call, .bid).legText == nil)
        model.clickCell(strike: 195, right: .call, side: .sell)
        #expect(try cell(model, 195, .call, .bid).legText == "\u{2212}1")
        #expect(model.builder.countText == "2 legs")
        #expect(model.builder.name == "Custom")
        for _ in 0..<2 { model.clickCell(strike: 185, right: .call, side: .sell) }
        #expect(model.builder.legs.map(\.strike) == [195])
        model.clickCell(strike: 185, right: .call, side: .sell)
        #expect(try cell(model, 185, .call, .bid).legText == "\u{2212}1")
        // The put of the same strike is another contract.
        #expect(try cell(model, 185, .put, .bid).legText == nil)
        #expect(model.clickCell(strike: 187, right: .call, side: .buy) == false)
    }

    @Test("The same strike of another expiry is a leg of its own, for a calendar spread")
    func calendar() throws {
        var model = try model()
        model.clickCell(strike: 185, right: .call, side: .sell)
        model.stepExpiry(by: 1)
        #expect(try cell(model, 185, .call, .bid).legText == nil)
        model.clickCell(strike: 185, right: .call, side: .buy)
        #expect(model.builder.legs.map(\.quantity) == [-1, 1])
        #expect(model.builder.legRows.map(\.nameText) == ["Dec 11 185 Call", "Dec 18 185 Call"])
    }

    @Test("The price line adds 100 shares to the strategy or takes them out again")
    func shareLeg() throws {
        var model = try model()
        model.addShares(.buy)
        model.addShares(.buy)
        #expect(try spot(model).legText == "+200 sh")
        #expect(model.builder.legRows.map(\.quantityText) == ["200"])
        for _ in 0..<3 { model.addShares(.sell) }
        #expect(try spot(model).legText == "\u{2212}100 sh")
        #expect(model.builder.legRows.first?.sideTitle == "Sell")
    }

    // MARK: Menu and Keys

    @Test("The menu of a contract opens the option ticket, works on the strategy, and explains what is dimmed")
    func menu() throws {
        var model = try model(Fixture.environment(options: [try Position(contract: Fixture.option(185), quantity: 5, averagePrice: 4)]))
        let items = model.menu(strike: 185, right: .call)
        #expect(items.map(\.title) == [
            "Buy NVDA Dec 11 185 Call\u{2026}", "Sell NVDA Dec 11 185 Call\u{2026}",
            "Add to Strategy: Buy 1 NVDA Dec 11 185 Call", "Add to Strategy: Sell 1 NVDA Dec 11 185 Call", "Remove From Strategy",
            "Add Alert\u{2026}", "Exercise\u{2026}"
        ])
        #expect(items.filter(\.startsSection).map(\.id) == ["addLong", "alert"])
        #expect(items.first { $0.id == "remove" }?.disabledReason == "This contract is not in the strategy.")
        let contract = try #require(model.contract(strike: 185, right: .call))
        #expect(model.choose(items[0], strike: 185, right: .call) == .openTicket(contract, side: .buy))
        #expect(model.choose(items[1], strike: 185, right: .call) == .openTicket(contract, side: .sell))
        #expect(model.choose(items[3], strike: 185, right: .call) == nil)
        #expect(model.builder.legs.map(\.quantity) == [-1])
        let remove = try #require(model.menu(strike: 185, right: .call).first { $0.id == "remove" })
        #expect(remove.isEnabled)
        #expect(model.choose(remove, strike: 185, right: .call) == nil)
        #expect(!model.builder.hasLegs)
        #expect(model.choose(items[5], strike: 185, right: .call) == .addAlert(contract))
        #expect(model.choose(items[6], strike: 185, right: .call) == .reviewExercise(contract))
    }

    @Test("Exercise needs a held long option and an open gate; orders need the gate, the strategy does not")
    func menuReasons() throws {
        func reason(_ id: String, _ quantity: Int, gate: TradeActionGate = .allowed) throws -> String? {
            let held = quantity == 0 ? [] : [try Position(contract: Fixture.option(185), quantity: Decimal(quantity), averagePrice: 4)]
            return try model(Fixture.environment(options: held, gate: gate)).menu(strike: 185, right: .call).first { $0.id == id }?.disabledReason
        }
        #expect(try reason("exercise", 0) == "You hold none of this contract.")
        #expect(try reason("exercise", -2) == "Only a long option can be exercised: you are short this contract.")
        #expect(try reason("exercise", 5) == nil)
        #expect(try reason("exercise", 5, gate: TradingFixture.disconnected) == TradingFixture.disconnected.reason)
        #expect(try reason("buy", 5, gate: TradingFixture.disconnected) == TradingFixture.disconnected.reason)
        #expect(try reason("addLong", 0, gate: TradingFixture.disconnected) == nil)
    }

    @Test("The keyboard moves over strikes and prices, adds legs and opens the ticket")
    func cursorKeys() throws {
        var model = try model()
        #expect(try cell(model, 185, .call, .ask).isCursor)
        #expect(model.handleKey(KeyInputEvent(key: .arrowDown)) == .handled)
        #expect(model.handleKey(KeyInputEvent(key: .arrowDown)) == .handled)
        #expect(try cell(model, 195, .call, .ask).isCursor)
        #expect(model.handleKey(KeyInputEvent(key: .arrowLeft, modifiers: [.option])) == .handled)
        #expect(try cell(model, 195, .call, .bid).isCursor)
        #expect(model.handleKey(KeyInputEvent(key: .return)) == .handled)
        #expect(model.builder.legs.map(\.quantity) == [-1])
        for _ in 0..<5 { _ = model.handleKey(KeyInputEvent(key: .arrowRight, modifiers: [.option])) }
        #expect(try cell(model, 195, .put, .ask).isCursor)
        let put = try #require(model.contract(strike: 195, right: .put))
        #expect(model.handleKey(KeyInputEvent(key: .letter("b"))) == .perform(.openTicket(put, side: .buy)))
        #expect(model.handleKey(KeyInputEvent(key: .letter("s"))) == .perform(.openTicket(put, side: .sell)))
        for _ in 0..<40 { _ = model.handleKey(KeyInputEvent(key: .arrowUp)) }
        #expect(try cell(model, 150, .put, .ask).isCursor)
        // The expiry changes under the cursor, which stays at its strike.
        #expect(model.handleKey(KeyInputEvent(key: .arrowRight)) == .handled)
        #expect(try cell(model, 150, .put, .ask).isCursor)
        model.setFocused(false)
        #expect(try !cell(model, 150, .put, .ask).isCursor)

        var closed = try self.model(Fixture.environment(gate: TradingFixture.disconnected))
        #expect(closed.handleKey(KeyInputEvent(key: .letter("b"))) == .ignored)
    }

    // MARK: States

    @Test("An index sends the user to its ETF, and a symbol without options says so")
    func withoutChain() throws {
        let spx = try Contract.index("SPX", name: "S&P 500 Index", proxyETFSymbol: "SPY")
        let index = try model(Fixture.environment(spx))
        #expect(index.phase == .index(
            text: "SPX is an index: Keel has no option chain for it. Trade its ETF or that ETF’s options.",
            buttonTitle: "Open SPY Options",
            symbol: "SPY"
        ))
        #expect(index.tradeShares(.buy) == nil)
        #expect(index.missingExpiryId == nil)
        var empty = try Fixture.environment()
        empty.expirations = []
        #expect(try model(empty).phase == .unavailable(text: "IBKR lists no options for NVDA."))
    }

    @Test("Lost connection, delayed prices and a replay are named in the header")
    func notices() throws {
        var environment = try Fixture.environment()
        environment.frozenSince = TradingFixture.eastern(2026, 12, 4, 13, 40)
        environment.isReplaying = true
        #expect(try model(environment).header.notices.map(\.text) == [
            "Frozen since 1:40 PM ET", "IB keeps no history of option chains. This is today’s chain."
        ])
    }

    @Test("Each symbol keeps its expiry and its strategy, and the columns are the same everywhere")
    func switchingSymbols() throws {
        var model = try model()
        model.toggleColumn(.gamma)
        model.stepExpiry(by: 1)
        model.clickCell(strike: 185, right: .call, side: .buy)
        model.receive(try Fixture.environment(TradingFixture.spy()))
        #expect(model.expiryId == "20261211")
        #expect(!model.builder.hasLegs)
        #expect(model.chosenColumns.contains(.gamma))
        model.receive(try Fixture.environment())
        #expect(model.expiryId == "20261218")
        #expect(model.builder.legs.map(\.quantity) == [1])
    }
}

@Suite("KeelCore T18 — strategy builder")
struct StrategyBuilderTests {
    typealias Fixture = OptionsFixture

    private func builder(_ environment: OptionChainEnvironment? = nil) throws -> StrategyBuilderViewModel {
        StrategyBuilderViewModel(environment: try environment ?? Fixture.environment(), expiryId: "20261211")
    }

    private func builder(_ template: StrategyTemplateId, held: Int = 0, serverVersion: Int? = 228) throws -> StrategyBuilderViewModel {
        var builder = try builder(Fixture.environment(held: held, serverVersion: serverVersion))
        let note = builder.apply(template)
        _ = try #require(note)
        return builder
    }

    private func figure(_ builder: StrategyBuilderViewModel, _ id: StrategyFigureId) -> String? {
        builder.figures.first { $0.id == id }?.value
    }

    // MARK: Templates

    @Test("Six templates pick listed strikes around the price", arguments: [
        (StrategyTemplateId.longCall, "Long call", ["Buy 1 Dec 11 185 Call"]),
        (.coveredCall, "Covered call", ["Buy 100 shares", "Sell 1 Dec 11 195 Call"]),
        (.protectivePut, "Protective put", ["Buy 100 shares", "Buy 1 Dec 11 175 Put"]),
        (.bullCallSpread, "Bull call spread", ["Buy 1 Dec 11 185 Call", "Sell 1 Dec 11 195 Call"]),
        // The put at 170 is an adjusted contract, which is no leg of a strategy (`A93`): the next standard one is sold.
        (.ironCondor, "Iron condor", [
            "Buy 1 Dec 11 160 Put", "Sell 1 Dec 11 175 Put", "Sell 1 Dec 11 195 Call", "Buy 1 Dec 11 205 Call"
        ]),
        (.straddle, "Straddle", ["Buy 1 Dec 11 185 Call", "Buy 1 Dec 11 185 Put"])
    ])
    func templates(id: StrategyTemplateId, name: String, legs: [String]) throws {
        let builder = try builder(id)
        #expect(builder.name == name)
        #expect(builder.legRows.map { "\($0.sideTitle) \($0.quantityText) \($0.nameText)" } == legs)
        #expect(builder.templates.filter(\.isSelected).map(\.title) == [name])
        #expect(builder.reviewSubject != nil)
        #expect(builder.figures.count == 9)
    }

    @Test("Covered Call and Protective Put use the shares in the account and do not buy them again")
    func heldShares() throws {
        for (id, side) in [(StrategyTemplateId.coveredCall, OrderSide.sell), (.protectivePut, .buy)] {
            var builder = try builder(id, held: 650)
            #expect(builder.legRows.map(\.quantityText) == ["600", "6"])
            #expect(builder.legRows.first?.sideTitle == "Held")
            #expect(builder.heldSharesText == "Uses the 600 NVDA shares you hold.")
            #expect(builder.templates.first { $0.id == id }?.help.hasSuffix("that uses the shares you hold") == true)
            let subject = try #require(builder.reviewSubject)
            // Only the options are traded: one contract, so an order of its own and no combination.
            #expect(subject.draft.comboLegs.isEmpty)
            #expect(subject.draft.contract.kind == .option)
            #expect(subject.draft.side == side)
            #expect(subject.draft.quantity == 6)
            #expect(subject.legs.count == 2)
            // The shares of the account have no side to switch, and there are no more of them.
            #expect(builder.flip("held") == false)
            #expect(builder.increase("held") == false)
            #expect(builder.legRows.first?.increaseDisabledReason == "You hold no more shares for this strategy.")
            #expect(builder.decrease("held") == true)
            #expect(builder.legRows.first?.quantityText == "500")
            // Shares bought on top are a leg of their own.
            builder.addShares(.buy)
            #expect(builder.legRows.map(\.sideTitle).prefix(1) == ["Held"])
            #expect(builder.legRows.contains { $0.sideTitle == "Buy" && $0.nameText == "shares" && $0.quantityText == "100" })
        }
    }

    @Test("A template and Clear leave a note, and undo brings the legs and the typed price back")
    func notes() throws {
        var builder = try builder(.bullCallSpread)
        builder.typeNet("3.60")
        let applied = builder.apply(.ironCondor)
        let note = try #require(applied)
        #expect(note.text == "Iron condor: 4 legs.")
        #expect(note.undoLabel == "Iron condor")
        #expect(builder.draft.netText.isEmpty)
        builder.restore(note.before)
        #expect(builder.name == "Bull call spread")
        #expect(builder.netPrice == 3.6)
        let result = builder.clear()
        let cleared = try #require(result)
        #expect(cleared.text == "Cleared 2 legs.")
        #expect(cleared.undoLabel == "Clear")
        #expect(!builder.hasLegs)
        #expect(builder.clear() == nil)
        #expect(builder.clearDisabledReason == "There is nothing to clear.")
        #expect(builder.figures.isEmpty && builder.name.isEmpty && builder.warnings.isEmpty)
        builder.restore(cleared.before)
        #expect(builder.countText == "2 legs")
        #expect(builder.apply(.longCall)?.text == "Long call: 1 leg.")
    }

    @Test("Without a chain, or with too few strikes, a template cannot be chosen")
    func shortChain() throws {
        var short = try builder(Fixture.environment(chains: ["20261211": Fixture.chain(strikes: 180...190)]))
        #expect(short.apply(.ironCondor) == nil)
        #expect(short.templates.first { $0.id == .ironCondor }?.disabledReason
            == "The strikes shown do not reach far enough for this strategy.")
        #expect(short.templates.first { $0.id == .longCall }?.disabledReason == nil)
        let none = try builder(Fixture.environment(chains: [:]))
        #expect(none.templates.allSatisfy { $0.disabledReason == "Loading the option chain\u{2026}" })
    }

    // MARK: Legs

    @Test("A leg switches its side, grows, shrinks and goes; any change makes the strategy a custom one")
    func editingLegs() throws {
        var builder = try builder(.bullCallSpread)
        let long = try #require(builder.legRows.first?.id)
        #expect(builder.increase(long) == true)
        #expect(builder.name == "Custom")
        #expect(builder.legs.map(\.quantity) == [2, -1])
        #expect(builder.flip(long) == true)
        #expect(builder.legs.map(\.quantity) == [-2, -1])
        #expect(builder.increase(long) == true)
        #expect(builder.legs.first?.quantity == -3)
        for _ in 0..<3 { builder.decrease(long) }
        #expect(builder.legs.map(\.strike) == [195])
        #expect(builder.remove("nothing") == false)
        builder.addShares(.sell)
        #expect(builder.flip("stk") == true)
        #expect(builder.legs.last?.quantity == 100)
        #expect(builder.decrease("stk") == true)
        #expect(builder.legs.count == 1)
    }

    @Test("New prices of the chain reach the legs and the net price; quantities and a typed price stay")
    func movingPrices() throws {
        var builder = try builder(.bullCallSpread)
        #expect(builder.net.fieldText == "3.50")
        let row = OptionChainRow(
            strike: 185,
            call: Fixture.quote(6, strike: 185, right: .call),
            put: Fixture.quote(5, strike: 185, right: .put),
            spot: 186,
            expectedMove: 12
        )
        let old = Fixture.chain().chain
        let moved = OptionChain(
            symbol: "NVDA", expiryId: "20261211", expiryLabel: "Dec 11", dte: 7, spot: 186, impliedVolatility: 0.488, ivRank: 62,
            expectedMove: 12, strikeStep: 5, rows: old.rows.map { $0.strike == 185 ? row : $0 }
        )
        let environment = try Fixture.environment(chains: ["20261211": OptionChainSnapshot(chain: moved)])
        builder.receive(environment, expiryId: "20261211")
        #expect(builder.net.fieldText == "4.50")
        builder.typeNet("4")
        builder.receive(try Fixture.environment(), expiryId: "20261211")
        #expect(builder.netPrice == 4)
        #expect(builder.legs.map(\.quantity) == [1, -1])
    }

    // MARK: Net Price

    @Test("Bid, Mid and Ask of the combination, words, sums and arrow keys set the net price")
    func netPrice() throws {
        var builder = try builder(.bullCallSpread)
        #expect(builder.net.label == "Net debit")
        #expect(builder.net.buttons.map(\.priceText) == ["3.30", "3.50", "3.70"])
        #expect(builder.net.buttons.filter(\.isSelected).map(\.id) == [.mid])
        builder.pick(.ask)
        #expect(builder.net.fieldText == "3.70")
        builder.typeNet("bid+0.05")
        #expect(builder.netPrice == 3.35)
        builder.commitNet()
        #expect(builder.net.fieldText == "3.35")
        #expect(builder.handleNetKey(KeyInputEvent(key: .arrowUp)) == .handled)
        #expect(builder.net.fieldText == "3.36")
        #expect(builder.handleNetKey(KeyInputEvent(key: .arrowDown, modifiers: [.shift])) == .handled)
        #expect(builder.net.fieldText == "3.26")
        builder.typeNet("0.03")
        _ = builder.handleNetKey(KeyInputEvent(key: .arrowDown, modifiers: [.shift]))
        #expect(builder.net.fieldText == "0.01")
        for text in ["zero", "0", "-2", "0.00", "+1", " "] {
            builder.typeNet(text)
            #expect(builder.netPrice == nil)
            #expect(builder.net.problem == "Type a price above 0.00, or bid, mid or ask.")
            #expect(builder.reviewDisabledReason == "Type a valid net price first.")
            #expect(builder.handleNetKey(KeyInputEvent(key: .return)) == .handled)
        }
        // A word becomes its price as soon as it stands there, and a step from that price may follow.
        builder.typeNet("mi")
        #expect(builder.draft.netText == "mi")
        builder.typeNet("Mid")
        #expect(builder.draft.netText == "3.50")
        #expect(builder.net.buttons.filter(\.isSelected).map(\.id) == [.mid])
        builder.typeNet("3.30+0.05")
        #expect(builder.netPrice == 3.35)
        builder.typeNet("3.30-4")
        #expect(builder.netPrice == nil)
        builder.typeNet("")
        #expect(builder.netPrice == 3.5)
        #expect(builder.handleNetKey(KeyInputEvent(key: .letter("b"))) == .ignored)
    }

    @Test("A credit is a price above zero too, with Bid below Ask in its size")
    func credit() throws {
        let builder = try builder(.ironCondor)
        #expect(builder.isCredit)
        #expect(builder.net.label == "Net credit")
        #expect(builder.net.buttons.map(\.priceText) == ["2.20", "2.50", "2.80"])
        #expect(figure(builder, .net) == "$250")
        #expect(figure(builder, .largestProfit) == "$250")
        #expect(figure(builder, .largestLoss) == "\u{2212}$1,250")
        #expect(figure(builder, .breakevens) == "172.50 \u{00B7} 197.50")
    }

    @Test("A typed price is translated into the volatility it stands for")
    func impliedVolatility() throws {
        var builder = try builder(.bullCallSpread)
        // Nothing is said until IB's model has answered for every leg.
        #expect(builder.net.modelText == "IB model price at 49% IV: \u{2014}")
        let legs = builder.legContracts
        #expect(legs.count == 2)
        let bought = builder.draft.legs.first { $0.side == .buy }?.strike
        builder.receive(models: Dictionary(uniqueKeysWithValues: builder.modelQuestions.map { question in
            let isBought = question.contract.option?.strike == bought
            let price = isBought ? 5.40 : 1.90
            let answer = OptionModelQuote(
                contract: question.contract, spot: 184.32, optionPrice: price, impliedVolatility: 0.49,
                greeks: OptionGreeks(
                    impliedVolatility: 0.49, delta: 0.5, gamma: 0.02, theta: -0.1, vega: 0.1,
                    optionPrice: price, underlyingPrice: 184.32
                )
            )
            return (question, .ready(answer, asOf: Date(timeIntervalSince1970: 0)))
        }))
        #expect(builder.net.modelText == "IB model price at 49% IV: 3.50")
        #expect(builder.net.impliedText == nil)
        builder.typeNet("3.60")
        // Vega of the spread: (0.100 − 0.070) × 100 = $3 a point; $10 more are 3.3 points.
        #expect(builder.net.impliedText == "3.60 = IV 52.1% (IB model)")
    }

    // MARK: Figures

    @Test("Nine figures: unlimited, breakevens, Greeks with their sign")
    func figures() throws {
        let straddle = try builder(.straddle)
        #expect(straddle.figures.map(\.id) == StrategyFigureId.allCases)
        #expect(figure(straddle, .net) == "$1,080")
        #expect(figure(straddle, .largestProfit) == "Unlimited")
        #expect(figure(straddle, .largestLoss) == "\u{2212}$1,080")
        #expect(figure(straddle, .breakevens) == "174.20 \u{00B7} 195.80")
        #expect(figure(straddle, .delta) == "0.0")
        #expect(figure(straddle, .theta) == "\u{2212}42.80")
        #expect(figure(straddle, .vega) == "+20.00")
        #expect(straddle.figures.first { $0.id == .largestLoss }?.tone == .down)
        let chance = try #require(straddle.figures.first { $0.id == .chance })
        #expect(chance.label == "Chance of profit (IB model)")
        #expect(chance.value.hasSuffix("%"))
    }

    @Test("A naked call, an option in the money and the last days before expiry are warned about")
    func warnings() throws {
        var builder = try builder()
        builder.add(.option(right: .call, strike: 180, quantity: 1, expiryId: "20261211", symbol: "NVDA"), quantity: -1)
        #expect(builder.warnings == [
            "Naked short call: the loss has no limit if the stock keeps rising.",
            "Short 180 call is in the money: early assignment is possible.",
            "Expires in 7 days: time decay and gamma are steep."
        ])
        #expect(figure(builder, .largestLoss) == "Unlimited")
    }

    @Test("Margin is IBKR's figure when the Gateway previews combinations, Keel's estimate otherwise")
    func margin() throws {
        #expect(try builder(.bullCallSpread, serverVersion: 187).marginText
            == "Margin: Keel estimate. This IB Gateway gives no preview for combinations.")
        #expect(try builder(.bullCallSpread, serverVersion: 187).previewSubject == nil)
        var builder = try builder(.bullCallSpread)
        #expect(builder.marginText == "Margin: Keel estimate")
        let asked = try #require(builder.previewSubject)
        builder.receive(preview: OrderWhatIfPreview(initMarginChange: 412), for: asked)
        #expect(builder.marginText == "Margin: IB preview")
        #expect(figure(builder, .buyingPower) == "$412")
        #expect(builder.previewSubject == nil)
        // A95: a bought option lowers the equity that carries the margin, and none of its price can be borrowed.
        builder.receive(preview: OrderWhatIfPreview(initMarginChange: 0, equityWithLoanChange: -650), for: asked)
        #expect(figure(builder, .buyingPower) == "$650")
        builder.receive(preview: OrderWhatIfPreview(initMarginChange: 0, equityWithLoanChange: 0), for: asked)
        #expect(figure(builder, .buyingPower) != "$0")
        // It closes something: what is set free counts against the price.
        builder.receive(preview: OrderWhatIfPreview(initMarginChange: -2_000, equityWithLoanChange: -650), for: asked)
        #expect(figure(builder, .buyingPower)?.contains("1,350") == true, "\(figure(builder, .buyingPower) ?? "")")
        // Another leg: the old answer no longer counts, and a late one is dropped.
        builder.addShares(.buy)
        #expect(builder.marginText == "Margin: Keel estimate")
        builder.receive(preview: OrderWhatIfPreview(initMarginChange: 412), for: asked)
        #expect(builder.marginText == "Margin: Keel estimate")
    }

    @Test("A combination works in regular hours, for the day or until cancelled")
    func hours() throws {
        var builder = try builder(.bullCallSpread)
        #expect(builder.hoursText == "Regular hours, until 4:00 PM ET")
        #expect(builder.net.timesInForce.map(\.id) == ["DAY", "GTC"])
        builder.chooseTimeInForce(.gtc)
        builder.chooseTimeInForce(.ioc)
        #expect(builder.net.timesInForce.filter(\.isSelected).map(\.id) == ["GTC"])
        #expect(builder.reviewSubject?.draft.tif == .gtc)
        #expect(builder.reviewSubject?.draft.tradingHours == .regular)
    }

    // MARK: Payoff

    @Test("The payoff chart reads profit and loss under the pointer")
    func payoff() throws {
        var builder = try builder(.bullCallSpread)
        let box = ChartBox(width: 300, height: 150)
        let idle = try #require(builder.payoff(in: box))
        #expect(idle.pointer == nil)
        #expect(idle.readingText == "Point at the chart to read a price (155 to 214).")
        #expect(idle.highText == "+$650")
        #expect(idle.lowText == "\u{2212}$350")
        #expect(idle.breakevens.map(\.text) == ["Breakeven 188.50"])
        #expect(idle.moveFromX < idle.spotX && idle.spotX < idle.moveToX)
        #expect(abs(idle.geometry.price(atX: idle.breakevens[0].x) - 188.5) < 1e-6)

        builder.point(atX: idle.geometry.x(forPrice: 190), in: box)
        let read = try #require(builder.payoff(in: box))
        #expect(read.readingText.hasPrefix("NVDA at 190.00: +$150 at expiry, "))
        #expect(read.readingText.hasSuffix(" today"))
        builder.point(atX: -50, in: box)
        #expect(builder.payoff(in: box)?.pointer?.price == idle.geometry.price(atX: 0))
        builder.point(atX: nil, in: box)
        #expect(builder.payoff(in: box)?.pointer == nil)
        #expect(try self.builder().payoff(in: box) == nil)
    }

    // MARK: Review

    @Test("A debit is bought, a credit is sold, and the legs keep the sides the user trades")
    func reviewSides() throws {
        let debit = try #require(builder(.bullCallSpread).reviewSubject).draft
        #expect(debit.side == .buy)
        #expect(debit.limitPrice == 3.5)
        #expect(debit.orderType == "LMT")
        #expect(debit.comboLegs.map(\.side) == [.buy, .sell])
        #expect(debit.comboLegs.map(\.ratio) == [1, 1])
        #expect(debit.comboLegs.compactMap { $0.contract?.option?.strike } == [185, 195])
        let credit = try #require(builder(.ironCondor).reviewSubject).draft
        #expect(credit.side == .sell)
        #expect(credit.limitPrice == 2.5)
        #expect(credit.quantity == 1)
        #expect(credit.comboLegs.map(\.side) == [.buy, .sell, .sell, .buy])
        let buyWrite = try #require(builder(.coveredCall).reviewSubject).draft
        #expect(buyWrite.comboLegs.map(\.ratio) == [100, 1])
        #expect(buyWrite.limitPrice == 182.62)
    }

    @Test("Legs that repeat the same combination become a number of combinations at one price")
    func units() throws {
        var builder = try builder(.bullCallSpread)
        for id in builder.legRows.map(\.id) { builder.increase(id) }
        #expect(builder.net.fieldText == "3.50")
        #expect(builder.net.unitsText == "2 combinations at this price")
        #expect(figure(builder, .net) == "$700")
        let subject = try #require(builder.reviewSubject)
        #expect(subject.draft.quantity == 2)
        #expect(subject.draft.limitPrice == 3.5)
        #expect(subject.draft.comboLegs.map(\.ratio) == [1, 1])
        #expect(subject.marketPrice == 3.5)
        // Three to two has no common part.
        builder.increase(builder.legRows[0].id)
        #expect(builder.net.unitsText == nil)
        #expect(builder.reviewSubject?.draft.comboLegs.map(\.ratio) == [3, 2])
        #expect(builder.reviewSubject?.draft.quantity == 1)
    }

    @Test("The review shows profit and loss at the price of the order, and warns about a price off the market")
    func reviewAtTheLimit() throws {
        var builder = try builder(.bullCallSpread)
        builder.typeNet("4.20")
        let subject = try #require(builder.reviewSubject)
        var review = OrderReviewViewModel.combination(subject, environment: try TradingFixture.environment())
        #expect(review.title == "Review Combo")
        #expect(review.sentence.hasPrefix("Buy NVDA Bull call spread, 2 legs, net debit 4.20"))
        #expect(review.comboFigures.map(\.value) == ["$420.00", "\u{2212}$420.00", "+$580.00"])
        #expect(review.warnings.contains { $0.id == "net" && $0.mustTick })
        review = TradingFixture.ready(review)
        #expect(!review.footer.isConfirmEnabled)
        review.toggleWarning("net")
        guard case .place(let request)? = review.confirm() else {
            Issue.record("The combination is placed as one order")
            return
        }
        #expect(request.comboLegs.count == 2)
        #expect(request.limitPrice == 4.2)
    }

    @Test("The shares of the account are listed as held in the review")
    func reviewOfHeldShares() throws {
        let subject = try #require(builder(.coveredCall, held: 600).reviewSubject)
        let review = OrderReviewViewModel.combination(subject, environment: try TradingFixture.environment(held: 600))
        #expect(review.legs.map(\.sideText) == ["Held", "Sell"])
        #expect(review.legs.map(\.quantityText) == ["600", "6"])
        #expect(review.warnings.allSatisfy { !$0.text.contains("Naked") })
    }

    @Test("Review waits for a leg, the gate and a price")
    func reviewReasons() throws {
        #expect(try builder().reviewDisabledReason == "Add a leg first.")
        #expect(try builder().net.problem == nil)
        var closed = try builder(Fixture.environment(gate: TradingFixture.disconnected))
        _ = closed.apply(.straddle)
        #expect(closed.reviewDisabledReason == TradingFixture.disconnected.reason)
        #expect(closed.reviewSubject == nil)
        // Shares of the account alone are no order.
        var held = try builder(.coveredCall, held: 100)
        let option = try #require(held.legRows.last?.id)
        held.remove(option)
        #expect(held.legRows.map(\.sideTitle) == ["Held"])
        #expect(held.reviewDisabledReason == "Add a leg first.")
    }

    // MARK: Languages

    @Test("Every text of the chain and the builder is there in every language")
    func translations() throws {
        let option = try Position(contract: Fixture.option(185), quantity: 5, averagePrice: 4)
        let short = try Position(contract: Fixture.option(180, .put), quantity: -2, averagePrice: 4)
        for language in EnglishLeftovers.scripts {
            var environment = try Fixture.environment(held: 600, options: [option, short], serverVersion: 187, language: language)
            environment.optionVolumeToday = 182_000
            environment.optionVolumeAverage = 140_000
            environment.isReplaying = true
            environment.frozenSince = TradingFixture.now
            var model = OptionChainViewModel(environment: environment)
            var texts: [String] = []
            func collect(_ value: Any) {
                if let text = value as? String { texts.append(text) }
                for child in Mirror(reflecting: value).children { collect(child.value) }
            }
            for id in StrategyTemplateId.allCases {
                if let note = model.builder.apply(id) { texts += [note.text, note.undoLabel] }
                model.builder.typeNet("3")
                let builder = model.builder
                collect(builder.net)
                collect(builder.figures.map { [$0.label, $0.value] })
                texts += builder.warnings + [builder.marginText, builder.hoursText, builder.hoursHelp, builder.name, builder.countText]
                collect(builder.legRows.map { [$0.sideTitle, $0.nameText, $0.flipDisabledReason ?? "", $0.increaseDisabledReason ?? ""] })
                collect(builder.templates.map { [$0.title, $0.help] })
                texts += [builder.heldSharesText ?? "", builder.payoff(in: ChartBox(width: 300, height: 150))?.readingText ?? ""]
            }
            collect(model.header)
            collect(model.expiryStrip(width: 2_000))
            collect(model.columnChoices.map(\.title))
            collect(model.menu(strike: 185, right: .put).map { [$0.title, $0.disabledReason ?? ""] })
            for case .strike(let row) in model.rows(width: 2_000) {
                collect(row.tags.map(\.help))
                collect(row.puts.compactMap(\.help))
                collect(row.help ?? "")
            }
            let spare: Set<String> = ["NVIDIA", "OI", "IV", "HV", "Gamma", "Theta", "Vega", "DAY", "GTC"]
            let leftovers = Set(texts).filter { !EnglishLeftovers.words(in: $0).subtracting(spare).isEmpty }
            #expect(texts.count > 200)
            #expect(leftovers.isEmpty, "\(language): \(leftovers.sorted().prefix(12))")
        }
    }
}

// MARK: - The Store's Side

@Suite("KeelCore T18 — search and options through the store")
@MainActor
struct PaletteAndOptionsStoreTests {
    typealias Fixture = TradingStoreFixture

    private func contract(_ symbol: String) throws -> Contract {
        try #require(CanonicalMarket.contract(for: symbol))
    }

    /// A chain page as the app keeps it: expiries, then the chain of the shown expiry.
    private func chainPage(_ symbol: String, _ store: KeelStore) async throws -> OptionChainViewModel {
        let contract = try contract(symbol)
        await store.loadFacts(for: contract)
        #expect(await store.loadOptionExpirations(for: contract))
        var page = OptionChainViewModel(environment: try #require(store.optionChainEnvironment(for: contract)))
        while let id = page.missingExpiryId {
            #expect(await store.loadOptionChain(for: contract, expiryId: id))
            page.receive(try #require(store.optionChainEnvironment(for: contract)))
            try #require(page.missingExpiryId != id)
        }
        return page
    }

    // MARK: Search

    @Test("What is chosen opens on Trade, and Trade and Charts write down what was looked at last")
    func openFromSearch() async throws {
        try await Fixture.run { store, _ in
            await store.navigate(to: .notifications)
            store.togglePopover("palette")
            await store.openFromSearch(try contract("SPY"))
            #expect(store.overlays.popover == nil)
            #expect(store.navigation.page == .trade && store.navigation.activeSymbol == "SPY" && store.navigation.tradeSubView == .chart)
            for symbol in ["AAPL", "TSLA", "NVDA", "MSFT", "AMD", "TSLA"] { await store.selectSymbol(symbol, page: .trade) }
            #expect(store.trading.recentSymbols == ["TSLA", "AMD", "MSFT", "NVDA"], "The last four (`A163`).")
            await store.selectSymbol("META", page: .portfolio)
            #expect(store.trading.recentSymbols.first == "TSLA", "Selecting a row of Portfolio opens nothing.")
            #expect(store.commandPalette()?.rows.map(\.symbol).filter { !$0.isEmpty } == ["TSLA", "AMD", "MSFT", "NVDA"], "Pages stand below them.")
        }
    }

    @Test("A second draft for the same shares takes the place of the first, undo brings it back, and nothing is sent")
    func draftsOfOneContract() async throws {
        try await Fixture.run { store, _ in
            let before = store.liveOpenOrders.map(\.id)
            let aapl = try contract("AAPL")
            func draft(_ quantity: Int, _ price: Double) -> OrderDraft {
                OrderDraft(contract: aapl, side: .buy, orderType: "LMT", quantity: quantity, limitPrice: price, isTouched: true)
            }
            #expect(await store.openOrderTicket(draft: draft(100, 180), reviews: false))
            #expect(store.overlays.sheet?.id == "orderWindow" && !store.isOrderReviewOpen)
            #expect(await store.openOrderTicket(draft: draft(30, 170), reviews: false))
            #expect(store.activeOrderDraft?.quantity == 30)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == "Discarded the AAPL draft.")
            #expect(await store.performUndo())
            #expect(store.activeOrderDraft?.quantity == 100 && store.activeOrderDraft?.limitPrice == 180)
            #expect(await store.performRedo())
            #expect(store.activeOrderDraft?.quantity == 30)

            // With `reviews` it goes on to the review; the other draft waits in its row.
            let nvda = OrderDraft(contract: try contract("NVDA"), side: .sell, orderType: "LMT", quantity: 50, limitPrice: 190)
            #expect(await store.openOrderTicket(draft: nvda, reviews: true))
            #expect(store.isOrderReviewOpen)
            #expect(store.parkedOrderDraftsByKey.values.map(\.contract.symbol) == ["AAPL"])
            await store.flushBrokerEvents()
            #expect(store.liveOpenOrders.map(\.id) == before)
        }
    }

    @Test("A close from the order window is a closing order: it carries the mark that keeps a second one away")
    func closeFromTheWindow() async throws {
        try await Fixture.run { store, clock in
            let nvda = try contract("NVDA")
            let held = try #require(store.effectivePositions.first { $0.contract.id == nvda.id }?.quantity)
            let quantity = NSDecimalNumber(decimal: held).intValue
            let bid = try #require(store.quote(for: nvda)?.bid)
            let draft = OrderDraft(contract: nvda, side: .sell, orderType: "LMT", quantity: quantity, limitPrice: bid, isClosingPosition: true)
            #expect(await store.openOrderTicket(draft: draft, reviews: true))
            if !store.isOrderReviewOpen { #expect(store.openOrderReview()) }
            let session = try #require(store.openedReview())
            #expect(session.review.kind == .close)
            #expect(session.review.previewRequest?.orderRef == OrderReviewViewModel.closingReference)
            await Fixture.arm(session, clock)
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            await store.flushBrokerEvents()
            #expect(store.liveOpenOrders.contains { $0.orderRef == OrderReviewViewModel.closingReference })
            #expect(await store.openClosingReview(contractId: nvda.id))
            #expect(store.openedReview() == nil)
        }
    }

    // MARK: Options

    @Test("The chain page asks for its expiries and for one chain at a time, and an index has none")
    func chainLoading() async throws {
        try await Fixture.run { store, _ in
            var page = try await chainPage("NVDA", store)
            #expect(page.phase == .chain)
            #expect(page.snapshot != nil)
            #expect(!page.rows(width: 1_000).isEmpty)
            #expect(store.trading.chains["NVDA"]?.count == 1)
            let first = page.expiryId
            page.stepExpiry(by: 1)
            #expect(page.expiryId != first)
            #expect(page.missingExpiryId == page.expiryId)
            let index = try contract("SPX")
            #expect(await store.loadOptionExpirations(for: index) == false)
        }
    }

    @Test("An option goes from its menu into its own order window, over the review to IBKR, and can then be exercised")
    func optionOrderAndExercise() async throws {
        try await Fixture.run { store, clock in
            let page = try await chainPage("NVDA", store)
            let option = try #require(page.contract(strike: 180, right: .call))
            let nvda = try contract("NVDA")
            let shares = try #require(store.effectivePositions.first { $0.contract.id == nvda.id }).quantity
            #expect(await store.perform(.openTicket(option, side: .buy)) == nil)
            var ticket = try #require(store.orderTicket())
            #expect(ticket.environment.isOption)
            #expect(ticket.draft.contract.id == option.id)
            #expect(ticket.draft.tradingHours == .regular)
            let ask = try #require(ticket.environment.quote?.ask)
            ticket.type("\(ask + 0.5)", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true)
            ticket.type("2", in: .size)
            #expect(ticket.commit(.size) == true)
            #expect(store.openReview(of: ticket))
            await Fixture.arm(try #require(store.openedReview()), clock)
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            #expect(store.overlays.sheet == nil)
            await store.stepSimulatedTick(count: 3)
            await store.flushBrokerEvents()
            let held = try #require(store.effectivePositions.first { $0.contract.id == option.id })
            #expect(held.quantity == 2)

            #expect(await store.perform(.reviewExercise(option)) == nil)
            let exercise = try #require(store.openedReview())
            #expect(exercise.review.kind == .exercise)
            await Fixture.arm(exercise, clock)
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            #expect(exercise.outcome != nil)
            #expect(store.overlays.sheet == nil)
            await store.flushBrokerEvents()
            #expect(store.effectivePositions.contains { $0.contract.id == option.id && $0.quantity != 0 } == false)
            #expect(store.effectivePositions.first { $0.contract.id == nvda.id }?.quantity == shares + 200)
        }
    }

    @Test("A short option cannot be exercised; the reason comes back and no sheet opens")
    func refusedExercise() async throws {
        try await Fixture.run { store, _ in
            let short = try #require(store.effectivePositions.first { $0.contract.kind == .option && $0.quantity < 0 })
            let refusal = try #require(await store.perform(.reviewExercise(short.contract)))
            #expect(refusal.text == OrderReviewViewModel.exerciseReason(
                contract: short.contract, held: short.quantity.wholeShares, localizer: store.localizer
            ))
            #expect(store.overlays.sheet == nil)
        }
    }

    @Test("A spread from the builder is reviewed and sent as one order; clearing it can be undone")
    func spread() async throws {
        try await Fixture.run { store, clock in
            var page = try await chainPage("NVDA", store)
            page.clickCell(strike: 180, right: .call, side: .buy)
            page.clickCell(strike: 190, right: .call, side: .sell)
            #expect(page.builder.legRows.count == 2)
            let subject = try #require(page.builder.reviewSubject)
            let before = store.liveOpenOrders.count
            #expect(await store.openComboReview(subject))
            let session = try #require(store.openedReview())
            #expect(session.review.kind == .combo)
            await Fixture.arm(session, clock)
            #expect(session.review.footer.isConfirmEnabled)
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            await store.flushBrokerEvents()
            #expect(session.outcome != nil)
            #expect(store.liveOpenOrders.count == before + 1)
            #expect(store.liveOpenOrders.first { $0.isCombo && $0.contract.symbol == "NVDA" }?.comboLegs.count == 2)

            let cleared = page.builder.clear()
            let note = try #require(cleared)
            #expect(page.builder.legRows.isEmpty)
            var restored: StrategyDraft?
            await store.record(note, symbol: "NVDA") { restored = $0 }
            #expect(store.undoSnapshot.note(for: KeelStore.strategyNotes("NVDA"))?.text == note.text)
            #expect(await store.performUndo())
            page.builder.restore(try #require(restored))
            #expect(page.builder.legRows.count == 2)
        }
    }

    @Test("Another symbol of an option page opens its own chain")
    func openChain() async throws {
        try await Fixture.run { store, _ in
            #expect(await store.perform(.openChain(symbol: "SPY")) == nil)
            #expect(store.navigation.activeSymbol == "SPY")
            #expect(store.navigation.page == .trade)
            #expect(store.navigation.tradeSubView == .optionChain)
        }
    }
}
