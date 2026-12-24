import Foundation
import KeelDomain

/// A test market: the sample day, with one expiration that is listed in steps of a dollar, as IBKR lists the busy ones, and with a
/// contract held and another one ordered forty strikes and more from the price. The sample day itself keeps its short chains.
public struct LongExpiry: Sendable, Hashable {
    public let symbol: String
    public let expiryId: String
    public let strikes: ClosedRange<Int>
    /// Bought long ago, far above the price.
    public let heldStrike: Double
    /// A working order to sell, far below the price.
    public let orderedStrike: Double

    /// NVDA, 42 days ahead, 165 strikes. The expected move is about thirty strikes wide on each side.
    public static let nvidia = LongExpiry(symbol: "NVDA", expiryId: "20270115", strikes: 100...264, heldStrike: 230, orderedStrike: 141)

    /// The test market with this name, for the hidden hand (`docs/dev/hand/README.md`).
    public static func named(_ name: String?) -> LongExpiry? {
        name == "long-expiry" ? nvidia : nil
    }

    /// How many strikes on each side of the price come with figures, as IB Gateway is asked for them.
    private static let quotedStrikesEachSide = 15

    func contract(_ strike: Double, _ right: OptionRight) -> Contract? {
        try? CanonicalMarket.optionContract(underlying: symbol, expiry: expiryId, strike: strike, right: right)
    }

    var held: Contract? { contract(heldStrike, .call) }
    static let heldQuantity: Decimal = 3
    static let heldPrice = 1.85

    var order: Order? {
        guard let contract = contract(orderedStrike, .put) else { return nil }
        return try? Order(
            id: "long-put", orderId: 4_190, permId: 104_190, clientId: 0, accountId: CanonicalMarket.accountId, contract: contract,
            side: .buy, orderType: "LMT", totalQuantity: 2, limitPrice: 0.40, tif: .gtc, status: .submitted
        )
    }

    func isListed(_ underlying: String, _ expiry: String) -> Bool {
        underlying == symbol && expiry.hasPrefix(expiryId)
    }

    /// The expirations of the sample day, this one with all its strikes.
    func listing(_ expirations: [OptionExpirationSpec], of underlying: String) -> [OptionExpirationSpec] {
        guard underlying == symbol else { return expirations }
        return expirations.map { spec in
            guard spec.id == expiryId else { return spec }
            return OptionExpirationSpec(
                id: spec.id, tradeDate: spec.tradeDate, dte: spec.dte, kind: spec.kind, expectedMove: spec.expectedMove,
                expectedMovePercent: spec.expectedMovePercent, spansEarnings: spec.spansEarnings, strikes: strikes.map(Double.init),
                multiplier: spec.multiplier, tradingClass: spec.tradingClass, lastTradeMinuteET: spec.lastTradeMinuteET,
                lastTradeTimeLabel: spec.lastTradeTimeLabel, volatility: spec.volatility
            )
        }
    }

    /// The chain with a row for every strike. Only those around the price and those of `own` contracts have figures.
    func chain(from short: OptionChainSnapshot, own: Set<String>, quote: (Contract) -> Quote?) -> OptionChainSnapshot {
        let old = short.chain
        let all = strikes.map(Double.init)
        let center = all.indices.min { abs(all[$0] - old.spot) < abs(all[$1] - old.spot) } ?? 0
        let near = (center - Self.quotedStrikesEachSide)...(center + Self.quotedStrikesEachSide)
        func side(_ place: Int, _ right: OptionRight) -> OptionChainQuote {
            guard let contract = contract(all[place], right), near.contains(place) || own.contains(contract.id),
                  let quote = quote(contract) else { return OptionChainQuote(bid: nil, ask: nil) }
            return OptionChainQuote(
                bid: quote.bid, ask: quote.ask, last: quote.last, mark: quote.markPrice,
                impliedVolatility: quote.greeks?.impliedVolatility, delta: quote.greeks?.delta, gamma: quote.greeks?.gamma,
                theta: quote.greeks?.theta, vega: quote.greeks?.vega, openInterest: quote.openInterest, volume: quote.volume
            )
        }
        let rows = all.indices.map {
            OptionChainRow(strike: all[$0], call: side($0, .call), put: side($0, .put), spot: old.spot, expectedMove: old.expectedMove)
        }
        return OptionChainSnapshot(
            chain: OptionChain(
                symbol: old.symbol, expiryId: old.expiryId, expiryDate: old.expiryDate, expiryLabel: old.expiryLabel, dte: old.dte,
                spot: old.spot, impliedVolatility: old.impliedVolatility, ivRank: old.ivRank, expectedMove: old.expectedMove,
                strikeStep: 1, rows: rows
            ),
            historicalVolatility: short.historicalVolatility, feedKind: short.feedKind, asOfTimestamp: short.asOfTimestamp
        )
    }
}
