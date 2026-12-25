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

    /// Both prices; nil while one of them is missing.
    public var complete: (trigger: Double, stop: Double)? {
        guard let triggerPrice, let adjustedStopPrice, triggerPrice > 0, adjustedStopPrice > 0 else { return nil }
        return (triggerPrice, adjustedStopPrice)
    }

    /// The adjustment that a working order still waits for.
    public init?(of order: Order) {
        self.init(triggerPrice: order.adjustedTriggerPrice, adjustedStopPrice: order.adjustedStopPrice)
        if complete == nil { return nil }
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

    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    internal static let maxBoundedScalar: Double = 1_000_000_000_000.0
    internal static let maxWholeOrderUnits: Int = 1_000_000_000

    internal static func isBoundedFinite(_ value: Double) -> Bool {
        value.isFinite && abs(value) <= maxBoundedScalar
    }

    internal static func safeWholeUnits(_ raw: Double) -> Int {
        guard raw.isFinite, raw > 0 else { return 0 }
        let floored = floor(raw)
        if floored >= Double(maxWholeOrderUnits) {
            return maxWholeOrderUnits
        }
        return max(0, Int(floored))
    }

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

    /// Snaps `price` to the nearest valid tick multiple for `(contract, rule)` using half-up rounding and re-snapping if the tier changes across a band boundary.
    public static func snap(
        _ price: Double,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double {
        guard price.isFinite else { return price }
        let step = increment(forPrice: price, contract: contract, rule: rule)
        let snapped = snap(price, increment: step)
        let postStep = increment(forPrice: snapped, contract: contract, rule: rule)
        if postStep != step {
            return snap(snapped, increment: postStep)
        }
        return snapped
    }

    /// Snaps `price` to the nearest multiple of `increment`, eliminating floating-point dust.
    public static func snap(_ price: Double, increment rawTick: Double) -> Double {
        guard price.isFinite else { return price }
        let tick = rawTick > 0 ? rawTick : 0.01
        let ratio = price / tick
        let ticks = floor(ratio + 0.5 + slack(of: ratio))
        return cleanDecimal(ticks * tick, decimals: decimalPlaces(of: tick))
    }

    /// How far a count of steps may lie from the whole number it means: a few of the last places a `Double` has at that size.
    private static func slack(of ratio: Double) -> Double {
        min(0.25, max(1e-9, abs(ratio) * 1e-15))
    }

    /// Why IBKR would not take `price` for `contract` (its error 110): it lies between two steps. Nil when it fits.
    public static func offStepReason(_ price: Double, contract: Contract, rule: PriceIncrementRule? = nil) -> String? {
        guard isBoundedFinite(price), price > 0 else { return nil }
        let step = increment(forPrice: price, contract: contract, rule: rule)
        guard step > 0 else { return nil }
        let ratio = price / step
        guard abs(ratio - ratio.rounded()) > max(1e-6, slack(of: ratio)) else { return nil }
        let places = max(2, decimalPlaces(of: step))
        func label(_ value: Double) -> String { KeelFormat.decimal(value, decimals: places) }
        let below = snapDown(price, contract: contract, rule: rule)
        let above = snapUp(price, contract: contract, rule: rule)
        return below > 0
            ? "The price step is \(label(step)): enter \(label(below)) or \(label(above))."
            : "The price step is \(label(step)): enter at least \(label(above))."
    }

    /// Rounds `price` away from the market upward onto the tick grid, re-snapping upward if crossing into a coarser band.
    public static func snapUp(
        _ price: Double,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double {
        guard price.isFinite else { return price }
        let tick = increment(forPrice: price, contract: contract, rule: rule)
        let ticks = ceil((price / tick) - slack(of: price / tick))
        let snapped = cleanDecimal(ticks * tick, decimals: decimalPlaces(of: tick))
        let postTick = increment(forPrice: snapped, contract: contract, rule: rule)
        if postTick != tick {
            let postTicks = ceil((snapped / postTick) - slack(of: snapped / postTick))
            return cleanDecimal(postTicks * postTick, decimals: decimalPlaces(of: postTick))
        }
        return snapped
    }

    /// Rounds `price` away from the market downward onto the tick grid, re-snapping downward if crossing into a lower band.
    public static func snapDown(
        _ price: Double,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double {
        guard price.isFinite else { return price }
        let tick = increment(forPrice: price, contract: contract, rule: rule)
        let ticks = floor((price / tick) + slack(of: price / tick))
        let snapped = cleanDecimal(ticks * tick, decimals: decimalPlaces(of: tick))
        let postTick = increment(forPrice: snapped, contract: contract, rule: rule)
        if postTick != tick {
            let postTicks = floor((snapped / postTick) + slack(of: snapped / postTick))
            return cleanDecimal(postTicks * postTick, decimals: decimalPlaces(of: postTick))
        }
        return snapped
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
                let nextTicks = floor(ratio + slack(of: ratio)) + 1.0
                cursor = cleanDecimal(nextTicks * tick, decimals: decimalPlaces(of: tick))
            } else {
                // Probe slightly below boundary so 3.00 steps down by 0.01 to 2.99 on 0.01/0.05 option rules.
                let probe = max(0, cursor - 1e-7)
                let tick = increment(forPrice: probe, contract: contract, rule: rule)
                let ratio = cursor / tick
                let nextTicks = max(1.0, ceil(ratio - slack(of: ratio)) - 1.0)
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
            guard snapped.isFinite, snapped > 0, snapped <= maxBoundedScalar else {
                return .failure(.invalidPrice(snapped <= 0 ? "A price has to be above zero." : invalidPriceInputMessage))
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
        } else if let referencePrice, isBoundedFinite(referencePrice), referencePrice > 0 {
            basePrice = referencePrice
        } else {
            basePrice = quote?.last
        }

        guard let base = basePrice, isBoundedFinite(base), base > 0 else {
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
            guard snapped.isFinite, snapped > 0, snapped <= maxBoundedScalar else {
                return .failure(.invalidPrice("A price has to be above zero."))
            }
            return .success(ParsedPriceInput(value: snapped, note: "\(wordName) \(KeelFormat.decimal(snapped, decimals: dp))"))
        }

        let sign: Double = delta.hasPrefix("-") ? -1.0 : 1.0
        delta.removeFirst()
        if delta.hasPrefix("$") {
            delta.removeFirst()
        }
        let isPercent = delta.hasSuffix("%")
        if isPercent {
            delta.removeLast()
        }
        guard let magnitude = parsePlainNumber(delta) else {
            return .failure(.invalidPrice(invalidPriceInputMessage))
        }

        let rawTarget = isPercent ? base * (1.0 + (sign * magnitude) / 100.0) : base + sign * magnitude
        let snapped = snap(rawTarget, contract: contract, rule: rule)
        guard snapped.isFinite, snapped > 0, snapped <= maxBoundedScalar else {
            return .failure(.invalidPrice(snapped <= 0 ? "A price has to be above zero." : invalidPriceInputMessage))
        }
        let signGlyph = sign < 0 ? KeelFormat.minusSign : "+"
        let moveLabel = isPercent ? "\(signGlyph)\(cleanNumberLabel(magnitude))%" : "\(signGlyph)\(KeelFormat.decimal(magnitude, decimals: dp))"
        let fromWord = matchedWord.map { "\($0.key) " } ?? ""
        return .success(ParsedPriceInput(value: snapped, note: "\(moveLabel) from \(fromWord)\(KeelFormat.price(base, upTo: dp))"))
    }

    /// Converts a sizing value between `.shares`, `.dollars`, and `.riskDollars` (`nil` when required prices are missing).
    public static func convertSize(
        from source: OrderSizeMode,
        to target: OrderSizeMode,
        value: Double,
        entryPrice: Double?,
        stopPrice: Double?
    ) -> Double? {
        guard isBoundedFinite(value), value >= 0 else { return nil }
        if source == target { return value }

        func unitWorth(_ mode: OrderSizeMode) -> Double? {
            switch mode {
            case .shares:
                return 1.0
            case .dollars:
                guard let entryPrice, isBoundedFinite(entryPrice), entryPrice > 0 else { return nil }
                return entryPrice
            case .riskDollars:
                guard let entryPrice, let stopPrice,
                      isBoundedFinite(entryPrice), isBoundedFinite(stopPrice),
                      entryPrice > 0, stopPrice > 0 else { return nil }
                let gap = cleanDecimal(abs(entryPrice - stopPrice), decimals: 6)
                return gap > 0 ? gap : nil
            }
        }

        guard let fromWorth = unitWorth(source), let toWorth = unitWorth(target) else {
            return nil
        }
        if target == .shares {
            return Double(safeWholeUnits((value / fromWorth) + 1e-9))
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
        let clampedDecimals = max(0, min(8, decimals))
        if abs(value) <= maxBoundedScalar,
           var source = Decimal(string: String(value), locale: posixLocale),
           !source.isNaN {
            var rounded = Decimal()
            NSDecimalRound(&rounded, &source, clampedDecimals, .plain)
            if let exact = Double(NSDecimalString(&rounded, posixLocale)), exact.isFinite {
                return exact == 0 ? 0.0 : exact
            }
        }
        let factor = pow(10.0, Double(clampedDecimals))
        let result = (value * factor).rounded(.toNearestOrAwayFromZero) / factor
        return result == 0 ? 0.0 : result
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
              cleaned.filter({ $0 == "." }).count <= 1,
              let parsed = Double(cleaned),
              parsed.isFinite,
              parsed <= maxBoundedScalar else {
            return nil
        }
        return parsed
    }

    private static func cleanNumberLabel(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(value)
    }
}

/// A price of a draft that Keel can propose.
public enum ProposedPrice: String, Sendable, Hashable, Codable, CaseIterable {
    case limit, stop, trigger, bracketStop, bracketTarget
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
    /// The others of an order from another program that has several. Keel's own window writes one.
    public var furtherCancelConditions: [OrderConditionSpec] = []
    /// Every condition of the order; `isCancel` when they cancel it.
    public var allConditions: (conditions: [OrderConditionSpec], isCancel: Bool) {
        cancelCondition.map { ([$0] + furtherCancelConditions, true) } ?? (conditions, false)
    }
    /// Settings decide whether stop and target are attached: they are as long as the order opens a position or adds to one (`REH-O21`).
    /// False once the user has switched them, and in a draft that did not start from the defaults of Settings.
    public var takesBracketFromSettings = false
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

    /// The prices that Keel proposed and nobody has touched since: they go on following the market in a draft that was
    /// edited elsewhere. An untouched draft follows it with all of them.
    public var proposedPrices: Set<ProposedPrice>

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
        rememberedTriggerPrice: Double? = nil,
        proposedPrices: Set<ProposedPrice> = []
    ) {
        let isOption = contract.kind == .option
        let isOptionOrCombo = isOption || !comboLegs.isEmpty
        self.id = id
        self.contract = contract
        self.comboLegs = comboLegs
        self.nonGuaranteed = nonGuaranteed
        self.comboName = comboName
        self.side = side
        self.orderType = OrderMenuEntryId.canonicalAPIOrderType(orderType)
        self.sizeMode = isOptionOrCombo ? .shares : sizeMode
        self.quantity = quantity ?? (isOptionOrCombo ? 1 : 100)
        self.dollarAmount = isOptionOrCombo ? nil : dollarAmount
        self.riskDollars = isOptionOrCombo ? nil : riskDollars
        self.limitPrice = limitPrice
        self.stopPrice = stopPrice
        self.triggerPrice = triggerPrice
        self.trailing = trailing
        self.initialStop = initialStop
        self.limitOffset = limitOffset
        self.offsetValue = offsetValue
        self.offsetMode = offsetMode
        self.priceCap = priceCap
        self.hasBracket = isOptionOrCombo ? false : hasBracket
        self.bracketStopPrice = bracketStopPrice
        self.bracketTargetPrice = bracketTargetPrice
        self.tif = tif
        self.tifBeforeOpeningAuction = tifBeforeOpeningAuction
        self.goodTillDate = goodTillDate
        self.tradingHours = !comboLegs.isEmpty ? .regular : tradingHours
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
        self.proposedPrices = proposedPrices
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A word that is no choice any more (`early`, `earlyDay`) is no choice: the check of the draft names it.
        let hoursWord = try container.decodeIfPresent(String.self, forKey: .tradingHours) ?? TradingHoursChoice.regular.rawValue
        let hours = TradingHoursChoice(rawValue: hoursWord)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            contract: try container.decode(Contract.self, forKey: .contract),
            comboLegs: try container.decodeIfPresent([ComboOrderLeg].self, forKey: .comboLegs) ?? [],
            nonGuaranteed: try container.decodeIfPresent(Bool.self, forKey: .nonGuaranteed) ?? false,
            comboName: try container.decodeIfPresent(String.self, forKey: .comboName),
            side: try container.decode(OrderSide.self, forKey: .side),
            orderType: try container.decode(String.self, forKey: .orderType),
            sizeMode: try container.decodeIfPresent(OrderSizeMode.self, forKey: .sizeMode) ?? .shares,
            quantity: try container.decode(Int.self, forKey: .quantity),
            dollarAmount: try container.decodeIfPresent(Double.self, forKey: .dollarAmount),
            riskDollars: try container.decodeIfPresent(Double.self, forKey: .riskDollars),
            limitPrice: try container.decodeIfPresent(Double.self, forKey: .limitPrice),
            stopPrice: try container.decodeIfPresent(Double.self, forKey: .stopPrice),
            triggerPrice: try container.decodeIfPresent(Double.self, forKey: .triggerPrice),
            trailing: try container.decodeIfPresent(TrailingDistance.self, forKey: .trailing),
            initialStop: try container.decodeIfPresent(Double.self, forKey: .initialStop),
            limitOffset: try container.decodeIfPresent(Double.self, forKey: .limitOffset),
            offsetValue: try container.decodeIfPresent(Double.self, forKey: .offsetValue),
            offsetMode: try container.decodeIfPresent(OrderOffsetMode.self, forKey: .offsetMode) ?? .amount,
            priceCap: try container.decodeIfPresent(Double.self, forKey: .priceCap),
            hasBracket: try container.decodeIfPresent(Bool.self, forKey: .hasBracket) ?? false,
            bracketStopPrice: try container.decodeIfPresent(Double.self, forKey: .bracketStopPrice),
            bracketTargetPrice: try container.decodeIfPresent(Double.self, forKey: .bracketTargetPrice),
            tif: try container.decode(TimeInForce.self, forKey: .tif),
            tifBeforeOpeningAuction: try container.decodeIfPresent(TimeInForce.self, forKey: .tifBeforeOpeningAuction),
            goodTillDate: try container.decodeIfPresent(String.self, forKey: .goodTillDate),
            tradingHours: hours ?? .regular,
            rawTradingHoursKey: try container.decodeIfPresent(String.self, forKey: .rawTradingHoursKey) ?? (hours == nil ? hoursWord : nil),
            algoStrategy: try container.decodeIfPresent(String.self, forKey: .algoStrategy),
            adaptivePriority: try container.decodeIfPresent(AdaptivePriority.self, forKey: .adaptivePriority),
            conditions: try container.decodeIfPresent([OrderConditionSpec].self, forKey: .conditions) ?? [],
            cancelCondition: try container.decodeIfPresent(OrderConditionSpec.self, forKey: .cancelCondition),
            goodAfterTime: try container.decodeIfPresent(String.self, forKey: .goodAfterTime),
            displaySize: try container.decodeIfPresent(Int.self, forKey: .displaySize),
            adjustableStop: try container.decodeIfPresent(OneTimeStopAdjustment.self, forKey: .adjustableStop),
            note: try container.decodeIfPresent(String.self, forKey: .note),
            isClosingPosition: try container.decodeIfPresent(Bool.self, forKey: .isClosingPosition) ?? false,
            isTouched: try container.decodeIfPresent(Bool.self, forKey: .isTouched) ?? false,
            rememberedLimitPrice: try container.decodeIfPresent(Double.self, forKey: .rememberedLimitPrice),
            rememberedStopPrice: try container.decodeIfPresent(Double.self, forKey: .rememberedStopPrice),
            rememberedTriggerPrice: try container.decodeIfPresent(Double.self, forKey: .rememberedTriggerPrice),
            proposedPrices: try container.decodeIfPresent(Set<ProposedPrice>.self, forKey: .proposedPrices) ?? []
        )
        furtherCancelConditions = try container.decodeIfPresent([OrderConditionSpec].self, forKey: .furtherCancelConditions) ?? []
        takesBracketFromSettings = try container.decodeIfPresent(Bool.self, forKey: .takesBracketFromSettings) ?? false
    }

    public var isOption: Bool { contract.kind == .option }
    public var isCombo: Bool { !comboLegs.isEmpty }

    /// Resolves whole-unit share or contract count across `.shares`, `.dollars`, and `.riskDollars` modes (`ORDER-WINDOW-TYPES.md` §2.2, `FEATURE-SPEC.md` §4).
    internal func resolvedUnitCount(levels: OrderLevels) -> Int {
        if isOption || isCombo {
            return min(OrderPriceGrid.maxWholeOrderUnits, max(0, quantity))
        }
        switch sizeMode {
        case .shares:
            return min(OrderPriceGrid.maxWholeOrderUnits, max(0, quantity))
        case .dollars:
            guard OrderPriceGrid.isBoundedFinite(levels.referencePrice),
                  levels.referencePrice > 0,
                  let usd = dollarAmount,
                  OrderPriceGrid.isBoundedFinite(usd),
                  usd > 0 else {
                return 0
            }
            return OrderPriceGrid.safeWholeUnits((usd / levels.referencePrice) + 1e-9)
        case .riskDollars:
            let isTrailingOrder = (levels.menuEntryId?.entry.group == .trailing)
            // The price of a stop that was switched off stays in the draft, and counts for nothing (A109).
            guard !isTrailingOrder,
                  hasBracket,
                  OrderPriceGrid.isBoundedFinite(levels.referencePrice),
                  let stop = bracketStopPrice,
                  OrderPriceGrid.isBoundedFinite(stop),
                  stop > 0,
                  let risk = riskDollars,
                  OrderPriceGrid.isBoundedFinite(risk),
                  risk > 0 else {
                return 0
            }
            let stopGap = OrderPriceGrid.cleanDecimal(abs(levels.referencePrice - stop), decimals: 6)
            guard stopGap >= 0.005 else {
                return 0
            }
            return OrderPriceGrid.safeWholeUnits((risk / stopGap) + 1e-9)
        }
    }

    /// Derived 18-entry menu identifier (`MKT`/`LMT` + `OPG` -> `.marketOnOpen` / `.limitOnOpen`).
    public var menuEntryId: OrderMenuEntryId? {
        OrderMenuEntryId.derive(orderType: orderType, tif: tif)
    }

    /// Resolves `defaultHours` for `contract`, clamping regular-only options and non-default choices (e.g. `.always`) to `.regular`.
    public static func resolvedDefaultHours(
        _ defaultHours: TradingHoursChoice,
        for contract: Contract,
        schedule: SessionSchedule? = nil
    ) -> TradingHoursChoice {
        if contract.kind == .option {
            let sched = schedule ?? contract.sessionSchedule()
            return defaultHours.canBeDefault && sched.hasExtendedSessions ? defaultHours : .regular
        }
        return defaultHours.canBeDefault ? defaultHours : .regular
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
        let resolvedHours = Self.resolvedDefaultHours(defaultHours, for: contract)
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

    /// Whether a price is still the one Keel proposed, so that it follows the market.
    public func follows(_ price: ProposedPrice) -> Bool {
        !isTouched || proposedPrices.contains(price)
    }

    /// Takes a new live `quote` into the prices that Keel proposed. A price that the user typed, dragged or chose stays, and
    /// so do the distances of an edited draft.
    public func followingQuote(
        _ quote: Quote,
        rule: PriceIncrementRule? = nil
    ) -> OrderDraft {
        guard !isTouched || !proposedPrices.isEmpty, !isCombo else { return self }
        var updated = self
        guard let entryId = menuEntryId else { return self }
        let entry = entryId.entry

        if entry.fields.contains(.stopPrice), follows(.stop) {
            updated.stopPrice = Self.defaultStopPrice(side: side, quote: quote, contract: contract, rule: rule) ?? stopPrice
        }
        if entry.fields.contains(.triggerPrice), follows(.trigger) {
            updated.triggerPrice = Self.defaultTriggerPrice(side: side, quote: quote, contract: contract, rule: rule) ?? triggerPrice
        }
        if entry.fields.contains(.limitPrice), follows(.limit) {
            switch entryId {
            case .stopLimit:
                updated.limitPrice = updated.stopPrice
            case .limitIfTouched:
                updated.limitPrice = updated.triggerPrice
            default:
                updated.limitPrice = Self.defaultLimitPrice(side: side, quote: quote, contract: contract, rule: rule) ?? limitPrice
            }
        }
        guard !isTouched else { return updated }
        if entry.fields.contains(.trailing), let last = quote.last, last > 0 {
            updated.trailing = Self.defaultTrailing(
                isPercent: updated.trailing?.mode == .percent, side: side, quote: quote, contract: contract, rule: rule
            )
        }
        if entry.fields.contains(.limitOffset), let last = quote.last, last > 0 {
            let tick = OrderPriceGrid.increment(forPrice: last, contract: contract, rule: rule)
            updated.limitOffset = max(tick, OrderPriceGrid.snap(last * 0.001, increment: tick))
        }
        return updated
    }

    /// The same draft with every price on a step of the contract. For the prices that Keel fills in itself: a distance from the
    /// market, or a bid or ask between two steps.
    public func onPriceSteps(rule: PriceIncrementRule? = nil) -> OrderDraft {
        guard !isCombo else { return self }
        var copy = self
        func fit(_ price: inout Double?) {
            guard let value = price, OrderPriceGrid.offStepReason(value, contract: contract, rule: rule) != nil else { return }
            price = OrderPriceGrid.snap(value, contract: contract, rule: rule)
        }
        fit(&copy.limitPrice)
        fit(&copy.stopPrice)
        fit(&copy.triggerPrice)
        fit(&copy.priceCap)
        fit(&copy.initialStop)
        fit(&copy.bracketStopPrice)
        fit(&copy.bracketTargetPrice)
        return copy
    }

    /// Marks the draft as user-edited (`isTouched = true`), applying `mutate` to a copy. A price that changes with it is the
    /// user's from now on; the others stay proposals.
    public func editing(_ mutate: (inout OrderDraft) -> Void) -> OrderDraft {
        var copy = self
        copy.proposedPrices = pricesThatFollow
        mutate(&copy)
        copy.proposedPrices = copy.proposedPrices.filter { copy[$0] == self[$0] }
        copy.isTouched = true
        return copy
    }

    /// Whether nothing but the market has moved between the two: every value is the same, apart from prices that both only propose.
    public func isSameOrder(as other: OrderDraft) -> Bool {
        var copy = other
        for price in pricesThatFollow.intersection(other.pricesThatFollow) { copy[price] = self[price] }
        return copy == self
    }

    private var pricesThatFollow: Set<ProposedPrice> {
        isTouched ? proposedPrices : Set(ProposedPrice.allCases)
    }

    private subscript(price: ProposedPrice) -> Double? {
        get {
            switch price {
            case .limit: limitPrice
            case .stop: stopPrice
            case .trigger: triggerPrice
            case .bracketStop: bracketStopPrice
            case .bracketTarget: bracketTargetPrice
            }
        }
        set {
            switch price {
            case .limit: limitPrice = newValue
            case .stop: stopPrice = newValue
            case .trigger: triggerPrice = newValue
            case .bracketStop: bracketStopPrice = newValue
            case .bracketTarget: bracketTargetPrice = newValue
            }
        }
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
        next.proposedPrices = pricesThatFollow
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
            if savedStop == nil { next.proposedPrices.insert(.stop) }
            next.stopPrice = savedStop ?? Self.defaultStopPrice(side: side, quote: quote, contract: contract, rule: rule)
        } else {
            next.stopPrice = nil
        }

        if targetEntry.fields.contains(.triggerPrice) {
            if savedTrigger == nil { next.proposedPrices.insert(.trigger) }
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
                    // A stop is met by a price that goes away from the limit, a touched trigger by one that comes nearer to it.
                    let way = target == .stopLimit ? "came back" : side == .buy ? "fell further" : "rose further"
                    notices.append(
                        "Limit set to the \(anchorName) \(KeelFormat.price(anchor, isOption: contract.kind == .option)): your limit \(KeelFormat.price(carried, isOption: contract.kind == .option)) was \(directionWord) it and would fill only if the price \(way)."
                    )
                    next.limitPrice = anchor
                    next.proposedPrices.insert(.limit)
                } else {
                    next.limitPrice = carried
                }
            } else if let anchor {
                next.limitPrice = anchor
                next.proposedPrices.insert(.limit)
            } else {
                next.proposedPrices.insert(.limit)
                next.limitPrice = Self.defaultLimitPrice(side: side, quote: quote, contract: contract, rule: rule)
            }
        } else {
            next.limitPrice = nil
        }

        if targetEntry.fields.contains(.trailing) {
            if next.trailing == nil || (next.trailing?.value ?? 0) <= 0 {
                let hasPrice = quote?.last.map { $0 > 0 } ?? false
                next.trailing = Self.defaultTrailing(isPercent: !hasPrice, side: side, quote: quote, contract: contract, rule: rule)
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
                next.limitOffset = max(tick, OrderPriceGrid.snap(last * 0.001, increment: tick))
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
        accountId: AccountNumber,
        resolvedUnits: Int? = nil,
        quote: Quote? = nil,
        rule: PriceIncrementRule? = nil,
        status: IBOrderStatus = .submitted
    ) throws(DomainScopeError) -> Order {
        let levels = TicketCalculator.levels(for: self, quote: quote, rule: rule)
        let units = resolvedUnits ?? resolvedUnitCount(levels: levels)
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

        return try Order(
            orderId: orderId,
            accountId: accountId,
            contract: try routedContract(),
            comboLegs: comboLegs,
            side: side,
            orderType: orderType,
            totalQuantity: Decimal(units),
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

    /// The contract an order of this draft names: an order for the Early hour and the weekend alone stays on its own exchange (`HOURS-SPEC.md` §2), everything else stays where it is.
    internal func routedContract() throws(DomainScopeError) -> Contract {
        guard tradingHours == .earlyVenueOnly,
              rawTradingHoursKey == nil,
              !isOption,
              !isCombo,
              contract.isTradable,
              contract.exchange != "EARLY" else {
            return contract
        }
        return try Contract(
            conId: contract.conId,
            symbol: contract.symbol,
            name: contract.name,
            kind: contract.kind,
            currency: contract.currency,
            exchange: "EARLY",
            primaryExchange: contract.primaryExchange,
            option: contract.option,
            minTick: contract.minTick,
            marketRuleIds: contract.marketRuleIds,
            tradingHours: contract.tradingHours,
            liquidHours: contract.liquidHours,
            supportedOrderTypes: contract.supportedOrderTypes,
            industry: contract.industry,
            category: contract.category,
            subcategory: contract.subcategory,
            dividend: contract.dividend,
            earnings: contract.earnings,
            proxyETFSymbol: contract.proxyETFSymbol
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
        // The last price can be hours old: beside a bid or an ask it is never on the wrong side of it (A114).
        let raw = side == .buy
            ? quote.ask ?? [quote.last, quote.bid].compactMap(\.self).max()
            : quote.bid ?? [quote.last, quote.ask].compactMap(\.self).filter { $0 > 0 }.min()
        guard let raw, raw > 0 else { return nil }
        return OrderPriceGrid.snap(raw, contract: contract, rule: rule)
    }

    /// How far from `last` a stop, a trigger or a trail stands that Keel proposes: 1 %. An option moves more and has a wider spread: 10 %,
    /// and at least three times the spread (`REH-O34`).
    private static func proposedDistance(from last: Double, quote: Quote?, contract: Contract) -> Double {
        guard contract.kind == .option else { return last * 0.01 }
        guard let bid = quote?.bid, let ask = quote?.ask, bid >= 0, ask > bid else { return last * 0.1 }
        return max(last * 0.1, 3.0 * (ask - bid))
    }

    /// The trail of a new order. An option's is rounded up to a step; the stop of a sell always stays above zero.
    private static func defaultTrailing(
        isPercent: Bool, side: OrderSide, quote: Quote?, contract: Contract, rule: PriceIncrementRule?
    ) -> TrailingDistance {
        let isOption = contract.kind == .option
        guard let last = quote?.last, last > 0 else { return .percent(isOption ? 10 : 1) }
        let wanted = proposedDistance(from: last, quote: quote, contract: contract)
        if isPercent { return .percent(isOption ? min(90, (wanted / last * 100 - 1e-9).rounded(.up)) : 1) }
        let tick = OrderPriceGrid.increment(forPrice: last, contract: contract, rule: rule)
        guard isOption else { return .amount(max(tick, OrderPriceGrid.snap(wanted, increment: tick))) }
        let steps = max(1, (wanted / tick - 1e-9).rounded(.up))
        let most = side == .sell ? max(1, (last / tick + 1e-9).rounded(.down) - 1) : steps
        return .amount(OrderPriceGrid.snap(min(steps, most) * tick, increment: tick))
    }

    /// Stops default 1% from `last` (an option's 10%) and at least 3 price steps away from it, rounded away from the market (`D11`).
    public static func defaultStopPrice(
        side: OrderSide,
        quote: Quote?,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double? {
        guard let last = quote?.last, last > 0 else { return nil }
        let tick = OrderPriceGrid.increment(forPrice: last, contract: contract, rule: rule)
        if side == .buy {
            let candidate = last + max(proposedDistance(from: last, quote: quote, contract: contract), 3.0 * tick)
            return OrderPriceGrid.snapUp(candidate, contract: contract, rule: rule)
        } else {
            let candidate = max(tick, last - max(proposedDistance(from: last, quote: quote, contract: contract), 3.0 * tick))
            return OrderPriceGrid.snapDown(candidate, contract: contract, rule: rule)
        }
    }

    /// Touched triggers default 1% (an option's 10%) on the near side of `last` and at least 3 price steps away from it, rounded away from the market (`D11`).
    public static func defaultTriggerPrice(
        side: OrderSide,
        quote: Quote?,
        contract: Contract,
        rule: PriceIncrementRule? = nil
    ) -> Double? {
        guard let last = quote?.last, last > 0 else { return nil }
        let tick = OrderPriceGrid.increment(forPrice: last, contract: contract, rule: rule)
        if side == .buy {
            let candidate = max(tick, last - max(proposedDistance(from: last, quote: quote, contract: contract), 3.0 * tick))
            return OrderPriceGrid.snapDown(candidate, contract: contract, rule: rule)
        } else {
            let candidate = last + max(proposedDistance(from: last, quote: quote, contract: contract), 3.0 * tick)
            return OrderPriceGrid.snapUp(candidate, contract: contract, rule: rule)
        }
    }
}
