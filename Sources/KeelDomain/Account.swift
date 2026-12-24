import Foundation

/// IB Look-Ahead margin figures at the next margin transition (e.g. 4:00 PM ET regular close).
public struct MarginLookAhead: Sendable, Hashable, Codable {
    /// `"4:00 PM"`; `nil` when IBKR has not said when.
    public let atLabel: String?
    public let atMinute: Int?
    public let atTimestamp: Date?
    /// `nil` for a part that IBKR has not sent: the figure of today is no outlook (`A108`).
    public let initialMargin: Double?
    public let maintenanceMargin: Double?
    public let excessLiquidity: Double?
    public let availableFunds: Double?

    public init(
        atLabel: String?,
        atMinute: Int? = nil,
        atTimestamp: Date? = nil,
        initialMargin: Double?,
        maintenanceMargin: Double?,
        excessLiquidity: Double?,
        availableFunds: Double?
    ) {
        self.atLabel = atLabel
        self.atTimestamp = atTimestamp
        if let atMinute {
            self.atMinute = atMinute
        } else if let atTimestamp {
            self.atMinute = EasternWallTime(date: atTimestamp).minuteOfDay
        } else {
            self.atMinute = atLabel.flatMap(KeelLabelRawParser.parseMinuteET)
        }
        self.initialMargin = initialMargin
        self.maintenanceMargin = maintenanceMargin
        self.excessLiquidity = excessLiquidity
        self.availableFunds = availableFunds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            atLabel: try container.decodeIfPresent(String.self, forKey: .atLabel),
            atMinute: try container.decodeIfPresent(Int.self, forKey: .atMinute),
            atTimestamp: try container.decodeIfPresent(Date.self, forKey: .atTimestamp),
            initialMargin: try container.decodeIfPresent(Double.self, forKey: .initialMargin),
            maintenanceMargin: try container.decodeIfPresent(Double.self, forKey: .maintenanceMargin),
            excessLiquidity: try container.decodeIfPresent(Double.self, forKey: .excessLiquidity),
            availableFunds: try container.decodeIfPresent(Double.self, forKey: .availableFunds)
        )
    }

    /// Alias for `atMinute` in Eastern wall-clock minutes (`0...1439`).
    public var atMinuteET: Int? { atMinute }
}

/// IB Post-Expiration margin outlook for the nearest upcoming option expiration.
public struct PostExpirationOutlook: Sendable, Hashable, Codable {
    public let expiryLabel: String
    public let expiryDate: TradeDate?
    /// `nil` for a part that IBKR has not sent.
    public let margin: Double?
    public let excessLiquidity: Double?

    public init(
        expiryLabel: String,
        expiryDate: TradeDate? = nil,
        margin: Double?,
        excessLiquidity: Double?
    ) {
        self.expiryLabel = expiryLabel
        self.expiryDate = expiryDate
            ?? KeelLabelRawParser.parseTradeDate(from: expiryLabel)
        self.margin = margin
        self.excessLiquidity = excessLiquidity
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            expiryLabel: try container.decode(String.self, forKey: .expiryLabel),
            expiryDate: try container.decodeIfPresent(TradeDate.self, forKey: .expiryDate),
            margin: try container.decodeIfPresent(Double.self, forKey: .margin),
            excessLiquidity: try container.decodeIfPresent(Double.self, forKey: .excessLiquidity)
        )
    }
}

/// Complete USD account snapshot combining IB's 3-minute account values (`asOf`) with live P&L figures.
public struct AccountFigures: Sendable, Hashable, Codable {
    public let accountId: AccountNumber
    public let mode: AccountMode
    public let currency: String
    public let netLiquidation: Double
    public private(set) var dayPnL: Double
    public private(set) var unrealizedPnL: Double
    public let realizedPnL: Double
    public let excessLiquidity: Double
    public let buyingPower: Double
    public let initialMargin: Double
    public let maintenanceMargin: Double
    public let cash: Double
    public let stockMarketValue: Double
    public let optionMarketValue: Double
    public let equityWithLoan: Double
    public let availableFunds: Double
    public let leverage: Double
    public let accruedDividends: Double
    public let accruedInterest: Double
    public let sma: Double
    public let cushion: Double
    public let dayTradesRemaining: Int
    public let dayTradesRemainingWindow: [Int]
    public let asOfLabel: String?
    public let asOfMinuteET: Int?
    public let asOfTimestamp: Date?
    public let lookAhead: MarginLookAhead?
    public let postExpiration: PostExpirationOutlook?
    /// The figures IB has not sent. They hold a value here that is safe to reckon with (nothing, or for the buying power the available
    /// funds, as in a cash account), and are shown as a dash.
    public private(set) var missing: Set<AccountFigureId> = []
    /// `false` while IB says that its values can be old or wrong (`AccountReady`): these are the last ones before that.
    public private(set) var isAccountReady = true

    public init(
        accountId: AccountNumber,
        mode: AccountMode? = nil,
        currency: String = "USD",
        netLiquidation: Double,
        dayPnL: Double,
        unrealizedPnL: Double,
        realizedPnL: Double,
        excessLiquidity: Double,
        buyingPower: Double,
        initialMargin: Double,
        maintenanceMargin: Double,
        cash: Double,
        stockMarketValue: Double,
        optionMarketValue: Double,
        equityWithLoan: Double,
        availableFunds: Double,
        leverage: Double,
        accruedDividends: Double = 0,
        accruedInterest: Double = 0,
        sma: Double = 0,
        cushion: Double? = nil,
        dayTradesRemaining: Int,
        dayTradesRemainingWindow: [Int] = [],
        asOfLabel: String? = nil,
        asOfMinuteET: Int? = nil,
        asOfTimestamp: Date? = nil,
        lookAhead: MarginLookAhead? = nil,
        postExpiration: PostExpirationOutlook? = nil
    ) throws(DomainScopeError) {
        let normalizedCurrency = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalizedCurrency == "USD" else {
            throw .unsupportedCurrency(normalizedCurrency.isEmpty ? currency : normalizedCurrency)
        }
        let resolvedCushion = cushion
            ?? AccountProjection.computeCushion(excessLiquidity: excessLiquidity, netLiquidation: netLiquidation)
        let coreFigures = [
            netLiquidation, dayPnL, unrealizedPnL, realizedPnL,
            excessLiquidity, buyingPower, initialMargin, maintenanceMargin,
            cash, stockMarketValue, optionMarketValue, equityWithLoan,
            availableFunds, leverage, accruedDividends, accruedInterest, sma, resolvedCushion
        ]
        guard coreFigures.allSatisfy({ $0.isFinite && abs($0) < Double.greatestFiniteMagnitude / 2 }) else {
            throw .invalidPrice("Account monetary figures must be finite.")
        }
        self.accountId = accountId
        self.mode = accountId.mode
        self.currency = "USD"
        self.netLiquidation = netLiquidation
        self.dayPnL = dayPnL
        self.unrealizedPnL = unrealizedPnL
        self.realizedPnL = realizedPnL
        self.excessLiquidity = excessLiquidity
        self.buyingPower = buyingPower
        self.initialMargin = initialMargin
        self.maintenanceMargin = maintenanceMargin
        self.cash = cash
        self.stockMarketValue = stockMarketValue
        self.optionMarketValue = optionMarketValue
        self.equityWithLoan = equityWithLoan
        self.availableFunds = availableFunds
        self.leverage = leverage
        self.accruedDividends = accruedDividends
        self.accruedInterest = accruedInterest
        self.sma = sma
        self.cushion = resolvedCushion
        self.dayTradesRemaining = dayTradesRemaining
        self.dayTradesRemainingWindow = dayTradesRemainingWindow
        self.asOfLabel = asOfLabel
        if let asOfMinuteET {
            self.asOfMinuteET = asOfMinuteET
        } else if let asOfTimestamp {
            self.asOfMinuteET = EasternWallTime(date: asOfTimestamp).minuteOfDay
        } else if let asOfLabel {
            self.asOfMinuteET = KeelLabelRawParser.parseMinuteET(in: asOfLabel)
        } else {
            self.asOfMinuteET = nil
        }
        self.asOfTimestamp = asOfTimestamp
        self.lookAhead = lookAhead
        self.postExpiration = postExpiration
    }

    /// The same balances with the profit and loss of this moment.
    package func withLive(dayPnL: Double, unrealizedPnL: Double) -> AccountFigures {
        var copy = self
        copy.dayPnL = dayPnL
        copy.unrealizedPnL = unrealizedPnL
        copy.missing.subtract([.dayPnL, .unrealizedPnL])
        return copy
    }

    /// The same figures, saying which of them IB has not sent, and whether it stands by them.
    public func marked(missing: Set<AccountFigureId>, isAccountReady: Bool) -> AccountFigures {
        var copy = self
        copy.missing = missing
        copy.isAccountReady = isAccountReady
        return copy
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            accountId: try container.decode(AccountNumber.self, forKey: .accountId),
            mode: try container.decodeIfPresent(AccountMode.self, forKey: .mode),
            currency: try container.decode(String.self, forKey: .currency),
            netLiquidation: try container.decode(Double.self, forKey: .netLiquidation),
            dayPnL: try container.decode(Double.self, forKey: .dayPnL),
            unrealizedPnL: try container.decode(Double.self, forKey: .unrealizedPnL),
            realizedPnL: try container.decode(Double.self, forKey: .realizedPnL),
            excessLiquidity: try container.decode(Double.self, forKey: .excessLiquidity),
            buyingPower: try container.decode(Double.self, forKey: .buyingPower),
            initialMargin: try container.decode(Double.self, forKey: .initialMargin),
            maintenanceMargin: try container.decode(Double.self, forKey: .maintenanceMargin),
            cash: try container.decode(Double.self, forKey: .cash),
            stockMarketValue: try container.decode(Double.self, forKey: .stockMarketValue),
            optionMarketValue: try container.decode(Double.self, forKey: .optionMarketValue),
            equityWithLoan: try container.decode(Double.self, forKey: .equityWithLoan),
            availableFunds: try container.decode(Double.self, forKey: .availableFunds),
            leverage: try container.decode(Double.self, forKey: .leverage),
            accruedDividends: try container.decodeIfPresent(Double.self, forKey: .accruedDividends) ?? 0,
            accruedInterest: try container.decodeIfPresent(Double.self, forKey: .accruedInterest) ?? 0,
            sma: try container.decodeIfPresent(Double.self, forKey: .sma) ?? 0,
            cushion: try container.decodeIfPresent(Double.self, forKey: .cushion),
            dayTradesRemaining: try container.decode(Int.self, forKey: .dayTradesRemaining),
            dayTradesRemainingWindow: try container.decodeIfPresent([Int].self, forKey: .dayTradesRemainingWindow) ?? [],
            asOfLabel: try container.decodeIfPresent(String.self, forKey: .asOfLabel),
            asOfMinuteET: try container.decodeIfPresent(Int.self, forKey: .asOfMinuteET),
            asOfTimestamp: try container.decodeIfPresent(Date.self, forKey: .asOfTimestamp),
            lookAhead: try container.decodeIfPresent(MarginLookAhead.self, forKey: .lookAhead),
            postExpiration: try container.decodeIfPresent(PostExpirationOutlook.self, forKey: .postExpiration)
        )
        missing = try container.decodeIfPresent(Set<AccountFigureId>.self, forKey: .missing) ?? []
        isAccountReady = try container.decodeIfPresent(Bool.self, forKey: .isAccountReady) ?? true
    }

    /// True when cash is negative, representing an active margin loan.
    public var isMarginLoan: Bool {
        cash < 0
    }

    /// Cushion expressed as a percentage (`0.49` -> `49.0`).
    public var cushionPercent: Double {
        cushion * 100.0
    }

    /// Margin cushion computed strictly as `excessLiquidity / netLiquidation`, ignoring IB's rounded `Cushion` tag (`GATEWAY-FACTS.md` §Account).
    public var computedCushion: Double {
        AccountProjection.computeCushion(excessLiquidity: excessLiquidity, netLiquidation: netLiquidation)
    }

    /// Margin cushion percentage computed strictly from `excessLiquidity / netLiquidation` (`0.754` -> `75.4`).
    public var computedCushionPercent: Double {
        computedCushion * 100.0
    }

    /// Redacted representation of `accountId` safe for diagnostic logs.
    public var redactedAccountId: String {
        AccountMode.redactAccountId(accountId.text)
    }
}

/// Held US stock, ETF, or listed option position enforcing whole-unit non-zero quantities and rejecting indices.
public struct Position: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let accountId: AccountNumber
    public let contract: Contract
    /// Signed shares, parts of one included, or option contracts (`> 0` long, `< 0` short).
    public let quantity: Decimal
    /// Average price per share (for options, the per-share premium before multiplying by `contract.multiplier`).
    public let averagePrice: Double
    /// Latest price per share (`last` for stocks/ETFs, `mark` for options).
    public let marketPrice: Double?
    public let previousClose: Double?
    public let dayPnL: Double?
    public let unrealizedPnL: Double?
    public let realizedPnL: Double?
    public let greeks: OptionGreeks?

    public init(
        id: String? = nil,
        accountId: AccountNumber,
        contract: Contract,
        quantity: Decimal,
        averagePrice: Double,
        marketPrice: Double? = nil,
        previousClose: Double? = nil,
        dayPnL: Double? = nil,
        unrealizedPnL: Double? = nil,
        realizedPnL: Double? = nil,
        greeks: OptionGreeks? = nil
    ) throws(DomainScopeError) {
        guard contract.canHoldPosition else {
            throw .indexNotTradable(symbol: contract.symbol)
        }
        guard quantity != 0 else {
            throw .invalidQuantity("Position quantity must not be zero.")
        }
        guard averagePrice.isFinite, averagePrice >= 0, averagePrice < Double.greatestFiniteMagnitude / 2 else {
            throw .invalidPrice("Position averagePrice must be finite and non-negative (got \(averagePrice)).")
        }
        self.id = id ?? contract.id
        self.accountId = accountId
        self.contract = contract
        self.quantity = quantity
        self.averagePrice = averagePrice
        self.marketPrice = Self.sanitizeNonNegativeWirePrice(marketPrice)
        self.previousClose = Self.sanitizeNonNegativeWirePrice(previousClose)
        self.dayPnL = Self.sanitizeSignedWireFigure(dayPnL)
        self.unrealizedPnL = Self.sanitizeSignedWireFigure(unrealizedPnL)
        self.realizedPnL = Self.sanitizeSignedWireFigure(realizedPnL)
        self.greeks = greeks
    }

    private static func sanitizeNonNegativeWirePrice(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0, value < Double.greatestFiniteMagnitude / 2 else { return nil }
        return value
    }

    private static func sanitizeSignedWireFigure(_ value: Double?) -> Double? {
        guard let value, value.isFinite, abs(value) < Double.greatestFiniteMagnitude / 2 else { return nil }
        return value
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: try container.decode(String.self, forKey: .id),
            accountId: try container.decode(AccountNumber.self, forKey: .accountId),
            contract: try container.decode(Contract.self, forKey: .contract),
            quantity: try container.decode(Decimal.self, forKey: .quantity),
            averagePrice: try container.decode(Double.self, forKey: .averagePrice),
            marketPrice: try container.decodeIfPresent(Double.self, forKey: .marketPrice),
            previousClose: try container.decodeIfPresent(Double.self, forKey: .previousClose),
            dayPnL: try container.decodeIfPresent(Double.self, forKey: .dayPnL),
            unrealizedPnL: try container.decodeIfPresent(Double.self, forKey: .unrealizedPnL),
            realizedPnL: try container.decodeIfPresent(Double.self, forKey: .realizedPnL),
            greeks: try container.decodeIfPresent(OptionGreeks.self, forKey: .greeks)
        )
    }

    /// Constructs a `Position` from IB's `reqPositions` wire message, where option `avgCost` includes the contract multiplier (`100`).
    public static func fromIBPosition(
        id: String? = nil,
        accountId: AccountNumber,
        contract: Contract,
        quantity: Decimal,
        ibAverageCost: Double,
        marketPrice: Double? = nil
    ) throws(DomainScopeError) -> Position {
        let perShareAverage = ibAverageCost / Double(contract.multiplier)
        return try Position(
            id: id,
            accountId: accountId,
            contract: contract,
            quantity: quantity,
            averagePrice: perShareAverage,
            marketPrice: marketPrice
        )
    }

    public var multiplier: Int { contract.multiplier }
    public var isLong: Bool { quantity > 0 }
    public var isShort: Bool { quantity < 0 }

    /// Signed total cost basis in USD (`quantity * averagePrice * multiplier`).
    public var costBasis: Double {
        Double(quantity) * averagePrice * Double(multiplier)
    }

    /// Signed current market value in USD (`quantity * marketPrice * multiplier`).
    public var marketValue: Double? {
        guard let marketPrice, marketPrice.isFinite else { return nil }
        return Double(quantity) * marketPrice * Double(multiplier)
    }

    /// Unrealized P&L derived from `marketPrice` and `averagePrice` when live `unrealizedPnL` is not supplied directly.
    public var computedUnrealizedPnL: Double? {
        guard let marketPrice, marketPrice.isFinite else { return unrealizedPnL }
        return (marketPrice - averagePrice) * Double(quantity) * Double(multiplier)
    }

    /// Unrealized return percentage relative to `abs(costBasis)`.
    public var computedUnrealizedPercent: Double? {
        guard let pnl = unrealizedPnL ?? computedUnrealizedPnL else { return nil }
        let denominator = abs(costBasis)
        guard denominator > 0 else { return nil }
        return (pnl / denominator) * 100.0
    }

    /// Computes the updated signed position quantity and per-share average cost after an execution fill,
    /// folding opening/adding commissions into `averagePrice` and preserving `averagePrice` across partial closes (`GATEWAY-FACTS.md` §Real orders, `PLAN.md` T23 §3).
    public static func averagePriceAfterFill(
        previousQuantity: Decimal,
        previousAveragePrice: Double,
        fillSide: OrderSide,
        fillQuantity: Decimal,
        fillPrice: Double,
        commission: Double,
        multiplier: Int = 1
    ) -> (quantity: Decimal, averagePrice: Double) {
        guard fillQuantity > 0, multiplier > 0 else {
            return (previousQuantity, previousAveragePrice)
        }
        let signedFill = (fillSide == .buy) ? fillQuantity : -fillQuantity
        let newQty = previousQuantity + signedFill
        if newQty == 0 {
            return (0, 0.0)
        }

        let cleanCommission = (commission.isFinite && commission > 0) ? commission : 0.0
        let multDec = Decimal(multiplier)
        let commDec = PortfolioCalculator.exactDecimal(cleanCommission)
        let fillPxDec = PortfolioCalculator.exactDecimal(fillPrice)

        // Opening from flat or adding in the same direction: fold the fill's commission into the total cost basis.
        if previousQuantity == 0 || ((previousQuantity > 0) == (signedFill > 0)) {
            let prevSignedBasis = previousQuantity * multDec * PortfolioCalculator.exactDecimal(previousAveragePrice)
            let fillSignedBasis = signedFill * multDec * fillPxDec + commDec
            let newSignedUnits = newQty * multDec
            let rawAvg = (prevSignedBasis + fillSignedBasis) / newSignedUnits
            let rounded = PortfolioCalculator.roundDecimalToDouble(rawAvg, decimals: 6)
            return (newQty, max(0.0, rounded))
        }

        // Reversal through flat: only the portion of the fill that opens the new position carries its pro-rata commission into the new basis.
        if abs(signedFill) > abs(previousQuantity) {
            let openedUnits = abs(newQty)
            let openCommission = commDec * openedUnits / fillQuantity
            let newSignedUnits = newQty * multDec
            let newSignedBasis = newSignedUnits * fillPxDec + openCommission
            let rawAvg = newSignedBasis / newSignedUnits
            let rounded = PortfolioCalculator.roundDecimalToDouble(rawAvg, decimals: 6)
            return (newQty, max(0.0, rounded))
        }

        // Partial close: remaining shares keep their opening average cost; closing commission reduces realized P&L.
        return (newQty, previousAveragePrice)
    }
}
