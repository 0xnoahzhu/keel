import Foundation
import KeelDomain

// MARK: - Surface Identifier

/// Identifies an independent UI surface or background consumer declaring market-data needs to `MarketHub` (`PLAN.md` T27).
public struct MarketSurface: Sendable, Hashable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        self.rawValue = trimmed.isEmpty ? "default" : trimmed
    }

    public init(stringLiteral value: StringLiteralType) {
        self.init(value)
    }

    public var description: String { rawValue }

    // Canonical workspace surfaces
    public static let portfolio = MarketSurface("portfolio")
    public static let portfolioGallery = MarketSurface("portfolio.gallery")
    public static let watchlist = MarketSurface("watchlist")
    public static let sidebarList = MarketSurface("sidebar.list")
    public static let marketStrip = MarketSurface("market.strip")
    public static let positions = MarketSurface("store.positions")
    public static let orders = MarketSurface("store.orders")
    public static let alerts = MarketSurface("store.alerts")
    public static let tradeQuoteHeader = MarketSurface("trade.header")
    public static let tradeChart = MarketSurface("trade.chart")
    public static let tradeDetail = MarketSurface("trade.detail")
    public static let tradeBook = MarketSurface("trade.book")
    public static let tradeNews = MarketSurface("trade.news")
    public static let tradeFacts = MarketSurface("trade.facts")
    public static let tradeActivity = MarketSurface("trade.activity")
    public static let tradeGallery = MarketSurface("trade.gallery")
    public static let replay = MarketSurface("trade.replay")
    public static let chartsGrid = MarketSurface("charts.grid")
    public static let optionChain = MarketSurface("options.chain")
    public static let strategyBuilder = MarketSurface("options.strategy")
    public static let peek = MarketSurface("peek")
    public static let orderWindow = MarketSurface("trading.orderWindow")
    public static let alertWindow = MarketSurface("alerts.window")
    public static let bellPopover = MarketSurface("alerts.bell")
    public static let notifications = MarketSurface("alerts.notifications")
    public static let commandPalette = MarketSurface("trading.palette")
    public static let addSymbol = MarketSurface("watchlist.addSymbol")
    public static let settings = MarketSurface("workspace.settings")
    public static let lockScreen = MarketSurface("workspace.lock")

    public static func popout(_ id: String) -> MarketSurface {
        MarketSurface("charts.popout.\(id)")
    }

    public static func custom(_ id: String) -> MarketSurface {
        MarketSurface(id)
    }
}

// MARK: - Three-State Synchronous Reading

/// Three-state synchronous reading returned by `MarketHub` without waiting or starting requests (`PLAN.md` T27).
public enum MarketReading<Value: Sendable>: Sendable {
    case waiting
    case ready(Value, asOf: Date)
    case refused(BrokerError)

    public var value: Value? {
        if case .ready(let val, _) = self {
            return val
        }
        return nil
    }

    public var asOf: Date? {
        if case .ready(_, let timestamp) = self {
            return timestamp
        }
        return nil
    }

    public var error: BrokerError? {
        if case .refused(let err) = self {
            return err
        }
        return nil
    }

    public var isWaiting: Bool {
        if case .waiting = self { return true }
        return false
    }

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var isRefused: Bool {
        if case .refused = self { return true }
        return false
    }

    public func map<Mapped: Sendable>(_ transform: (Value) -> Mapped) -> MarketReading<Mapped> {
        switch self {
        case .waiting:
            return .waiting
        case .ready(let val, let asOf):
            return .ready(transform(val), asOf: asOf)
        case .refused(let err):
            return .refused(err)
        }
    }
}

extension MarketReading: Equatable where Value: Equatable {}
extension MarketReading: Hashable where Value: Hashable {}

// MARK: - Auxiliary Value Keys & Volatility Models

/// Priority role of a quote subscription in `MarketHub` (`foreground` surfaces vs background `alert` rules).
public enum MarketQuoteRole: String, Sendable, Hashable, Codable, CaseIterable {
    case foreground
    case alert
    /// What an order is being written on: its line is never taken away.
    case order
}

/// Kind of historical volatility series requested through `MarketHub`.
public enum MarketVolatilityKind: String, Sendable, Hashable, Codable, CaseIterable {
    case implied
    case realized
}

/// One historical daily volatility observation (`OPTION_IMPLIED_VOLATILITY` or `HISTORICAL_VOLATILITY`).
public struct MarketVolatilitySample: Sendable, Hashable, Codable {
    public let tradeDate: TradeDate
    public let timestamp: Date?
    public let value: Double

    public init(tradeDate: TradeDate, timestamp: Date? = nil, value: Double) {
        self.tradeDate = tradeDate
        self.timestamp = timestamp
        self.value = value
    }
}

/// Identifies a candlestick bar series in `SeriesStore` and `MarketHub`, equating by canonical `Contract.id`.
public struct MarketBarSeriesKey: Sendable, Codable {
    public let contract: Contract
    public let interval: BarInterval
    public let extendedHours: Bool
    public let isLive: Bool
    public let tradeDate: TradeDate?

    public init(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool = false,
        isLive: Bool = false,
        tradeDate: TradeDate? = nil
    ) {
        self.contract = contract
        self.interval = interval
        self.extendedHours = extendedHours
        self.isLive = isLive
        self.tradeDate = tradeDate
    }

    public var contractId: String { contract.id }
}

extension MarketBarSeriesKey: Equatable {
    public static func == (lhs: MarketBarSeriesKey, rhs: MarketBarSeriesKey) -> Bool {
        lhs.contract.id == rhs.contract.id
            && lhs.interval == rhs.interval
            && lhs.extendedHours == rhs.extendedHours
            && lhs.isLive == rhs.isLive
            && lhs.tradeDate == rhs.tradeDate
    }
}

extension MarketBarSeriesKey: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(contract.id)
        hasher.combine(interval)
        hasher.combine(extendedHours)
        hasher.combine(isLive)
        hasher.combine(tradeDate)
    }
}

/// Identifies a news story requested via `MarketHub.article(_:)`.
public struct MarketArticleKey: Sendable, Hashable, Codable {
    public let providerCode: String
    public let articleId: String

    public init(providerCode: String, articleId: String) {
        self.providerCode = providerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.articleId = articleId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(headline: NewsHeadline) {
        self.init(providerCode: headline.providerCode, articleId: headline.articleId)
    }
}

/// Identifies an option model evaluation requested via `MarketHub.optionModel(...)`.
public struct MarketOptionModelKey: Sendable, Codable {
    public let contract: Contract
    public let optionPriceBits: UInt64?
    public let impliedVolBits: UInt64?
    public let spotBits: UInt64

    public let optionPrice: Double?
    public let impliedVol: Double?
    public let spot: Double

    public init(contract: Contract, optionPrice: Double?, impliedVol: Double?, spot: Double) {
        self.contract = contract
        self.optionPrice = optionPrice
        self.impliedVol = impliedVol
        self.spot = spot
        self.optionPriceBits = optionPrice.map { ($0 * 10_000.0).rounded().bitPattern }
        self.impliedVolBits = impliedVol.map { ($0 * 10_000.0).rounded().bitPattern }
        self.spotBits = (spot * 10_000.0).rounded().bitPattern
    }
}

extension MarketOptionModelKey: Equatable {
    public static func == (lhs: MarketOptionModelKey, rhs: MarketOptionModelKey) -> Bool {
        lhs.contract.id == rhs.contract.id
            && lhs.optionPriceBits == rhs.optionPriceBits
            && lhs.impliedVolBits == rhs.impliedVolBits
            && lhs.spotBits == rhs.spotBits
    }
}

extension MarketOptionModelKey: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(contract.id)
        hasher.combine(optionPriceBits)
        hasher.combine(impliedVolBits)
        hasher.combine(spotBits)
    }
}

// MARK: - Declarative Surface Need

/// One unit of market data needed by a `MarketSurface` (`PLAN.md` T27).
///
/// Contract-carrying cases equate and hash by canonical `Contract.id` so bare and metadata-enriched
/// `Contract` values always share a single subscription and reading.
public enum MarketNeed: Sendable {
    /// Symbol facts (`ContractMetadata`, cached once per trade date in `contracts.json` and `market-rules.json`).
    case facts(String)
    /// Contract facts for a specific contract (such as an option contract).
    case contractFacts(Contract)
    /// Foreground live/delayed quote stream for `Contract`.
    case quote(Contract)
    /// Alert-only quote stream for `Contract` (shed first under line-budget pressure).
    case alertQuote(Contract)
    /// Order book depth ladder (`<= 3` active at IB at once).
    case book(Contract, rows: Int = 10)
    /// Time & Sales trade print stream (`<= 5` active at IB at once).
    case trades(Contract)
    /// Candlestick bar series (`contract`, `interval`, `extendedHours`, `isLive`, optional `tradeDate` and minimum `count`).
    case bars(MarketBarSeriesKey, count: Int? = nil)
    /// Volume-by-price histogram (`reqHistogramData`).
    case volumeByPrice(Contract, regularHoursOnly: Bool = false)
    /// Past trading-day schedules (`SCHEDULE`).
    case pastSessions(Contract, lastDays: Int = 35)
    /// Historical implied or realized volatility series.
    case volatility(Contract, kind: MarketVolatilityKind = .implied, lastDays: Int = 252)
    /// Listed option expirations for an underlying stock/ETF symbol.
    case expirations(String)
    /// Single option-chain snapshot for an underlying symbol and expiration ID.
    case chain(String, expiry: String)
    /// Recent news headlines (for a symbol, or general feed when `symbol == nil`).
    case headlines(symbol: String? = nil, limit: Int = 20)
    /// Market scanner rows for a preset code (`MOST_ACTIVE`, `TOP_PERC_GAIN`, etc.).
    case scan(String, limit: Int = 50)
    /// Available market scanner preset descriptors.
    case scannerDescriptors
    /// Available news provider descriptors.
    case newsProviders
    /// The figures of an auction and of a fund's value, while the facts of `Contract` are open (`A92`).
    case figures(Contract)
    /// The estimated day of the next earnings of a stock.
    case earnings(String)
    /// What the columns of the positions show of `Contract` beside the usual figures of its line (`A123`).
    case columns(Contract, Set<LineFigures>)
    /// What it costs to borrow a stock, while a column shows it.
    case borrowFee(String)

    // MARK: - Ergonomic Factories

    /// Facts need for a `Contract` (uses symbol lookup for stocks/ETFs/indices and full contract lookup for options).
    public static func facts(_ contract: Contract) -> MarketNeed {
        if contract.kind == .option {
            return .contractFacts(contract)
        }
        return .facts(contract.symbol)
    }

    /// Bar series need constructed directly from `Contract` and series parameters.
    public static func bars(
        _ contract: Contract,
        interval: BarInterval,
        extendedHours: Bool = false,
        live: Bool = false,
        tradeDate: TradeDate? = nil,
        count: Int? = nil
    ) -> MarketNeed {
        .bars(
            MarketBarSeriesKey(
                contract: contract,
                interval: interval,
                extendedHours: extendedHours,
                isLive: live,
                tradeDate: tradeDate
            ),
            count: count
        )
    }

    /// Option expirations need for an underlying `Contract`.
    public static func expirations(_ contract: Contract) -> MarketNeed {
        .expirations(contract.symbol)
    }

    /// Option chain need for an underlying `Contract` and `expiry`.
    public static func chain(_ contract: Contract, expiry: String) -> MarketNeed {
        .chain(contract.symbol, expiry: expiry)
    }

    /// Headlines need for a specific `symbol`.
    public static func headlines(_ symbol: String, limit: Int = 20) -> MarketNeed {
        .headlines(symbol: symbol, limit: limit)
    }
}

extension MarketNeed: Equatable {
    public static func == (lhs: MarketNeed, rhs: MarketNeed) -> Bool {
        switch (lhs, rhs) {
        case (.facts(let a), .facts(let b)):
            return Self.cleanSymbol(a) == Self.cleanSymbol(b)
        case (.contractFacts(let a), .contractFacts(let b)):
            return a.id == b.id
        case (.quote(let a), .quote(let b)):
            return a.id == b.id
        case (.alertQuote(let a), .alertQuote(let b)):
            return a.id == b.id
        case (.book(let a, let rowsA), .book(let b, let rowsB)):
            return a.id == b.id && max(1, rowsA) == max(1, rowsB)
        case (.trades(let a), .trades(let b)):
            return a.id == b.id
        case (.bars(let keyA, let countA), .bars(let keyB, let countB)):
            return keyA == keyB && countA == countB
        case (.volumeByPrice(let a, let rthA), .volumeByPrice(let b, let rthB)):
            return a.id == b.id && rthA == rthB
        case (.pastSessions(let a, let daysA), .pastSessions(let b, let daysB)):
            return a.id == b.id && max(1, daysA) == max(1, daysB)
        case (.volatility(let a, let kindA, let daysA), .volatility(let b, let kindB, let daysB)):
            return a.id == b.id && kindA == kindB && max(1, daysA) == max(1, daysB)
        case (.expirations(let a), .expirations(let b)):
            return Self.cleanSymbol(a) == Self.cleanSymbol(b)
        case (.chain(let symA, let expA), .chain(let symB, let expB)):
            return Self.cleanSymbol(symA) == Self.cleanSymbol(symB)
                && Self.cleanExpiry(expA) == Self.cleanExpiry(expB)
        case (.headlines(let symA, let limA), .headlines(let symB, let limB)):
            return symA.map(Self.cleanSymbol) == symB.map(Self.cleanSymbol)
                && max(1, limA) == max(1, limB)
        case (.scan(let codeA, let limA), .scan(let codeB, let limB)):
            return Self.cleanCode(codeA) == Self.cleanCode(codeB)
                && max(1, limA) == max(1, limB)
        case (.scannerDescriptors, .scannerDescriptors),
             (.newsProviders, .newsProviders):
            return true
        case (.figures(let a), .figures(let b)):
            return a.id == b.id
        case (.earnings(let a), .earnings(let b)), (.borrowFee(let a), .borrowFee(let b)):
            return Self.cleanSymbol(a) == Self.cleanSymbol(b)
        case (.columns(let a, let figuresA), .columns(let b, let figuresB)):
            return a.id == b.id && figuresA == figuresB
        default:
            return false
        }
    }

    internal static func cleanSymbol(_ raw: String) -> String {
        (try? Contract.normalizeUSSymbol(raw))
            ?? raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    internal static func cleanExpiry(_ raw: String) -> String {
        (try? OptionSpec.normalizeExpiry(raw))
            ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    internal static func cleanCode(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}

extension MarketNeed: Hashable {
    public func hash(into hasher: inout Hasher) {
        switch self {
        case .facts(let sym):
            hasher.combine(0)
            hasher.combine(Self.cleanSymbol(sym))
        case .contractFacts(let c):
            hasher.combine(1)
            hasher.combine(c.id)
        case .quote(let c):
            hasher.combine(2)
            hasher.combine(c.id)
        case .alertQuote(let c):
            hasher.combine(3)
            hasher.combine(c.id)
        case .book(let c, let rows):
            hasher.combine(4)
            hasher.combine(c.id)
            hasher.combine(max(1, rows))
        case .trades(let c):
            hasher.combine(5)
            hasher.combine(c.id)
        case .bars(let key, let count):
            hasher.combine(6)
            hasher.combine(key)
            hasher.combine(count)
        case .volumeByPrice(let c, let rth):
            hasher.combine(7)
            hasher.combine(c.id)
            hasher.combine(rth)
        case .pastSessions(let c, let days):
            hasher.combine(8)
            hasher.combine(c.id)
            hasher.combine(max(1, days))
        case .volatility(let c, let kind, let days):
            hasher.combine(9)
            hasher.combine(c.id)
            hasher.combine(kind)
            hasher.combine(max(1, days))
        case .expirations(let sym):
            hasher.combine(10)
            hasher.combine(Self.cleanSymbol(sym))
        case .chain(let sym, let exp):
            hasher.combine(11)
            hasher.combine(Self.cleanSymbol(sym))
            hasher.combine(Self.cleanExpiry(exp))
        case .headlines(let sym, let lim):
            hasher.combine(12)
            hasher.combine(sym.map(Self.cleanSymbol))
            hasher.combine(max(1, lim))
        case .scan(let code, let lim):
            hasher.combine(13)
            hasher.combine(Self.cleanCode(code))
            hasher.combine(max(1, lim))
        case .scannerDescriptors:
            hasher.combine(14)
        case .newsProviders:
            hasher.combine(15)
        case .figures(let c):
            hasher.combine(16)
            hasher.combine(c.id)
        case .earnings(let sym):
            hasher.combine(17)
            hasher.combine(Self.cleanSymbol(sym))
        case .columns(let c, let figures):
            hasher.combine(18)
            hasher.combine(c.id)
            hasher.combine(figures)
        case .borrowFee(let sym):
            hasher.combine(19)
            hasher.combine(Self.cleanSymbol(sym))
        }
    }
}

// MARK: - Configuration & Optional Extended Broker Capability

/// Tunable limits and timers for `MarketHub` (`PLAN.md` T27).
public struct MarketHubConfiguration: Sendable, Equatable {
    /// Grace duration (`3.0 s`) before releasing a subscription or query lease that no surface needs anymore.
    public var releaseGraceSeconds: Double
    /// How long a running candle series is held after the last surface has left it: some minutes, because it costs nothing more while it
    /// runs, and a question to open it again (`A100`).
    public var runningGraceSeconds: Double = 300
    /// So many running series at most, those of the alerts included, before the oldest one that nobody sees ends. IB's older
    /// documentation allows 50 open questions for history.
    public var maxRunningSeries = 36
    /// Seconds that the chart in front waits before it asks for another symbol: the next one may follow at once. The app waits
    /// (`ofTheApp`); in a test and in a picture the clock can stand still.
    public var symbolPauseSeconds: TimeInterval = 0
    /// How long an outage must be over before the candles of what is out of sight are asked for.
    public var calmSeconds: Double = 30
    /// How long the trades of a contract that was left are kept as long as there is a free place (`15 s`).
    public var tradesGraceSeconds: Double
    /// IBKR takes one question for the trades of a contract in this time (`15 s`).
    public var tradesSpacingSeconds: Double
    /// Maximum concurrent order books at IB (`3`).
    public var maxActiveBooks: Int
    /// Maximum concurrent tick-by-tick trade streams at IB (`3`).
    public var maxActiveTradeStreams: Int
    /// Maximum unneeded bar series retained in memory (`60`).
    public var maxUnneededSeries: Int
    /// Maximum trade prints retained in memory per contract (`500`).
    public var maxTradesPerContract: Int
    /// Minimum spacing between symbol search queries (`1.0 s`).
    public var searchSpacingSeconds: Double
    /// How often the ranking of a scanner list in sight is asked for again (`60 s`).
    public var scanRepeatSeconds: Double
    /// How long the first rows of a book that was left are waited for before it is ended without them. A real Gateway took six seconds.
    public var emptyBookSeconds: Double = 10
    /// Default bar count requested when a bar series specifies no explicit count (`120`).
    public var defaultBarCount: Int

    public init(
        releaseGraceSeconds: Double = 3.0,
        tradesGraceSeconds: Double = 15.0,
        tradesSpacingSeconds: Double = 15.0,
        maxActiveBooks: Int = BrokerDataBudget.defaultDepthLinesLimit,
        maxActiveTradeStreams: Int = BrokerDataBudget.defaultTickByTickStreamsLimit,
        maxUnneededSeries: Int = 60,
        maxTradesPerContract: Int = 500,
        searchSpacingSeconds: Double = 1.0,
        scanRepeatSeconds: Double = 60.0,
        defaultBarCount: Int = 120
    ) {
        self.releaseGraceSeconds = max(0, releaseGraceSeconds)
        self.tradesGraceSeconds = max(0, tradesGraceSeconds)
        self.tradesSpacingSeconds = max(0, tradesSpacingSeconds)
        self.maxActiveBooks = max(1, maxActiveBooks)
        self.maxActiveTradeStreams = max(1, maxActiveTradeStreams)
        self.maxUnneededSeries = max(0, maxUnneededSeries)
        self.maxTradesPerContract = max(1, maxTradesPerContract)
        self.searchSpacingSeconds = max(0, searchSpacingSeconds)
        self.scanRepeatSeconds = max(1, scanRepeatSeconds)
        self.defaultBarCount = max(1, defaultBarCount)
    }

    /// As the app runs: a person who goes through a list with the arrow keys asks for the candles of the last symbol only.
    public static var ofTheApp: MarketHubConfiguration {
        var configuration = MarketHubConfiguration()
        configuration.symbolPauseSeconds = 1.0 / 3
        return configuration
    }
}

/// Optional extended market-data hooks for brokers providing role-tagged quote subscriptions,
/// explicit historical day schedules, and historical volatility series (`PLAN.md` T26 & T27).
///
/// When `MarketHub`'s broker does not conform to `MarketExtendedBroker`, `MarketHub` falls back cleanly
/// to base `KeelBroker` methods (`subscribeQuotes(_:)`, `contractMetadata(for:)`).
public protocol MarketExtendedBroker: KeelBroker {
    func subscribeQuotes(_ contracts: [Contract], forRole role: MarketQuoteRole) async
    func unsubscribeQuotes(_ contracts: [Contract], forRole role: MarketQuoteRole) async
    func tradingSchedule(for contract: Contract, lastDays: Int) async throws -> [HistoricalDaySchedule]
    func volatilitySeries(
        for contract: Contract,
        kind: MarketVolatilityKind,
        lastDays: Int
    ) async throws -> [MarketVolatilitySample]
}
