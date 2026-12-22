import Foundation

// MARK: - Broker Errors

/// Typed domain errors thrown across the single `KeelBroker` boundary (`SimulatedBroker` and `IBBroker`).
public enum BrokerError: Error, Sendable, Hashable, Codable, CustomStringConvertible {
    case notConnected
    case readOnlyAPI(code: Int = 321, message: String = BrokerError.defaultReadOnlyMessage)
    case earlyDayUnsupported(
        code: Int = 10_378,
        message: String = BrokerError.defaultEarlyDayRefusalMessage,
        suggestedChoices: [TradingHoursChoice] = [.early, .extended]
    )
    case comboWhatIfUnsupported(code: Int = 360, message: String)
    case foreignClientOrderCannotModifyOrSingleCancel(orderId: String, clientId: Int)
    case orderNotFound(id: String)
    case orderNotModifiable(id: String, reason: String)
    case orderRejected(code: Int?, reason: String)
    case invalidOrderRequest(String)
    case exerciseNotAllowed(reason: String)
    case unknownSymbol(String)
    case articleNotFound(providerCode: String, articleId: String)
    case scannerNotFound(code: String)
    case scopeViolation(DomainScopeError)
    case gatewayError(code: Int, message: String)

    public static let defaultNotConnectedMessage =
        "Not connected to IB Gateway. Orders cannot be sent until the connection is back."
    public static let defaultReadOnlyMessage =
        "View only: the Read-Only API is on in IB Gateway. Orders cannot be sent, changed or cancelled."
    public static let defaultEarlyDayRefusalMessage =
        "IB did not accept Early + Day for this order (10378). Choose Early or Extended hours."
    public static let defaultForeignClientOrderMessage =
        "Placed in another app. Keel can only cancel it with Cancel all."

    public var description: String {
        switch self {
        case .notConnected:
            return Self.defaultNotConnectedMessage
        case .readOnlyAPI(_, let message):
            return message
        case .earlyDayUnsupported(_, let message, _):
            return message
        case .comboWhatIfUnsupported(_, let message):
            return message
        case .foreignClientOrderCannotModifyOrSingleCancel:
            return Self.defaultForeignClientOrderMessage
        case .orderNotFound(let id):
            return "Order '\(id)' is no longer working."
        case .orderNotModifiable(_, let reason):
            return reason
        case .orderRejected(_, let reason):
            return "Rejected by IBKR: \(reason)."
        case .invalidOrderRequest(let reason):
            return reason
        case .exerciseNotAllowed(let reason):
            return reason
        case .unknownSymbol(let symbol):
            let trimmed = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Unknown symbol." : "Unknown symbol \(trimmed)."
        case .articleNotFound(let providerCode, let articleId):
            return "News article '\(articleId)' from '\(providerCode)' was not found."
        case .scannerNotFound(let code):
            return "Market scanner '\(code)' is not offered."
        case .scopeViolation(let scopeError):
            return scopeError.description
        case .gatewayError(let code, let message):
            return "IBKR (\(code)): \(message)"
        }
    }
}

// MARK: - Connection, Gateway Metadata, and Data Budget

/// Connectivity state of an individual IB market-data, historical, or security-definition farm (`2103`–`2108`, `2157`, `2158`).
public enum BrokerFarmConnectivity: String, Sendable, Hashable, Codable, CaseIterable {
    case connected
    case inactive
    case broken

    public var label: String {
        switch self {
        case .connected: return "Connected"
        case .inactive: return "On demand"
        case .broken: return "Broken"
        }
    }
}

/// Per-farm status reported by IB Gateway (`usfarm`, `usopt`, `ushmds`, `secdefil`).
public struct BrokerDataFarmStatus: Sendable, Hashable, Codable, Identifiable {
    public let name: String
    public let connectivity: BrokerFarmConnectivity
    public let statusCode: Int?
    public let detail: String?

    public init(
        name: String,
        connectivity: BrokerFarmConnectivity,
        statusCode: Int? = nil,
        detail: String? = nil
    ) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.connectivity = connectivity
        self.statusCode = statusCode
        self.detail = detail
    }

    public var id: String { name }
}

/// Summary of a recovered IB Gateway outage (`1100` -> `1101` / `1102`) for the persistent connection banner and notification log.
public struct BrokerOutageRecoverySummary: Sendable, Hashable, Codable {
    public let lostAt: Date
    public let restoredAt: Date
    public let downDurationSeconds: Int
    public let retryAttempts: Int
    public let backfilledBarsCount: Int
    public let missedFillsCount: Int
    public let subscriptionsPreservedByGateway: Bool

    public init(
        lostAt: Date,
        restoredAt: Date,
        downDurationSeconds: Int? = nil,
        retryAttempts: Int = 1,
        backfilledBarsCount: Int = 0,
        missedFillsCount: Int = 0,
        subscriptionsPreservedByGateway: Bool = true
    ) {
        self.lostAt = lostAt
        self.restoredAt = restoredAt
        let computed = Int(max(0, (restoredAt.timeIntervalSince(lostAt)).rounded()))
        self.downDurationSeconds = max(0, downDurationSeconds ?? computed)
        self.retryAttempts = max(0, retryAttempts)
        self.backfilledBarsCount = max(0, backfilledBarsCount)
        self.missedFillsCount = max(0, missedFillsCount)
        self.subscriptionsPreservedByGateway = subscriptionsPreservedByGateway
    }

    /// Formatted `m:ss` outage duration matching `core.js` `mmss` (e.g. `"0:42"`).
    public var formattedDuration: String {
        let minutes = downDurationSeconds / 60
        let seconds = downDurationSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

/// High-level broker session state (`PLAN.md` §1.2).
public enum BrokerConnectionState: Sendable, Hashable, Codable {
    case connected(
        accountId: String,
        mode: AccountMode,
        serverVersion: Int,
        readOnly: Bool,
        farms: [BrokerDataFarmStatus]
    )
    case reconnecting(lostAt: Date, attempt: Int)
    case disconnected

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isReconnecting: Bool {
        if case .reconnecting = self { return true }
        return false
    }

    public var isReadOnly: Bool {
        if case .connected(_, _, _, let readOnly, _) = self {
            return readOnly
        }
        return false
    }

    public var accountId: String? {
        if case .connected(let accountId, _, _, _, _) = self {
            return accountId
        }
        return nil
    }

    public var mode: AccountMode? {
        if case .connected(_, let mode, _, _, _) = self {
            return mode
        }
        return nil
    }

    public var serverVersion: Int? {
        if case .connected(_, _, let serverVersion, _, _) = self {
            return serverVersion
        }
        return nil
    }

    public var farms: [BrokerDataFarmStatus] {
        if case .connected(_, _, _, _, let farms) = self {
            return farms
        }
        return []
    }
}

/// Active IB Gateway pacing and market-data line meters surfaced in `Settings › Data Budget` (`KD.BUDGET`).
public struct BrokerDataBudget: Sendable, Hashable, Codable {
    public static let defaultMarketDataLinesLimit = 100
    public static let defaultSoftMarketDataLinesCeiling = 95
    public static let defaultDepthLinesLimit = 3
    public static let defaultTickByTickStreamsLimit = 3
    public static let defaultScannersLimit = 10
    public static let defaultScannerRowsLimit = 50
    public static let defaultHistoryPer10MinLimit = 60
    public static let defaultAccountRefreshMinutes = 3

    public let marketDataLinesUsed: Int
    public let marketDataLinesLimit: Int
    public let depthLinesUsed: Int
    public let depthLinesLimit: Int
    public let tickByTickStreamsUsed: Int
    public let tickByTickStreamsLimit: Int
    public let scannersUsed: Int
    public let scannersLimit: Int
    public let scannerRowsLimit: Int
    public let historyRequestsLast10Min: Int
    public let historyRequestsPer10MinLimit: Int
    public let accountRefreshMinutes: Int
    public let depthSubscribedSymbols: [String]
    public let isPausedByCompetingSession: Bool

    public init(
        marketDataLinesUsed: Int = 0,
        marketDataLinesLimit: Int = Self.defaultMarketDataLinesLimit,
        depthLinesUsed: Int = 0,
        depthLinesLimit: Int = Self.defaultDepthLinesLimit,
        tickByTickStreamsUsed: Int = 0,
        tickByTickStreamsLimit: Int = Self.defaultTickByTickStreamsLimit,
        scannersUsed: Int = 0,
        scannersLimit: Int = Self.defaultScannersLimit,
        scannerRowsLimit: Int = Self.defaultScannerRowsLimit,
        historyRequestsLast10Min: Int = 0,
        historyRequestsPer10MinLimit: Int = Self.defaultHistoryPer10MinLimit,
        accountRefreshMinutes: Int = Self.defaultAccountRefreshMinutes,
        depthSubscribedSymbols: [String] = [],
        isPausedByCompetingSession: Bool = false
    ) {
        self.marketDataLinesUsed = max(0, marketDataLinesUsed)
        self.marketDataLinesLimit = max(1, marketDataLinesLimit)
        self.depthLinesUsed = max(0, depthLinesUsed)
        self.depthLinesLimit = max(1, depthLinesLimit)
        self.tickByTickStreamsUsed = max(0, tickByTickStreamsUsed)
        self.tickByTickStreamsLimit = max(1, tickByTickStreamsLimit)
        self.scannersUsed = max(0, scannersUsed)
        self.scannersLimit = max(1, scannersLimit)
        self.scannerRowsLimit = max(1, scannerRowsLimit)
        self.historyRequestsLast10Min = max(0, historyRequestsLast10Min)
        self.historyRequestsPer10MinLimit = max(1, historyRequestsPer10MinLimit)
        self.accountRefreshMinutes = max(1, accountRefreshMinutes)
        self.depthSubscribedSymbols = depthSubscribedSymbols
        self.isPausedByCompetingSession = isPausedByCompetingSession
    }
}

/// Read-only Gateway configuration and data-budget snapshot displayed in `Settings › Connection` and `Settings › Data Budget` (`settings.js`).
public struct GatewayInfoSnapshot: Sendable, Hashable, Codable {
    public static let defaultMockServerVersion = 228
    public static let defaultGatewayVersionLabel = "IB Gateway 10.53"

    public let host: String
    public let port: Int
    public let clientId: Int
    public let accountId: String
    public let accountMode: AccountMode
    public let serverVersion: Int
    public let gatewayVersionLabel: String
    public let isReadOnlyAPI: Bool
    public let nightlyRestartLabel: String?
    public let autoReconnect: Bool
    public let usEquitiesPermissionLabel: String
    public let usOptionsPermissionLabel: String
    public let delayedSymbols: [String]
    public let farms: [BrokerDataFarmStatus]
    public let budget: BrokerDataBudget

    public init(
        host: String = "127.0.0.1",
        port: Int = 4_002,
        clientId: Int = 0,
        accountId: String = AccountFigures.defaultMockAccountId,
        accountMode: AccountMode = .paper,
        serverVersion: Int = Self.defaultMockServerVersion,
        gatewayVersionLabel: String = Self.defaultGatewayVersionLabel,
        isReadOnlyAPI: Bool = false,
        nightlyRestartLabel: String? = "11:45 PM ET",
        autoReconnect: Bool = true,
        usEquitiesPermissionLabel: String = "Streaming",
        usOptionsPermissionLabel: String = "Streaming",
        delayedSymbols: [String] = ["F", "PFE"],
        farms: [BrokerDataFarmStatus] = [],
        budget: BrokerDataBudget = BrokerDataBudget()
    ) {
        self.host = host
        self.port = port
        self.clientId = clientId
        self.accountId = accountId
        self.accountMode = accountMode
        self.serverVersion = serverVersion
        self.gatewayVersionLabel = gatewayVersionLabel
        self.isReadOnlyAPI = isReadOnlyAPI
        self.nightlyRestartLabel = nightlyRestartLabel
        self.autoReconnect = autoReconnect
        self.usEquitiesPermissionLabel = usEquitiesPermissionLabel
        self.usOptionsPermissionLabel = usOptionsPermissionLabel
        self.delayedSymbols = delayedSymbols
        self.farms = farms
        self.budget = budget
    }
}

// MARK: - Market Data, Bars, Volume Profile, and Options

/// Historical top-of-book bid/ask snapshot around a fill timestamp (`reqHistoricalTicks` `BID_ASK`).
public struct BidAskSnapshot: Sendable, Hashable, Codable {
    public let timestamp: Date
    public let bid: Double
    public let ask: Double
    public let bidSize: Int
    public let askSize: Int

    public init(
        timestamp: Date,
        bid: Double,
        ask: Double,
        bidSize: Int = 100,
        askSize: Int = 100
    ) {
        self.timestamp = timestamp
        self.bid = max(0, bid)
        self.ask = max(self.bid, ask)
        self.bidSize = max(0, bidSize)
        self.askSize = max(0, askSize)
    }

    public var midpoint: Double {
        (bid + ask) / 2.0
    }

    public var spread: Double {
        max(0, ask - bid)
    }
}

/// Historical bar window selector supporting trade-date queries, replay `until` cutoffs, and multi-day bar counts (`KD.bars`, `reqHistoricalData`).
public struct BarQuery: Sendable, Hashable, Codable {
    /// Target trade date (`nil` means the active/current trade date).
    public let tradeDate: TradeDate?
    /// Optional Eastern wall-clock minute cutoff relative to `tradeDate` (supports negative values for the preceding evening, e.g. `-180` = `9:00 PM` ET).
    public let untilMinuteET: Int?
    /// Optional absolute end timestamp cutoff (used by live/IB `endDateTime` queries).
    public let endTimestamp: Date?
    /// Optional maximum number of bars to return (reaching backward across earlier trade dates when needed).
    public let maxCount: Int?
    /// Optional lookback span in trading days (`reqHistoricalData` `"N D"`).
    public let durationTradingDays: Int?

    public init(
        tradeDate: TradeDate? = nil,
        untilMinuteET: Int? = nil,
        endTimestamp: Date? = nil,
        maxCount: Int? = nil,
        durationTradingDays: Int? = nil
    ) {
        self.tradeDate = tradeDate
        self.untilMinuteET = untilMinuteET
        self.endTimestamp = endTimestamp
        self.maxCount = maxCount.map { max(1, $0) }
        self.durationTradingDays = durationTradingDays.map { max(1, $0) }
    }

    public static func latest(count: Int? = nil) -> BarQuery {
        BarQuery(maxCount: count)
    }

    public static func tradeDay(
        _ tradeDate: TradeDate,
        untilMinuteET: Int? = nil,
        count: Int? = nil
    ) -> BarQuery {
        BarQuery(tradeDate: tradeDate, untilMinuteET: untilMinuteET, maxCount: count)
    }

    public static func mockDayOffset(
        _ dayOffset: Int,
        untilMinuteET: Int? = nil,
        count: Int? = nil
    ) -> BarQuery {
        BarQuery(
            tradeDate: TradeDate(mockDayOffset: dayOffset),
            untilMinuteET: untilMinuteET,
            maxCount: count
        )
    }

    public static func dailyHistory(days: Int = 400, asOf tradeDate: TradeDate? = nil) -> BarQuery {
        BarQuery(tradeDate: tradeDate, maxCount: max(1, days))
    }

    public static func ending(
        at endTimestamp: Date,
        count: Int? = nil,
        durationTradingDays: Int? = nil
    ) -> BarQuery {
        BarQuery(
            endTimestamp: endTimestamp,
            maxCount: count,
            durationTradingDays: durationTradingDays
        )
    }
}

/// Price-level volume bucket returned by `KeelBroker.volumeProfile` (`reqHistogramData` / `KD.volumeProfile`).
public struct VolumePriceBucket: Sendable, Hashable, Codable {
    public let price: Double
    public let size: Double

    public init(price: Double, size: Double) {
        self.price = price.isFinite ? price : 0.0
        self.size = size.isFinite ? max(0.0, size) : 0.0
    }

    public init(price: Double, volume: Int) {
        self.init(price: price, size: Double(max(0, volume)))
    }

    public init(_ bin: VolumeProfileBin) {
        self.init(price: bin.price, size: bin.size)
    }

    public var volume: Int {
        Int(size.rounded())
    }

    public var profileBin: VolumeProfileBin {
        VolumeProfileBin(price: price, size: size)
    }
}

/// Option expiration metadata returned by `KeelBroker.optionExpirations` (`reqSecDefOptParams`, `KD.expiries`).
public struct OptionExpirationSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let tradeDate: TradeDate
    public let label: String
    public let longLabel: String
    public let dte: Int
    public let kind: OptionExpiryKind
    public let expectedMove: Double
    public let expectedMovePercent: Double
    public let spansEarnings: Bool
    public let strikes: [Double]
    public let multiplier: Int
    public let tradingClass: String?
    public let lastTradeTimeLabel: String

    public init(
        id: String? = nil,
        tradeDate: TradeDate,
        dte: Int,
        kind: OptionExpiryKind,
        expectedMove: Double,
        expectedMovePercent: Double,
        spansEarnings: Bool = false,
        strikes: [Double] = [],
        multiplier: Int = 100,
        tradingClass: String? = nil,
        lastTradeTimeLabel: String = "Last trade 4:00 PM ET"
    ) {
        self.id = id ?? tradeDate.yyyymmdd
        self.tradeDate = tradeDate
        self.label = tradeDate.shortLabel
        self.longLabel = "\(tradeDate.shortLabel) \(tradeDate.year)"
        self.dte = max(0, dte)
        self.kind = kind
        self.expectedMove = expectedMove
        self.expectedMovePercent = expectedMovePercent
        self.spansEarnings = spansEarnings
        self.strikes = strikes
        self.multiplier = max(1, multiplier)
        self.tradingClass = tradingClass
        self.lastTradeTimeLabel = lastTradeTimeLabel
    }

    public init(summary: OptionExpirySummary, strikes: [Double] = [], multiplier: Int = 100, tradingClass: String? = nil) {
        self.init(
            id: summary.id,
            tradeDate: summary.tradeDate,
            dte: summary.dte,
            kind: summary.kind,
            expectedMove: summary.expectedMove,
            expectedMovePercent: summary.expectedMovePercent,
            spansEarnings: summary.spansEarnings,
            strikes: strikes,
            multiplier: multiplier,
            tradingClass: tradingClass,
            lastTradeTimeLabel: summary.lastTradeTimeLabel
        )
    }

    public var summary: OptionExpirySummary {
        OptionExpirySummary(
            id: id,
            tradeDate: tradeDate,
            dte: dte,
            kind: kind,
            expectedMove: expectedMove,
            expectedMovePercent: expectedMovePercent,
            spansEarnings: spansEarnings,
            lastTradeTimeLabel: lastTradeTimeLabel
        )
    }
}

/// Complete option-chain snapshot for an underlying stock/ETF and expiration (`KeelBroker.optionChain`).
public struct OptionChainSnapshot: Sendable, Hashable, Codable {
    public let chain: OptionChain
    public let historicalVolatility: Double?
    public let feedKind: MarketDataFeedKind
    public let asOfTimestamp: Date?

    public init(
        chain: OptionChain,
        historicalVolatility: Double? = nil,
        feedKind: MarketDataFeedKind = .live,
        asOfTimestamp: Date? = nil
    ) {
        self.chain = chain
        self.historicalVolatility = historicalVolatility
        self.feedKind = feedKind
        self.asOfTimestamp = asOfTimestamp
    }

    public var symbol: String { chain.symbol }
    public var expiryId: String { chain.expiryId }
    public var expiryLabel: String { chain.expiryLabel }
    public var dte: Int { chain.dte }
    public var spot: Double { chain.spot }
    public var impliedVolatility: Double { chain.impliedVolatility }
    public var ivRank: Int { chain.ivRank }
    public var ivRankBand: IVRankBand { chain.ivRankBand }
    public var expectedMove: Double { chain.expectedMove }
    public var strikeStep: Double { chain.strikeStep }
    public var rows: [OptionChainRow] { chain.rows }
    public var atmIndex: Int { chain.atmIndex }
}

/// Theoretical option price, implied volatility, and greeks returned by `KeelBroker.calculateOptionModel` (`calculateOptionPrice` / `calculateImpliedVolatility`).
public struct OptionModelQuote: Sendable, Hashable, Codable {
    public let contract: Contract
    public let spot: Double
    public let optionPrice: Double?
    public let impliedVolatility: Double?
    public let greeks: OptionGreeks
    public let sourceLabel: String

    public init(
        contract: Contract,
        spot: Double,
        optionPrice: Double?,
        impliedVolatility: Double?,
        greeks: OptionGreeks,
        sourceLabel: String = "IB model"
    ) {
        self.contract = contract
        self.spot = spot
        self.optionPrice = optionPrice
        self.impliedVolatility = impliedVolatility
        self.greeks = greeks
        self.sourceLabel = sourceLabel
    }
}

// MARK: - News, Bulletins, Scanners, Symbol Search, and Contract Metadata

/// News feed provider descriptor (`reqNewsProviders`: `BRFG`, `BRFUPDN`, `DJNL`).
public struct NewsProvider: Sendable, Hashable, Codable, Identifiable {
    public let code: String
    public let name: String
    public let isIncludedFree: Bool

    public init(code: String, name: String, isIncludedFree: Bool = true) {
        self.code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isIncludedFree = isIncludedFree
    }

    public var id: String { code }
}

/// Single news headline item (`reqHistoricalNews` / `tickNews`, `KD.news`).
public struct NewsHeadline: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let articleId: String
    public let providerCode: String
    public let providerName: String
    public let timestamp: Date
    public let dayOffset: Int
    public let minuteET: Int
    public let timeLabel: String
    public let headline: String
    public let relatedSymbols: [String]
    public let directlyMentionsQuerySymbol: Bool

    public init(
        id: String,
        articleId: String? = nil,
        providerCode: String,
        providerName: String,
        timestamp: Date,
        dayOffset: Int,
        minuteET: Int,
        timeLabel: String,
        headline: String,
        relatedSymbols: [String] = [],
        directlyMentionsQuerySymbol: Bool = false
    ) {
        self.id = id
        self.articleId = articleId ?? id
        self.providerCode = providerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.providerName = providerName
        self.timestamp = timestamp
        self.dayOffset = dayOffset
        self.minuteET = minuteET
        self.timeLabel = timeLabel
        self.headline = headline
        self.relatedSymbols = relatedSymbols
        self.directlyMentionsQuerySymbol = directlyMentionsQuerySymbol
    }
}

/// Full news article body (`reqNewsArticle`, `KD.article`).
public struct NewsArticleBody: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let articleId: String
    public let providerCode: String
    public let providerName: String
    public let timestamp: Date
    public let dayOffset: Int
    public let minuteET: Int
    public let timeLabel: String
    public let headline: String
    public let relatedSymbols: [String]
    public let paragraphs: [String]

    public init(
        id: String,
        articleId: String? = nil,
        providerCode: String,
        providerName: String,
        timestamp: Date,
        dayOffset: Int,
        minuteET: Int,
        timeLabel: String,
        headline: String,
        relatedSymbols: [String] = [],
        paragraphs: [String]
    ) {
        self.id = id
        self.articleId = articleId ?? id
        self.providerCode = providerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.providerName = providerName
        self.timestamp = timestamp
        self.dayOffset = dayOffset
        self.minuteET = minuteET
        self.timeLabel = timeLabel
        self.headline = headline
        self.relatedSymbols = relatedSymbols
        self.paragraphs = paragraphs
    }

    public var bodyText: String {
        paragraphs.joined(separator: "\n\n")
    }
}

/// Category of an IB system or exchange bulletin (`reqNewsBulletins`, `KD.BULLETINS`).
public enum ExchangeBulletinKind: String, Sendable, Hashable, Codable, CaseIterable {
    case system
    case exchange
}

/// IB system or exchange bulletin (`KD.BULLETINS`).
public struct ExchangeBulletin: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let kind: ExchangeBulletinKind
    public let timestamp: Date
    public let dayOffset: Int
    public let minuteET: Int
    public let title: String
    public let text: String
    public let originatingExchange: String?

    public init(
        id: String,
        kind: ExchangeBulletinKind,
        timestamp: Date,
        dayOffset: Int,
        minuteET: Int,
        title: String,
        text: String,
        originatingExchange: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.timestamp = timestamp
        self.dayOffset = dayOffset
        self.minuteET = minuteET
        self.title = title
        self.text = text
        self.originatingExchange = originatingExchange
    }
}

/// Market scanner preset descriptor (`KD.SCANNER_NAMES`, `reqScannerSubscription`).
public struct ScannerDescriptor: Sendable, Hashable, Codable, Identifiable {
    public let code: String
    public let displayName: String
    public let instrument: String
    public let locationCode: String

    public init(
        code: String,
        displayName: String,
        instrument: String = "STK",
        locationCode: String = "STK.US.MAJOR"
    ) {
        self.code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.displayName = displayName
        self.instrument = instrument
        self.locationCode = locationCode
    }

    public var id: String { code }
}

/// Ranked row returned by `KeelBroker.runScanner` (`KD.SCANNERS`).
public struct ScannerRow: Sendable, Hashable, Codable, Identifiable {
    public let scannerCode: String
    public let rank: Int
    public let contract: Contract
    public let symbol: String
    public let name: String
    public let last: Double?
    public let changePercent: Double?
    public let volume: Int?
    public let extraLabel: String
    public let metricValue: Double?

    public init(
        scannerCode: String,
        rank: Int,
        contract: Contract,
        symbol: String? = nil,
        name: String? = nil,
        last: Double? = nil,
        changePercent: Double? = nil,
        volume: Int? = nil,
        extraLabel: String = "",
        metricValue: Double? = nil
    ) {
        let cleanedCode = scannerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.scannerCode = cleanedCode
        self.rank = max(1, rank)
        self.contract = contract
        self.symbol = symbol ?? contract.symbol
        self.name = name ?? contract.name ?? contract.symbol
        self.last = last
        self.changePercent = changePercent
        self.volume = volume
        self.extraLabel = extraLabel
        self.metricValue = metricValue
    }

    public var id: String {
        "\(scannerCode)-\(rank)-\(symbol)"
    }
}

/// US stock, ETF, or read-only index match returned by `KeelBroker.searchSymbols` (`reqMatchingSymbols`, `KD.search`, `KLL.search`).
public struct SymbolSearchMatch: Sendable, Hashable, Codable, Identifiable {
    public let conId: Int?
    public let symbol: String
    public let name: String
    public let kind: AssetKind
    public let primaryExchange: String
    public let currency: String
    public let hasOptions: Bool
    public let contract: Contract

    public init(
        contract: Contract,
        name: String? = nil,
        primaryExchange: String? = nil,
        hasOptions: Bool? = nil
    ) {
        self.conId = contract.conId
        self.symbol = contract.symbol
        self.name = name ?? contract.name ?? contract.symbol
        self.kind = contract.kind
        self.primaryExchange = primaryExchange ?? contract.primaryExchange ?? contract.exchange
        self.currency = contract.currency
        self.hasOptions = hasOptions ?? (contract.kind == .stock || contract.kind == .etf)
        self.contract = contract
    }

    public var id: String { contract.id }
}

/// Full contract details, hours schedule, tick-increment rule, fundamental/quote facts, and trading ineligibility reasons (`reqContractDetails` + `reqMarketRule`, `KD.SY`).
public struct ContractMetadata: Sendable, Hashable, Codable {
    public let contract: Contract
    public let timeZoneId: String
    public let tradingHours: String?
    public let liquidHours: String?
    public let schedule: SessionSchedule
    public let priceIncrementRule: PriceIncrementRule
    public let supportedOrderTypes: [String]
    public let validExchanges: [String]
    public let ineligibilityReasons: [String]
    public let beta: Double?
    public let averageVolume: Int?
    public let week52High: Double?
    public let week52Low: Double?
    public let optionImpliedVolatility: Double?
    public let historicalVolatility: Double?
    public let strikeStep: Double?
    public let shortableShares: Int?
    public let shortableLevel: Double?
    public let borrowFeeRate: Double?
    public let dividend: DividendInfo?
    public let earnings: EarningsEstimate?
    public let feedKind: MarketDataFeedKind
    public let isCoreUniverseSymbol: Bool

    public init(
        contract: Contract,
        timeZoneId: String = "America/New_York",
        tradingHours: String? = nil,
        liquidHours: String? = nil,
        schedule: SessionSchedule? = nil,
        priceIncrementRule: PriceIncrementRule,
        supportedOrderTypes: [String] = [],
        validExchanges: [String] = ["SMART"],
        ineligibilityReasons: [String] = [],
        beta: Double? = nil,
        averageVolume: Int? = nil,
        week52High: Double? = nil,
        week52Low: Double? = nil,
        optionImpliedVolatility: Double? = nil,
        historicalVolatility: Double? = nil,
        strikeStep: Double? = nil,
        shortableShares: Int? = nil,
        shortableLevel: Double? = nil,
        borrowFeeRate: Double? = nil,
        dividend: DividendInfo? = nil,
        earnings: EarningsEstimate? = nil,
        feedKind: MarketDataFeedKind = .live,
        isCoreUniverseSymbol: Bool = false
    ) {
        self.contract = contract
        self.timeZoneId = timeZoneId
        self.tradingHours = tradingHours ?? contract.tradingHours
        self.liquidHours = liquidHours ?? contract.liquidHours
        self.schedule = schedule ?? contract.sessionSchedule(timeZoneId: timeZoneId)
        self.priceIncrementRule = priceIncrementRule
        self.supportedOrderTypes = supportedOrderTypes.isEmpty ? contract.supportedOrderTypes : supportedOrderTypes
        self.validExchanges = validExchanges
        self.ineligibilityReasons = ineligibilityReasons
        self.beta = beta
        self.averageVolume = averageVolume
        self.week52High = week52High
        self.week52Low = week52Low
        self.optionImpliedVolatility = optionImpliedVolatility
        self.historicalVolatility = historicalVolatility
        self.strikeStep = strikeStep
        self.shortableShares = shortableShares
        self.shortableLevel = shortableLevel
        self.borrowFeeRate = borrowFeeRate
        self.dividend = dividend ?? contract.dividend
        self.earnings = earnings ?? contract.earnings
        self.feedKind = feedKind
        self.isCoreUniverseSymbol = isCoreUniverseSymbol
    }
}

// MARK: - Order Placement, Modification, and Option Exercise Requests

/// Protective stop and profit-taker child orders attached to an entry `BrokerOrderRequest`.
public struct BrokerBracketAttachment: Sendable, Hashable, Codable {
    public let stopPrice: Double?
    public let stopLimitPrice: Double?
    public let stopOrderType: String
    public let targetPrice: Double?
    public let tif: TimeInForce

    public init(
        stopPrice: Double? = nil,
        stopLimitPrice: Double? = nil,
        stopOrderType: String = "STP LMT",
        targetPrice: Double? = nil,
        tif: TimeInForce = .gtc
    ) {
        self.stopPrice = stopPrice
        self.stopLimitPrice = stopLimitPrice
        self.stopOrderType = stopOrderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.targetPrice = targetPrice
        self.tif = tif
    }
}

/// Complete order preview or placement request supporting all 18 stock/ETF types, 10 option types, `BAG` combos, parent/OCA brackets, and conditions.
public struct BrokerOrderRequest: Sendable, Hashable, Codable {
    public let accountId: String
    public let clientId: Int
    public let contract: Contract
    public let comboLegs: [ComboOrderLeg]
    public let nonGuaranteedCombo: Bool
    public let side: OrderSide
    public let orderType: String
    public let quantity: Int
    public let limitPrice: Double?
    public let auxPrice: Double?
    public let trailingPercent: Double?
    public let trailStopPrice: Double?
    public let limitPriceOffset: Double?
    public let percentOffset: Double?
    public let tif: TimeInForce
    public let goodTillDate: String?
    public let goodAfterTime: String?
    public let tradingHours: TradingHoursChoice
    public let displaySize: Int?
    public let allOrNone: Bool
    public let algoStrategy: String?
    public let adaptivePriority: AdaptivePriority?
    public let conditions: [OrderConditionSpec]
    public let conditionsCancelOrder: Bool
    public let conditionsIgnoreRth: Bool
    public let adjustableStop: OneTimeStopAdjustment?
    public let bracket: BrokerBracketAttachment?
    public let ocaGroup: String?
    public let orderRef: String?
    public let closesPosition: Bool
    public let cancelsWorkingOrderIds: [String]

    public init(
        accountId: String = AccountFigures.defaultMockAccountId,
        clientId: Int = 0,
        contract: Contract,
        comboLegs: [ComboOrderLeg] = [],
        nonGuaranteedCombo: Bool = false,
        side: OrderSide,
        orderType: String,
        quantity: Int,
        limitPrice: Double? = nil,
        auxPrice: Double? = nil,
        trailingPercent: Double? = nil,
        trailStopPrice: Double? = nil,
        limitPriceOffset: Double? = nil,
        percentOffset: Double? = nil,
        tif: TimeInForce = .day,
        goodTillDate: String? = nil,
        goodAfterTime: String? = nil,
        tradingHours: TradingHoursChoice = .regular,
        displaySize: Int? = nil,
        allOrNone: Bool = false,
        algoStrategy: String? = nil,
        adaptivePriority: AdaptivePriority? = nil,
        conditions: [OrderConditionSpec] = [],
        conditionsCancelOrder: Bool = false,
        conditionsIgnoreRth: Bool = false,
        adjustableStop: OneTimeStopAdjustment? = nil,
        bracket: BrokerBracketAttachment? = nil,
        ocaGroup: String? = nil,
        orderRef: String? = nil,
        closesPosition: Bool = false,
        cancelsWorkingOrderIds: [String] = []
    ) {
        self.accountId = accountId
        self.clientId = clientId
        self.contract = contract
        self.comboLegs = comboLegs
        self.nonGuaranteedCombo = nonGuaranteedCombo
        self.side = side
        self.orderType = orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.quantity = quantity
        self.limitPrice = limitPrice
        self.auxPrice = auxPrice
        self.trailingPercent = trailingPercent
        self.trailStopPrice = trailStopPrice
        self.limitPriceOffset = limitPriceOffset
        self.percentOffset = percentOffset
        self.tif = tif
        self.goodTillDate = goodTillDate
        self.goodAfterTime = goodAfterTime
        self.tradingHours = tradingHours
        self.displaySize = displaySize
        self.allOrNone = allOrNone
        self.algoStrategy = algoStrategy
        self.adaptivePriority = adaptivePriority
        self.conditions = conditions
        self.conditionsCancelOrder = conditionsCancelOrder
        self.conditionsIgnoreRth = conditionsIgnoreRth
        self.adjustableStop = adjustableStop
        self.bracket = bracket
        self.ocaGroup = ocaGroup
        self.orderRef = orderRef
        self.closesPosition = closesPosition
        self.cancelsWorkingOrderIds = cancelsWorkingOrderIds
    }

    /// Maps an `OrderDraft` (and its computed share/contract `resolvedQuantity`) into a wire-ready `BrokerOrderRequest`.
    public init(
        draft: OrderDraft,
        resolvedQuantity: Int? = nil,
        accountId: String = AccountFigures.defaultMockAccountId,
        clientId: Int = 0,
        bracketStopType: String = "STP LMT",
        cancelsWorkingOrderIds: [String] = []
    ) {
        let normalizedType = draft.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let resolvedLimit: Double?
        let resolvedAux: Double?
        let resolvedTrailingPct: Double?
        let resolvedPercentOffset: Double?

        switch normalizedType {
        case "LMT", "LOC":
            resolvedLimit = draft.limitPrice
            resolvedAux = nil
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "STP":
            resolvedLimit = nil
            resolvedAux = draft.stopPrice ?? draft.limitPrice
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "STP LMT":
            resolvedLimit = draft.limitPrice
            resolvedAux = draft.stopPrice
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "MIT":
            resolvedLimit = nil
            resolvedAux = draft.triggerPrice
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "LIT":
            resolvedLimit = draft.limitPrice
            resolvedAux = draft.triggerPrice
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "MIDPRICE":
            resolvedLimit = draft.priceCap
            resolvedAux = nil
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "REL":
            resolvedLimit = draft.priceCap
            if draft.offsetMode == .percent {
                resolvedAux = nil
                resolvedPercentOffset = draft.offsetValue
            } else {
                resolvedAux = draft.offsetValue
                resolvedPercentOffset = nil
            }
            resolvedTrailingPct = nil
        case "SNAP MID", "SNAP MKT":
            resolvedLimit = nil
            resolvedAux = draft.offsetValue
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "TRAIL", "TRAIL LIMIT", "TRAIL MIT":
            resolvedLimit = nil
            if let trailing = draft.trailing {
                if trailing.mode == .percent {
                    resolvedAux = nil
                    resolvedTrailingPct = trailing.value
                } else {
                    resolvedAux = trailing.value
                    resolvedTrailingPct = nil
                }
            } else {
                resolvedAux = nil
                resolvedTrailingPct = nil
            }
            resolvedPercentOffset = nil
        default:
            resolvedLimit = draft.comboLegs.isEmpty ? nil : draft.limitPrice
            resolvedAux = nil
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        }

        let bracketAttachment: BrokerBracketAttachment?
        if draft.hasBracket, draft.bracketStopPrice != nil || draft.bracketTargetPrice != nil {
            bracketAttachment = BrokerBracketAttachment(
                stopPrice: draft.bracketStopPrice,
                stopLimitPrice: bracketStopType.uppercased() == "STP LMT" ? draft.bracketStopPrice : nil,
                stopOrderType: bracketStopType,
                targetPrice: draft.bracketTargetPrice,
                tif: .gtc
            )
        } else {
            bracketAttachment = nil
        }

        let allConditions: [OrderConditionSpec]
        let cancelFlag: Bool
        if let cancelCondition = draft.cancelCondition {
            allConditions = [cancelCondition]
            cancelFlag = true
        } else {
            allConditions = draft.conditions
            cancelFlag = false
        }

        self.init(
            accountId: accountId,
            clientId: clientId,
            contract: draft.contract,
            comboLegs: draft.comboLegs,
            nonGuaranteedCombo: draft.nonGuaranteed,
            side: draft.side,
            orderType: normalizedType,
            quantity: resolvedQuantity ?? draft.quantity,
            limitPrice: resolvedLimit,
            auxPrice: resolvedAux,
            trailingPercent: resolvedTrailingPct,
            trailStopPrice: draft.initialStop,
            limitPriceOffset: normalizedType == "TRAIL LIMIT" ? draft.limitOffset : nil,
            percentOffset: resolvedPercentOffset,
            tif: draft.tif,
            goodTillDate: draft.goodTillDate,
            goodAfterTime: draft.goodAfterTime,
            tradingHours: draft.tradingHours,
            displaySize: draft.displaySize,
            algoStrategy: draft.algoStrategy,
            adaptivePriority: draft.adaptivePriority,
            conditions: allConditions,
            conditionsCancelOrder: cancelFlag,
            conditionsIgnoreRth: draft.tradingHours != .regular,
            adjustableStop: draft.adjustableStop,
            bracket: bracketAttachment,
            orderRef: draft.note,
            closesPosition: draft.isClosingPosition,
            cancelsWorkingOrderIds: cancelsWorkingOrderIds
        )
    }
}

/// Patch applied to an existing working order via `KeelBroker.modifyOrder` (`ORDER-WINDOW-TYPES.md` `MODK`).
public struct BrokerOrderPatch: Sendable, Hashable, Codable {
    public var quantity: Int?
    public var limitPrice: Double?
    public var stopPrice: Double?
    public var triggerPrice: Double?
    public var trailing: TrailingDistance?
    public var initialStop: Double?
    public var limitPriceOffset: Double?
    public var offsetValue: Double?
    public var offsetMode: OrderOffsetMode?
    public var priceCap: Double?
    public var tif: TimeInForce?
    public var goodTillDate: String?
    public var tradingHours: TradingHoursChoice?
    public var displaySize: Int?
    public var adjustableStop: OneTimeStopAdjustment?

    public init(
        quantity: Int? = nil,
        limitPrice: Double? = nil,
        stopPrice: Double? = nil,
        triggerPrice: Double? = nil,
        trailing: TrailingDistance? = nil,
        initialStop: Double? = nil,
        limitPriceOffset: Double? = nil,
        offsetValue: Double? = nil,
        offsetMode: OrderOffsetMode? = nil,
        priceCap: Double? = nil,
        tif: TimeInForce? = nil,
        goodTillDate: String? = nil,
        tradingHours: TradingHoursChoice? = nil,
        displaySize: Int? = nil,
        adjustableStop: OneTimeStopAdjustment? = nil
    ) {
        self.quantity = quantity
        self.limitPrice = limitPrice
        self.stopPrice = stopPrice
        self.triggerPrice = triggerPrice
        self.trailing = trailing
        self.initialStop = initialStop
        self.limitPriceOffset = limitPriceOffset
        self.offsetValue = offsetValue
        self.offsetMode = offsetMode
        self.priceCap = priceCap
        self.tif = tif
        self.goodTillDate = goodTillDate
        self.tradingHours = tradingHours
        self.displaySize = displaySize
        self.adjustableStop = adjustableStop
    }

    public var isEmpty: Bool {
        quantity == nil
            && limitPrice == nil
            && stopPrice == nil
            && triggerPrice == nil
            && trailing == nil
            && initialStop == nil
            && limitPriceOffset == nil
            && offsetValue == nil
            && offsetMode == nil
            && priceCap == nil
            && tif == nil
            && goodTillDate == nil
            && tradingHours == nil
            && displaySize == nil
            && adjustableStop == nil
    }
}

/// Exercise or do-not-exercise (`lapse`) instruction for an option position (`IB-INTERFACES.md` §2.6, `exerciseOptions`).
public enum OptionExerciseAction: String, Sendable, Hashable, Codable, CaseIterable {
    case exercise
    case lapse

    /// IB wire `exerciseAction` integer (`1` = exercise, `2` = lapse).
    public var ibActionCode: Int {
        switch self {
        case .exercise: return 1
        case .lapse: return 2
        }
    }
}

/// Request sent to `KeelBroker.exerciseOption` (`FEATURE-SPEC.md` §6, `IB-INTERFACES.md` §2.6).
public struct OptionExerciseRequest: Sendable, Hashable, Codable {
    public let accountId: String
    public let contract: Contract
    public let action: OptionExerciseAction
    public let quantity: Int
    public let overrideAutomaticAction: Bool

    public init(
        accountId: String = AccountFigures.defaultMockAccountId,
        contract: Contract,
        action: OptionExerciseAction = .exercise,
        quantity: Int,
        overrideAutomaticAction: Bool = true
    ) {
        self.accountId = accountId
        self.contract = contract
        self.action = action
        self.quantity = quantity
        self.overrideAutomaticAction = overrideAutomaticAction
    }
}
