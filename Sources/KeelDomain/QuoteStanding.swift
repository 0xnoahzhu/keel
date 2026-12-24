import Foundation

/// A price that no longer moves: since when, and why. A quote without it is live. `MarketHub` alone decides it, and every place that
/// shows a price reads it from the quote (`Quote.standstill`, `OptionChainQuote.standstill`).
public struct QuoteStanding: Sendable, Hashable, Codable {
    public enum Reason: String, Sendable, Hashable, Codable, CaseIterable {
        /// IBKR allows no more lines: this one went to another price.
        case noLine
        /// IBKR says that the farm which sends these prices is broken (`2103`).
        case farm
        /// Keel is not connected.
        case connection
        /// IB Gateway is there and has no connection to IBKR (A117).
        case servers
        /// Another session on the same login takes the data (`10197`).
        case otherSession
        /// Nothing has come since Keel asks for it again.
        case notYet
    }

    /// The time of the last price; `nil` when it is not known.
    public let since: Date?
    public let reason: Reason

    public init(since: Date?, reason: Reason) {
        self.since = since
        self.reason = reason
    }
}

extension Quote {
    /// The same prices, marked as standing still, with the time and the reason.
    public func standing(_ standstill: QuoteStanding) -> Quote {
        var copy = standing
        copy.standstill = standstill
        return copy
    }

    /// Whether the quote names a price at all.
    public var hasPrice: Bool { last != nil || bid != nil || ask != nil }

    /// The close of the last trading day where nothing has traded since: it stands in the place of the last price, with its name (`A116`).
    public var closeWithoutTrade: Double? { last == nil ? previousClose : nil }

    /// The price a person reads for this quote: that of the last trade, or the close as long as there is none.
    public var shownPrice: Double? { last ?? previousClose }

    /// Whether the value of an index is still a fresh one. Outside regular hours that tells VIX, which is calculated from 3:15 AM to 4:15 PM ET,
    /// from an index that stands still.
    public func isFreshValue(at now: Date) -> Bool {
        guard hasPrice, let time = lastTradeTimestamp else { return false }
        let age = now.timeIntervalSince(time)
        // A delayed value is about fifteen minutes old when it comes.
        return age > -60 && age < (feedKind.isDelayed ? 25 : 10) * 60
    }

    /// A line that has just been opened says its figures one by one. Until it names a price, the price of before stays on the screen.
    public func leavesPrice(of before: Quote?) -> Bool {
        awaitsPrices && !hasPrice && before?.hasPrice == true
    }
}

extension BrokerDataFarmStatus {
    /// A farm of live prices, and none of candles (`ushmds`) or of the descriptions of contracts (`secdefil`).
    public var sendsPrices: Bool {
        let name = name.lowercased()
        return !name.contains("hmds") && !name.contains("secdef")
    }

    /// The prices of options have a farm of their own (`usopt`).
    public func sendsPrices(of kind: AssetKind) -> Bool {
        sendsPrices && name.lowercased().contains("opt") == (kind == .option)
    }
}

extension [BrokerDataFarmStatus] {
    /// The farm that American candles come from. Of several the American one counts, and when one of those is broken, its candles are
    /// missing.
    public var historyFarm: BrokerDataFarmStatus? {
        let all = filter { $0.name.lowercased().hasSuffix("hmds") }
        let american = all.filter { $0.name.lowercased().hasPrefix("us") }
        let ours = american.isEmpty ? all : american
        return ours.first { $0.connectivity == .broken } ?? ours.first
    }
}
