import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain

/// A line that a person types becomes exactly that order, or none (`PLAN.md` A35).
@Suite("KeelDomain A35: a typed order is never another order")
struct TypedOrdersTests {

    // MARK: - The market of these tests

    /// Friday, December 4, 2026, 1:52 PM ET: regular hours.
    private static let now = TestClock.canonicalNow

    private static let quotes: [String: Quote] = [
        "NVDA": Quote(symbol: "NVDA", last: 184.12, bid: 184.10, ask: 184.14),
        "AAPL": Quote(symbol: "AAPL", last: 222, bid: 221.98, ask: 222.02),
        "AMD": Quote(symbol: "AMD", last: 160, bid: 159.99, ask: 160),
        "SPY": Quote(symbol: "SPY", last: 612.40, bid: 612.39, ask: 612.41)
    ]

    private static let universe: [Contract] = {
        let stocks = ["NVDA", "AAPL", "AMD", "TSLA", "AMZN", "MSFT", "BRK.B"].compactMap { try? Contract.stock($0) }
        return stocks + [try? Contract.etf("SPY"), try? Contract.index("SPX", exchange: "CBOE", proxyETFSymbol: "SPY")].compactMap(\.self)
    }()

    private static func account() throws -> AccountFigures {
        try AccountFigures(
            accountId: "DU0000000", netLiquidation: 5_000_000, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0,
            excessLiquidity: 4_000_000, buyingPower: 9_000_000, initialMargin: 0, maintenanceMargin: 0, cash: 4_000_000,
            stockMarketValue: 0, optionMarketValue: 0, equityWithLoan: 5_000_000, availableFunds: 4_000_000, leverage: 1,
            dayTradesRemaining: 3
        )
    }

    private func parse(
        _ text: String, held: [String: Int] = [:], quotes: [String: Quote] = Self.quotes, now: Date = Self.now
    ) throws -> ParsedCommand {
        OrderCommandParser.parse(
            text,
            universe: Self.universe,
            quotes: quotes,
            account: try Self.account(),
            positions: try held.map { try Position(contract: Contract.stock($0.key), quantity: Decimal($0.value), averagePrice: 100) },
            now: now
        )
    }

    /// Nothing can be sent, and one of the reasons names each of the `words`.
    private func expectRefused(
        _ command: ParsedCommand, naming words: String..., sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let blocks = command.diagnostics.filter { $0.level == .block }.map(\.text)
        #expect(command.isOrderCommand && !command.isValid, "\(command.rawText): \(command.summary)", sourceLocation: sourceLocation)
        for word in words {
            #expect(blocks.contains { $0.contains(word) }, "\(command.rawText): \(word) in \(blocks)", sourceLocation: sourceLocation)
        }
    }

    // MARK: - The findings

    @Test("orders-2: a stop typed beside mkt is the protective stop of a new position, or the line is refused")
    func stopBesideMarket() throws {
        expectRefused(try parse("sell 50 aapl stp 215 mkt", held: ["AAPL": 50]), naming: "stp 215", "mkt")
        for (line, held, stop) in [
            ("buy 100 nvda mkt stop 175", 0, 175.0), ("buy 100 nvda stop 175 mkt", 200, 175), ("sell 100 nvda mkt stop 190", 0, 190)
        ] {
            let entry = try parse(line, held: held == 0 ? [:] : ["NVDA": held])
            #expect(entry.isValid, "\(line): \(entry.diagnostics)")
            #expect(entry.draft?.orderType == "MKT")
            #expect(entry.draft?.hasBracket == true)
            #expect(entry.draft?.bracketStopPrice == stop)
        }
        // On the wrong side it protects nothing.
        expectRefused(try parse("buy 100 nvda mkt stop 190"), naming: "stop 190")
        expectRefused(try parse("sell 100 nvda mkt stop 175"), naming: "stop 175")
    }

    @Test("orders-2: a price, a stop, a cap or an offset that the type does not take is refused by name", arguments: [
        ("sell 50 aapl moc stp 215", "stp 215"), ("sell 50 aapl loc 220 stp 215", "stp 215"),
        ("sell 50 aapl trail 2% stp 215", "stp 215"), ("buy 100 nvda mit 180 stp 175", "stp 175"),
        ("buy 100 nvda mtl stp 175", "stp 175"), ("buy 100 nvda moo stp 175", "stp 175"),
        ("buy 100 nvda @ 184 opg stp 175", "stp 175"), ("buy 100 nvda mkt opg stp 175", "stp 175"),
        ("buy 100 nvda @ 184 cap 185", "cap 185"), ("buy 100 nvda mkt cap 185", "cap 185"),
        ("sell 100 nvda stp 180 cap 179", "cap 179"), ("buy 100 nvda snap mid cap 185", "cap 185"),
        ("buy 100 nvda @ 184 offset 0.10", "offset 0.1"), ("buy 100 nvda trail mit 1.5 offset 0.10", "offset 0.1"),
        ("buy 100 nvda mkt @ 184", "@ 184"), ("sell 100 nvda moc 184", "184"), ("sell 100 nvda trail 2 @ 184", "@ 184"),
        ("buy 100 nvda mtl 184", "184"), ("buy 100 nvda mit 180 @ 181", "@ 181"), ("buy 100 nvda rel 0.02 @ 185", "@ 185")
    ])
    func whatTheTypeDoesNotTake(line: String, words: String) throws {
        expectRefused(try parse(line, held: ["NVDA": 600, "AAPL": 50]), naming: words)
    }

    @Test("orders-3: a condition stands complete in the order, or there is no order", arguments: [
        "sell 100 nvda if nvda is above 190", "sell 100 nvda if price < 180", "buy 100 nvda if nvda 190 >",
        "buy 100 nvda if nvda >", "buy 100 nvda if", "buy 100 nvda @ 184 if spy", "buy 100 nvda if spy < x 600"
    ])
    func incompleteCondition(line: String) throws {
        let command = try parse(line, held: ["NVDA": 100])
        expectRefused(command, naming: String(line[line.range(of: "if")!.lowerBound...]), "if spy < 600")
        #expect(command.draft?.limitPrice != 180 && command.draft?.limitPrice != 190)
    }

    @Test("orders-3: a condition may be written with <= and >=")
    func conditionOperators() throws {
        for (line, side, threshold) in [
            ("sell 100 nvda if nvda <= 180", OrderConditionOperator.below, 180.0), ("sell 100 nvda if spy>=600", .above, 600),
            ("sell 100 nvda if nvda<180", .below, 180)
        ] {
            let command = try parse(line, held: ["NVDA": 100])
            #expect(command.isValid, "\(line): \(command.diagnostics)")
            #expect(command.draft?.conditions.map(\.operator) == [side])
            #expect(command.draft?.conditions.map(\.threshold) == [threshold])
            #expect(command.draft?.limitPrice == 184.10, "the threshold is no limit price")
        }
        expectRefused(try parse("buy 100 nvda 184 if zzz < 5"), naming: "if zzz < 5", "ZZZ")
        expectRefused(try parse("buy 100 nvda 184 if spy < 600 if spy > 500"), naming: "if spy > 500")
    }

    @Test("orders-4: without a price a line that means one order above the market and another below it waits")
    func unknownPrice() throws {
        for line in ["sell 100 amd stp 150 @ 149", "buy 100 amd stp 170 @ 172", "buy 100 amd mkt stop 150", "buy 100 amd", "buy amd $5000 mkt"] {
            expectRefused(try parse(line, held: ["AMD": 100], quotes: [:]), naming: "No price for AMD yet")
        }
        // What is complete without a price needs none.
        for line in ["sell 100 amd stp 150", "sell 100 amd @ 149", "sell 100 amd mkt", "sell 100 amd trail 2%", "sell 100 amd trail 2"] {
            let command = try parse(line, held: ["AMD": 100], quotes: [:])
            #expect(command.isValid, "\(line): \(command.diagnostics)")
            #expect(!command.defaults.contains { $0.contains("0.00") }, "\(command.defaults)")
        }
        let known = try parse("sell 100 amd stp 150 @ 149", held: ["AMD": 100])
        #expect(known.isValid && known.draft?.orderType == "STP LMT")
        #expect(known.draft?.stopPrice == 150 && known.draft?.limitPrice == 149 && known.draft?.bracketStopPrice == nil)
    }

    @Test("orders-5: a typed close is never larger than the position and attaches nothing")
    func closeStaysAClose() throws {
        for line in ["close nvda 1000", "close nvda $500000", "flatten nvda 601"] {
            expectRefused(try parse(line, held: ["NVDA": 600]), naming: "600 NVDA")
        }
        expectRefused(try parse("close nvda 101", held: ["NVDA": -100]), naming: "100 NVDA")
        expectRefused(try parse("close nvda @ 190 stop 195", held: ["NVDA": 600]), naming: "stop 195")
        for (line, held, side) in [("close nvda", 600, OrderSide.sell), ("close nvda 600", 600, .sell), ("close nvda 100 @ 190", -100, .buy)] {
            let command = try parse(line, held: ["NVDA": held])
            #expect(command.isValid && command.isClosingPosition && command.side == side, "\(line): \(command.diagnostics)")
            #expect(command.quantity == abs(held))
        }
    }

    @Test("orders-9: one size only: a quantity beside dollars or a risk is refused", arguments: [
        ("buy 100 amd $500", ["100", "$500"]), ("buy 100 nvda $190", ["100", "$190"]),
        ("buy 100 nvda @ 184 stop 180 risk 500", ["100", "risk 500"]), ("buy nvda $5000 @ 184 stop 180 risk 500", ["$5000", "risk 500"]),
        ("buy nvda $5000 $6000", ["$5000", "$6000"]), ("buy nvda 5000$ 100", ["5000$", "100"])
    ])
    func twoSizes(line: String, words: [String]) throws {
        let command = try parse(line)
        for word in words { expectRefused(command, naming: word) }
    }

    @Test("orders-9: dollars are dollars on either side of the number, and a number with shares is the size")
    func sizes() throws {
        let midpoint = try parse("buy nvda midprice $5000")
        #expect(midpoint.isValid && midpoint.sizeMode == .dollars && midpoint.draft?.priceCap == nil)
        let behind = try parse("buy nvda 5000$")
        #expect(behind.isValid && behind.sizeMode == .dollars && behind.quantity == 27)
        let shares = try parse("buy nvda 184 100 shares")
        #expect(shares.isValid && shares.quantity == 100 && shares.draft?.limitPrice == 184)
        // A comma that does not separate thousands is no number at all.
        #expect(try parse("buy 1,000 nvda @ 184").quantity == 1_000)
        expectRefused(try parse("buy 100 nvda @ 184,50"), naming: "184,50")
        expectRefused(try parse("buy 10.5 nvda @ 184"), naming: "10.5")
    }

    @Test("orders-10: an option in a short form is refused as an option", arguments: [
        "buy 5 nvda 185c", "sell 5 nvda dec18 190c", "buy 5 nvda 185p", "buy 5 nvda 185.5c @ 2.10", "buy 5 nvda 190calls", "buy 5 nvda 12/18 190",
        "buy 5 nvda dec18 190", "buy 5 nvda dec 18 190", "buy 5 nvda dec 18 190 c", "buy 5 nvda 185 put", "buy 5 nvda 0dte 185"
    ])
    func shortOptions(line: String) throws {
        expectRefused(try parse(line, held: ["NVDA": 5]), naming: OrderCommandParser.typedOptionBlock)
    }

    // MARK: - Every word counts

    @Test("A word that Keel does not use refuses the line and is quoted", arguments: [
        ("sell all nvda", "all"), ("buy 100 nvda aapl @ 184", "aapl"), ("buy 100 nvda @ bid", "@"), ("buy 100 nvda @", "@"),
        ("sell 50% nvda", "50%"), ("buy 100 nvda 184 7 8", "7 8"), ("buy 100 nvda lmt", "lmt"), ("buy 100 nvda limit stop 180", "lmt"),
        ("buy 100 nvda snap", "snap"), ("buy 100 nvda 184 tgt 190", "tgt"), ("buy 5000 usd nvda", "usd"), ("buy 100 nvda 184 gtd dec 33", "gtd dec 33"),
        ("buy 100 nvda trail 2 offset", "offset"), ("buy nvda for 5000", "for 5000"), ("sell short 100 nvda", "short"),
        ("buy 100 nvda 184 gtd frame", "frame"), ("buy 100 nvda @ -184", "@")
    ])
    func leftWords(line: String, word: String) throws {
        expectRefused(try parse(line, held: ["NVDA": 600]), naming: word)
    }

    @Test("Two of a kind are refused, and both are quoted", arguments: [
        ("buy 100 nvda mit 180 moc", ["mit 180", "moc"]), ("sell 100 nvda trail 2 trail 3", ["trail 2", "trail 3"]),
        ("buy 100 nvda @ 184 @ 185", ["@ 184", "@ 185"]), ("sell 100 nvda stp 180 stp 170", ["stp 180", "stp 170"]),
        ("buy 100 nvda rel 0.02 cap 185 cap 186", ["cap 185", "cap 186"]), ("buy 100 nvda 184 gtc ioc", ["gtc", "ioc"]),
        ("buy 100 nvda 184 gtd dec 18 gtc", ["gtd dec 18", "gtc"]), ("buy 100 nvda 184 gtd fri gtd mon", ["gtd fri", "gtd mon"]),
        ("buy 100 nvda 184 ext 24/7", ["ext", "24/7"]), ("buy 100 nvda moo gtc", ["gtc"]), ("buy 100 nvda lit 180 @ 181 lmt 182", ["@ 181", "lmt 182"]),
        ("buy 100 nvda 184 adaptive patient adaptive urgent", ["patient", "urgent"])
    ])
    func twoOfAKind(line: String, words: [String]) throws {
        let command = try parse(line, held: ["NVDA": 600])
        for word in words { expectRefused(command, naming: word) }
    }

    @Test("A date may be written in one word, and with its year")
    func dates() throws {
        for line in ["buy 100 nvda 184 gtd dec 18", "buy 100 nvda 184 gtd dec18", "buy 100 nvda 184 gtd dec 18 2026", "buy 100 nvda 184 gtd december 18"] {
            let command = try parse(line)
            #expect(command.isValid && command.goodTillDate == "Fri, Dec 18" && command.draft?.limitPrice == 184, "\(line): \(command.diagnostics)")
        }
        #expect(try parse("buy 100 nvda gtd dec 18 2027").draft?.limitPrice == 184.14, "a year is no price")
    }

    // MARK: - What was understood before

    @Test("Every example of the palette, of its messages and of the design is still understood")
    func examples() throws {
        struct Meant {
            var line: String, type: String, quantity: Int
            var limit: Double?, stop: Double?, bracket: Double?, trigger: Double?, tif = TimeInForce.day, hours = TradingHoursChoice.regular
        }
        let all: [Meant] = [
            // palette.js and CommandPaletteViewModel.examples
            Meant(line: "buy nvda 100 @ 184", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "sell aapl 50 stp 220", type: "STP", quantity: 50, stop: 220),
            Meant(line: "close nvda", type: "LMT", quantity: 600, limit: 184.10),
            // ORDER-WINDOW-TYPES.md, section 6
            Meant(line: "buy 100 nvda @ 184", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "buy 100 nvda at 184", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "buy 100 nvda lmt 184", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "buy 100 nvda limit 184", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "buy 100 nvda 184", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "buy 100 nvda 184 limit", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "buy 100 nvda mkt", type: "MKT", quantity: 100),
            Meant(line: "buy 100 nvda at market", type: "MKT", quantity: 100),
            Meant(line: "buy 100 nvda @ market", type: "MKT", quantity: 100),
            Meant(line: "buy 100 nvda mtl", type: "MTL", quantity: 100),
            Meant(line: "buy 100 nvda midprice 185", type: "MIDPRICE", quantity: 100),
            Meant(line: "buy 100 nvda midprice", type: "MIDPRICE", quantity: 100),
            Meant(line: "sell 50 aapl stp 215", type: "STP", quantity: 50, stop: 215),
            Meant(line: "sell aapl 50 stop 215", type: "STP", quantity: 50, stop: 215),
            Meant(line: "buy 100 nvda stp 186 lmt 186.5", type: "STP LMT", quantity: 100, limit: 186.5, stop: 186),
            Meant(line: "sell 100 nvda trail 2%", type: "TRAIL", quantity: 100),
            Meant(line: "sell 100 nvda trail 2 %", type: "TRAIL", quantity: 100),
            Meant(line: "sell 100 nvda trail 1.50", type: "TRAIL", quantity: 100),
            Meant(line: "sell 100 nvda trail 2 offset 0.10", type: "TRAIL LIMIT", quantity: 100),
            Meant(line: "buy 100 nvda trail mit 1.5", type: "TRAIL MIT", quantity: 100),
            Meant(line: "buy 100 nvda mit 180", type: "MIT", quantity: 100, trigger: 180),
            Meant(line: "buy 100 nvda lit 180 @ 180.5", type: "LIT", quantity: 100, limit: 180.5, trigger: 180),
            Meant(line: "buy 100 nvda lit 180", type: "LIT", quantity: 100, limit: 180, trigger: 180),
            Meant(line: "buy 100 nvda moo", type: "MKT", quantity: 100, tif: .opg),
            Meant(line: "buy 100 nvda mkt opg", type: "MKT", quantity: 100, tif: .opg),
            Meant(line: "buy 100 nvda loo 183", type: "LMT", quantity: 100, limit: 183, tif: .opg),
            Meant(line: "buy 100 nvda 183 opg", type: "LMT", quantity: 100, limit: 183, tif: .opg),
            Meant(line: "buy 100 nvda moc", type: "MOC", quantity: 100),
            Meant(line: "sell 100 nvda loc 186", type: "LOC", quantity: 100, limit: 186),
            Meant(line: "buy 100 nvda rel 0.02 cap 185", type: "REL", quantity: 100),
            Meant(line: "buy 100 nvda rel 0.02", type: "REL", quantity: 100),
            Meant(line: "buy 100 nvda snap mid 0.01", type: "SNAP MID", quantity: 100),
            Meant(line: "buy 100 nvda snap mkt", type: "SNAP MKT", quantity: 100),
            // The data kit, FRIENDLY.md item 24, the messages of the parser
            Meant(line: "buy 100 nvda 184 gtc if spy < 600", type: "LMT", quantity: 100, limit: 184, tif: .gtc),
            Meant(line: "buy 100 nvda 184 if spy below 600", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "buy 100 nvda 184 if nvda > 190", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "buy 100 nvda 184 stop 179", type: "LMT", quantity: 100, limit: 184, bracket: 179),
            Meant(line: "buy nvda 100 @ 184 stop 180", type: "LMT", quantity: 100, limit: 184, bracket: 180),
            Meant(line: "buy nvda @ 184 stop 180 risk 500", type: "LMT", quantity: 125, limit: 184, bracket: 180),
            Meant(line: "buy nvda $5000", type: "LMT", quantity: 27, limit: 184.14),
            Meant(line: "buy nvda for $5000", type: "LMT", quantity: 27, limit: 184.14),
            Meant(line: "b 100 nvda", type: "LMT", quantity: 100, limit: 184.14),
            Meant(line: "buy 200 amd mkt", type: "MKT", quantity: 200),
            Meant(line: "buy 50 amd 140", type: "LMT", quantity: 50, limit: 140),
            Meant(line: "sell nvda 200", type: "LMT", quantity: 200, limit: 184.10),
            Meant(line: "sell 50 aapl 222.5", type: "LMT", quantity: 50, limit: 222.5),
            Meant(line: "buy 1.5k nvda", type: "LMT", quantity: 1_500, limit: 184.14),
            Meant(line: "buy 10 shares of nvda @ 184", type: "LMT", quantity: 10, limit: 184),
            Meant(line: "buy 100 nvda for 184", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "buy 100 nvda @ $184", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "BUY 100 NVDA @184 GTC EXT", type: "LMT", quantity: 100, limit: 184, tif: .gtc, hours: .extended),
            Meant(line: "buy 100 nvda 184 24/7", type: "LMT", quantity: 100, limit: 184, hours: .always),
            Meant(line: "buy 100 nvda 184 24/7 gtc", type: "LMT", quantity: 100, limit: 184, tif: .gtc, hours: .always),
            Meant(line: "buy 100 nvda 184 gtd fri", type: "LMT", quantity: 100, limit: 184, tif: .gtd),
            Meant(line: "buy 100 nvda 184 gtd jan 15", type: "LMT", quantity: 100, limit: 184, tif: .gtd),
            Meant(line: "buy 100 nvda 184 adaptive urgent", type: "LMT", quantity: 100, limit: 184),
            Meant(line: "buy 100 nvda 184 day rth", type: "LMT", quantity: 100, limit: 184)
        ]
        for meant in all {
            let command = try parse(meant.line, held: ["NVDA": 600, "AAPL": 50])
            let draft = try #require(command.draft, "\(meant.line)")
            #expect(command.isValid, "\(meant.line): \(command.diagnostics)")
            #expect(draft.orderType == meant.type && command.quantity == meant.quantity, "\(meant.line): \(command.summary)")
            #expect(draft.limitPrice == meant.limit && draft.stopPrice == meant.stop, "\(meant.line): \(command.summary)")
            #expect(draft.bracketStopPrice == meant.bracket && draft.triggerPrice == meant.trigger, "\(meant.line): \(command.summary)")
            #expect(draft.tif == meant.tif && draft.tradingHours == meant.hours, "\(meant.line): \(command.summary)")
            #expect(draft.conditions.isEmpty == !meant.line.contains(" if "), "\(meant.line)")
        }
    }

    // MARK: - Thousands of lines

    /// The same lines in every run.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// The numbers of a line as typed: `$5,000` is 5000, `1.5k` is 1500, `dec18` is 18.
    private static func numbers(in text: String) -> [Double] {
        text.lowercased().matches(of: #/(\d[\d,]*(?:\.\d+)?|\.\d+)(k\b)?/#).compactMap { match in
            Double(match.1.replacing(",", with: "")).map { match.2 == nil ? $0 : $0 * 1_000 }
        }
    }

    private static func numbers(of draft: OrderDraft, day: String?) -> [Double] {
        let trail = draft.trailing.map { [$0.value] } ?? []
        let prices = [
            draft.limitPrice, draft.stopPrice, draft.bracketStopPrice, draft.triggerPrice, draft.limitOffset, draft.offsetValue, draft.priceCap,
            draft.dollarAmount, draft.riskDollars
        ].compactMap(\.self)
        return prices + trail + draft.conditions.compactMap(\.threshold)
            + (draft.sizeMode == .shares ? [Double(draft.quantity)] : []) + numbers(in: day ?? "")
    }

    @Test("Of thousands of made-up lines no number and no word is lost: it is in the order, or in a message that stops it")
    func nothingTypedIsLost() throws {
        let kinds = [
            "@ 184", "184", "lmt 183.5", "mkt", "mtl", "midprice 185", "midprice", "stp 180", "stp 187", "stp 187 lmt 187.5", "stp 180 @ 179.5",
            "@ 184 stop 179", "mkt stop 179", "trail 2%", "trail 2.5", "trail 2.5 offset 0.15", "trail mit 1.5", "mit 181", "lit 181 @ 181.5",
            "lit 181", "moo", "loo 183", "moc", "loc 186", "rel 0.02", "rel 0.02 cap 185", "snap mid 0.01", "snap mkt", ""
        ]
        let ends = ["", "", "gtc", "gtd dec 18", "ioc", "day", "ext", "24/7", "24/7 gtc", "adaptive", "adaptive urgent", "if spy < 600", "if aapl >= 230"]
        let sizes = ["100", "1,000", "2k", "$5000", "7 shares", "", "risk 400"]
        let words = [
            "stp 176", "@ 188", "cap 189", "offset 0.25", "$750", "33", "33.5", "risk 640", "mit 177", "moc", "mkt", "trail 4%", "185c", "dec 18", "gtc",
            "ioc", "ext", "if spy < 555", "if nvda", "aapl", "banana", "at", "shares", "for", "<", "=", "%", "rel 0.07", "stop", "limit", "-12", "opg"
        ]
        var dice = Dice(state: 35)
        var sent = 0, refused = 0
        for _ in 0..<6_000 {
            let verb = ["buy", "sell", "close"].randomElement(using: &dice)!
            let body = [sizes.randomElement(using: &dice)!, "nvda"].shuffled(using: &dice)
                + [kinds.randomElement(using: &dice)!, ends.randomElement(using: &dice)!]
            var typed = ([verb] + body).joined(separator: " ").split(separator: " ").map(String.init)
            let place = Int.random(in: 1..<typed.count, using: &dice)
            switch Int.random(in: 0..<5, using: &dice) {
            case 0: break
            case 1: typed.remove(at: place)
            case 2: typed[place] = words.randomElement(using: &dice)!
            case 3: typed.swapAt(place, Int.random(in: 1..<typed.count, using: &dice))
            default: typed.insert(words.randomElement(using: &dice)!, at: place)
            }
            let line = typed.joined(separator: " ")
            let isQuoted = Bool.random(using: &dice)
            let command = try parse(line, held: ["NVDA": 5_000], quotes: isQuoted ? Self.quotes : [:])
            guard command.isOrderCommand, let draft = command.draft else { continue }
            let messages = command.diagnostics.map(\.text).joined(separator: "\n")
            let kept = Self.numbers(of: draft, day: command.goodTillDate)
            let told = Self.numbers(in: messages)
            // 24/7 is a word: the hours of the order, or a message.
            if typed.contains("24/7") { #expect(command.tradingHours == .always || !command.isValid, "\(line): \(command.summary) \(messages)") }
            for number in Self.numbers(in: line.replacing("24/7", with: "")) {
                #expect(kept.contains(number) || (!command.isValid && told.contains(number)), "\(line): \(number) is lost: \(command.summary) \(messages)")
            }
            if command.isValid {
                sent += 1
                // Nothing in the order that was not typed, except what is said to be assumed.
                let typedNumbers = Self.numbers(in: line)
                for (price, assumed) in [(draft.limitPrice, "limit"), (draft.stopPrice, "-"), (draft.bracketStopPrice, "-"), (draft.triggerPrice, "-")] {
                    guard let price, !typedNumbers.contains(price) else { continue }
                    #expect(command.defaults.contains { $0.contains(assumed) }, "\(line): \(price) was not typed: \(command.summary)")
                }
                #expect(draft.conditions.isEmpty == !line.contains(" if "), "\(line)")
                // `stp $180` is a price: these words need a number.
                let sizeInDollars = zip(typed, typed.dropFirst()).contains {
                    $1.contains("$") && !["stp", "stop", "@", "at", "lmt", "limit", "mit", "lit", "loo", "loc", "cap", "offset", "risk", "<", ">="].contains($0)
                }
                #expect((draft.sizeMode == .dollars) == sizeInDollars, "\(line)")
                #expect(!["banana", "=", "185c"].contains(where: typed.contains), "\(line)")
                if verb == "close" { #expect(draft.quantity <= 5_000 && !draft.hasBracket) }
            } else {
                refused += 1
            }
        }
        #expect(sent > 1_000 && refused > 1_000, "\(sent) sent, \(refused) refused")
    }
}
