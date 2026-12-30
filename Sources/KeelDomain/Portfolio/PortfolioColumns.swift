import Foundation

// The columns of the table of positions (`A123`): what the prototype's `portfolio.js` (`COLS`) lists, in its order.

/// A group of columns in the chooser.
public enum PortfolioColumnGroup: String, Sendable, Hashable, Codable, CaseIterable {
    case position, quote, dividends, statistics, risk, shortSelling, options, fund, contract

    /// The English name; the interface has its own words for both languages.
    public var title: String {
        switch self {
        case .position: "Position"
        case .quote: "Quote"
        case .dividends: "Dividends & earnings"
        case .statistics: "Statistics"
        case .risk: "Risk"
        case .shortSelling: "Short selling"
        case .options: "Options"
        case .fund: "ETF"
        case .contract: "Contract"
        }
    }
}

/// A column of the table of positions. The raw values stand in the saved settings: none of them ever changes.
public enum PortfolioColumnId: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    // Position
    case symbol = "sym"
    case name = "name"
    case type = "type"
    case quantity = "qty"
    case averageCost = "avg"
    case dilutedCost = "tc"
    case costBasis = "cost"
    case price = "price"
    case marketValue = "mv"
    case percentOfNetLiq = "pct"
    case dayPnL = "day"
    case dayPnLPercent = "dayp"
    case unrealized = "unr"
    case unrealizedPercent = "unrp"
    case realizedToday = "real"

    // Quote
    case last = "last"
    case change = "chg"
    case changePercent = "chgp"
    case changeSinceOpen = "opn"
    case changeSinceOpenPercent = "opnp"
    case lastSize = "lsz"
    case lastTime = "ltm"
    case lastExchange = "lex"
    case bid = "bid"
    case ask = "ask"
    case bidSize = "bsz"
    case askSize = "asz"
    case bidExchange = "bex"
    case askExchange = "aex"
    case mid = "mid"
    case spread = "spr"
    case open = "open"
    case high = "high"
    case low = "low"
    case dayRange = "range"
    case previousClose = "prev"
    case volume = "vol"
    case vwap = "vwap"
    case lastRegular = "rth"
    case halted = "halt"
    case dataKind = "data"

    // Dividends & earnings
    case earnings = "earn"
    case nextDividendDate = "ddt"
    case nextDividend = "dam"
    case dividendsNext12Months = "dn12"
    case dividendsPast12Months = "dp12"
    case dividendYield = "dy"

    // Statistics
    case high52Weeks = "h52"
    case low52Weeks = "l52"
    case high26Weeks = "h26"
    case low26Weeks = "l26"
    case high13Weeks = "h13"
    case low13Weeks = "l13"
    case averageVolume = "avol"
    case impliedVolatility30Days = "ivs"
    case historicalVolatility30Days = "hv"
    case impliedToHistorical = "ivhv"
    case callVolume = "cvol"
    case putVolume = "pvol"
    case putCallVolume = "pcv"
    case callOpenInterest = "coi"
    case putOpenInterest = "poi"
    case putCallOpenInterest = "pci"
    case averageOptionVolume = "aov"
    case trades = "trd"
    case tradesPerMinute = "trm"
    case volumePerMinute = "vrm"
    case volume3Minutes = "v3"
    case volume5Minutes = "v5"
    case volume10Minutes = "v10"
    case auctionPrice = "apx"
    case auctionVolume = "avl"
    case imbalance = "imb"
    case regulatoryImbalance = "rimb"

    // Risk
    case beta = "beta"
    case betaWeightedDelta = "bwd"
    case delta = "delta"
    case gamma = "gamma"
    case theta = "theta"
    case vega = "vega"
    case maintenanceMargin = "mm"

    // Short selling
    case shortable = "sht"
    case shortableShares = "shs"
    case borrowFee = "fee"

    // Options
    case underlying = "und"
    case expiry = "exp"
    case strike = "strike"
    case right = "cp"
    case daysToExpiry = "dte"
    case impliedVolatility = "iv"
    case optionDelta = "od"
    case optionGamma = "og"
    case optionTheta = "ot"
    case optionVega = "ov"
    case underlyingPrice = "upx"
    case modelPrice = "mod"
    case presentValueOfDividends = "pvd"
    case openInterest = "oi"
    case multiplier = "mult"
    case lastTradeDay = "ltd"

    // ETF
    case nav = "nav"
    case navHigh = "navh"
    case navLow = "navl"

    // Contract
    case exchange = "exch"
    case tradingClass = "cls"
    case localSymbol = "loc"
    case contractNumber = "con"
    case industry = "ind"
    case category = "cat"
    case subcategory = "sub"
    case stockType = "sty"
    case minTick = "tick"
    case tradingHours = "thr"
    case regularHours = "rhr"

    /// What the table shows as long as a person has chosen nothing.
    public static let defaultVisibleColumns: [PortfolioColumnId] = [
        .symbol, .quantity, .averageCost, .dilutedCost, .last, .dayPnL, .unrealized, .marketValue, .percentOfNetLiq, .earnings
    ]

    /// Which of them stay away when there is no room for all, the first one first (`A150` / `TEXT-SIZES.md` §6).
    public static let firstToLeave: [PortfolioColumnId] = [.earnings, .percentOfNetLiq, .marketValue, .dilutedCost]

    /// Minimum stored own-width in points for a column (`A241`); displayed widths are further floored by what head and figures need.
    public static let minColumnWidth: Double = 16

    /// Maximum width in points permitted when dragging a column's right edge (`FEATURE-SPEC.md` §2).
    public static let maxColumnWidth: Double = 640

    public var id: String { rawValue }
    /// The English name, as the notes of the app are written.
    public var label: String { traits.label }
    public var group: PortfolioColumnGroup { traits.group }
    /// Default column width in points (`1.16×` wider on figure columns for Menlo, `A150`).
    public var defaultWidth: Double { isNumeric ? (traits.width * 1.16).rounded() : traits.width }
    /// Symbol is permanently pinned first (`FEATURE-SPEC.md` §2).
    public var isPinnedFirst: Bool { self == .symbol }
    /// Figures stand at the right of their column, words at the left.
    public var isNumeric: Bool { !traits.kind.contains(.text) }
    /// The value moves with the market: while the pointer is over a table that is sorted by it, the order is held.
    public var isLive: Bool { traits.kind.contains(.live) }
    /// A plus or a minus is good or bad news: the cell has its colour.
    public var isGain: Bool { traits.kind.contains(.gain) }

    /// True when sorting looks at the sum of a symbol's positions (`portfolio.js` `SUM`).
    public var isSummableAcrossGroup: Bool {
        switch self {
        case .dayPnL, .unrealized, .marketValue, .percentOfNetLiq, .costBasis, .realizedToday, .betaWeightedDelta, .delta, .gamma, .theta,
             .vega, .maintenanceMargin: true
        default: false
        }
    }

    /// What IBKR has to be asked for beside the usual ticks of a line, so that the column has a value.
    public var figures: LineFigures? {
        switch self {
        case .callOpenInterest, .putOpenInterest, .putCallOpenInterest, .trades, .tradesPerMinute, .volumePerMinute, .volume3Minutes,
             .volume5Minutes, .volume10Minutes: .activity
        case .auctionPrice, .auctionVolume, .imbalance, .regulatoryImbalance: .auction
        case .nav, .navHigh, .navLow: .fund
        default: nil
        }
    }

    /// Only the details of an option itself have these; its underlying says nothing of them.
    public var needsOwnDetails: Bool {
        switch self {
        case .name, .localSymbol, .contractNumber, .minTick, .tradingHours, .regularHours, .lastTradeDay, .exchange, .tradingClass: true
        default: false
        }
    }

    private var traits: Traits { Self.table[self] ?? Self.table[.symbol] ?? .init(.symbol, .position, rawValue, 60) }

    private struct Traits: Sendable {
        struct Kind: OptionSet, Sendable {
            let rawValue: Int
            static let text = Kind(rawValue: 1), live = Kind(rawValue: 2), gain = Kind(rawValue: 4)
        }

        let column: PortfolioColumnId
        let group: PortfolioColumnGroup
        let label: String
        let width: Double
        let kind: Kind

        init(_ column: PortfolioColumnId, _ group: PortfolioColumnGroup, _ label: String, _ width: Double, _ kind: Kind = []) {
            (self.column, self.group, self.label, self.width, self.kind) = (column, group, label, width, kind)
        }
    }

    private static let table = Dictionary(uniqueKeysWithValues: list.map { ($0.column, $0) })
    private static let list: [Traits] = [
        // Position
        .init(.symbol, .position, "Symbol", 162, [.text]),
        .init(.name, .position, "Name", 170, [.text]),
        .init(.type, .position, "Type", 60, [.text]),
        .init(.quantity, .position, "Position", 60),
        .init(.averageCost, .position, "Avg cost", 62),
        .init(.dilutedCost, .position, "Diluted cost", 86),
        .init(.costBasis, .position, "Cost basis", 90),
        .init(.price, .position, "Price", 62, [.live]),
        .init(.marketValue, .position, "Value", 88, [.live]),
        .init(.percentOfNetLiq, .position, "% of net liq", 76, [.live]),
        .init(.dayPnL, .position, "Day P&L", 76, [.live, .gain]),
        .init(.dayPnLPercent, .position, "Day P&L %", 72, [.live, .gain]),
        .init(.unrealized, .position, "Unrl. P&L", 126, [.live, .gain]),
        .init(.unrealizedPercent, .position, "Unrl. P&L %", 81, [.live, .gain]),
        .init(.realizedToday, .position, "Realized P&L", 92, [.gain]),
        // Quote
        .init(.last, .quote, "Last", 58, [.live]),
        .init(.change, .quote, "Change", 62, [.live, .gain]),
        .init(.changePercent, .quote, "Change %", 64, [.live, .gain]),
        .init(.changeSinceOpen, .quote, "Chg. since open", 105, [.live, .gain]),
        .init(.changeSinceOpenPercent, .quote, "Chg. since open %", 117, [.live, .gain]),
        .init(.lastSize, .quote, "Last size", 70, [.live]),
        .init(.lastTime, .quote, "Last time", 84, [.live]),
        .init(.lastExchange, .quote, "Last exch", 70, [.text]),
        .init(.bid, .quote, "Bid", 62, [.live]),
        .init(.ask, .quote, "Ask", 62, [.live]),
        .init(.bidSize, .quote, "Bid size", 64, [.live]),
        .init(.askSize, .quote, "Ask size", 64, [.live]),
        .init(.bidExchange, .quote, "Bid exch", 116, [.text]),
        .init(.askExchange, .quote, "Ask exch", 116, [.text]),
        .init(.mid, .quote, "Mid", 62, [.live]),
        .init(.spread, .quote, "Spread", 54, [.live]),
        .init(.open, .quote, "Open", 62),
        .init(.high, .quote, "High", 62, [.live]),
        .init(.low, .quote, "Low", 62, [.live]),
        .init(.dayRange, .quote, "Day range", 118, [.live]),
        .init(.previousClose, .quote, "Prev close", 75),
        .init(.volume, .quote, "Volume", 76, [.live]),
        .init(.vwap, .quote, "VWAP", 62, [.live]),
        .init(.lastRegular, .quote, "Last RTH", 64, [.live]),
        .init(.halted, .quote, "Halted", 54, [.text]),
        .init(.dataKind, .quote, "Data", 60, [.text]),
        // Dividends & earnings
        .init(.earnings, .dividends, "Earnings", 96),
        .init(.nextDividendDate, .dividends, "Next div. date", 99),
        .init(.nextDividend, .dividends, "Next div.", 70),
        .init(.dividendsNext12Months, .dividends, "Div. next 12m", 93),
        .init(.dividendsPast12Months, .dividends, "Div. past 12m", 93),
        .init(.dividendYield, .dividends, "Div. yield", 75, [.live]),
        // Statistics
        .init(.high52Weeks, .statistics, "52w high", 64),
        .init(.low52Weeks, .statistics, "52w low", 62),
        .init(.high26Weeks, .statistics, "26w high", 64),
        .init(.low26Weeks, .statistics, "26w low", 62),
        .init(.high13Weeks, .statistics, "13w high", 64),
        .init(.low13Weeks, .statistics, "13w low", 62),
        .init(.averageVolume, .statistics, "Avg volume", 76),
        .init(.impliedVolatility30Days, .statistics, "IV 30d", 58),
        .init(.historicalVolatility30Days, .statistics, "HV 30d", 58),
        .init(.impliedToHistorical, .statistics, "IV/HV", 54),
        .init(.callVolume, .statistics, "Call volume", 81, [.live]),
        .init(.putVolume, .statistics, "Put volume", 76, [.live]),
        .init(.putCallVolume, .statistics, "Put/call vol.", 93, [.live]),
        .init(.callOpenInterest, .statistics, "Call OI", 70),
        .init(.putOpenInterest, .statistics, "Put OI", 70),
        .init(.putCallOpenInterest, .statistics, "Put/call OI", 81),
        .init(.averageOptionVolume, .statistics, "Avg opt. volume", 105),
        .init(.trades, .statistics, "Trades", 66, [.live]),
        .init(.tradesPerMinute, .statistics, "Trades/min", 75, [.live]),
        .init(.volumePerMinute, .statistics, "Volume/min", 75, [.live]),
        .init(.volume3Minutes, .statistics, "Vol 3m", 62, [.live]),
        .init(.volume5Minutes, .statistics, "Vol 5m", 62, [.live]),
        .init(.volume10Minutes, .statistics, "Vol 10m", 62, [.live]),
        .init(.auctionPrice, .statistics, "Auction price", 93, [.live]),
        .init(.auctionVolume, .statistics, "Auction volume", 99, [.live]),
        .init(.imbalance, .statistics, "Imbalance", 70, [.live]),
        .init(.regulatoryImbalance, .statistics, "Reg. imbalance", 99, [.live]),
        // Risk
        .init(.beta, .risk, "Beta", 56),
        .init(.betaWeightedDelta, .risk, "Beta-weighted delta", 130, [.live]),
        .init(.delta, .risk, "Position delta", 90),
        .init(.gamma, .risk, "Position gamma", 96),
        .init(.theta, .risk, "Position theta", 90),
        .init(.vega, .risk, "Position vega", 90),
        .init(.maintenanceMargin, .risk, "Maint. margin", 92),
        // Short selling
        .init(.shortable, .shortSelling, "Shortable", 92, [.text]),
        .init(.shortableShares, .shortSelling, "Shortable shares", 111),
        .init(.borrowFee, .shortSelling, "Borrow fee", 75),
        // Options
        .init(.underlying, .options, "Underlying", 75, [.text]),
        .init(.expiry, .options, "Expiry", 98),
        .init(.strike, .options, "Strike", 62),
        .init(.right, .options, "C/P", 44, [.text]),
        .init(.daysToExpiry, .options, "Days to last trade", 114),
        .init(.impliedVolatility, .options, "IV", 60),
        .init(.optionDelta, .options, "Delta", 54, [.live]),
        .init(.optionGamma, .options, "Gamma", 58, [.live]),
        .init(.optionTheta, .options, "Theta", 54, [.live]),
        .init(.optionVega, .options, "Vega", 54, [.live]),
        .init(.underlyingPrice, .options, "Und. price", 75, [.live]),
        .init(.modelPrice, .options, "Model price", 81, [.live]),
        .init(.presentValueOfDividends, .options, "PV dividends", 87),
        .init(.openInterest, .options, "OI", 62),
        .init(.multiplier, .options, "Mult.", 48),
        .init(.lastTradeDay, .options, "Last trade", 118),
        // ETF
        .init(.nav, .fund, "NAV", 62, [.live]),
        .init(.navHigh, .fund, "NAV high", 66, [.live]),
        .init(.navLow, .fund, "NAV low", 66, [.live]),
        // Contract
        .init(.exchange, .contract, "Exchange", 70, [.text]),
        .init(.tradingClass, .contract, "Class", 54, [.text]),
        .init(.localSymbol, .contract, "Local symbol", 150, [.text]),
        .init(.contractNumber, .contract, "Con ID", 80),
        .init(.industry, .contract, "Industry", 110, [.text]),
        .init(.category, .contract, "Category", 120, [.text]),
        .init(.subcategory, .contract, "Subcategory", 170, [.text]),
        .init(.stockType, .contract, "Stock type", 76, [.text]),
        .init(.minTick, .contract, "Min tick", 64),
        .init(.tradingHours, .contract, "Trading hours", 140, [.text]),
        .init(.regularHours, .contract, "Regular hours", 130, [.text]),
    ]
}

/// What a line can be asked for beside its usual ticks. A line that has them keeps them until it closes.
public enum LineFigures: String, Sendable, Hashable, Codable, CaseIterable {
    /// Trades and volume a minute and of the last minutes, open interest by side.
    case activity
    case auction
    /// The net asset value of an ETF, with its high and low.
    case fund
}
