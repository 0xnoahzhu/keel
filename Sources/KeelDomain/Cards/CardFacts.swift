import Foundation

/// What a result card is about (`design/r13/cards/CASES.md`).
public enum CardSubject: Sendable, Hashable {
    /// A trade that closed something.
    case trade(RecordedTrade.ID)
    /// What is still held, by the identity of the position.
    case position(String)
    /// Every trade of a stock and of the options on it.
    case stock(String)
    case today
    case month
    case year(Int)
    case allTime
    case days(ClosedRange<TradeDate>)
}

/// Why something has no card.
public enum CardRefusal: Error, Sendable, Hashable, CaseIterable {
    /// It is not there, or not any more.
    case gone
    /// A purchase, or a short sale: it has no result yet.
    case opensOnly
    /// The premium went into the price of the shares: their sale has the result.
    case exercisedOrAssigned
    case noTrades
    /// The broker has not said the result of the day.
    case noDayResult
    /// The position has no price.
    case noPrice
}

/// One of the three fields of a card, without a word: what it is and its value.
public enum CardLine: Sendable, Hashable {
    // What was paid or received, for one share.
    case boughtAt(Decimal)
    case shortedAt(Decimal)
    case premiumReceived(Decimal)
    case averageCost(Decimal)
    // The other end.
    case soldAt(Decimal)
    case coveredAt(Decimal)
    case boughtBackAt(Decimal)
    /// An expired option. `nil`: worthless.
    case atExpiry(Decimal?)
    case lastPrice(Decimal)
    // The third one.
    case held(days: Int)
    case stillHeld(Decimal)
    case stillShort(Decimal)
    case commission(Decimal)
    case dilutedCost(Decimal)
    case expires(TradeDate)
    case changeToday(Decimal?)
    // Several trades.
    case trades(Int)
    case stocks(Int)
    case positions(Int)
    case over(days: Int)
    case bestTrade(symbol: String, percent: Decimal?)
    /// Nothing was sold with a gain.
    case noBestTrade(anythingClosed: Bool)
    case bestToday(symbol: String, percent: Decimal?)
    case noBestToday
}

/// The numbers and days of one card. Words, colors and sizes come later.
public struct CardFacts: Sendable, Hashable {
    public enum Title: Sendable, Hashable {
        case symbol(String)
        case today
        case month(TradeDate)
        case year(Int)
        case allTime
        case days
    }

    public enum Subtitle: Sendable, Hashable {
        case company(String)
        case option(strike: Decimal, expiry: TradeDate)
        case allTrades(String)
        case notSold(symbol: String, strike: Decimal?)
        case notBoughtBack(symbol: String, strike: Decimal?)
        case day(TradeDate)
        /// The percentage is IBKR's own rate of return.
        case accountReturn
        case yearOfMonth(Int)
        case soFar
        case span
    }

    /// The sign beside the symbol. A plain purchase and sale of shares needs none.
    public enum Tag: Sendable, Hashable, CaseIterable {
        case short, call, put, shortCall, shortPut
    }

    public enum AmountKind: Sendable, Hashable { case realized, realizedOfPeriod, unrealized, day }

    /// The words of a style would be wrong for these: the wind came from the front, the option ended, nothing was won or lost.
    public enum Mood: Sendable, Hashable, CaseIterable {
        case shortGain, shortLoss, expiredWorthless, premiumKept, flat
    }

    public enum Unit: Sendable, Hashable { case shares, contracts }

    /// What a style draws: the days between two prices, or a sum that grows trade by trade.
    public enum Path: Sendable, Hashable {
        case prices(from: Decimal, to: Decimal)
        /// Begins with zero.
        case results([Decimal])
    }

    public var title: Title
    public var subtitle: Subtitle
    public var tag: Tag?
    /// The figure sails the other way.
    public var isShort = false
    /// `nil`: there is none, and the amount is the large number. Never made up.
    public var percent: Decimal?
    public var amount: Decimal
    public var amountKind: AmountKind
    public var lines: [CardLine]
    /// What was sold or is held; `nil` for a card about several trades.
    public var quantity: Decimal?
    public var unit = Unit.shares
    /// Trade date the round or period began (`nil` when unknown). Keeps trade dates for candles and IBKR's rates.
    public var firstDay: TradeDate?
    /// Trade date the round or period ended. Keeps trade dates for candles and IBKR's rates.
    public var lastDay: TradeDate
    /// Written first day on the card (`A200`: calendar day for a weekend trade; `nil` when unknown).
    public var writtenFirstDay: TradeDate?
    /// Written last day on the card (`A200`: named day of now or of the closing trade).
    public var writtenLastDay: TradeDate
    public var mood: Mood?
    public var path: Path
    /// Changes with the market until it is saved.
    public var isLive = false

    /// Zero counts as no loss.
    public var isGain: Bool { (percent.flatMap { $0 == 0 ? nil : $0 } ?? amount) >= 0 }
    /// A result under half a cent has no sign.
    public static func isFlat(_ amount: Decimal) -> Bool { abs(amount) * 200 < 1 }
}
