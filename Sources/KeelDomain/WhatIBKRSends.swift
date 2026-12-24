import Foundation

// What IBKR sends beside the prices of a listing (`A92`). Everything here is said only when IBKR has said it.

/// The exchanges at the best bid, at the best ask and of the last trade: ticks 32, 33 and 84 in full names.
public struct QuoteVenues: Sendable, Hashable, Codable {
    public let bid: [String]
    public let ask: [String]
    public let last: [String]

    public init(bid: [String] = [], ask: [String] = [], last: [String] = []) {
        self.bid = bid
        self.ask = ask
        self.last = last
    }

    public var isEmpty: Bool { bid.isEmpty && ask.isEmpty && last.isEmpty }
}

/// What the next auction would do if it were held now: ticks 34, 35, 36 and 61. A 0 is no figure: IBKR sends it all day long.
public struct AuctionFigures: Sendable, Hashable, Codable {
    public let matchedShares: Int?
    public let price: Double?
    public let imbalance: Int?
    public let regulatoryImbalance: Int?

    public init(matchedShares: Int? = nil, price: Double? = nil, imbalance: Int? = nil, regulatoryImbalance: Int? = nil) {
        self.matchedShares = matchedShares.flatMap { $0 > 0 ? $0 : nil }
        self.price = price.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.imbalance = imbalance.flatMap { $0 != 0 ? $0 : nil }
        self.regulatoryImbalance = regulatoryImbalance.flatMap { $0 != 0 ? $0 : nil }
    }

    /// An imbalance alone says nothing of an auction.
    public var hasFigure: Bool { matchedShares != nil || price != nil }
}

/// What IBKR said of the dividends of a listing (tick 59). `next` is missing when it said that none is expected; when it has said
/// nothing there is no report.
public struct DividendReport: Sendable, Hashable, Codable {
    public let trailingTwelveMonths: Double?
    public let nextTwelveMonths: Double?
    public let next: DividendInfo?

    public init(trailingTwelveMonths: Double? = nil, nextTwelveMonths: Double? = nil, next: DividendInfo? = nil) {
        self.trailingTwelveMonths = trailingTwelveMonths
        self.nextTwelveMonths = nextTwelveMonths
        self.next = next
    }

    /// The next date IBKR named is over, and it has not named another one: nobody knows the next dividend.
    public func isOver(on today: TradeDate) -> Bool { next?.nextExTradeDate.map { $0 < today } ?? false }
}

/// The search for the date of the next earnings of one stock, and what it found.
public struct EarningsSearch: Sendable, Hashable, Codable {
    public let searchedOn: TradeDate
    /// Missing when the scan did not name the stock.
    public let day: TradeDate?

    public init(searchedOn: TradeDate, day: TradeDate?) {
        self.searchedOn = searchedOn
        self.day = day
    }

    /// The estimate as of `today`. A day that is over is none.
    public func estimate(on today: TradeDate) -> EarningsEstimate? {
        guard let day, day >= today else { return nil }
        return EarningsEstimate(
            tradeDate: day, dateLabel: day.fullLabel, shortLabel: day.shortLabel, daysToEarnings: day.calendarDays(from: today), timing: nil
        )
    }
}

/// What a line says beside its prices.
public struct QuoteExtras: Sendable, Hashable, Codable {
    public var venues: QuoteVenues?
    public var auction: AuctionFigures?
    public var dividend: DividendReport?

    public init(venues: QuoteVenues? = nil, auction: AuctionFigures? = nil, dividend: DividendReport? = nil) {
        self.venues = venues
        self.auction = auction
        self.dividend = dividend
    }
}

extension EarningsEstimate {
    /// Whether an option that ends on `expiry` still sees the announcement. On the day itself only an announcement after the close is
    /// too late; one whose hour is not known may come before.
    public func fallsBefore(_ expiry: TradeDate) -> Bool {
        guard let tradeDate else { return false }
        return tradeDate < expiry || (tradeDate == expiry && timing != .afterClose)
    }
}

extension Quote {
    /// The same quote with what the line says beside its prices.
    public func with(_ extras: QuoteExtras) -> Quote {
        var copy = self
        copy.extras = extras
        return copy
    }
}

extension ContractMetadata {
    package func with(_ report: DividendReport) -> ContractMetadata {
        var copy = self
        copy.dividendReport = report
        copy.dividend = report.next
        copy.contract.dividend = report.next
        return copy
    }

    /// `today`: the day the estimate is counted from.
    package func with(_ search: EarningsSearch, on today: TradeDate) -> ContractMetadata {
        var copy = self
        copy.earningsSearch = search
        copy.earnings = search.estimate(on: today)
        copy.contract.earnings = copy.earnings
        return copy
    }
}
