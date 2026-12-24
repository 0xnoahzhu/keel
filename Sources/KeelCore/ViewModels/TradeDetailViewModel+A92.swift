import Foundation
import KeelDomain

// What IBKR sends beside the prices, in words (`PLAN.md` `A92`).

extension KeelStore {
    /// "At bid: NASDAQ, ARCA · At ask: NYSE · Last: IEX", as far as IBKR has named them, and nothing when it has not.
    public func venuesLine(of contract: Contract) -> String? {
        guard !replayEngine.isReplaying, let venues = quote(for: contract)?.extras.venues, !venues.isEmpty else { return nil }
        func names(_ venues: [String]) -> String {
            venues.isEmpty ? localizer.string("tradeDetail.venueNone")
                : localizer.list(venues.map(TradeDetailViewModel.venueDisplayName))
        }
        let last = venues.last.isEmpty ? "" : localizer.format("tradeDetail.venuesLastSuffix", names(venues.last))
        return localizer.format("tradeDetail.venuesAtBidAsk", names(venues.bid), names(venues.ask)) + last
    }

    /// "2.1M at 243.05 · imbalance 310K": the parts that have come.
    func auctionWords(_ auction: AuctionFigures, decimals: Int) -> String {
        let price = auction.price.map { KeelFormat.decimal($0, decimals: decimals) }
        var parts: [String] = switch (auction.matchedShares.map { KeelFormat.volume($0) }, price) {
        case (let shares?, let price?): [localizer.format("tradeDetail.auction.sharesAt", shares, price)]
        case (let shares?, nil): [localizer.format("tradeDetail.auction.shares", shares)]
        case (nil, let price?): [price]
        case (nil, nil): []
        }
        if let imbalance = auction.imbalance { parts.append(localizer.format("tradeDetail.auction.imbalance", KeelFormat.volume(imbalance))) }
        if let regulatory = auction.regulatoryImbalance {
            parts.append(localizer.format("tradeDetail.auction.regulatory", KeelFormat.volume(regulatory)))
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}
