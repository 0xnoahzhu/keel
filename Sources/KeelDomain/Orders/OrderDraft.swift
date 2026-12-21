import Foundation

/// Order sizing unit for US stock and ETF drafts (`Shares`, `$`, or `Risk $`; option tickets size in whole contracts only).
public enum OrderSizeMode: String, Sendable, Hashable, Codable, CaseIterable {
    case shares = "shares"
    case dollars = "usd"
    case riskDollars = "risk"

    public var label: String {
        switch self {
        case .shares: return "Shares"
        case .dollars: return "$"
        case .riskDollars: return "Risk $"
        }
    }
}

/// Dollar amount or percentage unit for trailing distances and Relative offsets.
public enum OrderOffsetMode: String, Sendable, Hashable, Codable, CaseIterable {
    case amount = "amt"
    case percent = "pct"

    public var symbol: String {
        switch self {
        case .amount: return "$"
        case .percent: return "%"
        }
    }
}

/// Trailing distance specification (`F4` in `ORDER-WINDOW-TYPES.md` §2.1).
public struct TrailingDistance: Sendable, Hashable, Codable {
    public let mode: OrderOffsetMode
    public let value: Double

    public init(mode: OrderOffsetMode, value: Double) {
        self.mode = mode
        self.value = value
    }

    public static func amount(_ dollars: Double) -> TrailingDistance {
        TrailingDistance(mode: .amount, value: dollars)
    }

    public static func percent(_ pct: Double) -> TrailingDistance {
        TrailingDistance(mode: .percent, value: pct)
    }
}

/// Priority setting for IB's `Adaptive` algorithm (`ORDER-TYPES.md` §5.2).
public enum AdaptivePriority: String, Sendable, Hashable, Codable, CaseIterable {
    case patient = "Patient"
    case normal = "Normal"
    case urgent = "Urgent"
}

/// One-time server-side stop adjustment (`ORDER-TYPES.md` §5.3, `ORDER-WINDOW-TYPES.md` §2.4).
public struct OneTimeStopAdjustment: Sendable, Hashable, Codable {
    public let triggerPrice: Double?
    public let adjustedStopPrice: Double?

    public init(triggerPrice: Double? = nil, adjustedStopPrice: Double? = nil) {
        self.triggerPrice = triggerPrice
        self.adjustedStopPrice = adjustedStopPrice
    }

    public var isConfigured: Bool {
        (triggerPrice ?? 0) > 0 || (adjustedStopPrice ?? 0) > 0
    }
}

/// Outcome of switching `OrderDraft` to another `OrderMenuEntryId`, carrying the updated draft and any one-time UI notice (`S2`, `OPG` TIF memory).
public struct OrderTypeSwitchResult: Sendable, Hashable, Codable {
    public let draft: OrderDraft
    public let notice: String?

    public init(draft: OrderDraft, notice: String? = nil) {
        self.draft = draft
        self.notice = notice
    }
}

/// Resolved numeric price and optional snapping/anchor note returned by `OrderPriceGrid.parsePriceInput`.
public struct ParsedPriceInput: Sendable, Hashable, Codable {
    public let value: Double
    public let note: String

    public init(value: Double, note: String = "") {
        self.value = value
        self.note = note
    }
}

/// Price-step snapping, stepper arithmetic, and forgiving user-input parsing (`ORDER-WINDOW-TYPES.md` §2.1).
public enum OrderPriceGrid: Sendable {
    public static let invalidPriceInputMessage =
        "Type a price, or bid, ask, mid, last, +0.5% or \u{2212}1."

    /// Resolves the active tick increment at `price` from `rule` when available, otherwise `contract.defaultPriceIncrement(forPrice:)`.
    public static func increment(
        forPrice price: Double,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double {
        if let rule {
            return rule.increment(forPrice: price)
        }
        return contract.defaultPriceIncrement(forPrice: price)
    }

    /// Snaps `price` to the nearest valid tick multiple for `(contract, rule)` using half-up rounding.
    public static func snap(
        _ price: Double,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double {
        snap(price, increment: increment(forPrice: price, contract: contract, rule: rule))
    }

    /// Snaps `price` to the nearest multiple of `increment`, eliminating floating-point dust.
    public static func snap(_ price: Double, increment rawTick: Double) -> Double {
        guard price.isFinite else { return price }
        let tick = rawTick > 0 ? rawTick : 0.01
        let ratio = price / tick
        let slack = max(1e-9, abs(ratio) * 1e-12)
        let ticks = floor(ratio + 0.5 + slack)
        return cleanDecimal(ticks * tick, decimals: decimalPlaces(of: tick))
    }

    /// Rounds `price` away from the market upward onto the tick grid.
    public static func snapUp(
        _ price: Double,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double {
        let tick = increment(forPrice: price, contract: contract, rule: rule)
        let ticks = ceil((price / tick) - 1e-9)
        return cleanDecimal(ticks * tick, decimals: decimalPlaces(of: tick))
    }

    /// Rounds `price` away from the market downward onto the tick grid.
    public static func snapDown(
        _ price: Double,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double {
        let tick = increment(forPrice: price, contract: contract, rule: rule)
        let ticks = floor((price / tick) + 1e-9)
        return cleanDecimal(ticks * tick, decimals: decimalPlaces(of: tick))
    }

    /// Steps `value` up (`direction > 0`) or down (`direction < 0`) by 1 increment (or 10 increments when `isLargeStep == true`), never dropping below 1 increment.
    public static func step(
        _ value: Double,
        direction: Int,
        contract: Contract,
        rule: PriceIncrementRule? = nil,
        isLargeStep: Bool = false
    ) -> Double {
        if direction == 0 {
            return max(
                increment(forPrice: value, contract: contract, rule: rule),
                snap(value, contract: contract, rule: rule)
            )
        }
        let steps = isLargeStep ? 10 : 1
        var cursor = max(0, value)
        for _ in 0..<steps {
            if direction > 0 {
                let tick = increment(forPrice: cursor, contract: contract, rule: rule)
                let ratio = cursor / tick
                let slack = max(1e-9, abs(ratio) * 1e-12)
                let nextTicks = floor(ratio + slack) + 1.0
                cursor = cleanDecimal(nextTicks * tick, decimals: decimalPlaces(of: tick))
            } else {
                // Probe slightly below boundary so 3.00 steps down by 0.01 to 2.99 on 0.01/0.05 option rules.
                let probe = max(0, cursor - 1e-7)
                let tick = increment(forPrice: probe, contract: contract, rule: rule)
                let ratio = cursor / tick
                let slack = max(1e-9, abs(ratio) * 1e-12)
                let nextTicks = max(1.0, ceil(ratio - slack) - 1.0)
                cursor = cleanDecimal(nextTicks * tick, decimals: decimalPlaces(of: tick))
            }
        }
        return cursor
    }

    /// Parses forgiving price expressions (`"184.50"`, `"bid"`, `"ask"`, `"mid"`, `"last"`, `"+0.5%"`, `"−1"`, `"bid+0.05"`), snapping to valid increments (`ORDER-WINDOW-TYPES.md` §2.1).
    public static func parsePriceInput(
        _ rawText: String,
        quote: Quote?,
        referencePrice: Double? = nil,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Result<ParsedPriceInput, DomainScopeError> {
        let normalized = KeelFormat.normalizeMinus(rawText)
            .replacingOccurrences(of: "\u{2014}", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty else {
            return .failure(.invalidPrice(invalidPriceInputMessage))
        }

        let strippedDollar = normalized.hasPrefix("$") ? String(normalized.dropFirst()).trimmingCharacters(in: .whitespaces) : normalized
        if let direct = parsePlainNumber(strippedDollar) {
            let snapped = snap(direct, contract: contract, rule: rule)
            guard snapped > 0 else {
                return .failure(.invalidPrice("A price has to be above zero."))
            }
            let tick = increment(forPrice: snapped, contract: contract, rule: rule)
            let dp = max(2, decimalPlaces(of: tick))
            let note = abs(snapped - direct) > 1e-9 ? "rounded to \(KeelFormat.decimal(snapped, decimals: dp))" : ""
            return .success(ParsedPriceInput(value: snapped, note: note))
        }

        let compact = strippedDollar.replacingOccurrences(of: " ", with: "")
        let signIndex = compact.dropFirst(0).indices.first { idx in
            (compact[idx] == "+" || compact[idx] == "-")
        }

        let wordPart: String
        let deltaPart: String?
        if let signIndex {
            wordPart = String(compact[..<signIndex])
            deltaPart = String(compact[signIndex...])
        } else {
            wordPart = compact
            deltaPart = nil
        }

        let quoteAnchors: [(key: String, value: Double?)] = [
            ("bid", quote?.bid),
            ("ask", quote?.ask),
            ("mid", quote?.midpoint),
            ("last", quote?.last)
        ]

        let matchedWord: (key: String, value: Double?)?
        if wordPart.isEmpty {
            matchedWord = nil
        } else if let found = quoteAnchors.first(where: { $0.key.hasPrefix(wordPart) }) {
            matchedWord = found
        } else {
            return .failure(.invalidPrice(invalidPriceInputMessage))
        }

        let basePrice: Double?
        if let matchedWord {
            basePrice = matchedWord.value
        } else if let referencePrice, referencePrice > 0 {
            basePrice = referencePrice
        } else {
            basePrice = quote?.last
        }

        guard let base = basePrice, base > 0 else {
            if let matchedWord {
                return .failure(.invalidPrice("No \(matchedWord.key) price right now."))
            }
            return .failure(.invalidPrice("No last price to move from."))
        }

        let baseTick = increment(forPrice: base, contract: contract, rule: rule)
        let dp = max(2, decimalPlaces(of: baseTick))

        guard var delta = deltaPart else {
            let wordName = matchedWord?.key ?? "last"
            let snapped = snap(base, contract: contract, rule: rule)
            guard snapped > 0 else {
                return .failure(.invalidPrice("A price has to be above zero."))
            }
            return .success(ParsedPriceInput(value: snapped, note: "\(wordName) \(KeelFormat.decimal(snapped, decimals: dp))"))
        }

        let sign: Double = delta.hasPrefix("-") ? -1.0 : 1.0
        delta.removeFirst()
        let isPercent = delta.hasSuffix("%")
        if isPercent {
            delta.removeLast()
        }
        guard let magnitude = parsePlainNumber(delta) else {
            return .failure(.invalidPrice(invalidPriceInputMessage))
        }

        let rawTarget = isPercent ? base * (1.0 + (sign * magnitude) / 100.0) : base + sign * magnitude
        let snapped = snap(rawTarget, contract: contract, rule: rule)
        guard snapped > 0 else {
            return .failure(.invalidPrice("A price has to be above zero."))
        }
        let signGlyph = sign < 0 ? KeelFormat.minusSign : "+"
        let moveLabel = isPercent ? "\(signGlyph)\(cleanNumberLabel(magnitude))%" : "\(signGlyph)\(KeelFormat.decimal(magnitude, decimals: dp))"
        let fromWord = matchedWord.map { "\($0.key) " } ?? ""
        return .success(ParsedPriceInput(value: snapped, note: "\(moveLabel) from \(fromWord)\(KeelFormat.decimal(base, decimals: dp))"))
    }

    /// Converts a sizing value between `.shares`, `.dollars`, and `.riskDollars` (`nil` when required prices are missing).
    public static func convertSize(
        from source: OrderSizeMode,
        to target: OrderSizeMode,
        value: Double,
        entryPrice: Double?,
        stopPrice: Double?
    ) -> Double? {
        if source == target { return value }
        guard value >= 0 else { return nil }

        func unitWorth(_ mode: OrderSizeMode) -> Double? {
            switch mode {
            case .shares:
                return 1.0
            case .dollars:
                guard let entryPrice, entryPrice > 0 else { return nil }
                return entryPrice
            case .riskDollars:
                guard let entryPrice, let stopPrice, entryPrice > 0, stopPrice > 0 else { return nil }
                let gap = abs(entryPrice - stopPrice)
                return gap > 0 ? gap : nil
            }
        }

        guard let fromWorth = unitWorth(source), let toWorth = unitWorth(target) else {
            return nil
        }
        if target == .shares {
            return floor((value / fromWorth) + 1e-9)
        }
        return cleanDecimal((value / fromWorth) * toWorth, decimals: 2)
    }

    internal static func decimalPlaces(of tick: Double) -> Int {
        var dp = 0
        var power = 1.0
        while dp < 8 && abs((tick * power) - (tick * power).rounded()) > 1e-9 {
            dp += 1
            power *= 10.0
        }
        return dp
    }

    internal static func cleanDecimal(_ value: Double, decimals: Int) -> Double {
        guard value.isFinite else { return value }
        let factor = pow(10.0, Double(max(0, min(8, decimals))))
        return (value * factor).rounded(.toNearestOrAwayFromZero) / factor
    }

    private static func parsePlainNumber(_ text: String) -> Double? {
        var cleaned = text
        if cleaned.contains(",") {
            let parts = cleaned.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            let intGroups = parts[0].split(separator: ",", omittingEmptySubsequences: false)
            if intGroups.count > 1,
               let first = intGroups.first,
               (1...3).contains(first.count),
               intGroups.dropFirst().allSatisfy({ $0.count == 3 && $0.allSatisfy(\.isNumber) }) {
                cleaned = cleaned.replacingOccurrences(of: ",", with: "")
            } else if parts.count == 1,
                      intGroups.count == 2,
                      intGroups[0].allSatisfy(\.isNumber),
                      (1...2).contains(intGroups[1].count),
                      intGroups[1].allSatisfy(\.isNumber) {
                cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
            } else {
                return nil
            }
        }
        guard !cleaned.isEmpty,
              cleaned != ".",
              cleaned.allSatisfy({ $0.isNumber || $0 == "." }),
              cleaned.filter({ $0 == "." }).count <= 1 else {
            return nil
        }
        return Double(cleaned)
    }

    private static func cleanNumberLabel(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(value)
    }
}

/// Immutable order-window draft supporting all 18 stock/ETF types, 10 option types, `BAG` combos, quote-following defaults, and type-switch price isolation (`D10`, `D11`, `D12`, `S2`).
public struct OrderDraft: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var contract: Contract
    public var comboLegs: [ComboOrderLeg]
    public var nonGuaranteed: Bool
    public var comboName: String?
    public var side: OrderSide
    /// Stored IB `orderType` (`"LMT"`, `"MKT"`, `"STP"`, `"STP LMT"`, `"TRAIL"`, `"TRAIL LIMIT"`, `"TRAIL MIT"`, `"MIT"`, `"LIT"`, `"MOC"`, `"LOC"`, `"MTL"`, `"MIDPRICE"`, `"REL"`, `"SNAP MID"`, `"SNAP MKT"`).
    public var orderType: String
    public var sizeMode: OrderSizeMode
    /// Whole share count (stocks/ETFs in `.shares` mode) or whole contract count (options/combos).
    public var quantity: Int
    /// Target dollar notional when `sizeMode == .dollars`.
    public var dollarAmount: Double?
    /// Maximum dollar loss to protective stop when `sizeMode == .riskDollars`.
    public var riskDollars: Double?
    /// `F1`: Limit price (`LMT`, `STP LMT`, `LIT`, `LMT+OPG`, `LOC`, or `BAG` net limit).
    public var limitPrice: Double?
    /// `F2`: Stop price (`STP`, `STP LMT`).
    public var stopPrice: Double?
    /// `F3`: Trigger price (`MIT`, `LIT`).
    public var triggerPrice: Double?
    /// `F4`: Trailing distance (`TRAIL`, `TRAIL LIMIT`, `TRAIL MIT`).
    public var trailing: TrailingDistance?
    /// `F5`: User-pinned initial trailing stop/trigger (`nil` means following the quote `last ± trail`, `D12`).
    public var initialStop: Double?
    /// `F6`: Unsigned limit offset past the stop (`TRAIL LIMIT`, `>= 0`).
    public var limitOffset: Double?
    /// `F7`: Unsigned pegged or snap offset (`REL`, `SNAP MID`, `SNAP MKT`, `>= 0`).
    public var offsetValue: Double?
    /// Dollar or percentage unit for `offsetValue` (`REL` supports both; `SNAP MID`/`SNAP MKT` use `.amount`).
    public var offsetMode: OrderOffsetMode
    /// `F8`: Optional price cap (`MIDPRICE`, `REL`).
    public var priceCap: Double?
    /// Attached bracket switch ("Stop and target").
    public var hasBracket: Bool
    /// Protective stop price for an attached bracket or `.riskDollars` sizing.
    public var bracketStopPrice: Double?
    /// Profit-taker target price for an attached bracket.
    public var bracketTargetPrice: Double?
    public var tif: TimeInForce
    /// Remembered TIF restored when leaving `Market on Open` or `Limit on Open` (`ORDER-WINDOW-TYPES.md` §7).
    public var tifBeforeOpeningAuction: TimeInForce?
    /// Formatted `GTD` expiration label (e.g. `"Fri, Dec 11"` or `"Fri, Jan 15 2027"`).
    public var goodTillDate: String?
    public var tradingHours: TradingHoursChoice
    /// Optional raw trading-hours key when created from unvalidated input (`F15`).
    public var rawTradingHoursKey: String?
    /// `"Adaptive"` when IB Adaptive is enabled (`More from IB`).
    public var algoStrategy: String?
    public var adaptivePriority: AdaptivePriority?
    /// Server-side `Send only when` conditions (`conditionsCancelOrder == false`).
    public var conditions: [OrderConditionSpec]
    /// Server-side `Cancel if` condition (`conditionsCancelOrder == true`).
    public var cancelCondition: OrderConditionSpec?
    /// `Good after` time label in Eastern time (e.g. `"10:00 AM"`).
    public var goodAfterTime: String?
    /// `Show only` iceberg display size.
    public var displaySize: Int?
    /// One-time server-side stop adjustment (`More from IB`).
    public var adjustableStop: OneTimeStopAdjustment?
    /// Optional user order reference tag (`Order.orderRef`).
    public var note: String?
    /// True when this draft closes an entire held position.
    public var isClosingPosition: Bool
    /// False while untouched so quote ticks update quote-derived default prices; becomes `true` once any field is edited or dragged.
    public var isTouched: Bool

    // Saved per-meaning prices for `D10` type-switch isolation (`Limit -> Market -> Limit` restores limit, never leaks into stop/trigger).
    public var rememberedLimitPrice: Double?
    public var rememberedStopPrice: Double?
    public var rememberedTriggerPrice: Double?

    public init(
        id: String = "draft-1",
        contract: Contract,
        comboLegs: [ComboOrderLeg] = [],
        nonGuaranteed: Bool = false,
        comboName: String? = nil,
        side: OrderSide = .buy,
        orderType: String = "LMT",
        sizeMode: OrderSizeMode = .shares,
        quantity: Int? = nil,
        dollarAmount: Double? = nil,
        riskDollars: Double? = 500.0,
        limitPrice: Double? = nil,
        stopPrice: Double? = nil,
        triggerPrice: Double? = nil,
        trailing: TrailingDistance? = nil,
        initialStop: Double? = nil,
        limitOffset: Double? = nil,
        offsetValue: Double? = nil,
        offsetMode: OrderOffsetMode = .amount,
        priceCap: Double? = nil,
        hasBracket: Bool = false,
        bracketStopPrice: Double? = nil,
        bracketTargetPrice: Double? = nil,
        tif: TimeInForce = .day,
        tifBeforeOpeningAuction: TimeInForce? = nil,
        goodTillDate: String? = nil,
        tradingHours: TradingHoursChoice = .regular,
        rawTradingHoursKey: String? = nil,
        algoStrategy: String? = nil,
        adaptivePriority: AdaptivePriority? = nil,
        conditions: [OrderConditionSpec] = [],
        cancelCondition: OrderConditionSpec? = nil,
        goodAfterTime: String? = nil,
        displaySize: Int? = nil,
        adjustableStop: OneTimeStopAdjustment? = nil,
        note: String? = nil,
        isClosingPosition: Bool = false,
        isTouched: Bool = false,
        rememberedLimitPrice: Double? = nil,
        rememberedStopPrice: Double? = nil,
        rememberedTriggerPrice: Double? = nil
    ) {
        let isOption = contract.kind == .option
        self.id = id
        self.contract = contract
        self.comboLegs = comboLegs
        self.nonGuaranteed = nonGuaranteed
        self.comboName = comboName
        self.side = side
        self.orderType = OrderMenuEntryId.canonicalAPIOrderType(orderType)
        self.sizeMode = isOption ? .shares : sizeMode
        self.quantity = quantity ?? (isOption || !comboLegs.isEmpty ? 1 : 100)
        self.dollarAmount = isOption ? nil : dollarAmount
        self.riskDollars = isOption ? nil : riskDollars
        self.limitPrice = limitPrice
        self.stopPrice = stopPrice
        self.triggerPrice = triggerPrice
        self.trailing = trailing
        self.initialStop = initialStop
        self.limitOffset = limitOffset
        self.offsetValue = offsetValue
        self.offsetMode = offsetMode
        self.priceCap = priceCap
        self.hasBracket = isOption || !comboLegs.isEmpty ? false : hasBracket
        self.bracketStopPrice = bracketStopPrice
        self.bracketTargetPrice = bracketTargetPrice
        self.tif = tif
        self.tifBeforeOpeningAuction = tifBeforeOpeningAuction
        self.goodTillDate = goodTillDate
        self.tradingHours = isOption || !comboLegs.isEmpty ? .regular : tradingHours
        self.rawTradingHoursKey = rawTradingHoursKey
        self.algoStrategy = algoStrategy
        self.adaptivePriority = adaptivePriority
        self.conditions = conditions
        self.cancelCondition = cancelCondition
        self.goodAfterTime = goodAfterTime
        self.displaySize = displaySize
        self.adjustableStop = adjustableStop
        self.note = note
        self.isClosingPosition = isClosingPosition
        self.isTouched = isTouched
        self.rememberedLimitPrice = rememberedLimitPrice
        self.rememberedStopPrice = rememberedStopPrice
        self.rememberedTriggerPrice = rememberedTriggerPrice
    }

    public var isOption: Bool { contract.kind == .option }
    public var isCombo: Bool { !comboLegs.isEmpty }

    /// Derived 18-entry menu identifier (`MKT`/`LMT` + `OPG` -> `.marketOnOpen` / `.limitOnOpen`).
    public var menuEntryId: OrderMenuEntryId? {
        OrderMenuEntryId.derive(orderType: orderType, tif: tif)
    }

    /// Creates an untouched quote-following draft initialized with quote-based defaults (`ORDER-WINDOW-TYPES.md` §2.1, §2.5, D11).
    public static func fresh(
        id: String = "draft-1",
        contract: Contract,
        side: OrderSide = .buy,
        menuType: OrderMenuEntryId = .limit,
        quote: Quote?,
        rule: PriceIncrementRule? = nil,
        defaultHours: TradingHoursChoice = .regular,
        defaultTif: TimeInForce = .day,
        defaultRiskDollars: Double = 500.0
    ) -> OrderDraft {
        let isOpt = contract.kind == .option
        let resolvedHours: TradingHoursChoice = isOpt ? .regular : (defaultHours.canBeDefault ? defaultHours : .regular)
        let resolvedTif: TimeInForce = (defaultTif == .gtc) ? .gtc : .day
        let base = OrderDraft(
            id: id,
            contract: contract,
            side: side,
            orderType: "LMT",
            sizeMode: .shares,
            quantity: isOpt ? 1 : 100,
            riskDollars: isOpt ? nil : defaultRiskDollars,
            limitPrice: defaultLimitPrice(side: side, quote: quote, contract: contract, rule: rule),
            tif: resolvedTif,
            tradingHours: resolvedHours,
            isTouched: false
        )
        if menuType == .limit {
            return base
        }
        var switched = base.switchingMenuType(to: menuType, quote: quote, rule: rule).draft
        switched.isTouched = false
        return switched
    }

    /// Updates untouched quote-derived fields when a new live `quote` arrives (`isTouched == false`).
    ///
    /// Once `isTouched == true`, returns `self` unchanged so incoming ticks never overwrite user-edited inputs.
    public func followingQuote(
        _ quote: Quote,
        rule: PriceIncrementRule? = nil
    ) -> OrderDraft {
        guard !isTouched, !isCombo else { return self }
        var updated = self
        guard let entryId = menuEntryId else { return self }
        let entry = entryId.entry

        if entry.fields.contains(.stopPrice) {
            updated.stopPrice = Self.defaultStopPrice(side: side, quote: quote, contract: contract, rule: rule)
        }
        if entry.fields.contains(.triggerPrice) {
            updated.triggerPrice = Self.defaultTriggerPrice(side: side, quote: quote, contract: contract, rule: rule)
        }
        if entry.fields.contains(.limitPrice) {
            switch entryId {
            case .stopLimit:
                updated.limitPrice = updated.stopPrice
            case .limitIfTouched:
                updated.limitPrice = updated.triggerPrice
            default:
                updated.limitPrice = Self.defaultLimitPrice(side: side, quote: quote, contract: contract, rule: rule)
            }
        }
        if entry.fields.contains(.trailing), let last = quote.last, last > 0 {
            let tick = OrderPriceGrid.increment(forPrice: last, contract: contract, rule: rule)
            if updated.trailing?.mode == .percent {
                updated.trailing = .percent(1.0)
            } else {
                updated.trailing = .amount(max(tick, OrderPriceGrid.snap(last * 0.01, contract: contract, rule: rule)))
            }
        }
        if entry.fields.contains(.limitOffset), let last = quote.last, last > 0 {
            let tick = OrderPriceGrid.increment(forPrice: last, contract: contract, rule: rule)
            updated.limitOffset = max(tick, OrderPriceGrid.snap(last * 0.001, contract: contract, rule: rule))
        }
        return updated
    }

    /// Marks the draft as user-edited (`isTouched = true`), applying `mutate` to a copy.
    public func editing(_ mutate: (inout OrderDraft) -> Void) -> OrderDraft {
        var copy = self
        mutate(&copy)
        copy.isTouched = true
        return copy
    }

    /// Switches to `target` menu entry enforcing `D10` price isolation, `S2` far-side limit clamping, and `OPG` time-in-force memory (`ORDER-WINDOW-TYPES.md` §2.3 & §7).
    public func switchingMenuType(
        to target: OrderMenuEntryId,
        quote: Quote?,
        rule: PriceIncrementRule? = nil
    ) -> OrderTypeSwitchResult {
        let currentEntry = menuEntryId?.entry
        let targetEntry = target.entry
        if currentEntry?.id == target {
            return OrderTypeSwitchResult(draft: self, notice: nil)
        }

        var next = self
        next.isTouched = true

        // 1. Save active prices by semantic role only (limit -> limit, stop -> stop, trigger -> trigger; never cross-contaminating).
        var savedLimit = rememberedLimitPrice
        var savedStop = rememberedStopPrice
        var savedTrigger = rememberedTriggerPrice

        if let currentEntry {
            if currentEntry.fields.contains(.limitPrice), let lmt = limitPrice, lmt > 0 {
                savedLimit = lmt
            }
            if currentEntry.fields.contains(.stopPrice), let stp = stopPrice, stp > 0 {
                savedStop = stp
            }
            if currentEntry.fields.contains(.triggerPrice), let trg = triggerPrice, trg > 0 {
                savedTrigger = trg
            }
        }

        next.rememberedLimitPrice = savedLimit
        next.rememberedStopPrice = savedStop
        next.rememberedTriggerPrice = savedTrigger
        next.orderType = targetEntry.apiOrderType

        // 2. Populate target fields from matching semantic role or quote-based defaults (`D10`, `D11`).
        if targetEntry.fields.contains(.stopPrice) {
            next.stopPrice = savedStop ?? Self.defaultStopPrice(side: side, quote: quote, contract: contract, rule: rule)
        } else {
            next.stopPrice = nil
        }

        if targetEntry.fields.contains(.triggerPrice) {
            next.triggerPrice = savedTrigger ?? Self.defaultTriggerPrice(side: side, quote: quote, contract: contract, rule: rule)
        } else {
            next.triggerPrice = nil
        }

        var notices: [String] = []

        if targetEntry.fields.contains(.limitPrice) {
            let anchor: Double? = (target == .stopLimit) ? next.stopPrice : (target == .limitIfTouched ? next.triggerPrice : nil)
            if let carried = savedLimit, carried > 0 {
                if let anchor, anchor > 0, (side == .buy ? carried < anchor : carried > anchor) {
                    // S2: A carried limit on the far side of the stop or trigger starts at the stop/trigger instead, and announces why once.
                    let anchorName = (target == .limitIfTouched) ? "trigger" : "stop"
                    let directionWord = (side == .buy) ? "under" : "above"
                    notices.append(
                        "Limit set to the \(anchorName) \(KeelFormat.decimal(anchor)): your limit \(KeelFormat.decimal(carried)) was \(directionWord) it and would fill only if the price came back."
                    )
                    next.limitPrice = anchor
                } else {
                    next.limitPrice = carried
                }
            } else if let anchor {
                next.limitPrice = anchor
            } else {
                next.limitPrice = Self.defaultLimitPrice(side: side, quote: quote, contract: contract, rule: rule)
            }
        } else {
            next.limitPrice = nil
        }

        if targetEntry.fields.contains(.trailing) {
            if next.trailing == nil || (next.trailing?.value ?? 0) <= 0 {
                if let last = quote?.last, last > 0 {
                    let tick = OrderPriceGrid.increment(forPrice: last, contract: contract, rule: rule)
                    next.trailing = .amount(max(tick, OrderPriceGrid.snap(last * 0.01, contract: contract, rule: rule)))
                } else {
                    next.trailing = .percent(1.0)
                }
            }
        }

        if targetEntry.fields.contains(.initialStart) {
            let stayedOnSameTrailingPolarity =
                (currentEntry?.group == .trailing) && ((currentEntry?.id == .trailingMarketIfTouched) == (target == .trailingMarketIfTouched))
            if !stayedOnSameTrailingPolarity {
                next.initialStop = nil
            }
        } else {
            next.initialStop = nil
        }

        if targetEntry.fields.contains(.limitOffset), next.limitOffset == nil {
            if let last = quote?.last, last > 0 {
                let tick = OrderPriceGrid.increment(forPrice: last, contract: contract, rule: rule)
                next.limitOffset = max(tick, OrderPriceGrid.snap(last * 0.001, contract: contract, rule: rule))
            } else {
                let tick = contract.defaultPriceIncrement(forPrice: 1.0)
                next.limitOffset = tick
            }
        }

        if targetEntry.fields.contains(.pegOffset) {
            let isSnap = (target == .snapToMidpoint || target == .snapToMarket)
            if next.offsetValue == nil || (isSnap && next.offsetMode == .percent) {
                let refPx = quote?.last ?? quote?.midpoint ?? 10.0
                let tick = OrderPriceGrid.increment(forPrice: refPx, contract: contract, rule: rule)
                next.offsetValue = isSnap ? 0.0 : tick
                next.offsetMode = .amount
            }
        }

        // 3. `Market on Open` / `Limit on Open` OPG TIF derivation & restoration (`ORDER-WINDOW-TYPES.md` §7).
        let wasOpening = (currentEntry?.forcedTif == .opg) || (tif == .opg)
        let isOpening = (targetEntry.forcedTif == .opg)
        if isOpening && !wasOpening {
            let previousTif = tif
            next.tif = .opg
            next.tifBeforeOpeningAuction = previousTif
            if previousTif != .day {
                notices.append("Time in force: at the open. Your \(previousTif.rawValue) comes back if you choose another type.")
            }
        } else if wasOpening && !isOpening {
            let restored = tifBeforeOpeningAuction ?? .day
            next.tifBeforeOpeningAuction = nil
            if (target == .marketOnClose || target == .limitOnClose) && restored != .day {
                next.tif = .day
                notices.append("Time in force: DAY. \(targetEntry.label) is a DAY order only.")
            } else {
                next.tif = restored
                if restored != .day {
                    notices.append("Time in force back to \(restored.rawValue).")
                }
            }
        }

        let joinedNotice = notices.isEmpty ? nil : notices.joined(separator: " ")
        return OrderTypeSwitchResult(draft: next, notice: joinedNotice)
    }

    /// Converts this draft into an immutable domain `Order` record ready for review, what-if preview, or wire serialization.
    public func toOrder(
        orderId: Int = 1,
        accountId: String = AccountFigures.defaultMockAccountId,
        resolvedUnits: Int? = nil,
        quote: Quote? = nil,
        rule: PriceIncrementRule? = nil,
        status: IBOrderStatus = .submitted
    ) throws(DomainScopeError) -> Order {
        let units = resolvedUnits ?? quantity
        let levels = TicketCalculator.levels(for: self, quote: quote, rule: rule)
        let entryId = menuEntryId

        let wireLimitPrice: Double?
        if isCombo {
            wireLimitPrice = (orderType == "LMT") ? limitPrice : nil
        } else if let entryId {
            switch entryId {
            case .limit, .stopLimit, .limitIfTouched, .limitOnOpen, .limitOnClose:
                wireLimitPrice = levels.limit
            case .midPrice, .relative:
                wireLimitPrice = levels.cap
            default:
                wireLimitPrice = nil
            }
        } else {
            wireLimitPrice = limitPrice
        }

        let wireAuxPrice: Double?
        let wireTrailingPercent: Double?
        let wireTrailStopPrice: Double?
        let wireLimitOffset: Double?
        let wirePercentOffset: Double?

        if let entryId {
            switch entryId {
            case .stop, .stopLimit:
                wireAuxPrice = levels.stop
                wireTrailingPercent = nil
                wireTrailStopPrice = nil
                wireLimitOffset = nil
                wirePercentOffset = nil
            case .marketIfTouched, .limitIfTouched:
                wireAuxPrice = levels.trigger
                wireTrailingPercent = nil
                wireTrailStopPrice = nil
                wireLimitOffset = nil
                wirePercentOffset = nil
            case .trailingStop, .trailingStopLimit, .trailingMarketIfTouched:
                if let trailing, trailing.mode == .percent {
                    wireAuxPrice = nil
                    wireTrailingPercent = trailing.value
                } else {
                    wireAuxPrice = trailing?.value
                    wireTrailingPercent = nil
                }
                wireTrailStopPrice = levels.start
                wireLimitOffset = (entryId == .trailingStopLimit) ? limitOffset : nil
                wirePercentOffset = nil
            case .relative:
                if offsetMode == .percent {
                    wireAuxPrice = nil
                    wirePercentOffset = offsetValue
                } else {
                    wireAuxPrice = offsetValue
                    wirePercentOffset = nil
                }
                wireTrailingPercent = nil
                wireTrailStopPrice = nil
                wireLimitOffset = nil
            case .snapToMidpoint, .snapToMarket:
                wireAuxPrice = offsetValue ?? 0.0
                wireTrailingPercent = nil
                wireTrailStopPrice = nil
                wireLimitOffset = nil
                wirePercentOffset = nil
            default:
                wireAuxPrice = nil
                wireTrailingPercent = nil
                wireTrailStopPrice = nil
                wireLimitOffset = nil
                wirePercentOffset = nil
            }
        } else {
            wireAuxPrice = stopPrice ?? triggerPrice
            wireTrailingPercent = nil
            wireTrailStopPrice = nil
            wireLimitOffset = nil
            wirePercentOffset = nil
        }

        let activeConditions: [OrderConditionSpec]
        let cancelFlag: Bool
        if let cancelCondition {
            activeConditions = [cancelCondition]
            cancelFlag = true
        } else {
            activeConditions = conditions
            cancelFlag = false
        }

        var algoParams: [String: String] = [:]
        if algoStrategy == "Adaptive" {
            algoParams["adaptivePriority"] = (adaptivePriority ?? .normal).rawValue
        }

        let defaultTriggerMethod = isOption ? 2 : 0
        return try Order(
            orderId: orderId,
            accountId: accountId,
            contract: contract,
            comboLegs: comboLegs,
            side: side,
            orderType: orderType,
            totalQuantity: units,
            limitPrice: wireLimitPrice,
            auxPrice: wireAuxPrice,
            trailingPercent: wireTrailingPercent,
            trailStopPrice: wireTrailStopPrice,
            limitPriceOffset: wireLimitOffset,
            percentOffset: wirePercentOffset,
            tif: tif,
            goodTillDate: tif == .gtd ? goodTillDate : nil,
            goodAfterTime: goodAfterTime,
            tradingHours: rawTradingHoursKey ?? tradingHours.rawValue,
            outsideRth: tradingHours.outsideRth,
            includeEarly: tradingHours.includeEarly,
            displaySize: displaySize,
            triggerMethod: defaultTriggerMethod,
            algoStrategy: algoStrategy,
            algoParams: algoParams,
            conditions: activeConditions,
            conditionsCancelOrder: cancelFlag,
            conditionsIgnoreRth: tradingHours == .extended,
            adjustedOrderType: (adjustableStop?.isConfigured == true) ? "STP" : nil,
            adjustedTriggerPrice: adjustableStop?.triggerPrice,
            adjustedStopPrice: adjustableStop?.adjustedStopPrice,
            orderRef: note,
            status: (!activeConditions.isEmpty && status == .submitted) ? .preSubmitted : status
        )
    }

    // MARK: - Quote-Based Default Helpers (`ORDER-WINDOW-TYPES.md` §2.1, D11)

    public static func defaultLimitPrice(
        side: OrderSide,
        quote: Quote?,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double? {
        guard let quote else { return nil }
        let raw = (side == .buy) ? (quote.ask ?? quote.last) : (quote.bid ?? quote.last)
        guard let raw, raw > 0 else { return nil }
        return OrderPriceGrid.snap(raw, contract: contract, rule: rule)
    }

    /// Stops default 1% from `last` and at least 3 price steps away from it, rounded away from the market (`D11`).
    public static func defaultStopPrice(
        side: OrderSide,
        quote: Quote?,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double? {
        guard let last = quote?.last, last > 0 else { return nil }
        let tick = OrderPriceGrid.increment(forPrice: last, contract: contract, rule: rule)
        if side == .buy {
            let candidate = max(last * 1.01, last + 3.0 * tick)
            return OrderPriceGrid.snapUp(candidate, contract: contract, rule: rule)
        } else {
            let candidate = max(tick, min(last * 0.99, last - 3.0 * tick))
            return OrderPriceGrid.snapDown(candidate, contract: contract, rule: rule)
        }
    }

    /// Touched triggers default 1% on the near side of `last` and at least 3 price steps away from it, rounded away from the market (`D11`).
    public static func defaultTriggerPrice(
        side: OrderSide,
        quote: Quote?,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double? {
        guard let last = quote?.last, last > 0 else { return nil }
        let tick = OrderPriceGrid.increment(forPrice: last, contract: contract, rule: rule)
        if side == .buy {
            let candidate = max(tick, min(last * 0.99, last - 3.0 * tick))
            return OrderPriceGrid.snapDown(candidate, contract: contract, rule: rule)
        } else {
            let candidate = max(last * 1.01, last + 3.0 * tick)
            return OrderPriceGrid.snapUp(candidate, contract: contract, rule: rule)
        }
    }
}
