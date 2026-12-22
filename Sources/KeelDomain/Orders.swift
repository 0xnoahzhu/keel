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
        case .day: return "Cancelled at the end of today's session."
        case .gtc: return "Stays until it fills or you cancel it."
        case .ioc: return "Fills what it can at once, cancels the rest."
        case .fok: return "Options only: fills in full at once or is cancelled."
        case .gtd: return "Stays until the date you choose."
        case .opg: return "Takes part in the opening auction only."
        }
    }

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
    public let accountId: String
    public let contract: Contract
    public let comboLegs: [ComboOrderLeg]
    public let side: OrderSide
    public let orderType: String
    public let totalQuantity: Int
    public let filledQuantity: Int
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
    public let conditionsCancelOrder: Bool
    public let conditionsIgnoreRth: Bool
    public let adjustedOrderType: String?
    public let adjustedTriggerPrice: Double?
    public let adjustedStopPrice: Double?
    public let adjustedStopLimitPrice: Double?
    public let adjustedTrailingAmount: Double?
    public let adjustableTrailingUnit: Int?
    public let orderRef: String?
    public let status: IBOrderStatus
    public let whyHeld: String?
    public let rejectReason: String?
    public let placedAt: Date?

    public init(
        id: String? = nil,
        orderId: Int,
        permId: Int? = nil,
        clientId: Int = 0,
        parentId: Int? = nil,
        accountId: String = AccountFigures.defaultMockAccountId,
        contract: Contract,
        comboLegs: [ComboOrderLeg] = [],
        side: OrderSide,
        orderType: String,
        totalQuantity: Int,
        filledQuantity: Int = 0,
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
        rejectReason: String? = nil,
        placedAt: Date? = nil
    ) throws(DomainScopeError) {
        let validatedAccountId = try AccountMode.validateAccountId(accountId)
        guard contract.isTradable else {
            throw .indexNotTradable(symbol: contract.symbol)
        }
        guard totalQuantity > 0 else {
            throw .invalidQuantity("Order totalQuantity must be at least 1 whole unit (got \(totalQuantity)).")
        }
        guard filledQuantity >= 0, filledQuantity <= totalQuantity else {
            throw .invalidQuantity("Order filledQuantity (\(filledQuantity)) must lie within 0...\(totalQuantity).")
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
        self.permId = permId
        self.clientId = clientId
        self.parentId = parentId
        self.accountId = validatedAccountId
        self.contract = contract
        self.comboLegs = comboLegs
        self.side = side
        self.orderType = normalizedType
        self.totalQuantity = totalQuantity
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
        self.placedAt = placedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: try container.decode(String.self, forKey: .id),
            orderId: try container.decode(Int.self, forKey: .orderId),
            permId: try container.decodeIfPresent(Int.self, forKey: .permId),
            clientId: try container.decode(Int.self, forKey: .clientId),
            parentId: try container.decodeIfPresent(Int.self, forKey: .parentId),
            accountId: try container.decode(String.self, forKey: .accountId),
            contract: try container.decode(Contract.self, forKey: .contract),
            comboLegs: try container.decodeIfPresent([ComboOrderLeg].self, forKey: .comboLegs) ?? [],
            side: try container.decode(OrderSide.self, forKey: .side),
            orderType: try container.decode(String.self, forKey: .orderType),
            totalQuantity: try container.decode(Int.self, forKey: .totalQuantity),
            filledQuantity: try container.decodeIfPresent(Int.self, forKey: .filledQuantity) ?? 0,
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
            rejectReason: try container.decodeIfPresent(String.self, forKey: .rejectReason),
            placedAt: try container.decodeIfPresent(Date.self, forKey: .placedAt)
        )
    }

    public var remainingQuantity: Int {
        max(0, totalQuantity - filledQuantity)
    }

    public var isCombo: Bool {
        !comboLegs.isEmpty
    }

    public var tradingHoursChoice: TradingHoursChoice? {
        TradingHoursChoice(rawValue: tradingHours)
    }
}

/// Trade execution fill joined with its commission/realized P&L report and honest data-source provenance.
public struct OrderExecution: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let execId: String
    public let orderId: Int
    public let clientId: Int
    public let accountId: String
    public let contract: Contract
    public let side: OrderSide
    public let quantity: Int
    public let price: Double
    public let venue: String
    public let timestamp: Date
    public let session: String?
    public let tradeDayOffset: Int?
    public let commission: Double?
    public let realizedPnL: Double?
    public let isLiquidation: Bool
    public let pendingPriceRevision: Bool
    public let source: DataSourceTag

    public init(
        id: String? = nil,
        execId: String,
        orderId: Int,
        clientId: Int = 0,
        accountId: String = AccountFigures.defaultMockAccountId,
        contract: Contract,
        side: OrderSide,
        quantity: Int,
        price: Double,
        venue: String,
        timestamp: Date,
        session: String? = nil,
        tradeDayOffset: Int? = nil,
        commission: Double? = nil,
        realizedPnL: Double? = nil,
        isLiquidation: Bool = false,
        pendingPriceRevision: Bool = false,
        source: DataSourceTag = .ibGateway
    ) throws(DomainScopeError) {
        let validatedAccountId = try AccountMode.validateAccountId(accountId)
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
        self.accountId = validatedAccountId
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
        self.source = source
    }

    public var sessionKind: SessionKind? {
        session.flatMap(SessionKind.init(rawValue:))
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
            accountId: try container.decode(String.self, forKey: .accountId),
            contract: try container.decode(Contract.self, forKey: .contract),
            side: try container.decode(OrderSide.self, forKey: .side),
            quantity: try container.decode(Int.self, forKey: .quantity),
            price: try container.decode(Double.self, forKey: .price),
            venue: try container.decode(String.self, forKey: .venue),
            timestamp: try container.decode(Date.self, forKey: .timestamp),
            session: try container.decodeIfPresent(String.self, forKey: .session),
            tradeDayOffset: try container.decodeIfPresent(Int.self, forKey: .tradeDayOffset),
            commission: try container.decodeIfPresent(Double.self, forKey: .commission),
            realizedPnL: try container.decodeIfPresent(Double.self, forKey: .realizedPnL),
            isLiquidation: try container.decodeIfPresent(Bool.self, forKey: .isLiquidation) ?? false,
            pendingPriceRevision: try container.decodeIfPresent(Bool.self, forKey: .pendingPriceRevision) ?? false,
            source: try container.decode(DataSourceTag.self, forKey: .source)
        )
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
