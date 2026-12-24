import Foundation

// MARK: - Portfolio Filtering, Sorting, and Column Layout

/// Asset-class filter for the Portfolio `Positions` table and gallery (`FEATURE-SPEC.md` §2, `portfolio.js`).
public enum PortfolioAssetFilter: String, Sendable, Hashable, Codable, CaseIterable {
    case all
    case stocks
    case options

    public var label: String {
        switch self {
        case .all: return "All"
        case .stocks: return "Stocks"
        case .options: return "Options"
        }
    }

    public func matches(_ kind: AssetKind) -> Bool {
        switch self {
        case .all:
            return kind.canHoldPosition
        case .stocks:
            return kind == .stock || kind == .etf
        case .options:
            return kind == .option
        }
    }
}

/// Column group in the `Columns` chooser popover (`FEATURE-SPEC.md` §2, `portfolio.js`).
public enum PortfolioColumnGroup: String, Sendable, Hashable, Codable, CaseIterable {
    case position = "Position"
    case price = "Price"
    case pnl = "P&L"
    case risk = "Risk"
}

/// All 24 user-selectable columns of the Portfolio `Positions` table (`portfolio.js` `COLS`).
public enum PortfolioColumnId: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case symbol = "sym"
    case quantity = "qty"
    case averageCost = "avg"
    /// `TrueCost`: what a stock cost over every trade that Keel knows of it.
    case dilutedCost = "tc"
    case last = "last"
    case dayPnL = "day"
    case unrealized = "unr"
    case marketValue = "mv"
    case percentOfNetLiq = "pct"
    case costBasis = "cost"
    case bid = "bid"
    case ask = "ask"
    case dayRange = "range"
    case volume = "vol"
    case realizedToday = "real"
    case betaWeightedDelta = "bwd"
    case beta = "beta"
    case delta = "delta"
    case gamma = "gamma"
    case theta = "theta"
    case vega = "vega"
    case maintenanceMargin = "mm"
    case daysToExpiry = "dte"
    case impliedVolatility = "iv"

    /// Default 9-column layout (`portfolio.js` `DEF`).
    public static let defaultVisibleColumns: [PortfolioColumnId] = [
        .symbol,
        .quantity,
        .averageCost,
        .dilutedCost,
        .last,
        .dayPnL,
        .unrealized,
        .marketValue,
        .percentOfNetLiq
    ]

    /// Maximum width in points permitted when dragging a column's right edge (`FEATURE-SPEC.md` §2).
    public static let maxColumnWidth: Double = 640.0

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .symbol: return "Symbol"
        case .quantity: return "Qty"
        case .averageCost: return "Avg cost"
        case .dilutedCost: return "Diluted cost"
        case .last: return "Last"
        case .dayPnL: return "Day P&L"
        case .unrealized: return "Unrealized"
        case .marketValue: return "Market value"
        case .percentOfNetLiq: return "% Net liq"
        case .costBasis: return "Cost basis"
        case .bid: return "Bid"
        case .ask: return "Ask"
        case .dayRange: return "Day range"
        case .volume: return "Volume"
        case .realizedToday: return "Realized today"
        case .betaWeightedDelta: return "Beta-weighted delta"
        case .beta: return "Beta"
        case .delta: return "Delta"
        case .gamma: return "Gamma"
        case .theta: return "Theta"
        case .vega: return "Vega"
        case .maintenanceMargin: return "Maint. margin (Keel estimate)"
        case .daysToExpiry: return "Days to expiry"
        case .impliedVolatility: return "IV"
        }
    }

    public var group: PortfolioColumnGroup {
        switch self {
        case .symbol, .quantity, .marketValue, .costBasis, .daysToExpiry:
            return .position
        case .averageCost, .dilutedCost, .last, .bid, .ask, .dayRange, .volume:
            return .price
        case .dayPnL, .unrealized, .realizedToday:
            return .pnl
        case .percentOfNetLiq, .betaWeightedDelta, .beta, .delta, .gamma, .theta, .vega, .maintenanceMargin, .impliedVolatility:
            return .risk
        }
    }

    /// Default (and minimum) column width in points (`FEATURE-SPEC.md` §2, `portfolio.js`).
    public var defaultWidth: Double {
        switch self {
        case .symbol: return 150
        case .quantity: return 56
        case .averageCost: return 62
        case .dilutedCost: return 96
        case .last: return 58
        case .dayPnL: return 76
        case .unrealized: return 126
        case .marketValue: return 88
        case .percentOfNetLiq: return 62
        case .costBasis: return 90
        case .bid: return 66
        case .ask: return 66
        case .dayRange: return 118
        case .volume: return 76
        case .realizedToday: return 96
        case .betaWeightedDelta: return 130
        case .beta: return 56
        case .delta: return 64
        case .gamma: return 64
        case .theta: return 64
        case .vega: return 64
        case .maintenanceMargin: return 150
        case .daysToExpiry: return 100
        case .impliedVolatility: return 60
        }
    }

    /// Symbol is permanently pinned first (`FEATURE-SPEC.md` §2).
    public var isPinnedFirst: Bool {
        self == .symbol
    }

    public var isNumeric: Bool {
        self != .symbol
    }

    /// True when the column's sort value ticks with live market data, triggering pointer-hover row-order freeze (`FEATURE-SPEC.md` §2, `portfolio.js`).
    public var isLive: Bool {
        switch self {
        case .last, .dayPnL, .unrealized, .marketValue, .percentOfNetLiq, .bid, .ask, .dayRange, .volume, .betaWeightedDelta:
            return true
        case .symbol, .quantity, .averageCost, .dilutedCost, .costBasis, .realizedToday, .beta, .delta, .gamma, .theta, .vega, .maintenanceMargin, .daysToExpiry, .impliedVolatility:
            return false
        }
    }

    /// True when underlying-group sorting sums across all rows in the group (`portfolio.js` `SUM`).
    public var isSummableAcrossGroup: Bool {
        switch self {
        case .dayPnL, .unrealized, .marketValue, .percentOfNetLiq, .costBasis, .realizedToday, .betaWeightedDelta, .delta, .gamma, .theta, .vega, .maintenanceMargin:
            return true
        case .symbol, .quantity, .averageCost, .dilutedCost, .last, .bid, .ask, .dayRange, .volume, .beta, .daysToExpiry, .impliedVolatility:
            return false
        }
    }

    /// Honest provenance tooltip for Keel-computed risk columns (`FEATURE-SPEC.md` §8, `portfolio.js`).
    public var provenanceHelpText: String? {
        switch self {
        case .betaWeightedDelta:
            return "The position\u{2019}s delta in SPY shares, weighted by beta. Beta is computed by Keel from IB daily bars; IB Gateway has no beta"
        case .beta:
            return "Against SPY, computed by Keel from IB daily bars; IB Gateway has no beta"
        case .maintenanceMargin:
            return "IB sends no margin per position: Keel estimates it (25% of a stock, 20% of the underlying for a short option)"
        default:
            return nil
        }
    }
}

/// Sort direction for Portfolio table headers (`FEATURE-SPEC.md` §2).
public enum SortDirection: String, Sendable, Hashable, Codable, CaseIterable {
    case ascending = "asc"
    case descending = "desc"
}

/// Active sort descriptor on the Portfolio `Positions` table (`click` cycles `asc` -> `desc` -> `nil`).
public struct PortfolioSortDescriptor: Sendable, Hashable, Codable {
    public let column: PortfolioColumnId
    public let direction: SortDirection

    public init(column: PortfolioColumnId, direction: SortDirection = .ascending) {
        self.column = column
        self.direction = direction
    }

    /// Cycles header clicks through `ascending` -> `descending` -> `nil` (`FEATURE-SPEC.md` §2, `portfolio.js` `sortClick`).
    public static func toggled(
        current: PortfolioSortDescriptor?,
        clickedColumn: PortfolioColumnId
    ) -> PortfolioSortDescriptor? {
        guard let current, current.column == clickedColumn else {
            return PortfolioSortDescriptor(column: clickedColumn, direction: .ascending)
        }
        switch current.direction {
        case .ascending:
            return PortfolioSortDescriptor(column: clickedColumn, direction: .descending)
        case .descending:
            return nil
        }
    }
}

/// Pure column order and width state keeping `Symbol` pinned first and remembering hidden column widths (`FEATURE-SPEC.md` §2, `portfolio.js` `model`).
public struct PortfolioColumnLayout: Sendable, Hashable, Codable {
    public let visibleColumns: [PortfolioColumnId]
    public let customWidths: [PortfolioColumnId: Double]

    public init(
        visibleColumns: [PortfolioColumnId] = PortfolioColumnId.defaultVisibleColumns,
        customWidths: [PortfolioColumnId: Double] = [:]
    ) {
        var deduped: [PortfolioColumnId] = [.symbol]
        for col in visibleColumns where col != .symbol && !deduped.contains(col) {
            deduped.append(col)
        }
        var sanitizedWidths: [PortfolioColumnId: Double] = [:]
        for (col, rawWidth) in customWidths where rawWidth.isFinite {
            sanitizedWidths[col] = Self.clampWidth(rawWidth, for: col)
        }
        self.visibleColumns = deduped
        self.customWidths = sanitizedWidths
    }

    public var isDefault: Bool {
        hasDefaultColumns && customWidths.isEmpty
    }

    /// Nobody has added, hidden or moved a column.
    public var hasDefaultColumns: Bool { visibleColumns == PortfolioColumnId.defaultVisibleColumns }

    private enum CodingKeys: String, CodingKey {
        case visibleColumns, customWidths, defaults
    }

    /// The default columns were others before the diluted cost came: a layout written then says no number of its defaults.
    private static let currentDefaults = 2
    private static let firstDefaults = PortfolioColumnId.defaultVisibleColumns.filter { $0 != .dilutedCost }

    /// Who had the default columns gets the new ones; what a person has chosen stays as it is.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let columns = try container.decode([PortfolioColumnId].self, forKey: .visibleColumns)
        let defaults = try container.decodeIfPresent(Int.self, forKey: .defaults) ?? 1
        self.init(
            visibleColumns: defaults < Self.currentDefaults && columns == Self.firstDefaults
                ? PortfolioColumnId.defaultVisibleColumns : columns,
            customWidths: try container.decode([PortfolioColumnId: Double].self, forKey: .customWidths)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(visibleColumns, forKey: .visibleColumns)
        try container.encode(customWidths, forKey: .customWidths)
        try container.encode(Self.currentDefaults, forKey: .defaults)
    }

    public func width(for column: PortfolioColumnId) -> Double {
        if let custom = customWidths[column] {
            return Self.clampWidth(custom, for: column)
        }
        return column.defaultWidth
    }

    public static func clampWidth(_ rawWidth: Double, for column: PortfolioColumnId) -> Double {
        guard rawWidth.isFinite else { return column.defaultWidth }
        let rounded = rawWidth.rounded()
        return min(PortfolioColumnId.maxColumnWidth, max(column.defaultWidth, rounded))
    }

    public func moving(_ column: PortfolioColumnId, to destinationIndex: Int) -> PortfolioColumnLayout {
        guard column != .symbol else { return self }
        var remaining = visibleColumns.filter { $0 != column }
        let clamped = min(remaining.count, max(1, destinationIndex))
        remaining.insert(column, at: clamped)
        return PortfolioColumnLayout(visibleColumns: remaining, customWidths: customWidths)
    }

    public func hiding(_ column: PortfolioColumnId) -> PortfolioColumnLayout {
        guard column != .symbol else { return self }
        return PortfolioColumnLayout(
            visibleColumns: visibleColumns.filter { $0 != column },
            customWidths: customWidths
        )
    }

    public func showing(_ column: PortfolioColumnId) -> PortfolioColumnLayout {
        guard !visibleColumns.contains(column) else { return self }
        return PortfolioColumnLayout(
            visibleColumns: visibleColumns + [column],
            customWidths: customWidths
        )
    }

    public func resizing(_ column: PortfolioColumnId, to newWidth: Double) -> PortfolioColumnLayout {
        var nextWidths = customWidths
        nextWidths[column] = Self.clampWidth(newWidth, for: column)
        return PortfolioColumnLayout(visibleColumns: visibleColumns, customWidths: nextWidths)
    }

    public func resettingWidth(of column: PortfolioColumnId) -> PortfolioColumnLayout {
        var nextWidths = customWidths
        nextWidths.removeValue(forKey: column)
        return PortfolioColumnLayout(visibleColumns: visibleColumns, customWidths: nextWidths)
    }

    public static var `default`: PortfolioColumnLayout {
        PortfolioColumnLayout()
    }
}

// MARK: - Position Row, Order Legs, Grouping, Totals, and Close Plan

/// Working orders on a position partitioned into `entry` (adding), `stop` (protective stop/trailing), and `target` (profit-taking limit/other exit) (`portfolio.js` `legsOf`).
public struct PositionOrderLegs: Sendable, Hashable, Codable {
    public let entry: [Order]
    public let stop: [Order]
    public let target: [Order]

    public init(entry: [Order] = [], stop: [Order] = [], target: [Order] = []) {
        self.entry = entry
        self.stop = stop
        self.target = target
    }

    public var isEmpty: Bool {
        entry.isEmpty && stop.isEmpty && target.isEmpty
    }
}

/// Live computed row for a single held US stock, ETF, or listed option position (`PLAN.md` T05, `DATA-KIT.md`, `portfolio.js`).
public struct PositionRow: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let position: Position
    public let contract: Contract
    /// Underlying stock or ETF ticker symbol (`"NVDA"`, `"TSLA"`).
    public let underlyingSymbol: String
    /// Short display label (`"NVDA"` or `"TSLA Dec 18 340 P"`).
    public let label: String
    /// Table `Symbol` column title (`"NVDA"` or `"TSLA Dec 18 340 Put"`, matching `portfolio.js` `optName`).
    public let tableSymbolTitle: String
    /// Full company or option contract description (`"NVIDIA Corp"` or `"TSLA Dec 18 2026 340 Put"`).
    public let name: String
    public let kind: AssetKind
    /// Signed shares, parts of one included, or option contracts (`> 0` long, `< 0` short).
    public let quantity: Decimal
    public let multiplier: Int
    /// Per-share average cost (`avg`).
    public let averagePrice: Double
    /// Live per-share price (`last` for stocks/ETFs, `mark` for options).
    public let lastPrice: Double?
    /// Live underlying stock/ETF price (`lastPrice` for stocks/ETFs; underlying spot for options).
    public let underlyingLastPrice: Double?
    public let bid: Double?
    public let ask: Double?
    public let dayLow: Double?
    public let dayHigh: Double?
    public let volume: Int?
    public let isDelayed: Bool
    /// Intraday percentage change (`quote.changePercent` for stocks/ETFs; `(dayPnL / (marketValue - dayPnL)) * 100` for options).
    public let changePercent: Double?
    /// Signed cost basis in USD (`averagePrice * quantity * multiplier`).
    public let costBasis: Double
    /// Signed live market value in USD (`lastPrice * quantity * multiplier`).
    public let marketValue: Double?
    /// Live trade-date daily P&L in USD (`reqPnLSingle` / `KD-FIX.md` §2 formula).
    public let dayPnL: Double?
    /// Live unrealized P&L in USD (`(lastPrice - averagePrice) * quantity * multiplier`).
    public let unrealizedPnL: Double?
    /// Unrealized return percentage relative to `abs(costBasis)`.
    public let unrealizedPercent: Double?
    /// Today's realized P&L in USD on this symbol from closing executions, when any (`nil` when none or for option rows per `portfolio.js`).
    public let realizedTodayPnL: Double?
    /// Signed share of live account net liquidation in percentage points (`(marketValue / liveNetLiq) * 100`, rounded to 2 decimals).
    public let percentOfNetLiquidation: Double?
    /// Beta against `SPY` computed by Keel from IB daily bars (`nil` when unavailable).
    public let beta: Double?
    /// Position delta expressed in beta-weighted `SPY` shares (`((shareDelta * underlyingLast * beta) / spyLast)`, rounded to 1 decimal).
    public let betaWeightedDelta: Double?
    /// Share-equivalent position delta (`quantity` for stocks/ETFs; `delta * quantity * multiplier` for options).
    public let positionDelta: Double?
    /// Position gamma (`gamma * quantity * multiplier` for options; `nil` for stocks/ETFs).
    public let positionGamma: Double?
    /// Position daily theta in USD/day (`theta * quantity * multiplier` for options; `nil` for stocks/ETFs).
    public let positionTheta: Double?
    /// Position vega in USD per 1% IV point (`vega * quantity * multiplier` for options; `nil` for stocks/ETFs).
    public let positionVega: Double?
    /// Per-contract option greeks (`nil` for stocks/ETFs).
    public let greeks: OptionGreeks?
    /// Keel-estimated maintenance margin in USD (`25%` of stock market value; `20%` of underlying notional for short options; `0` for long options).
    public let estimatedMaintenanceMargin: Double?
    /// Calendar days to option expiration (`nil` for stocks/ETFs).
    public let daysToExpiry: Int?
    /// Implied volatility fraction (`0.46` = `46.0%`) for option rows (`nil` for stocks/ETFs in table column).
    public let impliedVolatility: Double?
    /// Active working orders matching this position's contract.
    public let workingOrders: [Order]
    /// Working orders classified into `entry`, `stop`, and `target` legs (`portfolio.js` `legsOf`).
    public let workingOrderLegs: PositionOrderLegs
    /// What the shares really cost over every known trade (`TrueCost.perShare`). `nil` for options, and when the trades do not add up.
    public var dilutedCost: Double?
    /// The price that value and P&L are made with: IBKR's own once it has sent one (`mark`). `lastPrice` is the last trade (`A116`).
    public var valuationPrice: Double?

    public init(
        id: String,
        position: Position,
        contract: Contract,
        underlyingSymbol: String,
        label: String,
        tableSymbolTitle: String,
        name: String,
        kind: AssetKind,
        quantity: Decimal,
        multiplier: Int,
        averagePrice: Double,
        lastPrice: Double?,
        underlyingLastPrice: Double?,
        bid: Double? = nil,
        ask: Double? = nil,
        dayLow: Double? = nil,
        dayHigh: Double? = nil,
        volume: Int? = nil,
        isDelayed: Bool = false,
        changePercent: Double? = nil,
        costBasis: Double,
        marketValue: Double?,
        dayPnL: Double?,
        unrealizedPnL: Double?,
        unrealizedPercent: Double?,
        realizedTodayPnL: Double? = nil,
        percentOfNetLiquidation: Double? = nil,
        beta: Double? = nil,
        betaWeightedDelta: Double? = nil,
        positionDelta: Double? = nil,
        positionGamma: Double? = nil,
        positionTheta: Double? = nil,
        positionVega: Double? = nil,
        greeks: OptionGreeks? = nil,
        estimatedMaintenanceMargin: Double? = nil,
        daysToExpiry: Int? = nil,
        impliedVolatility: Double? = nil,
        workingOrders: [Order] = [],
        workingOrderLegs: PositionOrderLegs = .init()
    ) {
        self.id = id
        self.position = position
        self.contract = contract
        self.underlyingSymbol = underlyingSymbol
        self.label = label
        self.tableSymbolTitle = tableSymbolTitle
        self.name = name
        self.kind = kind
        self.quantity = quantity
        self.multiplier = multiplier
        self.averagePrice = averagePrice
        self.lastPrice = lastPrice
        self.underlyingLastPrice = underlyingLastPrice
        self.bid = bid
        self.ask = ask
        self.dayLow = dayLow
        self.dayHigh = dayHigh
        self.volume = volume
        self.isDelayed = isDelayed
        self.changePercent = changePercent
        self.costBasis = costBasis
        self.marketValue = marketValue
        self.dayPnL = dayPnL
        self.unrealizedPnL = unrealizedPnL
        self.unrealizedPercent = unrealizedPercent
        self.realizedTodayPnL = realizedTodayPnL
        self.percentOfNetLiquidation = percentOfNetLiquidation
        self.beta = beta
        self.betaWeightedDelta = betaWeightedDelta
        self.positionDelta = positionDelta
        self.positionGamma = positionGamma
        self.positionTheta = positionTheta
        self.positionVega = positionVega
        self.greeks = greeks
        self.estimatedMaintenanceMargin = estimatedMaintenanceMargin
        self.daysToExpiry = daysToExpiry
        self.impliedVolatility = impliedVolatility
        self.workingOrders = workingOrders
        self.workingOrderLegs = workingOrderLegs
    }

    public var isOption: Bool { kind == .option }
    public var isLong: Bool { quantity > 0 }
    public var isShort: Bool { quantity < 0 }
    public var hasProtectiveStop: Bool {
        workingOrderLegs.stop.contains { $0.status != .pendingCancel && $0.status != .preCancelled }
    }
}

/// Aggregated subtotal or portfolio-wide total across a slice of `PositionRow`s (`DATA-KIT.md` `KD.totals`).
public struct PortfolioTotals: Sendable, Hashable, Codable {
    /// The sums of which a part can be unknown.
    public enum Sum: String, Sendable, Hashable, Codable, CaseIterable {
        case marketValue, dayPnL, unrealizedPnL, percentOfNetLiquidation, betaWeightedDelta
    }

    public let count: Int
    /// How many positions have no figure for a sum: they are not in it (`A75`).
    public let missing: [Sum: Int]
    public let marketValue: Double
    public let stockValue: Double
    public let optionValue: Double
    public let costBasis: Double
    public let dayPnL: Double
    public let unrealizedPnL: Double
    public let percentOfNetLiquidation: Double
    public let betaWeightedDelta: Double
    public let estimatedMaintenanceMargin: Double

    public init(
        count: Int,
        marketValue: Double,
        stockValue: Double,
        optionValue: Double,
        costBasis: Double,
        dayPnL: Double,
        unrealizedPnL: Double,
        percentOfNetLiquidation: Double,
        betaWeightedDelta: Double,
        estimatedMaintenanceMargin: Double,
        missing: [Sum: Int] = [:]
    ) {
        self.missing = missing
        self.count = count
        self.marketValue = marketValue
        self.stockValue = stockValue
        self.optionValue = optionValue
        self.costBasis = costBasis
        self.dayPnL = dayPnL
        self.unrealizedPnL = unrealizedPnL
        self.percentOfNetLiquidation = percentOfNetLiquidation
        self.betaWeightedDelta = betaWeightedDelta
        self.estimatedMaintenanceMargin = estimatedMaintenanceMargin
    }

    /// Whether any position has a figure for `sum`. Without one there is no sum, and not one of zero.
    public func isKnown(_ sum: Sum) -> Bool { count == 0 || (missing[sum] ?? 0) < count }
}

/// Positions grouped under a single underlying symbol (`NVDA` = shares + options on `NVDA`, `FEATURE-SPEC.md` §2).
public struct UnderlyingPositionGroup: Sendable, Hashable, Codable, Identifiable {
    public let underlyingSymbol: String
    public let rows: [PositionRow]
    public let subtotal: PortfolioTotals

    public init(
        underlyingSymbol: String,
        rows: [PositionRow],
        subtotal: PortfolioTotals
    ) {
        self.underlyingSymbol = underlyingSymbol
        self.rows = rows
        self.subtotal = subtotal
    }

    public var id: String { underlyingSymbol }

    /// True when the table renders an explicit `"<SYM> subtotal"` footer row (`rows.count > 1` per `portfolio.js` line 195).
    public var showsSubtotalRow: Bool {
        rows.count > 1
    }
}

/// Complete arranged Portfolio `Positions` table projection with hover-freeze metadata and portfolio totals (`FEATURE-SPEC.md` §2, `portfolio.js`).
public struct PortfolioPositionsProjection: Sendable, Hashable, Codable {
    public static let orderHeldHintText = "Order held while you point here. Numbers keep updating."

    public let groups: [UnderlyingPositionGroup]
    public let rows: [PositionRow]
    public let totals: PortfolioTotals
    public let isSortedByLiveColumn: Bool
    public let isOrderHeldWhilePointing: Bool
    public let hintText: String?

    public init(
        groups: [UnderlyingPositionGroup],
        rows: [PositionRow],
        totals: PortfolioTotals,
        isSortedByLiveColumn: Bool,
        isOrderHeldWhilePointing: Bool,
        hintText: String?
    ) {
        self.groups = groups
        self.rows = rows
        self.totals = totals
        self.isSortedByLiveColumn = isSortedByLiveColumn
        self.isOrderHeldWhilePointing = isOrderHeldWhilePointing
        self.hintText = hintText
    }
}

/// Full or partial position-closing plan, including the ready-to-review `OrderDraft`, working orders/stops that full close cancels, and must-tick review warnings (`FEATURE-SPEC.md` §2, `core.js` `openRv`).
public struct PositionClosePlan: Sendable, Hashable, Codable {
    public let position: Position
    public let closeQuantity: Int
    public let isFullClose: Bool
    public let closingSide: OrderSide
    public let limitPrice: Double?
    public let closingDraft: OrderDraft
    /// All active non-cancelling single-contract working orders on this position that will be cancelled on a full close (`[]` on partial reduce).
    public let ordersToCancel: [Order]
    /// Protective stop / trailing-stop subset of `ordersToCancel`.
    public let protectiveStopsToCancel: [Order]
    /// Estimated pre-commission realized P&L at `limitPrice`.
    public let estimatedRealizedPnL: Double?
    /// Review warnings (including `"Closing cancels your <Order> × <Qty> on <Sym>."` with `mustTick == true`).
    public let warnings: [ReviewWarning]

    public init(
        position: Position,
        closeQuantity: Int,
        isFullClose: Bool,
        closingSide: OrderSide,
        limitPrice: Double?,
        closingDraft: OrderDraft,
        ordersToCancel: [Order],
        protectiveStopsToCancel: [Order],
        estimatedRealizedPnL: Double?,
        warnings: [ReviewWarning]
    ) {
        self.position = position
        self.closeQuantity = closeQuantity
        self.isFullClose = isFullClose
        self.closingSide = closingSide
        self.limitPrice = limitPrice
        self.closingDraft = closingDraft
        self.ordersToCancel = ordersToCancel
        self.protectiveStopsToCancel = protectiveStopsToCancel
        self.estimatedRealizedPnL = estimatedRealizedPnL
        self.warnings = warnings
    }
}

/// Return series convention when computing stock/ETF beta against `SPY` from IB daily bars.
public enum BetaReturnKind: String, Sendable, Hashable, Codable, CaseIterable {
    case simple
    case logarithmic
}

// MARK: - PortfolioCalculator

/// Pure calculator for live position rows, underlying grouping, beta & beta-weighted `SPY` delta from daily bars, pointer-hover `keepOrder`, and full-close order cancellation (`PLAN.md` T05).
public enum PortfolioCalculator: Sendable {
    public static let benchmarkSymbol = "SPY"

    // MARK: - Beta and Beta-Weighted SPY Delta

    /// Computes OLS beta (`Cov(r_asset, r_benchmark) / Var(r_benchmark)`) against `SPY` from daily OHLCV bars (`FEATURE-SPEC.md` §2, §8).
    /// Bars are paired by the New York date of their time: `tradeDayOffset` counts from the day of each answer, which can differ (`A74`).
    public static func beta(
        assetBars: [Bar],
        benchmarkBars: [Bar],
        returnKind: BetaReturnKind = .simple
    ) -> Double? {
        let validAsset = assetBars.filter { $0.close.isFinite && $0.close > 0 }
        let validBench = benchmarkBars.filter { $0.close.isFinite && $0.close > 0 }
        guard validAsset.count >= 3, validBench.count >= 3 else {
            return nil
        }

        func closes(_ bars: [Bar]) -> [TradeDate: Double] {
            var byDate: [TradeDate: Double] = [:]
            for bar in bars.sorted(by: { $0.timestamp < $1.timestamp }) {
                byDate[TradeDate(easternCalendarDateOf: bar.timestamp)] = bar.close
            }
            return byDate
        }
        let benchByDate = closes(validBench)
        let assetByDate = closes(validAsset)
        let pairedCloses: [(benchIndex: Int, asset: Double, bench: Double)] = benchByDate.keys.sorted().enumerated().compactMap { index, date in
            guard let assetClose = assetByDate[date], let benchClose = benchByDate[date] else { return nil }
            return (benchIndex: index, asset: assetClose, bench: benchClose)
        }

        guard pairedCloses.count >= 3 else { return nil }

        var assetReturns: [Double] = []
        var benchReturns: [Double] = []
        assetReturns.reserveCapacity(pairedCloses.count - 1)
        benchReturns.reserveCapacity(pairedCloses.count - 1)

        for idx in 1..<pairedCloses.count {
            let prev = pairedCloses[idx - 1]
            let curr = pairedCloses[idx]
            // Only compute 1-session returns across consecutive benchmark trading days so multi-session gaps are not mixed in.
            guard curr.benchIndex == prev.benchIndex + 1,
                  prev.asset > 0,
                  prev.bench > 0 else {
                continue
            }
            let rAsset: Double
            let rBench: Double
            switch returnKind {
            case .simple:
                rAsset = (curr.asset / prev.asset) - 1.0
                rBench = (curr.bench / prev.bench) - 1.0
            case .logarithmic:
                rAsset = log(curr.asset / prev.asset)
                rBench = log(curr.bench / prev.bench)
            }
            if rAsset.isFinite, rBench.isFinite {
                assetReturns.append(rAsset)
                benchReturns.append(rBench)
            }
        }

        let n = assetReturns.count
        guard n >= 2 else { return nil }

        let count = Double(n)
        let meanAsset = assetReturns.reduce(0.0, +) / count
        let meanBench = benchReturns.reduce(0.0, +) / count

        var covariance = 0.0
        var varianceBench = 0.0
        for idx in 0..<n {
            let dA = assetReturns[idx] - meanAsset
            let dB = benchReturns[idx] - meanBench
            covariance += dA * dB
            varianceBench += dB * dB
        }

        guard varianceBench > 1e-15 else { return nil }
        let rawBeta = covariance / varianceBench
        return rawBeta.isFinite ? cleanDecimal(rawBeta, decimals: 2) : nil
    }

    /// Computes betas against `SPY` for a dictionary of symbol daily bars (`SPY` itself evaluates to `1.0`).
    public static func betasBySymbol(
        dailyBarsBySymbol: [String: [Bar]],
        benchmarkSymbol: String = PortfolioCalculator.benchmarkSymbol,
        returnKind: BetaReturnKind = .simple
    ) -> [String: Double] {
        let normalizedBenchmark = (try? Contract.normalizeUSSymbol(benchmarkSymbol)) ?? benchmarkSymbol.uppercased()
        let benchmarkBars = dailyBarsBySymbol[normalizedBenchmark] ?? dailyBarsBySymbol[benchmarkSymbol] ?? []
        var result: [String: Double] = [:]
        for (rawSymbol, bars) in dailyBarsBySymbol {
            let sym = (try? Contract.normalizeUSSymbol(rawSymbol)) ?? rawSymbol.uppercased()
            if sym == normalizedBenchmark {
                result[sym] = 1.0
            } else if let computed = beta(assetBars: bars, benchmarkBars: benchmarkBars, returnKind: returnKind) {
                result[sym] = computed
            }
        }
        return result
    }

    /// Computes beta-weighted `SPY` share delta (`((shareDelta * underlyingPrice * beta) / spyPrice)`, rounded to 1 decimal, `DATA-KIT.md`).
    public static func betaWeightedDelta(
        shareEquivalentDelta: Double,
        underlyingPrice: Double,
        beta: Double,
        spyPrice: Double
    ) -> Double? {
        guard shareEquivalentDelta.isFinite,
              underlyingPrice.isFinite, underlyingPrice > 0,
              beta.isFinite,
              spyPrice.isFinite, spyPrice > 0 else {
            return nil
        }
        let raw = (shareEquivalentDelta * underlyingPrice * beta) / spyPrice
        return raw.isFinite ? cleanDecimal(raw, decimals: 1) : nil
    }

    // MARK: - IB Daily P&L Formula (`KD-FIX.md` §2)

    /// Computes IB daily P&L for a position from previous regular close and current-trade-date executions (`KD-FIX.md` §2, commissions excluded).
    public static func dayPnL(
        for position: Position,
        currentPrice: Double,
        previousClose: Double,
        todaysFills: [OrderExecution] = [],
        upTo cutoffTimestamp: Date? = nil,
        referenceTradeDate: TradeDate? = nil
    ) -> Double {
        guard currentPrice.isFinite, previousClose.isFinite else { return 0.0 }
        let matchingFills = todaysFills.filter { fill in
            guard executionMatchesPosition(fill, position: position) else { return false }
            if let referenceTradeDate {
                return executionTradeDate(fill) == referenceTradeDate
            }
            return true
        }
        let signedTotalToday = matchingFills.reduce(Decimal.zero) { acc, fill in
            acc + (fill.side == .buy ? fill.quantity : -fill.quantity)
        }
        let carriedQuantity = position.quantity - signedTotalToday

        let activeFills: [OrderExecution]
        if let cutoffTimestamp {
            activeFills = matchingFills.filter { $0.timestamp <= cutoffTimestamp }
        } else {
            activeFills = matchingFills
        }

        let signedActiveToday = activeFills.reduce(Decimal.zero) { acc, fill in
            acc + (fill.side == .buy ? fill.quantity : -fill.quantity)
        }
        let netActiveFillCost = activeFills.reduce(Decimal.zero) { acc, fill in
            let signedQty = fill.side == .buy ? fill.quantity : -fill.quantity
            return acc + signedQty * exactDecimal(fill.price)
        }
        let quantityAtMoment = carriedQuantity + signedActiveToday
        let raw = Decimal(position.multiplier) * (
            quantityAtMoment * exactDecimal(currentPrice)
                - carriedQuantity * exactDecimal(previousClose)
                - netActiveFillCost
        )
        return roundDecimalToDouble(raw, decimals: 2)
    }

    // MARK: - Live Position Row Computation

    /// Computes live `PositionRow`s with market values, daily & unrealized P&L, `% Net liq`, beta-weighted `SPY` delta, greeks, maintenance margin estimates, and working orders (`PLAN.md` T05, `keel-data.js` `positionRows`).
    ///
    /// With `usesStoredValuation` the price, the value and the P&L that a position carries itself (`reqPnLSingle`) are shown as
    /// they are; the quotes only fill in what it does not carry (`PLAN.md` A15: one number for one position on every surface).
    public static func positionRows(
        positions: [Position],
        quotesBySymbol: [String: Quote],
        optionQuotesByContractId: [String: Quote] = [:],
        account: AccountFigures? = nil,
        netLiquidationOverride: Double? = nil,
        workingOrders: [Order] = [],
        todaysFills: [OrderExecution]? = nil,
        betasBySymbol: [String: Double] = [:],
        dailyBarsBySymbol: [String: [Bar]] = [:],
        referenceTradeDate: TradeDate,
        now: Date? = nil,
        usesStoredValuation: Bool = false
    ) -> [PositionRow] {
        var resolvedBetas: [String: Double] = [:]
        if !dailyBarsBySymbol.isEmpty {
            resolvedBetas = Self.betasBySymbol(dailyBarsBySymbol: dailyBarsBySymbol)
        }
        for (rawSym, betaValue) in betasBySymbol where betaValue.isFinite {
            let sym = (try? Contract.normalizeUSSymbol(rawSym)) ?? rawSym.uppercased()
            resolvedBetas[sym] = betaValue
        }

        let spyPrice = quotesBySymbol.value(forUnderlying: benchmarkSymbol)?.last
            ?? quotesBySymbol.value(forUnderlying: benchmarkSymbol)?.referencePrice

        let fillsOnTradeDate = todaysFills?.filter { executionTradeDate($0) == referenceTradeDate }

        let activeOrders = workingOrders.filter { $0.status.isWorking }

        struct PartialRow {
            let position: Position
            let underlyingSymbol: String
            let label: String
            let tableSymbolTitle: String
            let name: String
            let lastPrice: Double?
            let valuationPrice: Double?
            let underlyingLastPrice: Double?
            let underlyingQuote: Quote?
            let optionQuote: Quote?
            let activeGreeks: OptionGreeks?
            let changePercent: Double?
            let costBasis: Double
            let marketValue: Double?
            let dayPnL: Double?
            let unrealizedPnL: Double?
            let unrealizedPercent: Double?
            let realizedTodayPnL: Double?
            let beta: Double?
            let betaWeightedDelta: Double?
            let positionDelta: Double?
            let positionGamma: Double?
            let positionTheta: Double?
            let positionVega: Double?
            let estimatedMaintenanceMargin: Double?
            let daysToExpiry: Int?
            let impliedVolatility: Double?
            let matchingOrders: [Order]
            let orderLegs: PositionOrderLegs
        }

        let shortOptions = ShortOptionCover(positions: positions)
        var partials: [PartialRow] = []
        partials.reserveCapacity(positions.count)

        for position in positions {
            let contract = position.contract
            let underlying = contract.symbol
            let isOpt = (contract.kind == .option)
            let underlyingQuote = quotesBySymbol.value(forUnderlying: underlying)
            let optionQuote = isOpt
                ? (optionQuotesByContractId[contract.id] ?? optionQuotesByContractId[position.id] ?? quotesBySymbol[contract.id])
                : nil

            let underlyingLast = underlyingQuote?.last
                ?? underlyingQuote?.referencePrice
                ?? position.greeks?.underlyingPrice
                ?? (isOpt ? nil : position.marketPrice)

            let activeGreeks = optionQuote?.greeks ?? position.greeks
            let hasAuthoritativePositionPnL = usesStoredValuation
                && position.marketPrice != nil
                && (position.dayPnL != nil || position.unrealizedPnL != nil)

            let valuationPrice: Double?
            if hasAuthoritativePositionPnL, let brokerPrice = position.marketPrice {
                // A share also trades between two cents, whatever the step of its orders is.
                let priceDecimals = isOpt ? 2 : max(4, OrderPriceGrid.decimalPlaces(of: contract.minTick))
                valuationPrice = cleanDecimal(brokerPrice, decimals: priceDecimals)
            } else if isOpt {
                if let directOptPrice = optionQuote?.markPrice ?? optionQuote?.last ?? optionQuote?.midpoint {
                    valuationPrice = cleanDecimal(directOptPrice, decimals: 2)
                } else if let baseMark = position.marketPrice,
                          let spot = underlyingLast,
                          let baseSpot = position.greeks?.underlyingPrice,
                          let delta = activeGreeks?.delta {
                    let dU = spot - baseSpot
                    let gamma = activeGreeks?.gamma ?? 0.0
                    let minPriceFloor = baseMark > 0 ? min(baseMark, 0.01) : 0.0
                    let approx = max(minPriceFloor, cleanDecimal(baseMark + delta * dU + 0.5 * gamma * dU * dU, decimals: 2))
                    valuationPrice = approx
                } else {
                    valuationPrice = position.marketPrice.map { cleanDecimal($0, decimals: 2) }
                }
            } else {
                let priceDecimals = max(4, OrderPriceGrid.decimalPlaces(of: contract.minTick))
                valuationPrice = (underlyingQuote?.last ?? underlyingQuote?.referencePrice ?? position.marketPrice)
                    .map { cleanDecimal($0, decimals: priceDecimals) }
            }

            // What the person reads as Last is the last trade; value and P&L stay with the price IBKR values the position at (`A116`).
            let lastPrice = Self.lastTrade(of: isOpt ? optionQuote : underlyingQuote, isOption: isOpt, on: referenceTradeDate)
                .map { cleanDecimal($0, decimals: isOpt ? 2 : max(4, OrderPriceGrid.decimalPlaces(of: contract.minTick))) }
                ?? (isOpt ? optionQuote?.markPrice ?? position.marketPrice : nil).map { cleanDecimal($0, decimals: 2) } ?? valuationPrice

            let unitDecimal = position.quantity * Decimal(position.multiplier)
            let unitCount = Double(unitDecimal)
            let costBasis = roundDecimalToDouble(exactDecimal(position.averagePrice) * unitDecimal, decimals: 2)
            let marketValue: Double?
            if hasAuthoritativePositionPnL, let explicitMV = position.marketValue {
                marketValue = cleanDecimal(explicitMV, decimals: 2)
            } else {
                marketValue = valuationPrice.map { roundDecimalToDouble(unitDecimal * exactDecimal($0), decimals: 2) }
            }

            let unrealizedPnL: Double?
            if hasAuthoritativePositionPnL, let explicitUnrealized = position.unrealizedPnL {
                unrealizedPnL = cleanDecimal(explicitUnrealized, decimals: 2)
            } else if let valuationPrice {
                unrealizedPnL = roundDecimalToDouble(
                    (exactDecimal(valuationPrice) - exactDecimal(position.averagePrice)) * unitDecimal,
                    decimals: 2
                )
            } else {
                unrealizedPnL = position.unrealizedPnL.map { cleanDecimal($0, decimals: 2) }
            }

            let unrealizedPercent: Double?
            if let unrealizedPnL, abs(costBasis) > 0 {
                unrealizedPercent = cleanDecimal((unrealizedPnL / abs(costBasis)) * 100.0, decimals: 2)
            } else {
                unrealizedPercent = nil
            }

            // Daily P&L resolution:
            // 1. If store-held position carries authoritative reqPnLSingle valuation (`usesStoredValuation`), use `position.dayPnL` directly.
            // 2. If today's fills and previousClose are supplied, use exact IB daily P&L formula (`KD-FIX.md` §2).
            // 3. Else if `position.dayPnL` is present, tick-adjust from `position.marketPrice` when `valuationPrice` moved.
            // 4. Else if `previousClose` is available, compute `(valuationPrice - prevClose) * qty * mult`.
            let resolvedPrevClose = position.previousClose
                ?? (isOpt ? optionQuote?.previousClose : underlyingQuote?.previousClose)
            let resolvedDayPnL: Double?
            if hasAuthoritativePositionPnL, let explicitDay = position.dayPnL {
                resolvedDayPnL = cleanDecimal(explicitDay, decimals: 2)
            } else if let fillsOnTradeDate, let valuationPrice, let prevClose = resolvedPrevClose {
                resolvedDayPnL = Self.dayPnL(
                    for: position,
                    currentPrice: valuationPrice,
                    previousClose: prevClose,
                    todaysFills: fillsOnTradeDate,
                    referenceTradeDate: referenceTradeDate
                )
            } else if let explicitDay = position.dayPnL {
                if let valuationPrice, let basePrice = position.marketPrice {
                    resolvedDayPnL = roundDecimalToDouble(
                        exactDecimal(explicitDay) + unitDecimal * (exactDecimal(valuationPrice) - exactDecimal(basePrice)),
                        decimals: 2
                    )
                } else {
                    resolvedDayPnL = cleanDecimal(explicitDay, decimals: 2)
                }
            } else if let valuationPrice, let prevClose = resolvedPrevClose {
                resolvedDayPnL = roundDecimalToDouble(
                    unitDecimal * (exactDecimal(valuationPrice) - exactDecimal(prevClose)),
                    decimals: 2
                )
            } else {
                resolvedDayPnL = nil
            }

            let changePercent: Double?
            if isOpt {
                if let mv = marketValue, let day = resolvedDayPnL {
                    let priorValue = mv - day
                    changePercent = abs(priorValue) > 1e-9
                        ? cleanDecimal((day / priorValue) * 100.0, decimals: 2)
                        : nil
                } else {
                    changePercent = nil
                }
            } else if let qChg = underlyingQuote?.changePercent {
                changePercent = cleanDecimal(qChg, decimals: 2)
            } else if underlyingQuote?.closeWithoutTrade != nil {
                // Its close against its close is no change (`A116`).
                changePercent = nil
            } else if let lastPrice, let prev = resolvedPrevClose, prev > 0 {
                changePercent = cleanDecimal(((lastPrice - prev) / prev) * 100.0, decimals: 2)
            } else {
                changePercent = nil
            }

            let rowBeta = resolvedBetas[underlying]
            let posDelta: Double?
            let posGamma: Double?
            let posTheta: Double?
            let posVega: Double?
            if isOpt {
                posDelta = activeGreeks?.delta.map { cleanDecimal($0 * unitCount, decimals: 4) }
                posGamma = activeGreeks?.gamma.map { cleanDecimal($0 * unitCount, decimals: 4) }
                posTheta = activeGreeks?.theta.map { cleanDecimal($0 * unitCount, decimals: 4) }
                posVega = activeGreeks?.vega.map { cleanDecimal($0 * unitCount, decimals: 4) }
            } else {
                posDelta = Double(position.quantity)
                posGamma = nil
                posTheta = nil
                posVega = nil
            }

            let bwd: Double?
            if let shareDelta = posDelta,
               let spot = underlyingLast,
               let rowBeta,
               let spyPrice {
                bwd = Self.betaWeightedDelta(
                    shareEquivalentDelta: shareDelta,
                    underlyingPrice: spot,
                    beta: rowBeta,
                    spyPrice: spyPrice
                )
            } else {
                bwd = nil
            }

            let estMaintMargin: Double?
            if isOpt {
                if position.quantity < 0 {
                    estMaintMargin = shortOptions.needs[position.id]?.margin(spot: underlyingLast, nakedShare: 0.20)
                        .map { cleanDecimal($0, decimals: 2) }
                } else {
                    estMaintMargin = 0.0
                }
            } else {
                estMaintMargin = marketValue.map { cleanDecimal(abs($0) * 0.25, decimals: 2) }
            }

            let dte: Int?
            if let optSpec = contract.option, let expDate = TradeDate(yyyymmdd: optSpec.expiry) {
                // The fills count by the trade date, the days to an expiry by the calendar.
                dte = now.map { OptionExpiryTime.days(until: expDate, at: $0) } ?? expDate.calendarDays(from: referenceTradeDate)
            } else {
                dte = nil
            }

            let rowIV: Double?
            if isOpt {
                rowIV = activeGreeks?.impliedVolatility
                    ?? optionQuote?.optionImpliedVolatility
            } else {
                rowIV = nil
            }

            let matchingOrders = activeOrders.filter {
                orderMatchesPosition($0, position: position)
                    && !isDormantChildOrder($0, in: activeOrders)
            }
            let legs = classifyOrderLegs(
                for: position,
                referencePrice: lastPrice ?? position.averagePrice,
                workingOrders: matchingOrders
            )

            let label = contract.displayLabel
            let tableSymbolTitle: String
            let fullName: String
            if let opt = contract.option {
                tableSymbolTitle = "\(underlying) \(opt.shortExpiryLabel) \(opt.strikeLabel) \(opt.right.label)"
                fullName = contract.longDisplayLabel
            } else {
                tableSymbolTitle = underlying
                fullName = contract.name ?? underlying
            }

            // `ANSWERS.md` T05: never read `PnLSingle.realizedPNL` (`position.realizedPnL`); sum `realizedPnL` of today's executions for this position's contract on Keel's trade date.
            let rowRealized: Double?
            if let fillsOnTradeDate {
                var realizedSum = Decimal.zero
                var sawRealized = false
                for fill in fillsOnTradeDate where executionMatchesPosition(fill, position: position) {
                    if let realized = fill.realizedPnL, realized.isFinite {
                        realizedSum += exactDecimal(realized)
                        sawRealized = true
                    }
                }
                rowRealized = sawRealized ? roundDecimalToDouble(realizedSum, decimals: 2) : nil
            } else {
                rowRealized = nil
            }

            partials.append(
                PartialRow(
                    position: position,
                    underlyingSymbol: underlying,
                    label: label,
                    tableSymbolTitle: tableSymbolTitle,
                    name: fullName,
                    lastPrice: lastPrice,
                    valuationPrice: valuationPrice,
                    underlyingLastPrice: underlyingLast,
                    underlyingQuote: underlyingQuote,
                    optionQuote: optionQuote,
                    activeGreeks: activeGreeks,
                    changePercent: changePercent,
                    costBasis: costBasis,
                    marketValue: marketValue,
                    dayPnL: resolvedDayPnL,
                    unrealizedPnL: unrealizedPnL,
                    unrealizedPercent: unrealizedPercent,
                    realizedTodayPnL: rowRealized,
                    beta: rowBeta,
                    betaWeightedDelta: bwd,
                    positionDelta: posDelta,
                    positionGamma: posGamma,
                    positionTheta: posTheta,
                    positionVega: posVega,
                    estimatedMaintenanceMargin: estMaintMargin,
                    daysToExpiry: dte,
                    impliedVolatility: rowIV,
                    matchingOrders: matchingOrders,
                    orderLegs: legs
                )
            )
        }

        // Live net liquidation denominator (`keel-data.js` line 1129).
        let liveNetLiquidation: Double?
        if let overrideNL = netLiquidationOverride, overrideNL.isFinite, overrideNL > 0 {
            liveNetLiquidation = overrideNL
        } else if let account, account.netLiquidation.isFinite {
            let allHaveBaseMarkAndLast = !partials.isEmpty
                && partials.allSatisfy { $0.position.marketPrice != nil && $0.valuationPrice != nil }
            let adjusted: Double
            if allHaveBaseMarkAndLast {
                let tickDelta = partials.reduce(Decimal.zero) { acc, p in
                    guard let last = p.valuationPrice, let base = p.position.marketPrice else { return acc }
                    let units = p.position.quantity * Decimal(p.position.multiplier)
                    return acc + units * (exactDecimal(last) - exactDecimal(base))
                }
                adjusted = roundDecimalToDouble(exactDecimal(account.netLiquidation) + tickDelta, decimals: 2)
            } else if !partials.isEmpty, !account.missing.contains(.dayPnL), partials.allSatisfy({ $0.dayPnL != nil }) {
                let sumDayPnL = partials.reduce(Decimal.zero) { $0 + exactDecimal($1.dayPnL ?? 0.0) }
                adjusted = roundDecimalToDouble(
                    exactDecimal(account.netLiquidation) + sumDayPnL - exactDecimal(account.dayPnL),
                    decimals: 2
                )
            } else {
                adjusted = account.netLiquidation
            }
            liveNetLiquidation = adjusted > 0 ? adjusted : account.netLiquidation
        } else {
            liveNetLiquidation = nil
        }

        return partials.map { p in
            let pctNetLiq: Double?
            if let mv = p.marketValue, let nl = liveNetLiquidation, nl > 0 {
                pctNetLiq = cleanDecimal((mv / nl) * 100.0, decimals: 2)
            } else {
                pctNetLiq = nil
            }
            let q = p.position.contract.kind == .option ? p.optionQuote : p.underlyingQuote
            let delayed = (p.underlyingQuote?.feedKind.isDelayed == true)

            var row = PositionRow(
                id: p.position.id,
                position: p.position,
                contract: p.position.contract,
                underlyingSymbol: p.underlyingSymbol,
                label: p.label,
                tableSymbolTitle: p.tableSymbolTitle,
                name: p.name,
                kind: p.position.contract.kind,
                quantity: p.position.quantity,
                multiplier: p.position.multiplier,
                averagePrice: p.position.averagePrice,
                lastPrice: p.lastPrice,
                underlyingLastPrice: p.underlyingLastPrice,
                bid: q?.bid,
                ask: q?.ask,
                dayLow: q?.low,
                dayHigh: q?.high,
                volume: q?.volume,
                isDelayed: delayed,
                changePercent: p.changePercent,
                costBasis: p.costBasis,
                marketValue: p.marketValue,
                dayPnL: p.dayPnL,
                unrealizedPnL: p.unrealizedPnL,
                unrealizedPercent: p.unrealizedPercent,
                realizedTodayPnL: p.realizedTodayPnL,
                percentOfNetLiquidation: pctNetLiq,
                beta: p.beta,
                betaWeightedDelta: p.betaWeightedDelta,
                positionDelta: p.positionDelta,
                positionGamma: p.positionGamma,
                positionTheta: p.positionTheta,
                positionVega: p.positionVega,
                greeks: p.activeGreeks,
                estimatedMaintenanceMargin: p.estimatedMaintenanceMargin,
                daysToExpiry: p.daysToExpiry,
                impliedVolatility: p.impliedVolatility,
                workingOrders: p.matchingOrders,
                workingOrderLegs: p.orderLegs
            )
            row.valuationPrice = p.valuationPrice
            return row
        }
    }

    // MARK: - Totals, Grouping, Sorting, and Pointer-Hover `keepOrder`

    /// Aggregates totals across any slice of `PositionRow`s (`DATA-KIT.md` `KD.totals`).
    public static func totals(for rows: [PositionRow]) -> PortfolioTotals {
        var mv = Decimal.zero
        var stk = Decimal.zero
        var opt = Decimal.zero
        var cost = Decimal.zero
        var day = Decimal.zero
        var unr = Decimal.zero
        var pct = Decimal.zero
        var bwd = Decimal.zero
        var mm = Decimal.zero
        var missing: [PortfolioTotals.Sum: Int] = [:]

        for row in rows {
            let figures: [(PortfolioTotals.Sum, Double?)] = [
                (.marketValue, row.marketValue), (.dayPnL, row.dayPnL), (.unrealizedPnL, row.unrealizedPnL),
                (.percentOfNetLiquidation, row.percentOfNetLiquidation), (.betaWeightedDelta, row.betaWeightedDelta)
            ]
            for (sum, figure) in figures where figure == nil { missing[sum, default: 0] += 1 }
            let rowMV = exactDecimal(row.marketValue ?? 0.0)
            mv += rowMV
            if row.isOption {
                opt += rowMV
            } else {
                stk += rowMV
            }
            cost += exactDecimal(row.costBasis)
            day += exactDecimal(row.dayPnL ?? 0.0)
            unr += exactDecimal(row.unrealizedPnL ?? 0.0)
            pct += exactDecimal(row.percentOfNetLiquidation ?? 0.0)
            bwd += exactDecimal(row.betaWeightedDelta ?? 0.0)
            mm += exactDecimal(row.estimatedMaintenanceMargin ?? 0.0)
        }

        return PortfolioTotals(
            count: rows.count,
            marketValue: roundDecimalToDouble(mv, decimals: 2),
            stockValue: roundDecimalToDouble(stk, decimals: 2),
            optionValue: roundDecimalToDouble(opt, decimals: 2),
            costBasis: roundDecimalToDouble(cost, decimals: 2),
            dayPnL: roundDecimalToDouble(day, decimals: 2),
            unrealizedPnL: roundDecimalToDouble(unr, decimals: 2),
            percentOfNetLiquidation: roundDecimalToDouble(pct, decimals: 2),
            betaWeightedDelta: roundDecimalToDouble(bwd, decimals: 1),
            estimatedMaintenanceMargin: roundDecimalToDouble(mm, decimals: 2),
            missing: missing
        )
    }

    /// Freezes a sorted list to `previousIds` while the pointer hovers over the table, appending newly arrived items at the end and keeping live values fresh (`keel-ui.js` `KU.keepOrder`, `FEATURE-SPEC.md` §2).
    public static func keepOrder<Element>(
        previousIds: [String],
        rows: [Element],
        idOf: (Element) -> String
    ) -> [Element] {
        guard !previousIds.isEmpty, rows.count > 1 else {
            return rows
        }
        var rankById: [String: Int] = [:]
        rankById.reserveCapacity(previousIds.count)
        for (idx, id) in previousIds.enumerated() where rankById[id] == nil {
            rankById[id] = idx
        }
        let baseOffset = previousIds.count
        return rows.enumerated()
            .map { offset, element in
                let rank = rankById[idOf(element)] ?? (baseOffset + offset)
                return (rank: rank, element: element)
            }
            .sorted { $0.rank < $1.rank }
            .map(\.element)
    }

    /// `Identifiable` convenience overload of `keepOrder(previousIds:rows:idOf:)`.
    public static func keepOrder<Element: Identifiable>(
        previousIds: [String],
        rows: [Element]
    ) -> [Element] where Element.ID == String {
        keepOrder(previousIds: previousIds, rows: rows, idOf: \.id)
    }

    /// Groups `PositionRow`s by `underlyingSymbol` (`NVDA` = shares + options), filters by asset class, sorts, and freezes group order when `heldGroupOrder` is active on a live-sorted column (`FEATURE-SPEC.md` §2, `portfolio.js`).
    public static func projectPositions(
        rows: [PositionRow],
        filter: PortfolioAssetFilter = .all,
        sort: PortfolioSortDescriptor? = nil,
        heldGroupOrder: [String]? = nil
    ) -> PortfolioPositionsProjection {
        let filtered = rows.filter { filter.matches($0.kind) }

        var orderedSymbols: [String] = []
        var rowsBySymbol: [String: [PositionRow]] = [:]
        for row in filtered {
            if rowsBySymbol[row.underlyingSymbol] == nil {
                orderedSymbols.append(row.underlyingSymbol)
            }
            rowsBySymbol[row.underlyingSymbol, default: []].append(row)
        }

        let isLiveSort = (sort?.column.isLive == true)
        let isHeld: Bool

        if let sort {
            orderedSymbols.sort { lhsSym, rhsSym in
                let lhsRows = rowsBySymbol[lhsSym] ?? []
                let rhsRows = rowsBySymbol[rhsSym] ?? []
                return compareGroups(
                    lhsSymbol: lhsSym,
                    lhsRows: lhsRows,
                    rhsSymbol: rhsSym,
                    rhsRows: rhsRows,
                    sort: sort
                )
            }
            if isLiveSort, let heldGroupOrder, !heldGroupOrder.isEmpty {
                orderedSymbols = keepOrder(previousIds: heldGroupOrder, rows: orderedSymbols, idOf: { $0 })
                isHeld = true
            } else {
                isHeld = false
            }
        } else {
            isHeld = false
        }

        let groups = orderedSymbols.compactMap { sym -> UnderlyingPositionGroup? in
            guard let groupRows = rowsBySymbol[sym], !groupRows.isEmpty else { return nil }
            return UnderlyingPositionGroup(
                underlyingSymbol: sym,
                rows: groupRows,
                subtotal: totals(for: groupRows)
            )
        }

        let arrangedRows = groups.flatMap(\.rows)
        return PortfolioPositionsProjection(
            groups: groups,
            rows: arrangedRows,
            totals: totals(for: arrangedRows),
            isSortedByLiveColumn: isLiveSort,
            isOrderHeldWhilePointing: isHeld,
            hintText: isHeld ? PortfolioPositionsProjection.orderHeldHintText : nil
        )
    }

    // MARK: - Full-Close Working-Stop / Working-Order Cancellation Plan

    /// Builds a `PositionClosePlan` identifying working orders (and protective stops) that a full close cancels, along with must-tick review warnings (`FEATURE-SPEC.md` §2, `core.js` `openRv`).
    public static func closePlan(
        for position: Position,
        closeQuantity: Int? = nil,
        workingOrders: [Order],
        quote: Quote? = nil,
        accountNetLiquidation: Double? = nil,
        accountMode: AccountMode = .paper,
        now: Date,
        priceIncrementRule: PriceIncrementRule? = nil
    ) -> PositionClosePlan {
        let totalHeld = abs(position.quantity)
        // IBKR sells whole shares only over its interface: a part of one stays, and closing means every whole share.
        let wholeHeld = totalHeld.wholeShares
        let resolvedQuantity = min(wholeHeld, max(1, closeQuantity ?? wholeHeld))
        let isFullClose = resolvedQuantity >= wholeHeld
        let closingSide: OrderSide = position.isLong ? .sell : .buy

        let rawLimitPrice: Double?
        if position.contract.kind == .option {
            rawLimitPrice = quote?.markPrice ?? position.marketPrice ?? quote?.midpoint ?? quote?.last
        } else {
            let sideQuote = position.isLong ? quote?.bid : quote?.ask
            rawLimitPrice = sideQuote ?? quote?.last ?? position.marketPrice
        }
        let limitPrice: Double? = rawLimitPrice.map { raw in
            let snapped = OrderPriceGrid.snap(raw, contract: position.contract, rule: priceIncrementRule)
            let minTick = OrderPriceGrid.increment(forPrice: max(0.0, snapped), contract: position.contract, rule: priceIncrementRule)
            return max(minTick, snapped)
        }

        let liveNonCancelling = workingOrders.filter { order in
            order.status.isWorking
                && order.status != .pendingCancel
                && order.status != .preCancelled
                && !order.isCombo
                && orderMatchesPosition(order, position: position)
                && !isDormantChildOrder(order, in: workingOrders)
        }

        let ordersToCancel: [Order] = isFullClose ? liveNonCancelling : []

        let protectiveStops = ordersToCancel.filter { order in
            order.side == closingSide && isStopOrTrailingOrderType(order.orderType)
        }

        let estimatedRealized: Double?
        if let limitPrice {
            let direction = Decimal(position.isLong ? 1 : -1)
            let raw = (exactDecimal(limitPrice) - exactDecimal(position.averagePrice))
                * Decimal(resolvedQuantity * position.multiplier)
                * direction
            estimatedRealized = roundDecimalToDouble(raw, decimals: 2)
        } else {
            estimatedRealized = nil
        }

        let closingDraft = OrderDraft(
            id: "close-\(position.id)",
            contract: position.contract,
            side: closingSide,
            orderType: limitPrice != nil ? "LMT" : "MKT",
            sizeMode: .shares,
            quantity: resolvedQuantity,
            limitPrice: limitPrice,
            tif: .day,
            tradingHours: .regular,
            isClosingPosition: isFullClose,
            isTouched: true
        )

        var warnings: [ReviewWarning] = []
        for working in ordersToCancel {
            let desc = OrderDescriber.describe(
                working,
                context: OrderDescriptionContext(quote: quote, now: now)
            )
            warnings.append(
                ReviewWarning(
                    id: "cancel-\(working.id)",
                    text: "Closing cancels your \(desc.title) \u{00D7} \(KeelFormat.quantity(working.remainingQuantity)) on \(working.contract.displayLabel).",
                    mustTick: true
                )
            )
        }

        let baseWarnings = OrderDescriber.warnings(
            closingDraft,
            quoteAtReview: quote,
            position: position,
            context: ReviewWarningContext(
                accountNetLiquidation: accountNetLiquidation,
                accountMode: accountMode,
                ordersCancelledByClose: [],
                priceIncrementRule: priceIncrementRule
            )
        )
        for warning in baseWarnings where !warnings.contains(where: { $0.id == warning.id }) {
            warnings.append(warning)
        }

        // Non-active session notice when closing outside regular hours or after a half-day 1:00 PM ET close (`core.js:371`, `HOURS-SPEC.md` §1–2).
        let schedule = position.contract.sessionSchedule()
        if !closingDraft.tradingHours.covers(schedule.session(at: now)) {
            warnings.append(
                ReviewWarning(
                    id: "session",
                    text: schedule.statusSentence(
                        choice: closingDraft.tradingHours,
                        tif: closingDraft.tif,
                        now: now
                    ),
                    mustTick: false
                )
            )
        }

        // Partial-reduce oversell / overcover warning when remaining uncancelled exit orders exceed held size (`core.js:365-372`).
        let cancelIds = Set(ordersToCancel.map(\.id))
        let remainingSameSideAll = liveNonCancelling.filter { order in
            !cancelIds.contains(order.id) && order.side == closingSide && order.remainingQuantity > 0
        }
        var ocaMaxByGroup: [String: Order] = [:]
        for order in remainingSameSideAll {
            if let oca = order.ocaGroup, !oca.isEmpty {
                if let prev = ocaMaxByGroup[oca], prev.remainingQuantity >= order.remainingQuantity {
                    continue
                }
                ocaMaxByGroup[oca] = order
            }
        }
        var seenOCA = Set<String>()
        var countedSameSide: [Order] = []
        for order in remainingSameSideAll {
            if let oca = order.ocaGroup, !oca.isEmpty {
                if seenOCA.insert(oca).inserted, let chosen = ocaMaxByGroup[oca] {
                    countedSameSide.append(chosen)
                }
            } else {
                countedSameSide.append(order)
            }
        }

        if !countedSameSide.isEmpty {
            let committedQty = countedSameSide.reduce(Decimal.zero) { $0 + $1.remainingQuantity }
            let excess = Decimal(resolvedQuantity) - totalHeld + committedQty
            if excess > 0 {
                let orderListText = countedSameSide.map { working in
                    let desc = OrderDescriber.describe(
                        working,
                        context: OrderDescriptionContext(quote: quote, now: now)
                    )
                    return "\(desc.title) \u{00D7} \(KeelFormat.quantity(working.remainingQuantity))"
                }.joined(separator: ", ")
                let actionVerb = (closingSide == .sell) ? "sells" : "buys"
                let tailClause = (closingSide == .sell)
                    ? "hold: that part would be a short sale."
                    : "are short: that part would open a long position."
                warnings.append(
                    ReviewWarning(
                        id: "short",
                        text: "With your working orders (\(orderListText)) this \(actionVerb) \(KeelFormat.quantity(excess)) more than you \(tailClause)",
                        mustTick: true
                    )
                )
            }
        }

        return PositionClosePlan(
            position: position,
            closeQuantity: resolvedQuantity,
            isFullClose: isFullClose,
            closingSide: closingSide,
            limitPrice: limitPrice,
            closingDraft: closingDraft,
            ordersToCancel: ordersToCancel,
            protectiveStopsToCancel: protectiveStops,
            estimatedRealizedPnL: estimatedRealized,
            warnings: warnings
        )
    }

    // MARK: - Internal Helpers

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    internal static func exactDecimal(_ value: Double) -> Decimal {
        guard value.isFinite else { return .zero }
        if let parsed = Decimal(string: String(value), locale: posixLocale), !parsed.isNaN {
            return parsed
        }
        return Decimal(value)
    }

    internal static func roundDecimalToDouble(_ sourceInput: Decimal, decimals: Int) -> Double {
        var source = sourceInput
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, max(0, decimals), .plain)
        let text = NSDecimalString(&rounded, posixLocale)
        let result = Double(text) ?? NSDecimalNumber(decimal: rounded).doubleValue
        return result == 0.0 ? 0.0 : result
    }

    internal static func addMoney(_ lhs: Double, _ rhs: Double, decimals: Int = 2) -> Double {
        roundDecimalToDouble(exactDecimal(lhs) + exactDecimal(rhs), decimals: decimals)
    }

    internal static func subtractMoney(_ lhs: Double, _ rhs: Double, decimals: Int = 2) -> Double {
        roundDecimalToDouble(exactDecimal(lhs) - exactDecimal(rhs), decimals: decimals)
    }

    internal static func cleanDecimal(_ value: Double, decimals: Int) -> Double {
        guard value.isFinite else { return 0.0 }
        return roundDecimalToDouble(exactDecimal(value), decimals: max(0, decimals))
    }

    /// The price of the last trade. An option whose last trade is of an earlier day has none: it is worth something else by now. A stock
    /// that has not traded today stands at its close.
    private static func lastTrade(of quote: Quote?, isOption: Bool, on day: TradeDate) -> Double? {
        guard let quote else { return nil }
        guard isOption else { return quote.shownPrice.flatMap { $0 > 0 ? $0 : nil } }
        guard let last = quote.last, last > 0 else { return nil }
        let isOfToday = quote.lastTradeTimestamp.map { SessionSchedule.usEquities.tradeDate(at: $0) == day } ?? ((quote.volume ?? 0) > 0)
        return isOfToday ? last : nil
    }

    /// The trade date of a fill comes from its time: `tradeDayOffset` counts from the day on which it was written.
    private static func executionTradeDate(_ execution: OrderExecution) -> TradeDate {
        if execution.contract.kind == .option {
            return SessionSchedule.usEquities.tradeDate(at: execution.timestamp)
        }
        return execution.contract.sessionSchedule().tradeDate(at: execution.timestamp)
    }

    private static func isDormantChildOrder(_ order: Order, in orders: [Order]) -> Bool {
        if OrderWaitingReason.hasChildHold(order.whyHeld) {
            return true
        }
        if let parentId = order.parentId, parentId != 0, parentId != order.orderId,
           orders.contains(where: { candidate in
               candidate.clientId == order.clientId
                   && candidate.orderId == parentId
                   && candidate.status.isWorking
                   && candidate.filledQuantity == 0
           }) {
            return true
        }
        if let parentPermId = order.parentPermId, parentPermId != 0, parentPermId != order.permId,
           orders.contains(where: { candidate in
               candidate.permId == parentPermId
                   && candidate.status.isWorking
                   && candidate.filledQuantity == 0
           }) {
            return true
        }
        return false
    }

    private static func executionMatchesPosition(_ execution: OrderExecution, position: Position) -> Bool {
        if position.contract.kind == .option {
            return execution.contract.kind == .option && execution.contract.id == position.contract.id
        }
        return execution.contract.kind != .option && execution.contract.symbol == position.contract.symbol
    }

    private static func orderMatchesPosition(_ order: Order, position: Position) -> Bool {
        if order.isCombo {
            return false
        }
        if position.contract.kind == .option {
            return order.contract.kind == .option && order.contract.id == position.contract.id
        }
        return order.contract.kind != .option && order.contract.symbol == position.contract.symbol
    }

    private static func isStopOrTrailingOrderType(_ orderType: String) -> Bool {
        let upper = orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard upper != "TRAIL MIT" else { return false }
        return upper.hasPrefix("STP") || upper.hasPrefix("TRAIL")
    }

    private static func classifyOrderLegs(
        for position: Position,
        referencePrice: Double,
        workingOrders: [Order]
    ) -> PositionOrderLegs {
        let exitSide: OrderSide = position.isLong ? .sell : .buy
        var entry: [Order] = []
        var stop: [Order] = []
        var target: [Order] = []

        for order in workingOrders {
            if order.side != exitSide {
                entry.append(order)
            } else if isStopOrTrailingOrderType(order.orderType) {
                stop.append(order)
            } else {
                target.append(order)
            }
        }

        let distanceSort: (Order, Order) -> Bool = { lhs, rhs in
            let lhsPx = orderSortPrice(lhs, referencePrice: referencePrice)
            let rhsPx = orderSortPrice(rhs, referencePrice: referencePrice)
            return abs(lhsPx - referencePrice) < abs(rhsPx - referencePrice)
        }
        entry.sort(by: distanceSort)
        stop.sort(by: distanceSort)
        target.sort(by: distanceSort)

        return PositionOrderLegs(entry: entry, stop: stop, target: target)
    }

    private static func orderSortPrice(_ order: Order, referencePrice: Double) -> Double {
        let upper = order.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if upper.hasPrefix("TRAIL") {
            if let trailStop = order.relevantTrailStopPrice, trailStop > 0 {
                return trailStop
            }
            let offset: Double?
            if let pct = order.trailingPercent, pct > 0, referencePrice > 0 {
                offset = referencePrice * (pct / 100.0)
            } else if let amt = order.auxPrice, amt > 0 {
                offset = amt
            } else {
                offset = nil
            }
            if let offset {
                let addsOffset = (upper == "TRAIL MIT") ? (order.side != .buy) : (order.side == .buy)
                return referencePrice + (addsOffset ? offset : -offset)
            }
            return 0.0
        }
        if upper == "STP" || upper == "STP LMT" {
            return order.relevantStopPrice ?? 0.0
        }
        if upper == "MIT" || upper == "LIT" {
            return order.relevantTriggerPrice ?? order.relevantLimitPrice ?? 0.0
        }
        return order.relevantLimitPrice ?? order.relevantPriceCap ?? 0.0
    }

    private static func compareGroups(
        lhsSymbol: String,
        lhsRows: [PositionRow],
        rhsSymbol: String,
        rhsRows: [PositionRow],
        sort: PortfolioSortDescriptor
    ) -> Bool {
        if sort.column == .symbol {
            if lhsSymbol == rhsSymbol { return false }
            return sort.direction == .ascending ? (lhsSymbol < rhsSymbol) : (lhsSymbol > rhsSymbol)
        }

        if sort.column == .dilutedCost {
            // Rows without a number come last in both directions. An option has none, its stock speaks for the group.
            return switch (lhsRows.lazy.compactMap(\.dilutedCost).first, rhsRows.lazy.compactMap(\.dilutedCost).first) {
            case let (lhs?, rhs?) where lhs != rhs: (lhs < rhs) == (sort.direction == .ascending)
            case (.some, nil): true
            case (nil, .some): false
            default: lhsSymbol < rhsSymbol
            }
        }

        let lhsValue = groupNumericSortValue(rows: lhsRows, column: sort.column)
        let rhsValue = groupNumericSortValue(rows: rhsRows, column: sort.column)
        if lhsValue == rhsValue {
            return lhsSymbol < rhsSymbol
        }
        return sort.direction == .ascending ? (lhsValue < rhsValue) : (lhsValue > rhsValue)
    }

    private static func groupNumericSortValue(rows: [PositionRow], column: PortfolioColumnId) -> Double {
        guard let first = rows.first else { return -.infinity }
        if column.isSummableAcrossGroup {
            return rows.reduce(0.0) { acc, row in
                acc + (numericSortValue(for: row, column: column) ?? 0.0)
            }
        }
        return numericSortValue(for: first, column: column) ?? -.infinity
    }

    private static func numericSortValue(for row: PositionRow, column: PortfolioColumnId) -> Double? {
        switch column {
        case .dilutedCost: return row.dilutedCost
        case .symbol:
            return nil
        case .quantity:
            return Double(row.quantity)
        case .averageCost:
            return row.averagePrice
        case .last:
            return row.lastPrice
        case .dayPnL:
            return row.dayPnL
        case .unrealized:
            return row.unrealizedPnL
        case .marketValue:
            return row.marketValue
        case .percentOfNetLiq:
            return row.percentOfNetLiquidation
        case .costBasis:
            return row.costBasis
        case .bid:
            return row.bid
        case .ask:
            return row.ask
        case .dayRange:
            return row.dayHigh
        case .volume:
            return row.volume.map(Double.init)
        case .realizedToday:
            return row.realizedTodayPnL
        case .betaWeightedDelta:
            return row.betaWeightedDelta
        case .beta:
            return row.beta
        case .delta:
            return row.positionDelta
        case .gamma:
            return row.positionGamma
        case .theta:
            return row.positionTheta
        case .vega:
            return row.positionVega
        case .maintenanceMargin:
            return row.estimatedMaintenanceMargin
        case .daysToExpiry:
            return row.daysToExpiry.map(Double.init)
        case .impliedVolatility:
            return row.impliedVolatility
        }
    }
}
