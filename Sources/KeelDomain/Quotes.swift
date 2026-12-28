import Foundation

/// IB model or market option greeks, with uncomputed wire sentinels (`-1`, `-2`, `DBL_MAX`) normalized to `nil`.
public struct OptionGreeks: Sendable, Hashable, Codable {
    public let impliedVolatility: Double?
    public let delta: Double?
    public let gamma: Double?
    public let theta: Double?
    public let vega: Double?
    public let optionPrice: Double?
    public let underlyingPrice: Double?
    /// Of the dividends until the option ends (`A123`).
    public internal(set) var presentValueOfDividends: Double?

    public init(
        impliedVolatility: Double? = nil,
        delta: Double? = nil,
        gamma: Double? = nil,
        theta: Double? = nil,
        vega: Double? = nil,
        optionPrice: Double? = nil,
        underlyingPrice: Double? = nil
    ) {
        self.impliedVolatility = Self.sanitizePositiveOrZero(impliedVolatility)
        self.delta = Self.sanitizeGreek(delta, validRange: -1.0...1.0)
        self.gamma = Self.sanitizePositiveOrZero(gamma)
        self.theta = Self.sanitizeSignedGreek(theta)
        self.vega = Self.sanitizePositiveOrZero(vega)
        self.optionPrice = Self.sanitizePositiveOrZero(optionPrice)
        self.underlyingPrice = Self.sanitizePositiveOrZero(underlyingPrice)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            impliedVolatility: try container.decodeIfPresent(Double.self, forKey: .impliedVolatility),
            delta: try container.decodeIfPresent(Double.self, forKey: .delta),
            gamma: try container.decodeIfPresent(Double.self, forKey: .gamma),
            theta: try container.decodeIfPresent(Double.self, forKey: .theta),
            vega: try container.decodeIfPresent(Double.self, forKey: .vega),
            optionPrice: try container.decodeIfPresent(Double.self, forKey: .optionPrice),
            underlyingPrice: try container.decodeIfPresent(Double.self, forKey: .underlyingPrice)
        )
        presentValueOfDividends = try container.decodeIfPresent(Double.self, forKey: .presentValueOfDividends)
    }

    /// Normalizes IB's `-2` and `Double.greatestFiniteMagnitude` uncomputed signed-greek sentinels to `nil` (preserving valid `-1.0` values such as `-1.00` daily theta).
    public static func sanitizeSignedGreek(_ value: Double?) -> Double? {
        guard let value,
              value.isFinite,
              abs(value) < Double.greatestFiniteMagnitude / 2,
              value != -2.0 else {
            return nil
        }
        return value
    }

    private static func sanitizePositiveOrZero(_ value: Double?) -> Double? {
        guard let value,
              value.isFinite,
              value >= 0,
              value < Double.greatestFiniteMagnitude / 2 else {
            return nil
        }
        return value
    }

    private static func sanitizeGreek(_ value: Double?, validRange: ClosedRange<Double>) -> Double? {
        guard let value,
              value.isFinite,
              validRange.contains(value) else {
            return nil
        }
        return value
    }
}

/// Live, delayed, or frozen quote snapshot for a US stock, ETF, option, or index.
public struct Quote: Sendable, Hashable, Codable {
    public let symbol: String
    public private(set) var last: Double?
    public let lastSize: Int?
    public let bid: Double?
    public let ask: Double?
    public let bidSize: Int?
    public let askSize: Int?
    public let open: Double?
    public private(set) var high: Double?
    public private(set) var low: Double?
    public let previousClose: Double?
    public let regularClose: Double?
    public let markPrice: Double?
    public let vwap: Double?
    public let volume: Int?
    public let averageVolume: Int?
    public let openInterest: Int?
    public private(set) var week52High: Double?
    public private(set) var week52Low: Double?
    public let historicalVolatility: Double?
    public let optionImpliedVolatility: Double?
    /// Options of this stock traded today, calls and puts together, and on an average day.
    public let optionVolumeToday: Int?
    public let optionVolumeAverage: Int?
    public let shortableShares: Int?
    public let shortableLevel: Double?
    public let borrowFeeRate: Double?
    public let indicativeNAV: Double?
    public let greeks: OptionGreeks?
    public let isHalted: Bool
    public let tickDirection: Int
    public let feedKind: MarketDataFeedKind
    public let lastTradeTimestamp: Date?
    /// The line of this quote is open and has said nothing about bid and ask yet, not even that there is none.
    public private(set) var awaitsPrices = false
    /// Venues, auction and dividends (`A92`).
    public internal(set) var extras = QuoteExtras()
    /// Since when and why this price stands still (`QuoteStanding`). `nil`: a line keeps it up to date.
    public internal(set) var standstill: QuoteStanding?

    public init(
        symbol: String,
        last: Double? = nil,
        lastSize: Int? = nil,
        bid: Double? = nil,
        ask: Double? = nil,
        bidSize: Int? = nil,
        askSize: Int? = nil,
        open: Double? = nil,
        high: Double? = nil,
        low: Double? = nil,
        previousClose: Double? = nil,
        regularClose: Double? = nil,
        markPrice: Double? = nil,
        vwap: Double? = nil,
        volume: Int? = nil,
        averageVolume: Int? = nil,
        openInterest: Int? = nil,
        week52High: Double? = nil,
        week52Low: Double? = nil,
        historicalVolatility: Double? = nil,
        optionImpliedVolatility: Double? = nil,
        shortableShares: Int? = nil,
        shortableLevel: Double? = nil,
        borrowFeeRate: Double? = nil,
        indicativeNAV: Double? = nil,
        greeks: OptionGreeks? = nil,
        isHalted: Bool = false,
        tickDirection: Int = 0,
        feedKind: MarketDataFeedKind = .live,
        lastTradeTimestamp: Date? = nil,
        optionVolumeToday: Int? = nil,
        optionVolumeAverage: Int? = nil
    ) {
        self.symbol = Contract.isAlreadyNormalizedUSSymbol(symbol)
            ? symbol
            : ((try? Contract.normalizeUSSymbol(symbol)) ?? symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
        self.last = Self.finite(last)
        self.lastSize = lastSize
        self.bid = Self.finite(bid)
        self.ask = Self.finite(ask)
        self.bidSize = bidSize
        self.askSize = askSize
        self.open = Self.finite(open)
        self.high = Self.finite(high)
        self.low = Self.finite(low)
        self.previousClose = Self.finite(previousClose)
        self.regularClose = Self.finite(regularClose)
        self.markPrice = Self.finite(markPrice)
        self.vwap = Self.finite(vwap)
        self.volume = volume
        self.averageVolume = averageVolume
        self.openInterest = openInterest
        self.week52High = Self.finite(week52High)
        self.week52Low = Self.finite(week52Low)
        self.historicalVolatility = Self.finite(historicalVolatility)
        self.optionImpliedVolatility = Self.finite(optionImpliedVolatility)
        self.shortableShares = shortableShares
        self.shortableLevel = Self.finite(shortableLevel)
        self.borrowFeeRate = Self.finite(borrowFeeRate)
        self.indicativeNAV = Self.finite(indicativeNAV)
        self.greeks = greeks
        self.isHalted = isHalted
        self.tickDirection = tickDirection < 0 ? -1 : (tickDirection > 0 ? 1 : 0)
        self.feedKind = feedKind
        self.lastTradeTimestamp = lastTradeTimestamp
        self.optionVolumeToday = optionVolumeToday
        self.optionVolumeAverage = optionVolumeAverage
    }

    /// The last price, when it is one: finite and above zero. IBKR sends `0` and `-1` where there is none.
    public var usableLast: Double? { last.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }

    /// The same quote; a last price that is none is missing in it, and with it the change (`A211`).
    public var withoutUnusablePrice: Quote {
        guard last != nil, usableLast == nil else { return self }
        var copy = self
        copy.last = nil
        return copy
    }

    /// The same quote, its high and low of the day and of 52 weeks reaching at least as far as `range`.
    package func reaching(_ range: ClosedRange<Double>) -> Quote {
        var copy = self
        copy.high = high.map { max($0, range.upperBound) }
        copy.low = low.map { min($0, range.lowerBound) }
        copy.week52High = week52High.map { max($0, range.upperBound) }
        copy.week52Low = week52Low.map { min($0, range.lowerBound) }
        return copy
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            symbol: try container.decode(String.self, forKey: .symbol),
            last: try container.decodeIfPresent(Double.self, forKey: .last),
            lastSize: try container.decodeIfPresent(Int.self, forKey: .lastSize),
            bid: try container.decodeIfPresent(Double.self, forKey: .bid),
            ask: try container.decodeIfPresent(Double.self, forKey: .ask),
            bidSize: try container.decodeIfPresent(Int.self, forKey: .bidSize),
            askSize: try container.decodeIfPresent(Int.self, forKey: .askSize),
            open: try container.decodeIfPresent(Double.self, forKey: .open),
            high: try container.decodeIfPresent(Double.self, forKey: .high),
            low: try container.decodeIfPresent(Double.self, forKey: .low),
            previousClose: try container.decodeIfPresent(Double.self, forKey: .previousClose),
            regularClose: try container.decodeIfPresent(Double.self, forKey: .regularClose),
            markPrice: try container.decodeIfPresent(Double.self, forKey: .markPrice),
            vwap: try container.decodeIfPresent(Double.self, forKey: .vwap),
            volume: try container.decodeIfPresent(Int.self, forKey: .volume),
            averageVolume: try container.decodeIfPresent(Int.self, forKey: .averageVolume),
            openInterest: try container.decodeIfPresent(Int.self, forKey: .openInterest),
            week52High: try container.decodeIfPresent(Double.self, forKey: .week52High),
            week52Low: try container.decodeIfPresent(Double.self, forKey: .week52Low),
            historicalVolatility: try container.decodeIfPresent(Double.self, forKey: .historicalVolatility),
            optionImpliedVolatility: try container.decodeIfPresent(Double.self, forKey: .optionImpliedVolatility),
            shortableShares: try container.decodeIfPresent(Int.self, forKey: .shortableShares),
            shortableLevel: try container.decodeIfPresent(Double.self, forKey: .shortableLevel),
            borrowFeeRate: try container.decodeIfPresent(Double.self, forKey: .borrowFeeRate),
            indicativeNAV: try container.decodeIfPresent(Double.self, forKey: .indicativeNAV),
            greeks: try container.decodeIfPresent(OptionGreeks.self, forKey: .greeks),
            isHalted: try container.decodeIfPresent(Bool.self, forKey: .isHalted) ?? false,
            tickDirection: try container.decodeIfPresent(Int.self, forKey: .tickDirection) ?? 0,
            feedKind: try container.decodeIfPresent(MarketDataFeedKind.self, forKey: .feedKind) ?? .live,
            lastTradeTimestamp: try container.decodeIfPresent(Date.self, forKey: .lastTradeTimestamp),
            optionVolumeToday: try container.decodeIfPresent(Int.self, forKey: .optionVolumeToday),
            optionVolumeAverage: try container.decodeIfPresent(Int.self, forKey: .optionVolumeAverage)
        )
        extras = try container.decodeIfPresent(QuoteExtras.self, forKey: .extras) ?? QuoteExtras()
    }

    public var midpoint: Double? {
        guard let bid, let ask, bid >= 0, ask > 0, ask >= bid else { return nil }
        return (bid + ask) / 2.0
    }

    public var spread: Double? {
        guard let bid, let ask, bid >= 0, ask > 0, ask >= bid else { return nil }
        return ask - bid
    }

    public var change: Double? {
        // Without a trade there is no change, whatever IBKR values the stock at.
        guard let last, let previousClose else { return nil }
        return last - previousClose
    }

    public var changePercent: Double? {
        guard let change, let previousClose, previousClose > 0 else { return nil }
        return (change / previousClose) * 100.0
    }

    public var referencePrice: Double? {
        last ?? markPrice ?? midpoint ?? previousClose
    }

    private static func finite(_ value: Double?) -> Double? {
        guard let value, value.isFinite, abs(value) < Double.greatestFiniteMagnitude / 2 else { return nil }
        return value
    }
}

/// Supported candlestick and historical bar intervals.
public enum BarInterval: String, Sendable, Hashable, Codable, CaseIterable {
    case second1 = "1s"
    case second5 = "5s"
    case second10 = "10s"
    case second15 = "15s"
    case second30 = "30s"
    case second45 = "45s"
    case minute1 = "1m"
    case minute2 = "2m"
    case minute3 = "3m"
    case minute5 = "5m"
    case minute10 = "10m"
    case minute15 = "15m"
    case minute20 = "20m"
    case minute30 = "30m"
    case hour1 = "1h"
    case hour2 = "2h"
    case hour3 = "3h"
    case hour4 = "4h"
    case hour8 = "8h"
    case day1 = "1D"
    case week1 = "1W"
    case month1 = "1M"
    case quarter1 = "1Q"
    case year1 = "1Y"

    /// Keel puts bars of this length together from `count` bars of the size `part` (`BarFolding`). No broker is asked for them: IB has none
    /// of them, or, from an hour to eight, none that begin anew with a session (`SessionCandles`).
    public var composition: (part: BarInterval, count: Int)? {
        switch self {
        case .second45: return (.second15, 3)
        case .hour1: return (.minute30, 2)
        case .hour2: return (.minute30, 4)
        case .hour3: return (.minute30, 6)
        case .hour4: return (.minute30, 8)
        case .hour8: return (.minute30, 16)
        case .quarter1: return (.month1, 3)
        case .year1: return (.month1, 12)
        default: return nil
        }
    }

    public var isIntraday: Bool {
        switch self {
        case .day1, .week1, .month1, .quarter1, .year1:
            return false
        default:
            return true
        }
    }

    public var durationSeconds: Int? {
        switch self {
        case .second1: return 1
        case .second5: return 5
        case .second10: return 10
        case .second15: return 15
        case .second30: return 30
        case .second45: return 45
        case .minute1: return 60
        case .minute2: return 120
        case .minute3: return 180
        case .minute5: return 300
        case .minute10: return 600
        case .minute15: return 900
        case .minute20: return 1_200
        case .minute30: return 1_800
        case .hour1: return 3_600
        case .hour2: return 7_200
        case .hour3: return 10_800
        case .hour4: return 14_400
        case .hour8: return 28_800
        case .day1, .week1, .month1, .quarter1, .year1: return nil
        }
    }
}

/// Single OHLCV candlestick bar.
public struct Bar: Sendable, Hashable, Codable {
    public let timestamp: Date
    public let open: Double
    public let high: Double
    public let low: Double
    public let close: Double
    public let volume: Int
    public let vwap: Double?
    public let tradeCount: Int?
    public let interval: BarInterval
    public let session: String?
    public let tradeDayOffset: Int?

    public init(
        timestamp: Date,
        open: Double,
        high: Double,
        low: Double,
        close: Double,
        volume: Int,
        vwap: Double? = nil,
        tradeCount: Int? = nil,
        interval: BarInterval = .minute5,
        session: String? = nil,
        tradeDayOffset: Int? = nil
    ) {
        self.timestamp = timestamp
        self.open = open
        self.high = max(high, low, open, close)
        self.low = min(high, low, open, close)
        self.close = close
        self.volume = max(0, volume)
        if let vwap, vwap.isFinite, abs(vwap) < Double.greatestFiniteMagnitude / 2 {
            self.vwap = vwap
        } else {
            self.vwap = nil
        }
        self.tradeCount = tradeCount
        self.interval = interval
        self.session = session
        self.tradeDayOffset = tradeDayOffset
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            timestamp: try container.decode(Date.self, forKey: .timestamp),
            open: try container.decode(Double.self, forKey: .open),
            high: try container.decode(Double.self, forKey: .high),
            low: try container.decode(Double.self, forKey: .low),
            close: try container.decode(Double.self, forKey: .close),
            volume: try container.decode(Int.self, forKey: .volume),
            vwap: try container.decodeIfPresent(Double.self, forKey: .vwap),
            tradeCount: try container.decodeIfPresent(Int.self, forKey: .tradeCount),
            interval: try container.decodeIfPresent(BarInterval.self, forKey: .interval) ?? .minute5,
            session: try container.decodeIfPresent(String.self, forKey: .session),
            tradeDayOffset: try container.decodeIfPresent(Int.self, forKey: .tradeDayOffset)
        )
    }

    public var isRising: Bool { close >= open }
    public var change: Double { close - open }
    public var range: Double { high - low }
    public var sessionKind: SessionKind? { session.flatMap(SessionKind.init(rawValue:)) }
}

/// Reason why a full Level 2 order book is unavailable (`OrderBookSnapshot.note`).
public enum OrderBookLimitation: String, Sendable, Hashable, Codable, CaseIterable {
    case indexHasNoOrderBook
    case nyseTopOfBookOnly

    public var note: String {
        switch self {
        case .indexHasNoOrderBook:
            return "An index has no order book."
        case .nyseTopOfBookOnly:
            return "Top of book only."
        }
    }

    public init?(parsingNote rawNote: String?) {
        guard let lower = rawNote?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !lower.isEmpty else {
            return nil
        }
        if lower.contains("index") {
            self = .indexHasNoOrderBook
        } else if lower.contains("top of book") {
            self = .nyseTopOfBookOnly
        } else {
            return nil
        }
    }
}

/// Single price/size/venue rung in a Level 2 or top-of-book order book.
public struct DepthLevel: Sendable, Hashable, Codable {
    public let price: Double
    public let size: Int
    public let marketMaker: String

    public init(price: Double, size: Int, marketMaker: String) {
        self.price = price
        self.size = size
        self.marketMaker = marketMaker
    }
}

/// Bid/ask depth ladder with subscription status and honest limitation note.
public struct OrderBookSnapshot: Sendable, Hashable, Codable {
    public let symbol: String
    public let bids: [DepthLevel]
    public let asks: [DepthLevel]
    public let isFullDepthSubscribed: Bool
    public let limitation: OrderBookLimitation?
    public let note: String?

    public init(
        symbol: String,
        bids: [DepthLevel],
        asks: [DepthLevel],
        isFullDepthSubscribed: Bool,
        limitation: OrderBookLimitation? = nil,
        note: String? = nil
    ) {
        self.symbol = symbol
        self.bids = bids
        self.asks = asks
        self.isFullDepthSubscribed = isFullDepthSubscribed
        let resolvedLimitation = limitation ?? OrderBookLimitation(parsingNote: note)
        self.limitation = resolvedLimitation
        self.note = note ?? resolvedLimitation?.note
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            symbol: try container.decode(String.self, forKey: .symbol),
            bids: try container.decode([DepthLevel].self, forKey: .bids),
            asks: try container.decode([DepthLevel].self, forKey: .asks),
            isFullDepthSubscribed: try container.decode(Bool.self, forKey: .isFullDepthSubscribed),
            limitation: try container.decodeIfPresent(OrderBookLimitation.self, forKey: .limitation),
            note: try container.decodeIfPresent(String.self, forKey: .note)
        )
    }
}

/// Aggressor classification for a stock time-and-sales trade print.
public enum PrintSide: String, Sendable, Hashable, Codable, CaseIterable {
    case buy
    case sell
    case mid
    /// The print came before the first bid and ask of its moment: nobody can say on which side it was (`A115`).
    case unknown
}

/// Single stock trade print from `reqTickByTickData`.
public struct TradePrint: Sendable, Hashable, Codable {
    public let timestamp: Date
    public let price: Double
    public let size: Int
    public let venue: String
    public let side: PrintSide
    public let session: String?
    public let isPastLimit: Bool
    public let isUnreported: Bool
    /// The time of the print before this one, where those between the two never came: nobody read the stock then (`A116`).
    public var missingSince: Date?

    public init(
        timestamp: Date,
        price: Double,
        size: Int,
        venue: String,
        side: PrintSide = .mid,
        session: String? = nil,
        isPastLimit: Bool = false,
        isUnreported: Bool = false
    ) {
        self.timestamp = timestamp
        self.price = price
        self.size = size
        self.venue = venue
        self.side = side
        self.session = session
        self.isPastLimit = isPastLimit
        self.isUnreported = isUnreported
    }

    public var sessionKind: SessionKind? {
        session.flatMap(SessionKind.init(rawValue:))
    }
}

extension Quote {
    public func awaitingPrices(_ awaitsPrices: Bool) -> Quote {
        guard self.awaitsPrices != awaitsPrices else { return self }
        var copy = self
        copy.awaitsPrices = awaitsPrices
        return copy
    }

    /// The same prices, marked as standing still: nothing keeps them up to date.
    public var standing: Quote {
        guard !feedKind.isFrozen else { return self }
        return Quote(
            symbol: symbol, last: last, lastSize: lastSize, bid: bid, ask: ask, bidSize: bidSize, askSize: askSize, open: open, high: high,
            low: low, previousClose: previousClose, regularClose: regularClose, markPrice: markPrice, vwap: vwap, volume: volume,
            averageVolume: averageVolume, openInterest: openInterest, week52High: week52High, week52Low: week52Low,
            historicalVolatility: historicalVolatility, optionImpliedVolatility: optionImpliedVolatility, shortableShares: shortableShares,
            shortableLevel: shortableLevel, borrowFeeRate: borrowFeeRate, indicativeNAV: indicativeNAV, greeks: greeks, isHalted: isHalted,
            tickDirection: tickDirection, feedKind: feedKind.isDelayed ? .delayedFrozen : .frozen, lastTradeTimestamp: lastTradeTimestamp,
            optionVolumeToday: optionVolumeToday, optionVolumeAverage: optionVolumeAverage
        ).awaitingPrices(awaitsPrices).with(extras)
    }
}
