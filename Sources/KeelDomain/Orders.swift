import Foundation

/// Buy or sell side for orders, legs, and executions.
public enum OrderSide: String, Sendable, Hashable, Codable, CaseIterable {
    case buy = "BUY"
    case sell = "SELL"

    public init?(executionCode: String) {
        switch executionCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "BOT", "BUY":
            self = .buy
        case "SLD", "SELL":
            self = .sell
        default:
            return nil
        }
    }

    public var label: String {
        switch self {
        case .buy: return "Buy"
        case .sell: return "Sell"
        }
    }

    public var executionCode: String {
        switch self {
        case .buy: return "BOT"
        case .sell: return "SLD"
        }
    }

    public var opposite: OrderSide {
        switch self {
        case .buy: return .sell
        case .sell: return .buy
        }
    }
}

/// Time-in-force values supported by Keel's US stock and option order window.
public enum TimeInForce: String, Sendable, Hashable, Codable, CaseIterable {
    case day = "DAY"
    case gtc = "GTC"
    case ioc = "IOC"
    case fok = "FOK"
    case gtd = "GTD"
    case opg = "OPG"

    public var label: String {
        switch self {
        case .day: return "Day"
        case .gtc: return "Good till cancelled"
        case .ioc: return "Immediate or cancel"
        case .fok: return "Fill or kill"
        case .gtd: return "Good till date"
        case .opg: return "At the open"
        }
    }

    public var note: String {
        switch self {
        case .day: return "Cancelled at the end of today’s session."
        case .gtc: return "Stays until it fills or you cancel it."
        case .ioc: return "Fills what it can at once, cancels the rest."
        case .fok: return "Options only: fills in full at once or is cancelled."
        case .gtd: return "Stays until the date you choose."
        case .opg: return "Takes part in the opening auction only."
        }
    }

    /// FOK and OPG; IBKR takes an IOC outside regular hours (previews of 2026-12-22).
    public var excludesExtendedHours: Bool { self == .fok || self == .opg }

    public var isRegularHoursOnly: Bool {
        switch self {
        case .ioc, .fok, .opg:
            return true
        case .day, .gtc, .gtd:
            return false
        }
    }
}

/// IB wire order statuses mapped to Keel's plain-English display labels.
public enum IBOrderStatus: String, Sendable, Hashable, Codable, CaseIterable {
    case pendingSubmit = "PendingSubmit"
    case apiPending = "ApiPending"
    case preSubmitted = "PreSubmitted"
    case submitted = "Submitted"
    case pendingCancel = "PendingCancel"
    case preCancelled = "PreCancelled"
    case apiCancelled = "ApiCancelled"
    case cancelled = "Cancelled"
    case filled = "Filled"
    case inactive = "Inactive"

    public var displayLabel: String {
        switch self {
        case .pendingSubmit, .apiPending:
            return "Sending"
        case .preSubmitted:
            return "Held at IB"
        case .submitted:
            return "Working"
        case .pendingCancel, .preCancelled:
            return "Cancelling"
        case .apiCancelled, .cancelled:
            return "Cancelled"
        case .filled:
            return "Filled"
        case .inactive:
            return "Rejected"
        }
    }

    public var isWorking: Bool {
        switch self {
        case .pendingSubmit, .apiPending, .preSubmitted, .submitted, .pendingCancel, .preCancelled:
            return true
        case .apiCancelled, .cancelled, .filled, .inactive:
            return false
        }
    }

    public var isTerminal: Bool {
        !isWorking
    }
}

/// Individual leg of a multi-leg (`BAG`) option or stock-and-option combination order.
public struct ComboOrderLeg: Sendable, Hashable, Codable {
    public let conId: Int
    public let ratio: Int
    public let side: OrderSide
    public let exchange: String
    public let contract: Contract?
    public let perLegPrice: Double?

    public init(
        conId: Int,
        ratio: Int,
        side: OrderSide,
        exchange: String = "SMART",
        contract: Contract? = nil,
        perLegPrice: Double? = nil
    ) throws(DomainScopeError) {
        guard ratio > 0 else {
            throw .invalidQuantity("Combo leg ratio must be positive (got \(ratio)).")
        }
        if let contract, !contract.isTradable {
            throw .indexNotTradable(symbol: contract.symbol)
        }
        if let perLegPrice {
            guard perLegPrice.isFinite, abs(perLegPrice) < Double.greatestFiniteMagnitude / 2 else {
                throw .invalidPrice("Combo leg perLegPrice must be finite (got \(perLegPrice)).")
            }
        }
        self.conId = conId
        self.ratio = ratio
        self.side = side
        self.exchange = exchange.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.contract = contract
        self.perLegPrice = perLegPrice
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            conId: try container.decode(Int.self, forKey: .conId),
            ratio: try container.decode(Int.self, forKey: .ratio),
            side: try container.decode(OrderSide.self, forKey: .side),
            exchange: try container.decodeIfPresent(String.self, forKey: .exchange) ?? "SMART",
            contract: try container.decodeIfPresent(Contract.self, forKey: .contract),
            perLegPrice: try container.decodeIfPresent(Double.self, forKey: .perLegPrice)
        )
    }
}

/// Supported IB order condition kinds.
public enum OrderConditionKind: String, Sendable, Hashable, Codable, CaseIterable {
    case price
    case percent
    case time
    case volume
    case margin
}

/// Direction comparator for an IB order condition.
public enum OrderConditionOperator: String, Sendable, Hashable, Codable, CaseIterable {
    case above
    case below
}

/// Condition attached to an order for server-side send or cancel evaluation at IB.
public struct OrderConditionSpec: Sendable, Hashable, Codable {
    public let kind: OrderConditionKind
    public let `operator`: OrderConditionOperator
    public let symbol: String?
    public let conId: Int?
    public let exchange: String?
    public let threshold: Double?
    public let timeString: String?
    public let conjunctionIsAnd: Bool

    public init(
        kind: OrderConditionKind,
        operator: OrderConditionOperator,
        symbol: String? = nil,
        conId: Int? = nil,
        exchange: String? = nil,
        threshold: Double? = nil,
        timeString: String? = nil,
        conjunctionIsAnd: Bool = true
    ) {
        self.kind = kind
        self.operator = `operator`
        self.symbol = symbol?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.conId = conId
        self.exchange = exchange?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.threshold = threshold
        self.timeString = timeString
        self.conjunctionIsAnd = conjunctionIsAnd
    }
}

/// Immutable order record enforcing tradable US stock/ETF/option contracts and whole-unit quantities.
public struct Order: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let orderId: Int
    public let permId: Int?
    public let clientId: Int
    public let parentId: Int?
    public let parentPermId: Int?
    public let accountId: AccountNumber
    public let contract: Contract
    public let comboLegs: [ComboOrderLeg]
    public let side: OrderSide
    public let orderType: String
    public let totalQuantity: Decimal
    public let filledQuantity: Decimal
    public let limitPrice: Double?
    public let auxPrice: Double?
    public let trailingPercent: Double?
    public let trailStopPrice: Double?
    public let limitPriceOffset: Double?
    public let percentOffset: Double?
    public let averageFillPrice: Double?
    public let marketCapPrice: Double?
    public let tif: TimeInForce
    public let goodTillDate: String?
    public let goodAfterTime: String?
    /// The moment that `goodAfterTime` names, with its day, as IBKR sent it (`A84`).
    public let goodAfterMoment: Date?
    public let tradingHours: String
    public let outsideRth: Bool
    public let includeEarly: Bool
    public let displaySize: Int?
    public let allOrNone: Bool
    public let hidden: Bool
    public let sweepToFill: Bool
    public let discretionaryAmount: Double?
    public let triggerMethod: Int
    public let ocaGroup: String?
    public let ocaType: Int?
    public let transmit: Bool
    public let whatIf: Bool
    public let algoStrategy: String?
    public let algoParams: [String: String]
    public let conditions: [OrderConditionSpec]
    /// Whether the order also has a condition of a kind Keel has no words for. Another program set it; it is not in `conditions`.
    public let hasUnshownCondition: Bool
    public let conditionsCancelOrder: Bool
    public let conditionsIgnoreRth: Bool
    public let adjustedOrderType: String?
    public let adjustedTriggerPrice: Double?
    public let adjustedStopPrice: Double?
    public let adjustedStopLimitPrice: Double?
    public let adjustedTrailingAmount: Double?
    public let adjustableTrailingUnit: Int?
    public let orderRef: String?
    public private(set) var status: IBOrderStatus
    public private(set) var whyHeld: String?
    public private(set) var rejectReason: String?
    /// IBKR has put a cap on the price of this order (`mktCapPrice`, `A92`). `marketCapPrice` is the cap the person set.
    public private(set) var brokerPriceCap: Double?

    public init(
        id: String? = nil,
        orderId: Int,
        permId: Int? = nil,
        clientId: Int = 0,
        parentId: Int? = nil,
        parentPermId: Int? = nil,
        accountId: AccountNumber,
        contract: Contract,
        comboLegs: [ComboOrderLeg] = [],
        side: OrderSide,
        orderType: String,
        totalQuantity: Decimal? = nil,
        filledQuantity: Decimal = 0,
        limitPrice: Double? = nil,
        auxPrice: Double? = nil,
        trailingPercent: Double? = nil,
        trailStopPrice: Double? = nil,
        limitPriceOffset: Double? = nil,
        percentOffset: Double? = nil,
        averageFillPrice: Double? = nil,
        marketCapPrice: Double? = nil,
        tif: TimeInForce = .day,
        goodTillDate: String? = nil,
        goodAfterTime: String? = nil,
        goodAfterMoment: Date? = nil,
        tradingHours: String = "regular",
        outsideRth: Bool = false,
        includeEarly: Bool = false,
        displaySize: Int? = nil,
        allOrNone: Bool = false,
        hidden: Bool = false,
        sweepToFill: Bool = false,
        discretionaryAmount: Double? = nil,
        triggerMethod: Int = 0,
        ocaGroup: String? = nil,
        ocaType: Int? = nil,
        transmit: Bool = true,
        whatIf: Bool = false,
        algoStrategy: String? = nil,
        algoParams: [String: String] = [:],
        conditions: [OrderConditionSpec] = [],
        hasUnshownCondition: Bool = false,
        conditionsCancelOrder: Bool = false,
        conditionsIgnoreRth: Bool = false,
        adjustedOrderType: String? = nil,
        adjustedTriggerPrice: Double? = nil,
        adjustedStopPrice: Double? = nil,
        adjustedStopLimitPrice: Double? = nil,
        adjustedTrailingAmount: Double? = nil,
        adjustableTrailingUnit: Int? = nil,
        orderRef: String? = nil,
        status: IBOrderStatus = .submitted,
        whyHeld: String? = nil,
        rejectReason: String? = nil
    ) throws(DomainScopeError) {
        guard contract.isTradable else {
            throw .indexNotTradable(symbol: contract.symbol)
        }
        guard filledQuantity >= 0 else {
            throw .invalidQuantity("Order filledQuantity must be non-negative (got \(filledQuantity)).")
        }
        let resolvedTotalQuantity: Decimal
        if let explicitTotal = totalQuantity, explicitTotal > 0 {
            resolvedTotalQuantity = explicitTotal
        } else if (totalQuantity == nil || totalQuantity == 0) && filledQuantity > 0 {
            // IB `reqCompletedOrders` sends `filledQuantity` with no `totalQuantity` on filled orders (`GATEWAY-FACTS.md` §Real orders, `PLAN.md` T23 §2).
            resolvedTotalQuantity = filledQuantity
        } else {
            throw .invalidQuantity("Order totalQuantity must be at least 1 whole unit (got \(totalQuantity ?? 0)).")
        }
        guard filledQuantity <= resolvedTotalQuantity else {
            throw .invalidQuantity("Order filledQuantity (\(filledQuantity)) must lie within 0...\(resolvedTotalQuantity).")
        }
        let normalizedType = orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedType.isEmpty else {
            throw .invalidPrice("Order type must not be empty.")
        }
        if let displaySize, displaySize < 0 {
            throw .invalidQuantity("Order displaySize must be non-negative (got \(displaySize)).")
        }
        let priceChecks: [(String, Double?)] = [
            ("limitPrice", limitPrice),
            ("auxPrice", auxPrice),
            ("trailingPercent", trailingPercent),
            ("trailStopPrice", trailStopPrice),
            ("limitPriceOffset", limitPriceOffset),
            ("percentOffset", percentOffset),
            ("averageFillPrice", averageFillPrice),
            ("marketCapPrice", marketCapPrice),
            ("discretionaryAmount", discretionaryAmount),
            ("adjustedTriggerPrice", adjustedTriggerPrice),
            ("adjustedStopPrice", adjustedStopPrice),
            ("adjustedStopLimitPrice", adjustedStopLimitPrice),
            ("adjustedTrailingAmount", adjustedTrailingAmount)
        ]
        for (field, candidate) in priceChecks {
            if let candidate {
                guard candidate.isFinite, abs(candidate) < Double.greatestFiniteMagnitude / 2 else {
                    throw .invalidPrice("Order \(field) must be finite (got \(candidate)).")
                }
            }
        }

        self.id = id ?? "order-\(orderId)"
        self.orderId = orderId
        self.permId = (permId == 0) ? nil : permId
        self.clientId = clientId
        self.parentId = (parentId == 0) ? nil : parentId
        self.parentPermId = (parentPermId == 0) ? nil : parentPermId
        self.accountId = accountId
        self.contract = contract
        self.comboLegs = comboLegs
        self.side = side
        self.orderType = normalizedType
        self.totalQuantity = resolvedTotalQuantity
        self.filledQuantity = filledQuantity
        self.limitPrice = limitPrice
        self.auxPrice = auxPrice
        self.trailingPercent = trailingPercent
        self.trailStopPrice = trailStopPrice
        self.limitPriceOffset = limitPriceOffset
        self.percentOffset = percentOffset
        self.averageFillPrice = averageFillPrice
        self.marketCapPrice = marketCapPrice
        self.tif = tif
        self.goodTillDate = goodTillDate
        self.goodAfterTime = goodAfterTime
        self.goodAfterMoment = goodAfterMoment
        self.tradingHours = tradingHours
        self.outsideRth = outsideRth
        self.includeEarly = includeEarly
        self.displaySize = displaySize
        self.allOrNone = allOrNone
        self.hidden = hidden
        self.sweepToFill = sweepToFill
        self.discretionaryAmount = discretionaryAmount
        self.triggerMethod = triggerMethod
        self.ocaGroup = ocaGroup
        self.ocaType = ocaType
        self.transmit = transmit
        self.whatIf = whatIf
        self.algoStrategy = algoStrategy
        self.algoParams = algoParams
        self.conditions = conditions
        self.hasUnshownCondition = hasUnshownCondition
        self.conditionsCancelOrder = conditionsCancelOrder
        self.conditionsIgnoreRth = conditionsIgnoreRth
        self.adjustedOrderType = adjustedOrderType
        self.adjustedTriggerPrice = adjustedTriggerPrice
        self.adjustedStopPrice = adjustedStopPrice
        self.adjustedStopLimitPrice = adjustedStopLimitPrice
        self.adjustedTrailingAmount = adjustedTrailingAmount
        self.adjustableTrailingUnit = adjustableTrailingUnit
        self.orderRef = orderRef
        self.status = status
        self.whyHeld = whyHeld
        self.rejectReason = rejectReason
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: try container.decode(String.self, forKey: .id),
            orderId: try container.decode(Int.self, forKey: .orderId),
            permId: try container.decodeIfPresent(Int.self, forKey: .permId),
            clientId: try container.decode(Int.self, forKey: .clientId),
            parentId: try container.decodeIfPresent(Int.self, forKey: .parentId),
            parentPermId: try container.decodeIfPresent(Int.self, forKey: .parentPermId),
            accountId: try container.decode(AccountNumber.self, forKey: .accountId),
            contract: try container.decode(Contract.self, forKey: .contract),
            comboLegs: try container.decodeIfPresent([ComboOrderLeg].self, forKey: .comboLegs) ?? [],
            side: try container.decode(OrderSide.self, forKey: .side),
            orderType: try container.decode(String.self, forKey: .orderType),
            totalQuantity: try container.decodeIfPresent(Decimal.self, forKey: .totalQuantity),
            filledQuantity: try container.decodeIfPresent(Decimal.self, forKey: .filledQuantity) ?? 0,
            limitPrice: try container.decodeIfPresent(Double.self, forKey: .limitPrice),
            auxPrice: try container.decodeIfPresent(Double.self, forKey: .auxPrice),
            trailingPercent: try container.decodeIfPresent(Double.self, forKey: .trailingPercent),
            trailStopPrice: try container.decodeIfPresent(Double.self, forKey: .trailStopPrice),
            limitPriceOffset: try container.decodeIfPresent(Double.self, forKey: .limitPriceOffset),
            percentOffset: try container.decodeIfPresent(Double.self, forKey: .percentOffset),
            averageFillPrice: try container.decodeIfPresent(Double.self, forKey: .averageFillPrice),
            marketCapPrice: try container.decodeIfPresent(Double.self, forKey: .marketCapPrice),
            tif: try container.decode(TimeInForce.self, forKey: .tif),
            goodTillDate: try container.decodeIfPresent(String.self, forKey: .goodTillDate),
            goodAfterTime: try container.decodeIfPresent(String.self, forKey: .goodAfterTime),
            goodAfterMoment: try container.decodeIfPresent(Date.self, forKey: .goodAfterMoment),
            tradingHours: try container.decodeIfPresent(String.self, forKey: .tradingHours) ?? "regular",
            outsideRth: try container.decodeIfPresent(Bool.self, forKey: .outsideRth) ?? false,
            includeEarly: try container.decodeIfPresent(Bool.self, forKey: .includeEarly) ?? false,
            displaySize: try container.decodeIfPresent(Int.self, forKey: .displaySize),
            allOrNone: try container.decodeIfPresent(Bool.self, forKey: .allOrNone) ?? false,
            hidden: try container.decodeIfPresent(Bool.self, forKey: .hidden) ?? false,
            sweepToFill: try container.decodeIfPresent(Bool.self, forKey: .sweepToFill) ?? false,
            discretionaryAmount: try container.decodeIfPresent(Double.self, forKey: .discretionaryAmount),
            triggerMethod: try container.decodeIfPresent(Int.self, forKey: .triggerMethod) ?? 0,
            ocaGroup: try container.decodeIfPresent(String.self, forKey: .ocaGroup),
            ocaType: try container.decodeIfPresent(Int.self, forKey: .ocaType),
            transmit: try container.decodeIfPresent(Bool.self, forKey: .transmit) ?? true,
            whatIf: try container.decodeIfPresent(Bool.self, forKey: .whatIf) ?? false,
            algoStrategy: try container.decodeIfPresent(String.self, forKey: .algoStrategy),
            algoParams: try container.decodeIfPresent([String: String].self, forKey: .algoParams) ?? [:],
            conditions: try container.decodeIfPresent([OrderConditionSpec].self, forKey: .conditions) ?? [],
            hasUnshownCondition: try container.decodeIfPresent(Bool.self, forKey: .hasUnshownCondition) ?? false,
            conditionsCancelOrder: try container.decodeIfPresent(Bool.self, forKey: .conditionsCancelOrder) ?? false,
            conditionsIgnoreRth: try container.decodeIfPresent(Bool.self, forKey: .conditionsIgnoreRth) ?? false,
            adjustedOrderType: try container.decodeIfPresent(String.self, forKey: .adjustedOrderType),
            adjustedTriggerPrice: try container.decodeIfPresent(Double.self, forKey: .adjustedTriggerPrice),
            adjustedStopPrice: try container.decodeIfPresent(Double.self, forKey: .adjustedStopPrice),
            adjustedStopLimitPrice: try container.decodeIfPresent(Double.self, forKey: .adjustedStopLimitPrice),
            adjustedTrailingAmount: try container.decodeIfPresent(Double.self, forKey: .adjustedTrailingAmount),
            adjustableTrailingUnit: try container.decodeIfPresent(Int.self, forKey: .adjustableTrailingUnit),
            orderRef: try container.decodeIfPresent(String.self, forKey: .orderRef),
            status: try container.decode(IBOrderStatus.self, forKey: .status),
            whyHeld: try container.decodeIfPresent(String.self, forKey: .whyHeld),
            rejectReason: try container.decodeIfPresent(String.self, forKey: .rejectReason)
        )
        brokerPriceCap = try container.decodeIfPresent(Double.self, forKey: .brokerPriceCap)
    }

    public var remainingQuantity: Decimal {
        max(0, totalQuantity - filledQuantity)
    }

    public var isCombo: Bool {
        !comboLegs.isEmpty
    }

    public var tradingHoursChoice: TradingHoursChoice? {
        TradingHoursChoice(rawValue: tradingHours)
    }

    /// Effective `TradingHoursChoice` derived from `tradingHours`, `outsideRth`, and `includeEarly`.
    public var effectiveTradingHoursChoice: TradingHoursChoice {
        OrderValidator.inferTradingHours(of: self).choice
    }

    /// True when this order is permitted to work outside regular trading hours (`outsideRth` or `includeEarly`).
    public var worksOutsideRegularHours: Bool {
        if isCombo { return false }
        return effectiveTradingHoursChoice != .regular
    }

    /// True when this order works in regular trading hours only.
    public var worksRegularHoursOnly: Bool {
        !worksOutsideRegularHours
    }

    // MARK: - Type-Gated Price Accessors (`GATEWAY-FACTS.md` §Real orders)

    /// Limit price read strictly when `orderType` uses a limit price (`LMT`, `LOC`, `STP LMT`, `LIT`, `TRAIL LIMIT`, `SNAP MID`, `SNAP MKT`, or `BAG LMT`).
    public var relevantLimitPrice: Double? {
        let upper = orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch upper {
        case "LMT", "LMT+OPG", "LOC", "STP LMT", "LIT", "TRAIL LIMIT", "SNAP MID", "SNAP MKT":
            return limitPrice
        default:
            return isCombo && upper == "LMT" ? limitPrice : nil
        }
    }

    /// Price cap read strictly when `orderType` is `MIDPRICE` or `REL`.
    public var relevantPriceCap: Double? {
        switch orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "MIDPRICE", "REL":
            return marketCapPrice ?? limitPrice
        default:
            return nil
        }
    }

    /// Stop price read strictly when `orderType` is `STP` or `STP LMT` (never reading a spurious `lmtPrice` on `STP`).
    public var relevantStopPrice: Double? {
        switch orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "STP", "STP LMT":
            return auxPrice
        default:
            return nil
        }
    }

    /// Trigger price read strictly when `orderType` is `MIT` or `LIT`.
    public var relevantTriggerPrice: Double? {
        switch orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "MIT", "LIT":
            return auxPrice
        default:
            return nil
        }
    }

    /// Trailing stop/trigger price read strictly when `orderType` is `TRAIL`, `TRAIL LIMIT`, or `TRAIL MIT` (never reading a spurious `trailStopPrice` on `MKT`, `LMT`, or `STP`).
    public var relevantTrailStopPrice: Double? {
        switch orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "TRAIL", "TRAIL LIMIT", "TRAIL MIT":
            return trailStopPrice
        default:
            return nil
        }
    }

    /// Primary stop or trigger level when `orderType` is a trigger-held type (`STP`, `STP LMT`, `MIT`, `LIT`, `TRAIL`, `TRAIL LIMIT`, `TRAIL MIT`).
    public var primaryTriggerLevel: Double? {
        relevantStopPrice ?? relevantTriggerPrice ?? relevantTrailStopPrice
    }

    /// True when `orderType` is a protective stop or trailing-stop order (`STP`, `STP LMT`, `TRAIL`, `TRAIL LIMIT`; excludes profit-taking `TRAIL MIT`).
    public var isProtectiveStopOrder: Bool {
        switch orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "STP", "STP LMT", "TRAIL", "TRAIL LIMIT":
            return true
        default:
            return false
        }
    }

    /// True when `orderType` waits at IB for a stop or touch trigger price (`STP`, `STP LMT`, `TRAIL`, `TRAIL LIMIT`, `TRAIL MIT`, `MIT`, `LIT`).
    public var isTriggerHeldOrder: Bool {
        switch orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "STP", "STP LMT", "TRAIL", "TRAIL LIMIT", "TRAIL MIT", "MIT", "LIT":
            return true
        default:
            return false
        }
    }

    /// What a capped price means, for the row of the order and for its preview.
    public var priceCapSentence: String? {
        brokerPriceCap.map { "IBKR capped this order\u{2019}s price at \(KeelFormat.price($0, isOption: contract.kind == .option)); it may not fill" }
    }

    /// This order with the cap IBKR put on its price, or without one.
    public func capped(at price: Double?) -> Order {
        var order = self
        order.brokerPriceCap = price
        return order
    }

    /// This order at its end: nothing holds it any more, and a refusal has its reason.
    internal func ended(as status: IBOrderStatus, rejectReason: String? = nil) -> Order {
        var order = self
        order.status = status
        order.whyHeld = nil
        order.brokerPriceCap = nil
        order.rejectReason = rejectReason ?? self.rejectReason
        return order
    }

    /// Evaluates why this order is waiting if it is not yet active on the market (`nil` when already active, cancelling, or finished; `PLAN.md` T23 §4).
    public func waitingReason(
        now: Date,
        schedule: SessionSchedule? = nil
    ) -> OrderWaitingReason? {
        OrderWaitingReason.evaluate(for: self, now: now, schedule: schedule)
    }
}

// MARK: - Finished Orders (`KeelBroker.completedOrders()`, `PLAN.md` T23 §1–2)

/// Outcome classification of a finished order reported by `KeelBroker.completedOrders()` (`GATEWAY-FACTS.md` §Real orders, `PLAN.md` T23 §2).
public enum CompletedOrderOutcome: String, Sendable, Hashable, Codable, CaseIterable {
    case filled
    case cancelled
    case rejected
    case expired

    public var label: String {
        switch self {
        case .filled: return "Filled"
        case .cancelled: return "Cancelled"
        case .rejected: return "Rejected"
        case .expired: return "Expired"
        }
    }

    /// Infers the finished-order outcome from IB's `OrderState.status` and `completedStatus` text.
    public static func infer(status: IBOrderStatus, statusText: String) -> CompletedOrderOutcome {
        let lower = statusText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if status == .filled || lower.hasPrefix("filled") {
            return .filled
        }
        if status == .inactive || lower.contains("reject") {
            return .rejected
        }
        if lower.contains("expir") {
            return .expired
        }
        return .cancelled
    }
}

public typealias FinishedOrderOutcome = CompletedOrderOutcome

/// Finished order record returned by `KeelBroker.completedOrders()` (`GATEWAY-FACTS.md` §Real orders, `PLAN.md` T23 §1–2).
///
/// Carries the `Order`, the timestamp it finished (`completedAt`), the `outcome` (`filled`, `cancelled`, `rejected`, `expired`),
/// and the broker's own completion words (`statusText`, e.g. `"Cancelled by Trader"`, `"Filled Size: 1"`).
public struct CompletedOrder: Sendable, Hashable, Codable, Identifiable {
    /// Verbatim sentence accompanying the `Cancelled` list (`ANSWERS.md`, `PLAN.md` T23 §1).
    public static let cancelledTodayOnlySentence =
        "Cancelled orders come from IBKR and cover today only."
    public static let expiredWithItsDay = "Expired at the end of the day (DAY order)"
    public static let expiredOnItsDate = "Expired (Good-Till-Date reached)"

    public let order: Order
    public let completedAt: Date?
    public let outcome: CompletedOrderOutcome
    public let statusText: String

    public init(
        order: Order,
        completedAt: Date? = nil,
        outcome: CompletedOrderOutcome? = nil,
        statusText: String = ""
    ) {
        self.order = order
        self.completedAt = completedAt
        let trimmedWords = statusText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.statusText = trimmedWords
        self.outcome = outcome ?? CompletedOrderOutcome.infer(status: order.status, statusText: trimmedWords)
    }

    public var id: String { order.id }
    /// Alias for `completedAt` ("the time it finished").
    public var finishedAt: Date? { completedAt }
    /// Alias for `statusText` ("the broker's own words").
    public var brokerWords: String { statusText }
}

public typealias FinishedOrder = CompletedOrder

// MARK: - Order Waiting Reasons, Stop-Gap Warnings, and Order Groups (`PLAN.md` T23 §4–5)

/// Structured cause explaining why a working order is not yet active on the market (`GATEWAY-FACTS.md` §Real orders, `PLAN.md` T23 §4).
public enum OrderWaitingCause: Sendable, Hashable, Codable {
    /// `whyHeld` includes `child`: held until the parent entry order fills.
    case entryFill
    /// `whyHeld` includes `trigger` (or trigger-held `PreSubmitted` order): waits for its stop or touch trigger price.
    case triggerPrice(Double?)
    /// `whyHeld` includes `locate`: IBKR is locating shares to borrow.
    case shortLocate
    /// `PreSubmitted` outside the order's active trading hours (when IB sends no `whyHeld`): names the next open from `SessionSchedule`.
    case nextOpen(EasternWallTime)
    /// Held at IBKR until server-side order conditions are satisfied.
    case condition
    /// Held at IBKR by a condition of a kind Keel does not show (`Order.hasUnshownCondition`).
    case unshownCondition
    /// Held at IBKR until `goodAfterTime`.
    case goodAfterTime(String)
    /// Opening (`OPG`) or closing (`MOC`/`LOC`) auction order waiting for its auction.
    case auction(OrderAuctionKind, EasternWallTime)
    /// `PendingSubmit` or `ApiPending`: order is being transmitted to IBKR.
    case sending
    /// `whyHeld` is `unconfirmed`, a word of Keel's own: the order left some seconds ago and IBKR has not said anything about it (A95).
    case unconfirmed
    /// Fallback for any other `whyHeld` token or uncategorized `PreSubmitted` hold.
    case other(String)
}

/// Waiting reason attached to every working order that is not active yet (`PLAN.md` T23 §4).
public struct OrderWaitingReason: Sendable, Hashable, Codable {
    public let causes: [OrderWaitingCause]
    public let text: String

    public init(causes: [OrderWaitingCause], text: String) {
        self.causes = causes
        self.text = text
    }

    public var waitsForEntry: Bool {
        causes.contains(.entryFill)
    }

    public var waitsForTrigger: Bool {
        causes.contains {
            if case .triggerPrice = $0 { return true }
            return false
        }
    }

    /// Whether it waits for conditions, a time or an auction: it does not work then, though its hours are open.
    public var isHeldInItsHours: Bool {
        causes.contains {
            switch $0 {
            case .condition, .goodAfterTime, .auction: true
            default: false
            }
        }
    }

    public var triggerPrice: Double? {
        for cause in causes {
            if case .triggerPrice(let px) = cause {
                return px
            }
        }
        return nil
    }

    public var waitsForLocate: Bool {
        causes.contains(.shortLocate)
    }

    public var nextOpen: EasternWallTime? {
        for cause in causes {
            if case .nextOpen(let wall) = cause {
                return wall
            }
        }
        return nil
    }

    /// Splits an IB `whyHeld` string (e.g. `"child,trigger"`) into normalized lowercase tokens.
    public static func parseWhyHeldTokens(_ whyHeld: String?) -> [String] {
        guard let whyHeld else { return [] }
        return whyHeld
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
    }

    /// True when `whyHeld` includes `"child"` (e.g. `"child"` or `"child,trigger"`).
    public static func hasChildHold(_ whyHeld: String?) -> Bool {
        parseWhyHeldTokens(whyHeld).contains("child")
    }

    /// Computes the waiting reason for `order` at `now` (`nil` if `order` is already active, cancelling, or terminal).
    public static func evaluate(
        for order: Order,
        now: Date,
        schedule: SessionSchedule? = nil
    ) -> OrderWaitingReason? {
        guard order.status.isWorking,
              order.status != .pendingCancel,
              order.status != .preCancelled else {
            return nil
        }

        let tokens = parseWhyHeldTokens(order.whyHeld)
        if order.status == .submitted && tokens.isEmpty {
            // A Day order whose time is still to come does not work yet, whatever its status says.
            guard order.tif == .day, let time = order.goodAfterTime, TypedTime.moment(of: time, now: now).map({ $0 > now }) == true else {
                return nil
            }
        }

        let resolvedSchedule = schedule ?? order.contract.sessionSchedule()

        if !tokens.isEmpty {
            var causes: [OrderWaitingCause] = []
            for token in tokens {
                switch token {
                case "child":
                    if !causes.contains(.entryFill) {
                        causes.append(.entryFill)
                    }
                case "trigger":
                    let cause = OrderWaitingCause.triggerPrice(order.primaryTriggerLevel)
                    if !causes.contains(cause) {
                        causes.append(cause)
                    }
                case "locate":
                    if !causes.contains(.shortLocate) {
                        causes.append(.shortLocate)
                    }
                case unconfirmedToken:
                    causes.append(.unconfirmed)
                case "condition":
                    let cause: OrderWaitingCause = order.hasUnshownCondition ? .unshownCondition : .condition
                    if !causes.contains(cause) {
                        causes.append(cause)
                    }
                case "goodaftertime":
                    let gat = order.goodAfterTime ?? ""
                    let cause = OrderWaitingCause.goodAfterTime(gat)
                    if !causes.contains(cause) {
                        causes.append(cause)
                    }
                default:
                    let cause = OrderWaitingCause.other(token)
                    if !causes.contains(cause) {
                        causes.append(cause)
                    }
                }
            }
            return OrderWaitingReason(
                causes: causes,
                text: formatText(for: causes, of: order, now: now, schedule: resolvedSchedule)
            )
        }

        // `whyHeld` is empty: inspect conditions, `goodAfterTime`, trading hours, auctions, and trigger types.
        if order.status == .pendingSubmit || order.status == .apiPending {
            let causes: [OrderWaitingCause] = [.sending]
            return OrderWaitingReason(
                causes: causes,
                text: formatText(for: causes, of: order, now: now, schedule: resolvedSchedule)
            )
        }

        if (order.hasUnshownCondition || !order.conditions.isEmpty) && !order.conditionsCancelOrder {
            let causes: [OrderWaitingCause] = [order.hasUnshownCondition ? .unshownCondition : .condition]
            return OrderWaitingReason(
                causes: causes,
                text: formatText(for: causes, of: order, now: now, schedule: resolvedSchedule)
            )
        }

        if let gat = order.goodAfterTime?.trimmingCharacters(in: .whitespacesAndNewlines), !gat.isEmpty {
            let causes: [OrderWaitingCause] = [.goodAfterTime(gat)]
            return OrderWaitingReason(
                causes: causes,
                text: formatText(for: causes, of: order, now: now, schedule: resolvedSchedule)
            )
        }

        if let entryId = order.menuEntryId,
           let auctionTiming = OrderDescriber.auctionTiming(for: entryId, now: now, schedule: resolvedSchedule),
           let auctionMinute = KeelLabelRawParser.parseMinuteET(in: auctionTiming.timeLabel) {
            let wall = EasternWallTime(calendarDate: auctionTiming.tradeDate, minuteOfDay: auctionMinute)
            let causes: [OrderWaitingCause] = [.auction(auctionTiming.kind, wall)]
            return OrderWaitingReason(
                causes: causes,
                text: formatText(for: causes, of: order, now: now, schedule: resolvedSchedule)
            )
        }

        let currentSession = resolvedSchedule.session(at: now)
        let choice = order.effectiveTradingHoursChoice
        let requiresRegularSession = order.worksRegularHoursOnly || order.fillingHours == .regular
            || (order.menuEntryId?.entry.isRegularHoursOnly == true)
        if requiresRegularSession {
            if currentSession != .regular {
                let openWall = resolvedSchedule.nextOpen(for: .regular, from: now)
                let causes: [OrderWaitingCause] = [.nextOpen(openWall)]
                return OrderWaitingReason(
                    causes: causes,
                    text: formatText(for: causes, of: order, now: now, schedule: resolvedSchedule)
                )
            }
        } else if !choice.covers(currentSession) {
            let openWall = resolvedSchedule.nextOpen(for: choice, from: now)
            let causes: [OrderWaitingCause] = [.nextOpen(openWall)]
            return OrderWaitingReason(
                causes: causes,
                text: formatText(for: causes, of: order, now: now, schedule: resolvedSchedule)
            )
        }

        if order.isTriggerHeldOrder {
            let causes: [OrderWaitingCause] = [.triggerPrice(order.primaryTriggerLevel)]
            return OrderWaitingReason(
                causes: causes,
                text: formatText(for: causes, of: order, now: now, schedule: resolvedSchedule)
            )
        }

        let causes: [OrderWaitingCause] = [.other(order.status.rawValue)]
        return OrderWaitingReason(
            causes: causes,
            text: formatText(for: causes, of: order, now: now, schedule: resolvedSchedule)
        )
    }

    private static func formatText(
        for causes: [OrderWaitingCause],
        of order: Order,
        now: Date,
        schedule: SessionSchedule
    ) -> String {
        let isOption = order.contract.kind == .option
        let nowDay = EasternWallTime(date: now).calendarDate
        func openPhrase(_ target: EasternWallTime) -> String {
            if target.calendarDate == nowDay {
                return "\(target.timeLabel) ET"
            }
            if target.calendarDate == nowDay.addingCalendarDays(1) && schedule.isTradingDay(target.calendarDate) {
                return "\(target.timeLabel) ET tomorrow"
            }
            return "\(target.calendarDate.weekday.fullName) \(target.timeLabel) ET"
        }

        if causes.count == 2,
           causes[0] == .entryFill,
           case .triggerPrice(let px) = causes[1] {
            if let px {
                return "Waits for the entry to fill, then for its trigger price (\(KeelFormat.price(px, isOption: isOption)))."
            }
            return "Waits for the entry to fill, then for its trigger price."
        }

        // Conditions and a time say together what the order waits for (`REH-O22`).
        let conditions = order.conditions.isEmpty || !causes.contains(.condition) ? nil : OrderDescriber.awaited(by: order, now: now)
        let parts = causes.compactMap { cause -> String? in
            switch cause {
            case .condition where conditions != nil:
                return conditions.map { "Waits for \($0)" }
            case .goodAfterTime where conditions != nil:
                return nil
            case .entryFill:
                return "Waits for the entry to fill"
            case .triggerPrice(let px):
                if let px {
                    return "Waits for its trigger price (\(KeelFormat.price(px, isOption: isOption)))"
                }
                return "Waits for its trigger price"
            case .shortLocate:
                return "Shares to borrow are being located"
            case .nextOpen(let wall):
                return "Waits for \(openPhrase(wall))"
            case .condition:
                return "Waits for its order condition"
            case .unshownCondition:
                return "Waits for a condition Keel does not show"
            case .goodAfterTime(let gat):
                return gat.isEmpty ? "Waits for its start time" : "Waits until \(gat) ET"
            case .auction(let kind, let wall):
                let name = (kind == .opening) ? "opening" : "closing"
                return "Waits for the \(name) auction (\(openPhrase(wall)))"
            case .sending:
                return "On its way to IBKR"
            case .unconfirmed:
                return "IBKR has not confirmed it yet"
            case .other:
                return "Held at IBKR"
            }
        }
        return parts.joined(separator: "; ") + "."
    }
}

/// Warning carried by a regular-hours-only stop order attached to an entry order that also works outside regular hours (`GATEWAY-FACTS.md` §Real orders, `PLAN.md` T23 §5).
public struct StopProtectionGapWarning: Sendable, Hashable, Codable {
    public let nextRegularOpen: EasternWallTime
    public let regularOpenMinuteET: Int
    public let regularOpenTimeLabel: String
    public let text: String

    public init(nextRegularOpen: EasternWallTime) {
        let normalizedMinute = ((nextRegularOpen.minuteOfDay % 1_440) + 1_440) % 1_440
        let label = KeelFormat.timeOfDay(minute: normalizedMinute)
        self.nextRegularOpen = nextRegularOpen
        self.regularOpenMinuteET = normalizedMinute
        self.regularOpenTimeLabel = label
        self.text = "This stop works in regular hours only. If the entry fills before \(label) ET, nothing protects it until then."
    }

    /// Evaluates whether `stopOrder` leaves an unprotected outside-RTH gap when attached to `entryOrder`.
    public static func evaluate(
        stopOrder: Order,
        entryOrder: Order,
        now: Date,
        schedule: SessionSchedule? = nil
    ) -> StopProtectionGapWarning? {
        guard stopOrder.isProtectiveStopOrder,
              stopOrder.worksRegularHoursOnly,
              entryOrder.worksOutsideRegularHours else {
            return nil
        }
        let resolvedSchedule = schedule
            ?? stopOrder.contract.sessionSchedule()
        let nextRegOpen = resolvedSchedule.nextOpen(for: .regular, from: now)
        return StopProtectionGapWarning(nextRegularOpen: nextRegOpen)
    }
}

/// Role of an order within an `OrderGroup` (`PLAN.md` T23 §4).
public enum OrderGroupRole: String, Sendable, Hashable, Codable, CaseIterable {
    case entry
    case target
    case stop

    fileprivate var sortRank: Int {
        switch self {
        case .entry: return 0
        case .target: return 1
        case .stop: return 2
        }
    }
}

/// Annotated member of an `OrderGroup` pairing an `Order` with its `role`, `waitingReason`, and optional `stopGapWarning` (`PLAN.md` T23 §4–5).
public struct OrderGroupMember: Sendable, Hashable, Codable, Identifiable {
    public let order: Order
    public let role: OrderGroupRole
    public let waitingReason: OrderWaitingReason?
    public let stopGapWarning: StopProtectionGapWarning?

    public init(
        order: Order,
        role: OrderGroupRole,
        waitingReason: OrderWaitingReason? = nil,
        stopGapWarning: StopProtectionGapWarning? = nil
    ) {
        self.order = order
        self.role = role
        self.waitingReason = waitingReason
        self.stopGapWarning = stopGapWarning
    }

    public var id: String { order.id }

    /// True when the order is live on the market without an active hold.
    public var isActive: Bool {
        waitingReason == nil && order.status == .submitted
    }
}

/// Bracket, OCA, or standalone order group arranging shared-entry and OCA orders in `entry`, `target`, `stop` order (`PLAN.md` T23 §4–5).
public struct OrderGroup: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let contract: Contract
    public let members: [OrderGroupMember]
    /// True when this group links multiple orders or carries parent/OCA linkage (`parentId`, `parentPermId`, or `ocaGroup`).
    public let isLinkedGroup: Bool

    public init(
        id: String,
        contract: Contract,
        members: [OrderGroupMember],
        isLinkedGroup: Bool
    ) {
        self.id = id
        self.contract = contract
        self.members = members
        self.isLinkedGroup = isLinkedGroup
    }

    public var entry: OrderGroupMember? {
        members.first { $0.role == .entry }
    }

    public var target: OrderGroupMember? {
        members.first { $0.role == .target }
    }

    public var targets: [OrderGroupMember] {
        members.filter { $0.role == .target }
    }

    public var stop: OrderGroupMember? {
        members.first { $0.role == .stop }
    }

    public var stops: [OrderGroupMember] {
        members.filter { $0.role == .stop }
    }

    public var orders: [Order] {
        members.map(\.order)
    }

    public var stopGapWarning: StopProtectionGapWarning? {
        members.compactMap(\.stopGapWarning).first
    }

    private struct ClientOrderKey: Hashable {
        let clientId: Int
        let orderId: Int
    }

    /// Groups orders that share an entry (`parentId` of the same `clientId`, or `parentPermId` / parent `permId`) or an `ocaGroup`,
    /// whoever placed them, ordering members as `entry`, `target`, `stop` and computing waiting reasons and stop-gap warnings (`PLAN.md` T23 §4–5).
    public static func group(
        _ orders: [Order],
        now: Date,
        schedulesByContractId: [String: SessionSchedule] = [:]
    ) -> [OrderGroup] {
        guard !orders.isEmpty else { return [] }

        var parent = Array(0..<orders.count)
        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r {
                r = parent[r]
            }
            var cur = x
            while parent[cur] != r {
                let next = parent[cur]
                parent[cur] = r
                cur = next
            }
            return r
        }
        func unite(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb {
                if ra < rb {
                    parent[rb] = ra
                } else {
                    parent[ra] = rb
                }
            }
        }

        var indexByClientOrderId: [ClientOrderKey: Int] = [:]
        var indexByPermId: [Int: Int] = [:]
        var firstChildByClientParentId: [ClientOrderKey: Int] = [:]
        var firstChildByParentPermId: [Int: Int] = [:]
        var firstIndexByOcaGroup: [String: Int] = [:]

        for (idx, ord) in orders.enumerated() {
            if ord.orderId != 0 {
                let key = ClientOrderKey(clientId: ord.clientId, orderId: ord.orderId)
                if let prev = indexByClientOrderId[key] {
                    unite(prev, idx)
                } else {
                    indexByClientOrderId[key] = idx
                }
            }
            if let perm = ord.permId, perm != 0 {
                if let prev = indexByPermId[perm] {
                    unite(prev, idx)
                } else {
                    indexByPermId[perm] = idx
                }
            }
        }

        for (idx, ord) in orders.enumerated() {
            if let pid = ord.parentId, pid != 0 {
                let pKey = ClientOrderKey(clientId: ord.clientId, orderId: pid)
                if let parentIdx = indexByClientOrderId[pKey] {
                    unite(parentIdx, idx)
                }
                if let firstSibling = firstChildByClientParentId[pKey] {
                    unite(firstSibling, idx)
                } else {
                    firstChildByClientParentId[pKey] = idx
                }
            }
            if let pPerm = ord.parentPermId, pPerm != 0 {
                if let parentIdx = indexByPermId[pPerm] {
                    unite(parentIdx, idx)
                }
                if let firstSibling = firstChildByParentPermId[pPerm] {
                    unite(firstSibling, idx)
                } else {
                    firstChildByParentPermId[pPerm] = idx
                }
            }
            if let rawOca = ord.ocaGroup?.trimmingCharacters(in: .whitespacesAndNewlines), !rawOca.isEmpty {
                if let firstOca = firstIndexByOcaGroup[rawOca] {
                    unite(firstOca, idx)
                } else {
                    firstIndexByOcaGroup[rawOca] = idx
                }
                // IB sets `ocaGroup` on bracket children to the parent entry's `permId` string (`GATEWAY-FACTS.md` §Real orders).
                if let ocaPerm = Int(rawOca), ocaPerm != 0,
                   let parentIdx = indexByPermId[ocaPerm],
                   orders[parentIdx].contract.id == ord.contract.id {
                    unite(parentIdx, idx)
                }
            }
        }

        var orderedRoots: [Int] = []
        var indicesByRoot: [Int: [Int]] = [:]
        for idx in orders.indices {
            let root = find(idx)
            if indicesByRoot[root] == nil {
                orderedRoots.append(root)
            }
            indicesByRoot[root, default: []].append(idx)
        }

        return orderedRoots.compactMap { root -> OrderGroup? in
            guard let memberIndices = indicesByRoot[root], !memberIndices.isEmpty else {
                return nil
            }
            let component = memberIndices.map { orders[$0] }
            let hasLinkMetadata = component.contains { ord in
                (ord.parentId != nil && ord.parentId != 0)
                    || (ord.parentPermId != nil && ord.parentPermId != 0)
                    || !(ord.ocaGroup?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    || OrderWaitingReason.hasChildHold(ord.whyHeld)
            }
            let isLinked = component.count > 1 || hasLinkMetadata

            func isChildInComponent(_ candidate: Order) -> Bool {
                if OrderWaitingReason.hasChildHold(candidate.whyHeld) {
                    return true
                }
                if let pid = candidate.parentId, pid != 0 {
                    return true
                }
                if let pPerm = candidate.parentPermId, pPerm != 0 {
                    return true
                }
                if let rawOca = candidate.ocaGroup?.trimmingCharacters(in: .whitespacesAndNewlines),
                   let ocaPerm = Int(rawOca), ocaPerm != 0,
                   component.contains(where: { $0.id != candidate.id && $0.permId == ocaPerm }) {
                    return true
                }
                return false
            }

            func isReferencedParent(_ candidate: Order) -> Bool {
                guard !isChildInComponent(candidate) else { return false }
                return component.contains { other in
                    guard other.id != candidate.id else { return false }
                    if candidate.orderId != 0,
                       other.clientId == candidate.clientId,
                       other.parentId == candidate.orderId {
                        return true
                    }
                    if let perm = candidate.permId, perm != 0 {
                        if other.parentPermId == perm {
                            return true
                        }
                        if other.ocaGroup?.trimmingCharacters(in: .whitespacesAndNewlines) == "\(perm)" {
                            return true
                        }
                    }
                    return false
                }
            }

            let entryCandidates = component.filter(isReferencedParent)
            let entryOrder = entryCandidates.first

            let annotatedWithOriginalOrder: [(offset: Int, order: Order, role: OrderGroupRole)] = component.enumerated().map { offset, ord in
                let role: OrderGroupRole
                if let entryOrder, ord.id == entryOrder.id {
                    role = .entry
                } else if isLinked {
                    role = ord.isProtectiveStopOrder ? .stop : .target
                } else {
                    role = ord.isProtectiveStopOrder ? .stop : .entry
                }
                return (offset, ord, role)
            }

            let sortedAnnotated = annotatedWithOriginalOrder.sorted { lhs, rhs in
                if lhs.role.sortRank != rhs.role.sortRank {
                    return lhs.role.sortRank < rhs.role.sortRank
                }
                return lhs.offset < rhs.offset
            }

            let resolvedEntryOrder = sortedAnnotated.first(where: { $0.role == .entry })?.order
            let builtMembers: [OrderGroupMember] = sortedAnnotated.map { item in
                let sched = schedulesByContractId[item.order.contract.id] ?? item.order.contract.sessionSchedule()
                let waiting = OrderWaitingReason.evaluate(for: item.order, now: now, schedule: sched)
                let gapWarning: StopProtectionGapWarning?
                if item.role == .stop, let entryOrd = resolvedEntryOrder, isLinked {
                    gapWarning = StopProtectionGapWarning.evaluate(
                        stopOrder: item.order,
                        entryOrder: entryOrd,
                        now: now,
                        schedule: sched
                    )
                } else {
                    gapWarning = nil
                }
                return OrderGroupMember(
                    order: item.order,
                    role: item.role,
                    waitingReason: waiting,
                    stopGapWarning: gapWarning
                )
            }

            let primaryOrder = builtMembers.first?.order ?? component[0]
            let groupId = resolvedEntryOrder.map { "group-\($0.id)" }
                ?? primaryOrder.ocaGroup.flatMap {
                    let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? nil : "oca-\(trimmed)"
                }
                ?? primaryOrder.id

            return OrderGroup(
                id: groupId,
                contract: primaryOrder.contract,
                members: builtMembers,
                isLinkedGroup: isLinked
            )
        }
    }
}

/// Trade execution fill joined with its commission/realized P&L report.
public struct OrderExecution: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let execId: String
    public let orderId: Int
    public let clientId: Int
    public let accountId: AccountNumber
    public let contract: Contract
    public let side: OrderSide
    public let quantity: Decimal
    public let price: Double
    public let venue: String
    public let timestamp: Date
    public let session: String?
    public let tradeDayOffset: Int?
    public let commission: Double?
    public let realizedPnL: Double?
    public let isLiquidation: Bool
    public let pendingPriceRevision: Bool
    /// IBKR's own number of the order this fill belongs to, the same in every program (A87).
    public internal(set) var permId: Int?

    public init(
        id: String? = nil,
        execId: String,
        orderId: Int,
        clientId: Int = 0,
        accountId: AccountNumber,
        contract: Contract,
        side: OrderSide,
        quantity: Decimal,
        price: Double,
        venue: String,
        timestamp: Date,
        session: String? = nil,
        tradeDayOffset: Int? = nil,
        commission: Double? = nil,
        realizedPnL: Double? = nil,
        isLiquidation: Bool = false,
        pendingPriceRevision: Bool = false
    ) throws(DomainScopeError) {
        guard contract.isTradable else {
            throw .indexNotTradable(symbol: contract.symbol)
        }
        guard quantity > 0 else {
            throw .invalidQuantity("Execution quantity must be positive (got \(quantity)).")
        }
        guard price.isFinite, price > 0, price < Double.greatestFiniteMagnitude / 2 else {
            throw .invalidPrice("Execution price must be finite and positive (got \(price)).")
        }
        self.id = id ?? execId
        self.execId = execId
        self.orderId = orderId
        self.clientId = clientId
        self.accountId = accountId
        self.contract = contract
        self.side = side
        self.quantity = quantity
        self.price = price
        self.venue = venue
        self.timestamp = timestamp
        self.session = session
        self.tradeDayOffset = tradeDayOffset
        self.commission = Self.sanitizeWireDouble(commission)
        self.realizedPnL = Self.sanitizeWireDouble(realizedPnL)
        self.isLiquidation = isLiquidation
        self.pendingPriceRevision = pendingPriceRevision
    }

    /// The same fill with IBKR's own number of its order; 0 is none.
    public func withPermId(_ number: Int?) -> OrderExecution {
        var copy = self
        copy.permId = number == 0 ? nil : number
        return copy
    }

    public var sessionKind: SessionKind? {
        session.flatMap(SessionKind.init(rawValue:))
    }

    /// The id of the fill without the number of its correction (`0000e1a7.67501234.01.02`) and the revision number (`0` without one).
    public static func fillIdentity(of execId: String) -> (fillId: String, revision: Int) {
        let whole = execId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = whole.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[3].count == 2, parts[3].allSatisfy(\.isNumber), let revision = Int(parts[3]) else {
            return (whole, 0)
        }
        return (parts.prefix(3).joined(separator: "."), revision)
    }

    /// The id of the fill without the number of its correction (`0000e1a7.67501234.01.02`): the same for every report about one fill.
    public var fillId: String {
        Self.fillIdentity(of: execId).fillId
    }

    private static func sanitizeWireDouble(_ value: Double?) -> Double? {
        guard let value, value.isFinite, abs(value) < Double.greatestFiniteMagnitude / 2 else { return nil }
        return value
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: try container.decode(String.self, forKey: .id),
            execId: try container.decode(String.self, forKey: .execId),
            orderId: try container.decode(Int.self, forKey: .orderId),
            clientId: try container.decodeIfPresent(Int.self, forKey: .clientId) ?? 0,
            accountId: try container.decode(AccountNumber.self, forKey: .accountId),
            contract: try container.decode(Contract.self, forKey: .contract),
            side: try container.decode(OrderSide.self, forKey: .side),
            quantity: try container.decode(Decimal.self, forKey: .quantity),
            price: try container.decode(Double.self, forKey: .price),
            venue: try container.decode(String.self, forKey: .venue),
            timestamp: try container.decode(Date.self, forKey: .timestamp),
            session: try container.decodeIfPresent(String.self, forKey: .session),
            tradeDayOffset: try container.decodeIfPresent(Int.self, forKey: .tradeDayOffset),
            commission: try container.decodeIfPresent(Double.self, forKey: .commission),
            realizedPnL: try container.decodeIfPresent(Double.self, forKey: .realizedPnL),
            isLiquidation: try container.decodeIfPresent(Bool.self, forKey: .isLiquidation) ?? false,
            pendingPriceRevision: try container.decodeIfPresent(Bool.self, forKey: .pendingPriceRevision) ?? false
        )
        permId = try container.decodeIfPresent(Int.self, forKey: .permId)
    }
}

/// IB `OrderState` margin and commission preview returned for `whatIf = true` requests.
public struct OrderWhatIfPreview: Sendable, Hashable, Codable {
    public let initMarginBefore: Double?
    public let initMarginChange: Double?
    public let initMarginAfter: Double?
    public let maintMarginBefore: Double?
    public let maintMarginChange: Double?
    public let maintMarginAfter: Double?
    public let equityWithLoanBefore: Double?
    public let equityWithLoanChange: Double?
    public let equityWithLoanAfter: Double?
    public let initMarginBeforeOutsideRth: Double?
    public let initMarginChangeOutsideRth: Double?
    public let initMarginAfterOutsideRth: Double?
    public let maintMarginBeforeOutsideRth: Double?
    public let maintMarginChangeOutsideRth: Double?
    public let maintMarginAfterOutsideRth: Double?
    public let equityWithLoanBeforeOutsideRth: Double?
    public let equityWithLoanChangeOutsideRth: Double?
    public let equityWithLoanAfterOutsideRth: Double?
    public let commission: Double?
    public let commissionMin: Double?
    public let commissionMax: Double?
    public let suggestedSize: Double?
    public let warningText: String?
    public let rejectReason: String?

    public init(
        initMarginBefore: Double? = nil,
        initMarginChange: Double? = nil,
        initMarginAfter: Double? = nil,
        maintMarginBefore: Double? = nil,
        maintMarginChange: Double? = nil,
        maintMarginAfter: Double? = nil,
        equityWithLoanBefore: Double? = nil,
        equityWithLoanChange: Double? = nil,
        equityWithLoanAfter: Double? = nil,
        initMarginBeforeOutsideRth: Double? = nil,
        initMarginChangeOutsideRth: Double? = nil,
        initMarginAfterOutsideRth: Double? = nil,
        maintMarginBeforeOutsideRth: Double? = nil,
        maintMarginChangeOutsideRth: Double? = nil,
        maintMarginAfterOutsideRth: Double? = nil,
        equityWithLoanBeforeOutsideRth: Double? = nil,
        equityWithLoanChangeOutsideRth: Double? = nil,
        equityWithLoanAfterOutsideRth: Double? = nil,
        commission: Double? = nil,
        commissionMin: Double? = nil,
        commissionMax: Double? = nil,
        suggestedSize: Double? = nil,
        warningText: String? = nil,
        rejectReason: String? = nil
    ) {
        self.initMarginBefore = Self.sanitizeWireDouble(initMarginBefore)
        self.initMarginChange = Self.sanitizeWireDouble(initMarginChange)
        self.initMarginAfter = Self.sanitizeWireDouble(initMarginAfter)
        self.maintMarginBefore = Self.sanitizeWireDouble(maintMarginBefore)
        self.maintMarginChange = Self.sanitizeWireDouble(maintMarginChange)
        self.maintMarginAfter = Self.sanitizeWireDouble(maintMarginAfter)
        self.equityWithLoanBefore = Self.sanitizeWireDouble(equityWithLoanBefore)
        self.equityWithLoanChange = Self.sanitizeWireDouble(equityWithLoanChange)
        self.equityWithLoanAfter = Self.sanitizeWireDouble(equityWithLoanAfter)
        self.initMarginBeforeOutsideRth = Self.sanitizeWireDouble(initMarginBeforeOutsideRth)
        self.initMarginChangeOutsideRth = Self.sanitizeWireDouble(initMarginChangeOutsideRth)
        self.initMarginAfterOutsideRth = Self.sanitizeWireDouble(initMarginAfterOutsideRth)
        self.maintMarginBeforeOutsideRth = Self.sanitizeWireDouble(maintMarginBeforeOutsideRth)
        self.maintMarginChangeOutsideRth = Self.sanitizeWireDouble(maintMarginChangeOutsideRth)
        self.maintMarginAfterOutsideRth = Self.sanitizeWireDouble(maintMarginAfterOutsideRth)
        self.equityWithLoanBeforeOutsideRth = Self.sanitizeWireDouble(equityWithLoanBeforeOutsideRth)
        self.equityWithLoanChangeOutsideRth = Self.sanitizeWireDouble(equityWithLoanChangeOutsideRth)
        self.equityWithLoanAfterOutsideRth = Self.sanitizeWireDouble(equityWithLoanAfterOutsideRth)
        self.commission = Self.sanitizeWireDouble(commission)
        self.commissionMin = Self.sanitizeWireDouble(commissionMin)
        self.commissionMax = Self.sanitizeWireDouble(commissionMax)
        self.suggestedSize = Self.sanitizeWireDouble(suggestedSize)
        self.warningText = warningText
        self.rejectReason = rejectReason
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            initMarginBefore: try container.decodeIfPresent(Double.self, forKey: .initMarginBefore),
            initMarginChange: try container.decodeIfPresent(Double.self, forKey: .initMarginChange),
            initMarginAfter: try container.decodeIfPresent(Double.self, forKey: .initMarginAfter),
            maintMarginBefore: try container.decodeIfPresent(Double.self, forKey: .maintMarginBefore),
            maintMarginChange: try container.decodeIfPresent(Double.self, forKey: .maintMarginChange),
            maintMarginAfter: try container.decodeIfPresent(Double.self, forKey: .maintMarginAfter),
            equityWithLoanBefore: try container.decodeIfPresent(Double.self, forKey: .equityWithLoanBefore),
            equityWithLoanChange: try container.decodeIfPresent(Double.self, forKey: .equityWithLoanChange),
            equityWithLoanAfter: try container.decodeIfPresent(Double.self, forKey: .equityWithLoanAfter),
            initMarginBeforeOutsideRth: try container.decodeIfPresent(Double.self, forKey: .initMarginBeforeOutsideRth),
            initMarginChangeOutsideRth: try container.decodeIfPresent(Double.self, forKey: .initMarginChangeOutsideRth),
            initMarginAfterOutsideRth: try container.decodeIfPresent(Double.self, forKey: .initMarginAfterOutsideRth),
            maintMarginBeforeOutsideRth: try container.decodeIfPresent(Double.self, forKey: .maintMarginBeforeOutsideRth),
            maintMarginChangeOutsideRth: try container.decodeIfPresent(Double.self, forKey: .maintMarginChangeOutsideRth),
            maintMarginAfterOutsideRth: try container.decodeIfPresent(Double.self, forKey: .maintMarginAfterOutsideRth),
            equityWithLoanBeforeOutsideRth: try container.decodeIfPresent(Double.self, forKey: .equityWithLoanBeforeOutsideRth),
            equityWithLoanChangeOutsideRth: try container.decodeIfPresent(Double.self, forKey: .equityWithLoanChangeOutsideRth),
            equityWithLoanAfterOutsideRth: try container.decodeIfPresent(Double.self, forKey: .equityWithLoanAfterOutsideRth),
            commission: try container.decodeIfPresent(Double.self, forKey: .commission),
            commissionMin: try container.decodeIfPresent(Double.self, forKey: .commissionMin),
            commissionMax: try container.decodeIfPresent(Double.self, forKey: .commissionMax),
            suggestedSize: try container.decodeIfPresent(Double.self, forKey: .suggestedSize),
            warningText: try container.decodeIfPresent(String.self, forKey: .warningText),
            rejectReason: try container.decodeIfPresent(String.self, forKey: .rejectReason)
        )
    }

    private static func sanitizeWireDouble(_ value: Double?) -> Double? {
        guard let value, value.isFinite, abs(value) < Double.greatestFiniteMagnitude / 2 else { return nil }
        return value
    }
}

extension CompletedOrder {
    /// Whether the order ended on this calendar day in New York or later (`A103`). An end without a time was told today.
    public func hasEnded(onOrAfter day: TradeDate) -> Bool {
        completedAt.map { TradeDate(easternCalendarDateOf: $0) >= day } ?? true
    }
}

extension OrderExecution {
    /// Whether the fill belongs to the calendar day in New York at `now` or to the trade date that runs then: one of 9:30 PM counts to
    /// the day's result until 8:00 PM of the next day.
    public func isOfRunningDay(at now: Date) -> Bool {
        let schedule = SessionSchedule.usEquities
        return TradeDate(easternCalendarDateOf: timestamp) == TradeDate(easternCalendarDateOf: now)
            || schedule.tradeDate(at: timestamp) == schedule.tradeDate(at: now)
    }
}
