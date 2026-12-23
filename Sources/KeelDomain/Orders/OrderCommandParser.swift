import Foundation

/// Warning, note, or blocking diagnostic emitted while parsing a typed `⌘K` order command (`ORDER-WINDOW-TYPES.md` §6).
public struct ParsedCommandDiagnostic: Sendable, Hashable, Codable {
    public let level: OrderDiagnosticLevel
    public let text: String

    public init(level: OrderDiagnosticLevel, text: String) {
        self.level = level
        self.text = text
    }
}

/// Output of `OrderCommandParser.parse(_:universe:quotes:account:)` (`ORDER-WINDOW-TYPES.md` §6, `DATA-KIT.md`).
public struct ParsedCommand: Sendable, Hashable, Codable {
    /// True when the input text begins with an order verb (`buy`, `b`, `long`, `sell`, `s`, `short`, `close`, `flatten`) and names a ticker token.
    public let isOrderCommand: Bool
    /// True when `isOrderCommand == true` and no `.block` diagnostic is present.
    public let isValid: Bool
    public let rawText: String
    public let side: OrderSide
    public let symbol: String
    public let contract: Contract?
    public let quantity: Int
    public let sizeMode: OrderSizeMode
    public let orderType: String
    public let menuEntryId: OrderMenuEntryId?
    public let tif: TimeInForce
    public let goodTillDate: String?
    public let goodTillDayOffset: Int?
    public let tradingHours: TradingHoursChoice
    public let limitPrice: Double?
    public let stopPrice: Double?
    public let triggerPrice: Double?
    public let trailing: TrailingDistance?
    public let limitOffset: Double?
    public let offsetValue: Double?
    public let offsetMode: OrderOffsetMode
    public let priceCap: Double?
    public let algoStrategy: String?
    public let adaptivePriority: AdaptivePriority?
    public let conditions: [OrderConditionSpec]
    public let isClosingPosition: Bool
    public let notional: Double
    public let percentOfNetLiquidation: Double
    /// Summary title shown on the `⌘K` palette card (e.g. `"Buy 100 NVDA market if touched 180.00"`).
    public let summary: String
    /// Palette card `Order` fact value (`"{Label} {main price}"`, e.g. `"Market if Touched 180.00"`, `"Trailing Stop 2 %"`).
    public let orderFactText: String
    /// Explicit assumptions filled in when omitted by the trader (e.g. `"No quantity given: 100 shares"`).
    public let defaults: [String]
    /// Ordered notes, warnings, and blocks (`nothing typed disappears silently`).
    public let diagnostics: [ParsedCommandDiagnostic]
    /// Populated `OrderDraft` with every parsed number placed in its own dedicated field (`STP` price in `stopPrice`, never `bracketStopPrice`).
    public let draft: OrderDraft?

    public static func notAnOrder(rawText: String) -> ParsedCommand {
        ParsedCommand(
            isOrderCommand: false,
            isValid: false,
            rawText: rawText,
            side: .buy,
            symbol: "",
            contract: nil,
            quantity: 0,
            sizeMode: .shares,
            orderType: "LMT",
            menuEntryId: nil,
            tif: .day,
            goodTillDate: nil,
            goodTillDayOffset: nil,
            tradingHours: .regular,
            limitPrice: nil,
            stopPrice: nil,
            triggerPrice: nil,
            trailing: nil,
            limitOffset: nil,
            offsetValue: nil,
            offsetMode: .amount,
            priceCap: nil,
            algoStrategy: nil,
            adaptivePriority: nil,
            conditions: [],
            isClosingPosition: false,
            notional: 0,
            percentOfNetLiquidation: 0,
            summary: "",
            orderFactText: "",
            defaults: [],
            diagnostics: [],
            draft: nil
        )
    }
}

/// Parser for `⌘K` search-field typed order commands supporting all 18 stock/ETF order types (`ORDER-WINDOW-TYPES.md` §6).
public enum OrderCommandParser: Sendable {
    public static let negativeQuantityBlock =
        "A quantity cannot be negative: buy or sell gives the direction."
    public static let typedOptionBlock =
        "Options are not typed here: pick the contract in the option chain."

    private static let missingArgumentMessages: [String: String] = [
        "mit": "mit needs a trigger price, for example buy 100 nvda mit 180.",
        "lit": "lit needs a trigger price, for example buy 100 nvda lit 180 @ 180.5.",
        "loc": "loc needs a limit price, for example sell 100 nvda loc 186.",
        "loo": "loo needs a limit price, for example buy 100 nvda loo 183.",
        "stp": "stp needs a stop price, for example sell 50 aapl stp 215.",
        "risk": "risk needs a dollar amount, for example buy nvda @ 184 stop 180 risk 500.",
        "trail": "trail needs an amount or a percentage, for example sell 100 nvda trail 2%.",
        "trail mit": "trail mit needs an amount or a percentage, for example buy 100 nvda trail mit 1.5.",
        "rel": "rel needs an offset, for example buy 100 nvda rel 0.02.",
        "offset": "offset needs an amount, for example sell 100 nvda trail 2 offset 0.10.",
        "lmt": "lmt needs a limit price, for example buy 100 nvda lmt 184.",
        "@": "@ needs a price, for example buy 100 nvda @ 184."
    ]

    private static let weekdays: [(name: String, day: TradeDate.Weekday)] = [
        ("sunday", .sunday), ("monday", .monday), ("tuesday", .tuesday), ("wednesday", .wednesday),
        ("thursday", .thursday), ("friday", .friday), ("saturday", .saturday)
    ]

    private static let monthNames = [
        "january", "february", "march", "april", "may", "june",
        "july", "august", "september", "october", "november", "december"
    ]

    private static let hoursWordLookup: [String: TradingHoursChoice] = [
        "rth": .regular,
        "regular": .regular,
        "ext": .extended,
        "extended": .extended,
        "eth": .extended,
        "24/7": .always
    ]
    /// The choices IBKR had until 2026-12-17: they stop the line instead of being taken for something else.
    private static let goneHoursWords: Set<String> = ["early", "overnight", "early+day", "overnight+day"]

    static func goneHoursMessage(_ words: String) -> String {
        "\u{201C}\(words)\u{201D} is no order choice at IBKR any more. Type 24/7 for day and night, weekends too, or ext for extended hours."
    }

    private static let conditionOperatorLookup: [String: OrderConditionOperator] = [
        "<": .below, "\u{2264}": .below, "below": .below, "under": .below,
        ">": .above, "\u{2265}": .above, "above": .above, "over": .above
    ]

    private static let shareWords: Set<String> = ["sh", "shs", "share", "shares"]
    /// Words without a meaning of their own. Every other word is used or refuses the line.
    private static let noiseWords: Set<String> = shareWords.union(["of", "for", "at"])
    /// Order types that need no number, so that `@` may stand before them: `@ market`.
    private static let typesWithoutPrice: Set<String> = ["mkt", "market", "mtl", "midprice", "moo", "moc", "loo", "loc", "lmt", "limit"]
    /// Where the text of a condition that Keel cannot read ends.
    private static let phraseStarts: Set<String> = typesWithoutPrice.union(hoursWordLookup.keys).union(goneHoursWords).union([
        "@", "at", "stp", "stop", "mit", "lit", "rel", "cap", "snap", "trail", "offset", "risk", "day", "gtc", "ioc", "opg", "fok", "gtd",
        "adaptive", "if"
    ])
    private static let optionRightTokens: Set<String> = ["c", "p", "call", "calls", "put", "puts"]

    /// Reads a command of an account without positions at `now` (`PLAN.md` T03).
    public static func parse(
        _ text: String,
        universe: [Contract],
        quotes: [String: Quote],
        account: AccountFigures,
        now: Date
    ) -> ParsedCommand {
        parse(
            text,
            universe: universe,
            quotes: quotes,
            account: account,
            positions: [],
            now: now,
            schedule: .usEquities
        )
    }

    /// Extended entry point accepting held `positions` (for `close <sym>` and short-sale warnings), `now`, and `SessionSchedule`.
    public static func parse(
        _ text: String,
        universe: [Contract],
        quotes: [String: Quote],
        account: AccountFigures,
        positions: [Position],
        now: Date,
        schedule: SessionSchedule = .usEquities
    ) -> ParsedCommand {
        let prepared = KeelFormat.normalizeMinus(text)
            .lowercased()
            .replacingOccurrences(of: "@", with: " @ ")
            .replacingOccurrences(of: "<=", with: " \u{2264} ")
            .replacingOccurrences(of: ">=", with: " \u{2265} ")
            .replacingOccurrences(of: "<", with: " < ")
            .replacingOccurrences(of: ">", with: " > ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let tokens = prepared.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 2, let verb = Verb(token: tokens[0]) else {
            return .notAnOrder(rawText: text)
        }

        // Index universe by normalized symbol (preferring stock/ETF/index contracts over single-leg options).
        var contractsBySymbol: [String: Contract] = [:]
        for contract in universe {
            if let existing = contractsBySymbol[contract.symbol] {
                if existing.kind == .option && contract.kind != .option {
                    contractsBySymbol[contract.symbol] = contract
                }
            } else {
                contractsBySymbol[contract.symbol] = contract
            }
        }

        var normalizedQuotes: [String: Quote] = [:]
        for (k, q) in quotes {
            let key = (try? Contract.normalizeUSSymbol(k)) ?? k.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            normalizedQuotes[key] = q
        }

        let currentCalendarDate = EasternWallTime(date: now).calendarDate

        var matchedContract: Contract?
        var rawQuantity: Double?
        var usdAmount: Double?
        var riskAmount: Double?
        var lmt: Double?
        var stp: Double?
        var trg: Double?
        var kind: String?
        var trail: TrailingDistance?
        var trailLimitOffset: Double?
        var offsetValue: Double?
        var offsetIsPercent = false
        var priceCap: Double?
        var gtdOffset: Int?
        var gtdDate: TradeDate?
        var algo: String?
        var priority: AdaptivePriority?
        var condition: OrderConditionSpec?

        var hasNegativeNumber = false

        /// Numbers that belong to no word: the size, then the limit.
        var bareNumbers: [String] = []
        /// Words that nothing in the order stands for.
        var skippedTokens: [String] = []
        var typedTifs: [TypedPart<TimeInForce>] = []
        var typedHours: [TypedPart<TradingHoursChoice>] = []
        var goneHours: String?
        var extraConditions: [String] = []
        var brokenConditions: [(words: String, unknownSymbol: String?)] = []
        var typedKinds: [TypedPart<String>] = []
        var typedSizes: [TypedPart<Double>] = []
        var typedLimits: [TypedPart<Double>] = []
        var typedStops: [TypedPart<Double>] = []
        var typedCaps: [TypedPart<Double>] = []
        var typedOffsets: [TypedPart<Double>] = []
        var typedPriorities: [TypedPart<AdaptivePriority?>] = []
        var sharesTyped: Double?
        var hasLimitWordOnly = false
        var missingArgs: [String] = []

        /// The words from `start` to `end` as they were typed.
        func words(_ start: Int, _ end: Int) -> String {
            tokens[start...end].joined(separator: " ")
                .replacingOccurrences(of: "\u{2264}", with: "<=")
                .replacingOccurrences(of: "\u{2265}", with: ">=")
        }

        func parseAmountOrPercent(at index: Int) -> (value: Double, isPercent: Bool, consumed: Int)? {
            guard index < tokens.count else { return nil }
            let tok = tokens[index]
            let hasInlinePct = tok.hasSuffix("%")
            let numericSlice = hasInlinePct ? String(tok.dropLast()) : tok
            guard isPlainDecimalDigits(numericSlice),
                  let rawVal = Double(numericSlice) else {
                return nil
            }
            let val = OrderPriceGrid.isBoundedFinite(rawVal) ? rawVal : (OrderPriceGrid.maxBoundedScalar * 10.0)
            let nextIsPct = (index + 1 < tokens.count && tokens[index + 1] == "%")
            return (val, hasInlinePct || nextIsPct, nextIsPct ? 2 : 1)
        }

        var i = 1
        while i < tokens.count {
            let w = tokens[i]
            let start = i
            let nextToken = (i + 1 < tokens.count) ? tokens[i + 1] : ""
            let nextNumber = parseUnsignedTokenNumber(nextToken)

            if w == "mtl" || w == "moo" || w == "moc" {
                kind = w.uppercased()
                typedKinds.append(TypedPart(w, w))
            } else if w == "mkt" || w == "market" {
                kind = "MKT"
                typedKinds.append(TypedPart("mkt", w))
            } else if w == "midprice" {
                kind = "MIDPRICE"
                // The number may be left out here and behind `snap`, so `$5000` is the size.
                if let nextNumber, !nextToken.contains("$") {
                    priceCap = nextNumber
                    i += 1
                    typedCaps.append(TypedPart(nextNumber, words(start, i)))
                }
                typedKinds.append(TypedPart(w, w))
            } else if w == "mit" || w == "lit" {
                kind = w.uppercased()
                if let nextNumber {
                    trg = nextNumber
                    i += 1
                } else {
                    missingArgs.append(w)
                }
                typedKinds.append(TypedPart(words(start, i), words(start, i)))
            } else if w == "loo" || w == "loc" {
                typedKinds.append(TypedPart(w, w))
                if let nextNumber {
                    kind = w.uppercased()
                    lmt = nextNumber
                    i += 1
                    typedLimits.append(TypedPart(nextNumber, words(start, i)))
                } else {
                    missingArgs.append(w)
                }
            } else if w == "rel" {
                kind = "REL"
                if let ap = parseAmountOrPercent(at: i + 1) {
                    offsetValue = ap.value
                    offsetIsPercent = ap.isPercent
                    i += ap.consumed
                } else {
                    missingArgs.append("rel")
                }
                typedKinds.append(TypedPart(words(start, i), words(start, i)))
            } else if w == "cap", let nextNumber {
                priceCap = nextNumber
                i += 1
                typedCaps.append(TypedPart(nextNumber, words(start, i)))
            } else if w == "snap", (nextToken == "mid" || nextToken == "mkt") {
                i += 1
                kind = (nextToken == "mid") ? "SNAP MID" : "SNAP MKT"
                if i + 1 < tokens.count, !tokens[i + 1].contains("$"), let offNum = parseUnsignedTokenNumber(tokens[i + 1]) {
                    offsetValue = offNum
                    offsetIsPercent = false
                    i += 1
                }
                typedKinds.append(TypedPart(words(start, i), words(start, i)))
            } else if w == "trail" {
                let isTouched = nextToken == "mit"
                if isTouched { i += 1 }
                if let ap = parseAmountOrPercent(at: i + 1) {
                    kind = isTouched ? "TRAIL MIT" : "TRAIL"
                    trail = ap.isPercent ? .percent(ap.value) : .amount(ap.value)
                    i += ap.consumed
                } else {
                    missingArgs.append(isTouched ? "trail mit" : "trail")
                }
                typedKinds.append(TypedPart(words(start, i), words(start, i)))
            } else if w == "offset" {
                if let nextNumber {
                    trailLimitOffset = nextNumber
                    i += 1
                    typedOffsets.append(TypedPart(nextNumber, words(start, i)))
                } else {
                    missingArgs.append("offset")
                }
            } else if ["@", "at", "lmt", "limit"].contains(w) {
                if let nextNumber {
                    lmt = nextNumber
                    i += 1
                    typedLimits.append(TypedPart(nextNumber, words(start, i)))
                } else if w == "lmt" || w == "limit" {
                    hasLimitWordOnly = true
                } else if nextToken.isEmpty || (w == "@" && !typesWithoutPrice.contains(nextToken)) {
                    missingArgs.append("@")
                }
            } else if w == "for", let nextNumber, !nextToken.contains("$") {
                // `100 nvda for 184` is a price; `nvda for 5000` can be shares, dollars or a price.
                i += 1
                if bareNumbers.isEmpty && typedSizes.isEmpty {
                    skippedTokens.append(words(start, i))
                } else {
                    lmt = nextNumber
                    typedLimits.append(TypedPart(nextNumber, words(start, i)))
                }
            } else if w == "stp" || w == "stop" {
                if let nextNumber {
                    stp = nextNumber
                    i += 1
                    typedStops.append(TypedPart(nextNumber, words(start, i)))
                } else {
                    missingArgs.append("stp")
                }
            } else if w == "risk" {
                if let nextNumber {
                    riskAmount = nextNumber
                    i += 1
                    typedSizes.append(TypedPart(nextNumber, words(start, i)))
                } else {
                    missingArgs.append("risk")
                }
            } else if let tifTok = parseDirectTif(w) {
                typedTifs.append(TypedPart(tifTok, w))
            } else if w == "gtd" {
                let parsedGtd = parseGtdDate(Array(tokens[(i + 1)...]), today: currentCalendarDate)
                gtdDate = parsedGtd.date
                gtdOffset = parsedGtd.dayOffset
                i += parsedGtd.wordsConsumed
                typedTifs.append(TypedPart(.gtd, words(start, i)))
            } else if w == "adaptive" {
                algo = "Adaptive"
                if let prio = parsePriority(nextToken) {
                    priority = prio
                    i += 1
                }
                typedPriorities.append(TypedPart(priority, words(start, i)))
            } else if w == "if" {
                if i + 3 < tokens.count,
                   let condSym = try? Contract.normalizeUSSymbol(tokens[i + 1]),
                   let op = conditionOperatorLookup[tokens[i + 2]],
                   let threshold = parseUnsignedTokenNumber(tokens[i + 3]) {
                    i += 3
                    if contractsBySymbol[condSym] == nil {
                        brokenConditions.append((words(start, i), condSym))
                    } else if condition != nil {
                        extraConditions.append(words(start, i))
                    } else {
                        condition = OrderConditionSpec(
                            kind: .price,
                            operator: op,
                            symbol: condSym,
                            conId: contractsBySymbol[condSym]?.conId,
                            exchange: contractsBySymbol[condSym]?.exchange ?? "SMART",
                            threshold: threshold
                        )
                    }
                } else {
                    // What follows belongs to the condition: none of its numbers is a size or a price of the order.
                    while i + 1 < tokens.count, !phraseStarts.contains(tokens[i + 1]) { i += 1 }
                    brokenConditions.append((words(start, i), nil))
                }
            } else if goneHoursWords.contains(w) {
                if i + 2 < tokens.count, tokens[i + 1] == "+", tokens[i + 2] == "day" { i += 2 }
                goneHours = goneHours ?? words(start, i)
            } else if let hw = hoursWordLookup[w] {
                typedHours.append(TypedPart(hw, w))
            } else if w.hasPrefix("-"), w.count > 1, parseUnsignedTokenNumber(String(w.dropFirst())) != nil {
                hasNegativeNumber = true
                bareNumbers.append(String(w.dropFirst()))
            } else if w.contains("$"), let dollarVal = parseUnsignedTokenNumber(w) {
                usdAmount = dollarVal
                typedSizes.append(TypedPart(dollarVal, w))
            } else if let number = parseUnsignedTokenNumber(w) {
                if shareWords.contains(nextToken) {
                    sharesTyped = number
                    i += 1
                    typedSizes.append(TypedPart(number, words(start, i)))
                } else {
                    bareNumbers.append(w)
                }
            } else if matchedContract == nil,
                      i + 1 < tokens.count,
                      let twoPartSym = try? Contract.normalizeUSSymbol("\(w) \(nextToken)"),
                      let twoPartContract = contractsBySymbol[twoPartSym],
                      twoPartContract.isTradable {
                matchedContract = twoPartContract
                i += 1
            } else if matchedContract == nil,
                      let normSym = try? Contract.normalizeUSSymbol(w),
                      let found = contractsBySymbol[normSym],
                      found.isTradable {
                matchedContract = found
            } else if !noiseWords.contains(w) {
                skippedTokens.append(w)
            }

            i += 1
        }

        // First ticker-shaped unknown/index token (`1...6` letters/dots, matching `t_data.js` line 784).
        let fallbackSymbolToken = skippedTokens.first(where: { isTickerShapedToken($0) })
        let fallbackNormalizedSymbol = fallbackSymbolToken.map {
            (try? Contract.normalizeUSSymbol($0)) ?? $0.uppercased()
        }

        if matchedContract == nil && fallbackNormalizedSymbol == nil {
            return .notAnOrder(rawText: text)
        }

        // Bare numbers: 1st = quantity, 2nd = limit price (a lone number ending in `.digits` without `k` is a price).
        var spareNumbers = bareNumbers[...]
        let isLonePrice = bareNumbers.count == 1 && isBareDecimalPriceToken(bareNumbers[0])
            && lmt == nil && usdAmount == nil && !hasNegativeNumber
        if sharesTyped != nil {
            rawQuantity = sharesTyped
        } else if !isLonePrice, let size = spareNumbers.popFirst(), let value = parseUnsignedTokenNumber(size) {
            rawQuantity = value
            typedSizes.append(TypedPart(value, size))
        }
        if lmt == nil, let price = spareNumbers.popFirst(), let value = parseUnsignedTokenNumber(price) {
            lmt = value
            typedLimits.append(TypedPart(value, price))
        }
        let extraNumbers = Array(spareNumbers)
        if hasLimitWordOnly, lmt == nil { missingArgs.append("lmt") }

        if kind == "TRAIL" && trailLimitOffset != nil {
            kind = "TRAIL LIMIT"
        }

        let newMenuKinds: Set<String> = [
            "MTL", "MIDPRICE", "MIT", "LIT", "MOO", "LOO",
            "REL", "SNAP MID", "SNAP MKT", "TRAIL MIT", "TRAIL LIMIT"
        ]
        let isNewMenuKind = kind.map { newMenuKinds.contains($0) } ?? false
        let isExplicitOpgKind = (kind == "MOO" || kind == "LOO")

        let resolvedTif: TimeInForce = isExplicitOpgKind ? .opg : (typedTifs.last?.value ?? .day)
        let resolvedHours: TradingHoursChoice = typedHours.last?.value ?? .regular
        let isFractionalQty = (rawQuantity != nil) && (rawQuantity?.truncatingRemainder(dividingBy: 1.0) != 0)
        if resolvedTif != .gtd {
            gtdDate = nil
            gtdOffset = nil
        }
        let gtdLabel = gtdDate?.label(relativeToYear: currentCalendarDate.year)

        var resolvedSide: OrderSide = (verb == .sell) ? .sell : .buy
        let isClose = (verb == .close)
        let resolvedSizeMode: OrderSizeMode = (usdAmount != nil) ? .dollars : ((riskAmount != nil) ? .riskDollars : .shares)
        let resolvedPriority: AdaptivePriority? = (algo != nil) ? (priority ?? .normal) : nil
        let resolvedConditions: [OrderConditionSpec] = condition.map { [$0] } ?? []

        var diagnostics: [ParsedCommandDiagnostic] = []
        var defaults: [String] = []

        func addDiagnostic(_ level: OrderDiagnosticLevel, _ message: String) {
            diagnostics.append(ParsedCommandDiagnostic(level: level, text: message))
        }

        // Unmatched symbol (either untradable index in `universe` or unknown ticker).
        guard let contract = matchedContract else {
            let badSym = fallbackNormalizedSymbol ?? ""
            let badContract = contractsBySymbol[badSym]
            let qtyInt = OrderPriceGrid.safeWholeUnits(rawQuantity ?? 0)
            let blockMsg = (badContract?.kind == .index)
                ? OrderValidator.indexNotTradableReason
                : "Unknown symbol \(badSym)."
            let qtyPart = qtyInt > 0 ? " \(KeelFormat.integer(qtyInt))" : ""
            let lmtPart = lmt.map { " limit \(KeelFormat.decimal($0))" } ?? ""
            let summary = "\(resolvedSide.label)\(qtyPart) \(badSym)\(lmtPart)"
            addDiagnostic(.block, blockMsg)
            return ParsedCommand(
                isOrderCommand: true,
                isValid: false,
                rawText: text,
                side: resolvedSide,
                symbol: badSym,
                contract: badContract,
                quantity: qtyInt,
                sizeMode: resolvedSizeMode,
                orderType: "LMT",
                menuEntryId: .limit,
                tif: resolvedTif,
                goodTillDate: gtdLabel,
                goodTillDayOffset: gtdOffset,
                tradingHours: resolvedHours,
                limitPrice: lmt,
                stopPrice: nil,
                triggerPrice: nil,
                trailing: nil,
                limitOffset: nil,
                offsetValue: nil,
                offsetMode: .amount,
                priceCap: nil,
                algoStrategy: algo,
                adaptivePriority: resolvedPriority,
                conditions: resolvedConditions,
                isClosingPosition: isClose,
                notional: 0,
                percentOfNetLiquidation: 0,
                summary: summary,
                orderFactText: "Limit",
                defaults: [],
                diagnostics: diagnostics,
                draft: nil
            )
        }

        // Remove the fallback token check properly: `contract` is a tradable stock/ETF in `universe`.
        let sym = contract.symbol
        let quote = normalizedQuotes[sym] ?? quotes.value(forUnderlying: sym)
        let heldSharePos = positions.first { $0.contract.symbol == sym && $0.contract.kind != .option }
        let heldShares = heldSharePos?.quantity ?? 0
        let holdsOptionOnSym = positions.contains { $0.contract.symbol == sym && $0.contract.kind == .option }

        if isClose {
            guard heldShares != 0 else {
                let optHint = holdsOptionOnSym ? ": close the option from the chain" : ""
                addDiagnostic(.block, "You hold no \(sym) shares to close\(optHint).")
                return ParsedCommand(
                    isOrderCommand: true,
                    isValid: false,
                    rawText: text,
                    side: resolvedSide,
                    symbol: sym,
                    contract: contract,
                    quantity: 0,
                    sizeMode: resolvedSizeMode,
                    orderType: "LMT",
                    menuEntryId: .limit,
                    tif: resolvedTif,
                    goodTillDate: gtdLabel,
                    goodTillDayOffset: gtdOffset,
                    tradingHours: resolvedHours,
                    limitPrice: lmt,
                    stopPrice: nil,
                    triggerPrice: nil,
                    trailing: nil,
                    limitOffset: nil,
                    offsetValue: nil,
                    offsetMode: .amount,
                    priceCap: nil,
                    algoStrategy: algo,
                    adaptivePriority: resolvedPriority,
                    conditions: resolvedConditions,
                    isClosingPosition: true,
                    notional: 0,
                    percentOfNetLiquidation: 0,
                    summary: "Close \(sym)",
                    orderFactText: "Limit",
                    defaults: [],
                    diagnostics: diagnostics,
                    draft: nil
                )
            }
            resolvedSide = heldShares > 0 ? .sell : .buy
            if rawQuantity == nil && usdAmount == nil {
                rawQuantity = Double(abs(heldShares.wholeShares))
                if let reason = OrderDescriber.lessThanOneShareText(held: heldShares, contract: contract) { addDiagnostic(.block, reason) }
            }
        }

        if hasNegativeNumber {
            addDiagnostic(.block, negativeQuantityBlock)
        }

        if skippedTokens.contains(where: isOptionWord)
            || (!typedTifs.contains { $0.value == .gtd } && skippedTokens.contains(where: isDayOfAMonth))
            || (skippedTokens.contains { month(named: $0) != nil } && bareNumbers.count > 2) {
            addDiagnostic(.block, typedOptionBlock)
        }

        let buy = (resolvedSide == .buy)
        let lastPrice = quote?.last ?? 0.0
        let nearPrice = buy ? (quote?.ask ?? lastPrice) : (quote?.bid ?? lastPrice)

        var resolvedOrderType = "LMT"
        var resolvedLimitPrice: Double?
        var resolvedStopPrice: Double?
        var resolvedTriggerPrice: Double?
        var resolvedBracketStop: Double?
        var resolvedOffset: Double?
        let resolvedOffsetMode: OrderOffsetMode = offsetIsPercent ? .percent : .amount
        var resolvedCap: Double?
        var resolvedReferencePrice: Double?
        /// What a message of its own has named already.
        var explained: Set<TypedSlot> = []

        if isNewMenuKind, let activeKind = kind {
            resolvedOrderType = (activeKind == "MOO") ? "MKT" : ((activeKind == "LOO") ? "LMT" : activeKind)
            if activeKind == "MIT" || activeKind == "LIT" {
                resolvedTriggerPrice = trg
                if activeKind == "LIT" {
                    resolvedLimitPrice = lmt ?? trg
                }
            } else if activeKind == "LOO" {
                resolvedLimitPrice = lmt
            } else if activeKind == "MIDPRICE" {
                resolvedCap = priceCap
            } else if activeKind == "REL" {
                resolvedCap = priceCap
                resolvedOffset = offsetValue
            } else if activeKind == "SNAP MID" || activeKind == "SNAP MKT" {
                resolvedOffset = offsetValue ?? 0.0
            }

            let tempDraft = OrderDraft(
                contract: contract,
                side: resolvedSide,
                orderType: resolvedOrderType,
                limitPrice: resolvedLimitPrice,
                triggerPrice: resolvedTriggerPrice,
                trailing: trail,
                limitOffset: trailLimitOffset,
                offsetValue: resolvedOffset,
                offsetMode: resolvedOffsetMode,
                priceCap: resolvedCap,
                tif: resolvedTif,
                tradingHours: resolvedHours
            )
            let levels = TicketCalculator.levels(for: tempDraft, quote: quote, rule: nil)
            resolvedReferencePrice = levels.referencePrice

            if activeKind.hasPrefix("TRAIL"), let start = levels.start {
                let word = (activeKind == "TRAIL MIT") ? "trigger" : "trailing stop"
                defaults.append("The \(word) starts at \(KeelFormat.decimal(start)) and follows the price")
            }
            if activeKind == "LIT", lmt == nil, let trg {
                defaults.append("No limit given: the limit is the trigger \(KeelFormat.decimal(trg))")
            }
            if missingArgs.isEmpty {
                for fp in levels.fieldProblems where fp.field != "sym" {
                    if activeKind == "TRAIL LIMIT" && fp.field == "limitOffset" && trailLimitOffset == nil {
                        continue
                    }
                    addDiagnostic(.block, fp.text)
                }
            }
        } else if let activeKind = kind, (activeKind == "MKT" || activeKind == "MOC") {
            resolvedOrderType = activeKind
            // Beside a market order a stop can only be the protective stop of a position that this order opens.
            if activeKind == "MKT", resolvedTif != .opg, let stopWords = typedStops.last?.words, let stp {
                let opens = !isClose && (buy ? heldShares >= 0 : heldShares <= 0)
                if nearPrice <= 0 {
                    addDiagnostic(.block, noPriceForStop(sym, typedStops.last?.words ?? "stp"))
                    explained.insert(.stop)
                } else if opens, buy ? stp < min(nearPrice, lastPrice) : stp > max(nearPrice, lastPrice) {
                    resolvedBracketStop = stp
                } else {
                    addDiagnostic(.block, "\u{201C}\(stopWords)\u{201D} cannot protect this market order. For a stop order leave out \u{201C}\(typedKinds.last?.words ?? "mkt")\u{201D}.")
                    explained.insert(.stop)
                }
            }
        } else if kind == "TRAIL" {
            resolvedOrderType = "TRAIL"
            let trailAmt: Double = {
                guard let trail else { return 0 }
                switch trail.mode {
                case .amount: return trail.value
                case .percent: return (lastPrice * trail.value) / 100.0
                }
            }()
            if let trail, trail.mode == .amount, lastPrice > 0, trail.value >= lastPrice {
                addDiagnostic(.block, "The trail must be smaller than the last price (\(KeelFormat.decimal(lastPrice))).")
            } else if let trail, trail.value > 0, lastPrice <= 0, !(trail.mode == .percent && trail.value >= 100.0) {
                // Complete as it is: IBKR starts it at the price of the moment, which Keel does not know.
            } else if let trail, trailAmt > 0, !(trail.mode == .percent && trail.value >= 100.0) {
                let start = OrderPriceGrid.snap(buy ? (lastPrice + trailAmt) : (lastPrice - trailAmt), contract: contract)
                resolvedStopPrice = start
                let trLabel = OrderDescriber.formatTrailingDistance(trail)
                defaults.append(
                    "The trailing stop starts at \(KeelFormat.decimal(start)), \(trLabel) \(buy ? "above" : "under") the last price \(KeelFormat.decimal(lastPrice))"
                )
            } else if missingArgs.isEmpty {
                addDiagnostic(.block, "Enter a trailing amount or percentage.")
            }
        } else if kind == "LOC" {
            resolvedOrderType = "LOC"
            resolvedLimitPrice = lmt
        } else if stp != nil, lmt != nil, lastPrice <= 0 {
            // The same words are a stop limit on one side of the market and a limit with a protective stop on the other.
            resolvedLimitPrice = lmt
            addDiagnostic(.block, noPriceForStop(sym, typedStops.last?.words ?? "stp"))
            explained.insert(.stop)
        } else if let stpVal = stp, let lmtVal = lmt,
                  (buy ? (stpVal > lastPrice && lmtVal >= stpVal) : (stpVal < lastPrice && lmtVal <= stpVal)) {
            resolvedOrderType = "STP LMT"
            resolvedLimitPrice = lmtVal
            resolvedStopPrice = stpVal
        } else if let stpVal = stp, lmt == nil, riskAmount == nil {
            resolvedOrderType = "STP"
            resolvedStopPrice = stpVal
        } else {
            resolvedOrderType = "LMT"
            if let lmt {
                resolvedLimitPrice = lmt
            } else if nearPrice > 0 {
                resolvedLimitPrice = nearPrice
                defaults.append("No price given: limit at the \(buy ? "ask" : "bid") \(KeelFormat.decimal(nearPrice))")
            } else {
                addDiagnostic(.block, "No price for \(sym) yet: type one, for example @ 184.")
            }
            if isClose, let words = typedStops.last?.words {
                addDiagnostic(.block, "\u{201C}\(words)\u{201D} does not fit: a closing order takes no stop and target.")
                explained.insert(.stop)
            } else if let stp, stp == lastPrice {
                addDiagnostic(.block, stopSideMessage(isBuy: buy, lastPrice: lastPrice))
                explained.insert(.stop)
            } else {
                resolvedBracketStop = stp
            }
        }

        if !isNewMenuKind && missingArgs.isEmpty {
            if (resolvedOrderType == "LMT" || resolvedOrderType == "LOC" || resolvedOrderType == "STP LMT"),
               let limCheck = resolvedLimitPrice,
               (limCheck <= 0 || !OrderPriceGrid.isBoundedFinite(limCheck)) {
                addDiagnostic(.block, "Enter a limit price.")
            }
            for typed in [resolvedLimitPrice, resolvedStopPrice, resolvedBracketStop] {
                if let typed, let reason = OrderPriceGrid.offStepReason(typed, contract: contract) { addDiagnostic(.block, reason) }
            }
            if (resolvedOrderType == "STP" || resolvedOrderType == "STP LMT"),
               let stpCheck = resolvedStopPrice,
               (stpCheck <= 0 || !OrderPriceGrid.isBoundedFinite(stpCheck)) {
                addDiagnostic(.block, "Enter a stop price.")
            }
            if let bStp = resolvedBracketStop, (bStp <= 0 || !OrderPriceGrid.isBoundedFinite(bStp)) {
                addDiagnostic(.block, "Enter a stop price.")
            }
        }

        if algo != nil && priority == nil {
            defaults.append("IB Adaptive priority: Normal")
        }

        let referencePrice: Double
        if let nref = resolvedReferencePrice, nref > 0 {
            referencePrice = nref
        } else if resolvedOrderType == "MKT" || resolvedOrderType == "MOC" {
            referencePrice = nearPrice
        } else if resolvedOrderType == "STP" {
            referencePrice = resolvedStopPrice ?? nearPrice
        } else if resolvedOrderType == "TRAIL" {
            referencePrice = resolvedStopPrice ?? lastPrice
        } else {
            referencePrice = resolvedLimitPrice ?? nearPrice
        }

        // Size calculation across shares, $ notional, and Risk $.
        var computedQty = rawQuantity
        if let usd = usdAmount {
            computedQty = referencePrice > 0 ? floor((usd / referencePrice) + 1e-9) : 0
            if referencePrice <= 0, !diagnostics.contains(where: { $0.level == .block }) {
                addDiagnostic(.block, "No price for \(sym) yet: \(KeelFormat.usd(usd)) cannot be turned into shares.")
            }
        } else if let risk = riskAmount {
            // Only the protective stop limits the loss; the stop price of a stop order is its entry.
            let stopForRisk = resolvedBracketStop
            let stopGap = stopForRisk.map { OrderPriceGrid.cleanDecimal(abs(referencePrice - $0), decimals: 6) } ?? 0.0
            if let stopForRisk, stopForRisk > 0, stopGap >= 0.005 {
                computedQty = floor((risk / stopGap) + 1e-9)
            } else {
                addDiagnostic(.block, TicketCalculator.riskSizingNeedsStopMessage)
                computedQty = 0
            }
        } else if computedQty == nil {
            computedQty = 100
            defaults.append("No quantity given: 100 shares")
        }

        if let cq = computedQty, cq > Double(OrderPriceGrid.maxWholeOrderUnits) {
            addDiagnostic(.block, "Quantity exceeds the maximum order size.")
        }

        let finalQty = OrderPriceGrid.safeWholeUnits(computedQty ?? 0)
        let notional = TicketCalculator.round2(Double(finalQty) * referencePrice)
        let pctNetLiq = account.netLiquidation > 0
            ? TicketCalculator.round2((notional / account.netLiquidation) * 100.0)
            : 0.0

        if isFractionalQty, usdAmount == nil, riskAmount == nil, let rq = rawQuantity {
            let rawText = OrderDescriber.cleanCompactNumber(rq)
            if finalQty > 0 {
                addDiagnostic(.block, "Whole shares only: \(KeelFormat.integer(finalQty)), not \(rawText).")
            } else {
                addDiagnostic(.block, "Whole shares only: \(rawText) is less than one share.")
            }
        }
        if finalQty == 0, !diagnostics.contains(where: { $0.level == .block }) {
            addDiagnostic(.block, TicketCalculator.zeroQuantityMessage)
        }
        if typedSizes.count > 1 {
            addDiagnostic(.block, "Two sizes typed (\(list(typedSizes))): type only one. A price is typed like @ 184.")
        }

        let isOpeningAuctionPair = isExplicitOpgKind || (resolvedTif == .opg && (resolvedOrderType == "MKT" || resolvedOrderType == "LMT"))

        // Price, short-sale, session, and large-order checks.
        if !buy && !isClose && Decimal(finalQty) > max(0, heldShares) {
            let shortMsg = heldShares > 0
                ? "Sells \(KeelFormat.integer(finalQty)) but you hold \(KeelFormat.quantity(heldShares)): \(KeelFormat.quantity(Decimal(finalQty) - heldShares)) shares would open a short position."
                : "You hold no \(sym): this opens a short position."
            addDiagnostic(.warning, shortMsg)
        }

        if resolvedOrderType == "STP" || resolvedOrderType == "STP LMT" {
            if let stpCheck = resolvedStopPrice, lastPrice > 0, (buy ? stpCheck <= lastPrice : stpCheck >= lastPrice) {
                addDiagnostic(.block, stopSideMessage(isBuy: buy, lastPrice: lastPrice))
            }
        } else if !isNewMenuKind, let bStp = resolvedBracketStop, let lim = resolvedLimitPrice {
            if buy ? (bStp >= lim) : (bStp <= lim) {
                addDiagnostic(.block, TicketCalculator.stopWrongSideMessage)
            }
        }

        if resolvedOrderType == "MKT" {
            if isOpeningAuctionPair {
                addDiagnostic(.info, "Market on Open: it fills at the opening price, whatever it is.")
            } else if schedule.session(at: now) == .regular {
                addDiagnostic(.info, TicketCalculator.marketOrderNotice)
            } else {
                addDiagnostic(.block, TicketCalculator.marketRegularSessionBlock)
            }
        }

        if resolvedOrderType == "LMT", let lim = resolvedLimitPrice,
           let text = TicketCalculator.throughTheMarketText(side: resolvedSide, limit: lim, quote: quote) {
            addDiagnostic(.warning, text)
        }

        let rawPctNetLiq = account.netLiquidation > 0
            ? ((Double(finalQty) * referencePrice) / account.netLiquidation) * 100.0
            : 0.0
        if rawPctNetLiq > 25.0 {
            addDiagnostic(.warning, "Large order: \(KeelFormat.decimal(rawPctNetLiq, decimals: 1))% of net liquidation.")
        }

        // OrderValidator combination rules (blocks `moc gtc`, `loc 186 ext`, `buy 100 nvda 184 stop 179 early`, etc.).
        let hasAttachedBracket = (resolvedOrderType == "LMT" || resolvedOrderType == "MKT")
            && resolvedTif != .opg
            && resolvedBracketStop != nil
        let checkDraft = OrderDraft(
            contract: contract,
            side: resolvedSide,
            orderType: resolvedOrderType,
            sizeMode: resolvedSizeMode,
            quantity: max(1, finalQty),
            dollarAmount: usdAmount,
            riskDollars: riskAmount,
            limitPrice: resolvedLimitPrice,
            stopPrice: (resolvedOrderType == "STP" || resolvedOrderType == "STP LMT") ? resolvedStopPrice : nil,
            triggerPrice: resolvedTriggerPrice,
            trailing: resolvedOrderType.hasPrefix("TRAIL") ? trail : nil,
            limitOffset: resolvedOrderType == "TRAIL LIMIT" ? trailLimitOffset : nil,
            offsetValue: (resolvedOrderType == "REL" || resolvedOrderType.hasPrefix("SNAP")) ? resolvedOffset : nil,
            offsetMode: resolvedOffsetMode,
            priceCap: resolvedCap,
            hasBracket: hasAttachedBracket,
            bracketStopPrice: hasAttachedBracket ? resolvedBracketStop : nil,
            tif: resolvedTif,
            tifBeforeOpeningAuction: resolvedTif == .opg ? .day : nil,
            goodTillDate: gtdDate?.yyyymmdd,
            tradingHours: resolvedHours,
            algoStrategy: algo,
            adaptivePriority: resolvedPriority,
            conditions: resolvedConditions,
            isClosingPosition: isClose,
            isTouched: true
        )

        let checkResult = OrderValidator.check(checkDraft)
        for p in checkResult.problems where p.field != "algo" {
            if !diagnostics.contains(where: { $0.level == .block && $0.text == p.text }) {
                addDiagnostic(.block, p.text)
            }
        }
        for w in checkResult.warnings {
            addDiagnostic(.warning, w.text)
        }

        for argKey in uniquePreservingOrder(missingArgs) {
            if let msg = missingArgumentMessages[argKey] {
                addDiagnostic(.block, msg)
            }
        }
        if algo != nil && (resolvedHours != .regular || (checkDraft.menuEntryId != .limit && checkDraft.menuEntryId != .market)) {
            addDiagnostic(.block, OrderValidator.adaptiveInertReason)
        }

        // GTD date validation (`F12`).
        if resolvedTif == .gtd {
            if let offset = gtdOffset, let gtdDate, let gtdLabel {
                if offset < 0 {
                    addDiagnostic(.block, "GTD needs a date in the future: \(gtdLabel) has passed.")
                } else {
                    if !schedule.isTradingDay(gtdDate) {
                        let holidayNote = schedule.holidayName(on: gtdDate).map { " (\($0))" } ?? ""
                        let prevDay = schedule.previousTradingDay(before: gtdDate)
                        addDiagnostic(
                            .warning,
                            "\(gtdLabel) is not a trading day\(holidayNote): the order\u{2019}s last trading day would be \(prevDay.label(relativeToYear: currentCalendarDate.year))."
                        )
                    }
                    if offset > 180 {
                        addDiagnostic(.warning, "\(gtdLabel) is \(offset) days away.")
                    }
                }
            } else if let words = typedTifs.last(where: { $0.value == .gtd })?.words, words != "gtd" {
                addDiagnostic(.block, "\u{201C}\(words)\u{201D} is not a date. One is typed like gtd fri or gtd dec 18.")
            } else {
                addDiagnostic(.block, "GTD needs a date in the future, for example gtd fri or gtd dec 18.")
            }
        }

        if isExplicitOpgKind, typedTifs.contains(where: { $0.value != .opg }) {
            let kindWords = (kind == "MOO") ? "market on open" : "limit on open"
            addDiagnostic(.block, "\(list(typedTifs.filter { $0.value != .opg })) does not fit: \(kindWords) is sent at the open (OPG).")
        }
        if condition != nil {
            addDiagnostic(.info, "Conditional: IBKR holds the order until its condition is met.")
        }

        // Two of a kind: Keel does not choose for the user.
        if hasTwo(typedKinds) { addDiagnostic(.block, "Two order types typed (\(list(typedKinds))): type only one.") }
        if hasTwo(typedLimits) { addDiagnostic(.block, "Two limit prices typed (\(list(typedLimits))): type only one.") }
        if hasTwo(typedStops) { addDiagnostic(.block, "Two stop prices typed (\(list(typedStops))): type only one.") }
        if hasTwo(typedCaps) { addDiagnostic(.block, "Two caps typed (\(list(typedCaps))): type only one.") }
        if hasTwo(typedOffsets) { addDiagnostic(.block, "Two offsets typed (\(list(typedOffsets))): type only one.") }
        if !isExplicitOpgKind, Set(typedTifs.map(\.words)).count > 1 {
            addDiagnostic(.block, "Two times in force typed (\(list(typedTifs))): type only one.")
        }
        if hasTwo(typedHours) { addDiagnostic(.block, "Two trading hours typed (\(list(typedHours))): type only one.") }
        if let goneHours { addDiagnostic(.block, goneHoursMessage(goneHours)) }
        if hasTwo(typedPriorities) { addDiagnostic(.block, "Two priorities typed (\(list(typedPriorities))): type only one.") }

        let menuEntryId = OrderMenuEntryId.derive(orderType: resolvedOrderType, tif: resolvedTif)

        // Build clean draft with proper field separation (`STP` stop -> `stopPrice`, never `bracketStopPrice`).
        let outputDraft = OrderDraft(
            contract: contract,
            side: resolvedSide,
            orderType: resolvedOrderType,
            sizeMode: resolvedSizeMode,
            quantity: finalQty,
            dollarAmount: usdAmount,
            riskDollars: riskAmount,
            limitPrice: (resolvedOrderType == "MIDPRICE" || resolvedOrderType == "REL") ? nil : resolvedLimitPrice,
            stopPrice: (resolvedOrderType == "STP" || resolvedOrderType == "STP LMT") ? resolvedStopPrice : nil,
            triggerPrice: (resolvedOrderType == "MIT" || resolvedOrderType == "LIT") ? resolvedTriggerPrice : nil,
            trailing: resolvedOrderType.hasPrefix("TRAIL") ? trail : nil,
            initialStop: nil,
            limitOffset: resolvedOrderType == "TRAIL LIMIT" ? trailLimitOffset : nil,
            offsetValue: (resolvedOrderType == "REL" || resolvedOrderType.hasPrefix("SNAP")) ? resolvedOffset : nil,
            offsetMode: resolvedOffsetMode,
            priceCap: (resolvedOrderType == "MIDPRICE" || resolvedOrderType == "REL") ? resolvedCap : nil,
            hasBracket: hasAttachedBracket,
            bracketStopPrice: hasAttachedBracket ? resolvedBracketStop : nil,
            tif: resolvedTif,
            tifBeforeOpeningAuction: resolvedTif == .opg ? .day : nil,
            goodTillDate: gtdLabel,
            tradingHours: resolvedHours,
            algoStrategy: algo,
            adaptivePriority: resolvedPriority,
            conditions: resolvedConditions,
            isClosingPosition: isClose,
            isTouched: true,
            proposedPrices: resolvedOrderType == "LMT" && lmt == nil ? [.limit] : []
        )
        // Whatever was typed stands in the draft, or it stops the line.
        let phrase = menuEntryId?.entry.phrase ?? "a limit order"
        if let typed = typedLimits.last, outputDraft.limitPrice != typed.value {
            addDiagnostic(.block, "\u{201C}\(typed.words)\u{201D} does not fit: \(phrase) takes no limit price.")
        }
        if let typed = typedStops.last, !explained.contains(.stop), outputDraft.stopPrice != typed.value, outputDraft.bracketStopPrice != typed.value {
            addDiagnostic(.block, "\u{201C}\(typed.words)\u{201D} does not fit: \(phrase) takes no stop price.")
        }
        if let typed = typedCaps.last, outputDraft.priceCap != typed.value {
            addDiagnostic(.block, "\u{201C}\(typed.words)\u{201D} does not fit: only midprice and rel take a cap, for example buy 100 nvda rel 0.02 cap 185.")
        }
        if let typed = typedOffsets.last, outputDraft.limitOffset != typed.value {
            addDiagnostic(.block, "\u{201C}\(typed.words)\u{201D} does not fit: only trail takes an offset, for example sell 100 nvda trail 2 offset 0.10.")
        }
        if let problem = TicketCalculator.closingProblem(of: outputDraft, units: finalQty, held: heldShares) {
            addDiagnostic(.block, problem)
        }
        if !extraNumbers.isEmpty {
            addDiagnostic(.block, "\u{201C}\(extraNumbers.joined(separator: " "))\u{201D} is too much: one quantity and one price only.")
        }
        if !extraConditions.isEmpty {
            addDiagnostic(.block, "One condition only: \u{201C}\(extraConditions.joined(separator: " "))\u{201D} is too much.")
        }
        for broken in brokenConditions {
            if let symbol = broken.unknownSymbol {
                addDiagnostic(.block, "\u{201C}\(broken.words)\u{201D}: unknown symbol \(symbol). A condition is typed like if spy < 600.")
            } else {
                addDiagnostic(.block, "\u{201C}\(broken.words)\u{201D} is not a condition. One is typed like if spy < 600.")
            }
        }
        if !skippedTokens.isEmpty {
            addDiagnostic(.block, "\u{201C}\(skippedTokens.joined(separator: " "))\u{201D} is not understood. An order is typed like buy nvda 100 @ 184 stop 180.")
        }

        let summary = buildSummary(
            side: resolvedSide,
            quantity: finalQty,
            symbol: sym,
            kind: kind,
            isNewMenuKind: isNewMenuKind,
            isOpeningAuctionPair: isOpeningAuctionPair,
            orderType: resolvedOrderType,
            limitPrice: resolvedLimitPrice,
            stopPrice: resolvedStopPrice,
            bracketStop: resolvedBracketStop,
            triggerPrice: resolvedTriggerPrice,
            trailing: trail,
            limitOffset: trailLimitOffset,
            offsetValue: resolvedOffset,
            offsetMode: resolvedOffsetMode,
            priceCap: resolvedCap,
            tif: resolvedTif,
            gtdLabel: gtdLabel,
            hours: resolvedHours,
            algo: algo,
            priority: resolvedPriority,
            condition: condition
        )
        let orderFactText = buildOrderFactText(
            menuEntryId: menuEntryId,
            side: resolvedSide,
            limitPrice: resolvedLimitPrice,
            stopPrice: resolvedStopPrice,
            triggerPrice: resolvedTriggerPrice,
            trailing: trail,
            offsetValue: resolvedOffset,
            offsetMode: resolvedOffsetMode,
            priceCap: resolvedCap
        )

        let isValid = !diagnostics.contains(where: { $0.level == .block })

        return ParsedCommand(
            isOrderCommand: true,
            isValid: isValid,
            rawText: text,
            side: resolvedSide,
            symbol: sym,
            contract: contract,
            quantity: finalQty,
            sizeMode: resolvedSizeMode,
            orderType: resolvedOrderType,
            menuEntryId: menuEntryId,
            tif: resolvedTif,
            goodTillDate: gtdLabel,
            goodTillDayOffset: gtdOffset,
            tradingHours: resolvedHours,
            limitPrice: resolvedLimitPrice,
            stopPrice: (resolvedOrderType == "STP" || resolvedOrderType == "STP LMT" || resolvedOrderType == "TRAIL") ? resolvedStopPrice : resolvedBracketStop,
            triggerPrice: resolvedTriggerPrice,
            trailing: resolvedOrderType.hasPrefix("TRAIL") ? trail : nil,
            limitOffset: trailLimitOffset,
            offsetValue: resolvedOffset,
            offsetMode: resolvedOffsetMode,
            priceCap: resolvedCap,
            algoStrategy: algo,
            adaptivePriority: resolvedPriority,
            conditions: resolvedConditions,
            isClosingPosition: isClose,
            notional: notional,
            percentOfNetLiquidation: pctNetLiq,
            summary: summary,
            orderFactText: orderFactText,
            defaults: defaults,
            diagnostics: diagnostics,
            draft: outputDraft
        )
    }

    // MARK: - Internal Token & Formatting Helpers

    private enum Verb {
        case buy
        case sell
        case close

        init?(token: String) {
            switch token {
            case "buy", "b", "long": self = .buy
            case "sell", "s", "short": self = .sell
            case "close", "flatten": self = .close
            default: return nil
            }
        }
    }

    private static func parseDirectTif(_ token: String) -> TimeInForce? {
        switch token {
        case "day": return .day
        case "gtc": return .gtc
        case "ioc": return .ioc
        case "opg": return .opg
        case "fok": return .fok
        default: return nil
        }
    }

    private static func parsePriority(_ token: String) -> AdaptivePriority? {
        switch token {
        case "patient": return .patient
        case "normal": return .normal
        case "urgent": return .urgent
        default: return nil
        }
    }

    /// What was typed for one field, with its words as they were typed.
    private struct TypedPart<Value: Hashable>: Hashable {
        let value: Value
        let words: String

        init(_ value: Value, _ words: String) {
            self.value = value
            self.words = words
        }
    }

    private enum TypedSlot: Hashable {
        case stop
    }

    private static func hasTwo<Value>(_ parts: [TypedPart<Value>]) -> Bool {
        Set(parts.map(\.value)).count > 1
    }

    private static func list<Value>(_ parts: [TypedPart<Value>]) -> String {
        uniquePreservingOrder(parts.map { "\u{201C}\($0.words)\u{201D}" }).joined(separator: ", ")
    }

    private static func noPriceForStop(_ symbol: String, _ words: String) -> String {
        "No price for \(symbol) yet: without it Keel cannot tell what \u{201C}\(words)\u{201D} is for."
    }

    private static func stopSideMessage(isBuy: Bool, lastPrice: Double) -> String {
        "A \(isBuy ? "buy" : "sell") stop must sit \(isBuy ? "above" : "below") the market (\(KeelFormat.decimal(lastPrice))), or IBKR rejects it."
    }

    // MARK: Options and dates

    /// `c`, `put`, or a strike with its right: `185c`, `$2.50p`; also `0dte`.
    private static func isOptionWord(_ token: String) -> Bool {
        optionRightTokens.contains(token)
            || token.wholeMatch(of: #/\$?[\d.,]+(?:c|p|calls?|puts?|dte)/#) != nil
    }

    /// `dec18` or `12/18`: outside `gtd` only an option has a day.
    private static func isDayOfAMonth(_ token: String) -> Bool {
        if token.wholeMatch(of: #/\d{1,2}/\d{1,2}(?:/\d{2,4})?/#) != nil { return true }
        guard let match = token.wholeMatch(of: #/([a-z]+)\d{1,4}/#) else { return false }
        return month(named: String(match.1)) != nil
    }

    /// 1 for `jan`, `janu` … `january`.
    private static func month(named word: String) -> Int? {
        guard word.count >= 3 else { return nil }
        return monthNames.firstIndex { $0.hasPrefix(word) }.map { $0 + 1 }
    }

    /// Reads the date behind `gtd`: `fri`, `dec 18`, `dec18`, `dec 18 2027`.
    private static func parseGtdDate(
        _ words: [String],
        today: TradeDate
    ) -> (date: TradeDate?, dayOffset: Int?, wordsConsumed: Int) {
        guard let first = words.first else { return (nil, nil, 0) }
        if first.count >= 3, let targetWeekday = weekdays.first(where: { $0.name.hasPrefix(first) })?.day {
            var offset = 1
            while today.addingCalendarDays(offset).weekday != targetWeekday {
                offset += 1
            }
            return (today.addingCalendarDays(offset), offset, 1)
        }

        let joined = first.wholeMatch(of: #/([a-z]+)(\d{1,2})/#)
        let monthWord = joined.map { String($0.1) } ?? first
        let dayWord = joined.map { String($0.2) } ?? words.dropFirst().first ?? ""
        guard let month = month(named: monthWord), dayWord.wholeMatch(of: #/\d{1,2}/#) != nil, let dayNum = Int(dayWord) else {
            return (nil, nil, 0)
        }
        let used = joined == nil ? 2 : 1
        if let yearWord = words.dropFirst(used).first, yearWord.wholeMatch(of: #/20\d\d/#) != nil, let year = Int(yearWord) {
            let date = TradeDate(validatingYear: year, month: month, day: dayNum)
            return (date, date.map { $0.calendarDays(from: today) }, used + 1)
        }
        if let candidateThisYear = TradeDate(validatingYear: today.year, month: month, day: dayNum) {
            let delta = candidateThisYear.calendarDays(from: today)
            if delta >= 0 || month == today.month {
                return (candidateThisYear, delta, used)
            }
        }
        if let candidateNextYear = TradeDate(validatingYear: today.year + 1, month: month, day: dayNum), month < today.month {
            return (candidateNextYear, candidateNextYear.calendarDays(from: today), used)
        }
        return (nil, nil, used)
    }

    private static func parseUnsignedTokenNumber(_ raw: String) -> Double? {
        guard !raw.isEmpty else { return nil }
        var s = raw
        if s.hasPrefix("$") { s.removeFirst() }
        if s.hasSuffix("$") { s.removeLast() }
        let hasKSuffix = s.hasSuffix("k")
        if hasKSuffix { s.removeLast() }
        // A comma separates thousands and nothing else: `184,50` is no number.
        guard !s.contains(",") || s.wholeMatch(of: #/\d{1,3}(?:,\d{3})+(?:\.\d*)?/#) != nil else { return nil }
        let cleaned = s.replacingOccurrences(of: ",", with: "")
        guard isPlainDecimalDigits(cleaned), let val = Double(cleaned) else {
            return nil
        }
        let scaled = val * (hasKSuffix ? 1_000.0 : 1.0)
        if !OrderPriceGrid.isBoundedFinite(scaled) {
            return OrderPriceGrid.maxBoundedScalar * 10.0
        }
        return scaled
    }

    private static func isPlainDecimalDigits(_ text: String) -> Bool {
        guard !text.isEmpty,
              text != ".",
              text.contains(where: \.isNumber),
              text.allSatisfy({ $0.isNumber || $0 == "." }),
              text.filter({ $0 == "." }).count <= 1 else {
            return false
        }
        return true
    }

    private static func isBareDecimalPriceToken(_ token: String) -> Bool {
        guard let dotIdx = token.firstIndex(of: ".") else { return false }
        let afterDot = token[token.index(after: dotIdx)...]
        return afterDot.allSatisfy(\.isNumber)
    }

    private static func isTickerShapedToken(_ token: String) -> Bool {
        guard (1...6).contains(token.count) else { return false }
        return token.allSatisfy { $0.isASCII && ($0.isLetter || $0 == ".") }
    }

    private static func uniquePreservingOrder<T: Hashable>(_ items: [T]) -> [T] {
        var seen = Set<T>()
        var result: [T] = []
        for item in items where seen.insert(item).inserted {
            result.append(item)
        }
        return result
    }

    private static func buildSummary(
        side: OrderSide,
        quantity: Int,
        symbol: String,
        kind: String?,
        isNewMenuKind: Bool,
        isOpeningAuctionPair: Bool,
        orderType: String,
        limitPrice: Double?,
        stopPrice: Double?,
        bracketStop: Double?,
        triggerPrice: Double?,
        trailing: TrailingDistance?,
        limitOffset: Double?,
        offsetValue: Double?,
        offsetMode: OrderOffsetMode,
        priceCap: Double?,
        tif: TimeInForce,
        gtdLabel: String?,
        hours: TradingHoursChoice,
        algo: String?,
        priority: AdaptivePriority?,
        condition: OrderConditionSpec?
    ) -> String {
        let trailText = trailing.map(OrderDescriber.formatTrailingDistance) ?? ""
        let offText = OrderDescriber.formatOffset(value: offsetValue, mode: offsetMode, allowPercent: true)
        let capSuffix = priceCap.map { " cap \(KeelFormat.decimal($0))" } ?? ""

        let body: String
        if isNewMenuKind, let kind {
            switch kind {
            case "MTL":
                body = "market to limit"
            case "MIDPRICE":
                body = "midprice\(capSuffix)"
            case "MIT":
                body = "market if touched \(KeelFormat.decimal(triggerPrice ?? 0))"
            case "LIT":
                body = "limit if touched \(KeelFormat.decimal(triggerPrice ?? 0)) limit \(KeelFormat.decimal(limitPrice ?? 0))"
            case "MOO":
                body = "market on open"
            case "LOO":
                body = "limit on open \(KeelFormat.decimal(limitPrice ?? 0))"
            case "REL":
                let sign = (side == .buy) ? "+" : KeelFormat.minusSign
                body = "relative \(sign) \(offText)\(capSuffix)"
            case "SNAP MID":
                let sign = (side == .buy) ? KeelFormat.minusSign : "+"
                body = "snap to midpoint \(sign) \(offText)"
            case "SNAP MKT":
                let sign = (side == .buy) ? KeelFormat.minusSign : "+"
                body = "snap to market \(sign) \(offText)"
            case "TRAIL MIT":
                body = "trailing market if touched \(trailText)"
            case "TRAIL LIMIT":
                body = "trailing stop \(trailText), limit offset \(KeelFormat.decimal(limitOffset ?? 0))"
            default:
                body = "limit \(KeelFormat.decimal(limitPrice ?? 0))"
            }
        } else if isOpeningAuctionPair {
            body = (orderType == "MKT")
                ? "market on open"
                : "limit on open \(KeelFormat.decimal(limitPrice ?? 0))"
        } else {
            switch orderType {
            case "MKT":
                body = "market"
            case "MOC":
                body = "market on close"
            case "LOC":
                body = "limit on close \(KeelFormat.decimal(limitPrice ?? 0))"
            case "TRAIL":
                body = "trailing stop \(trailText)"
            case "STP":
                body = "stop \(KeelFormat.decimal(stopPrice ?? 0))"
            case "STP LMT":
                body = "stop \(KeelFormat.decimal(stopPrice ?? 0)) limit \(KeelFormat.decimal(limitPrice ?? 0))"
            default:
                let bStop = bracketStop.map { " \u{00B7} stop \(KeelFormat.decimal($0))" } ?? ""
                body = "limit \(KeelFormat.decimal(limitPrice ?? 0))\(bStop)"
            }
        }

        let tifPart: String
        if tif == .day || isOpeningAuctionPair {
            tifPart = ""
        } else if let gtdLabel, tif == .gtd {
            tifPart = " \u{00B7} GTD \(gtdLabel)"
        } else {
            tifPart = " \u{00B7} \(tif.rawValue)"
        }

        let hoursPart = (hours == .regular) ? "" : " \u{00B7} \(hours.reviewWords)"
        let algoPart = algo != nil ? " \u{00B7} IB Adaptive (\((priority ?? .normal).rawValue))" : ""
        let condPart: String
        if let condition {
            let opWord = (condition.operator == .above) ? "above" : "below"
            condPart = " \u{00B7} only if \(condition.symbol ?? "") is \(opWord) \(KeelFormat.decimal(condition.threshold ?? 0)) (held at IB)"
        } else {
            condPart = ""
        }

        return "\(side.label) \(KeelFormat.integer(quantity)) \(symbol) \(body)\(tifPart)\(hoursPart)\(algoPart)\(condPart)"
    }

    private static func buildOrderFactText(
        menuEntryId: OrderMenuEntryId?,
        side: OrderSide,
        limitPrice: Double?,
        stopPrice: Double?,
        triggerPrice: Double?,
        trailing: TrailingDistance?,
        offsetValue: Double?,
        offsetMode: OrderOffsetMode,
        priceCap: Double?
    ) -> String {
        guard let menuEntryId else { return "Limit" }
        let entry = menuEntryId.entry
        let buy = (side == .buy)

        switch menuEntryId {
        case .trailingStop, .trailingStopLimit, .trailingMarketIfTouched:
            let tr = trailing.map(OrderDescriber.formatTrailingDistance) ?? ""
            return tr.isEmpty ? entry.label : "\(entry.label) \(tr)"
        case .stop:
            return stopPrice.map { "\(entry.label) \(KeelFormat.decimal($0))" } ?? entry.label
        case .stopLimit:
            let stp = stopPrice.map { " \(KeelFormat.decimal($0))" } ?? ""
            let lmt = limitPrice.map { ", limit \(KeelFormat.decimal($0))" } ?? ""
            return "\(entry.label)\(stp)\(lmt)"
        case .marketIfTouched:
            return triggerPrice.map { "\(entry.label) \(KeelFormat.decimal($0))" } ?? entry.label
        case .limitIfTouched:
            let trg = triggerPrice.map { " \(KeelFormat.decimal($0))" } ?? ""
            let lmt = limitPrice.map { ", limit \(KeelFormat.decimal($0))" } ?? ""
            return "\(entry.label)\(trg)\(lmt)"
        case .relative, .snapToMidpoint, .snapToMarket:
            var parts: [String] = [entry.label]
            if let off = offsetValue {
                let sign: String
                if menuEntryId == .relative {
                    sign = buy ? "+" : KeelFormat.minusSign
                } else {
                    sign = buy ? KeelFormat.minusSign : "+"
                }
                let formatted = (menuEntryId == .relative && offsetMode == .percent)
                    ? "\(sign)\(OrderDescriber.cleanCompactNumber(off)) %"
                    : "\(sign)\(KeelFormat.decimal(off))"
                parts = ["\(entry.label) \(formatted)"]
            }
            if let cap = priceCap {
                parts.append("cap \(KeelFormat.decimal(cap))")
            }
            return parts.joined(separator: " \u{00B7} ")
        case .midPrice:
            if let cap = priceCap {
                return "\(entry.label) cap \(KeelFormat.decimal(cap))"
            }
            return entry.label
        case .limit, .limitOnOpen, .limitOnClose:
            return limitPrice.map { "\(entry.label) \(KeelFormat.decimal($0))" } ?? entry.label
        case .market, .marketToLimit, .marketOnOpen, .marketOnClose:
            return entry.label
        }
    }
}
