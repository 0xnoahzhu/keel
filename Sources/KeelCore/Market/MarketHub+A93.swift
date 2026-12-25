import Foundation
import KeelDomain

// A93: which volatility a stock and an expiry go by.

extension MarketHub {
    /// The volatility of a stock or an ETF for 30 days: what its line says now, else the newest daily value of IB's history, else
    /// the figure in the contract's facts. The facts, the option chain and the previews all take it from here.
    func newestVolatility(of contract: Contract, kind: MarketVolatilityKind) -> Double? {
        let line = quote(contract).value
        let facts = facts(contract).value
        let history = volatility(contract, kind: kind).value?.last?.value
        let candidates = switch kind {
        case .implied: [line?.optionImpliedVolatility, history, facts?.optionImpliedVolatility]
        case .realized: [line?.historicalVolatility, history, facts?.historicalVolatility]
        }
        return candidates.lazy.compactMap { $0 }.first { $0.isFinite && $0 > 0 }
    }
}

extension OptionChainSnapshot {
    /// The volatility of this expiry's own options: at the money at `spot`, else as the broker gave it. `nil` while there is none.
    func ownVolatility(spot: Double?) -> Double? {
        let price = spot.flatMap { $0 > 0 ? $0 : nil } ?? chain.spot
        return chain.volatilityAtTheMoney(price: price) ?? (chain.impliedVolatility > 0 ? chain.impliedVolatility : nil)
    }
}

extension KeelStore {
    /// The option whose volatility stands for `expiry`. Its line stays open as long as the chain is on screen.
    func optionAtTheMoney(of underlying: Contract, expiry: String) -> Contract? {
        guard let chain = market.chain(underlying.symbol, expiry: expiry).value?.chain,
              let row = chain.rowAtTheMoney(price: liveQuote(for: underlying)?.last ?? chain.spot) else { return nil }
        let callContract = row.contract(.call)
            ?? (try? Contract.option(underlying: underlying.symbol, expiry: expiry, strike: row.strike, right: .call))
        let callIsAbsent = row.contract(.call) == nil && row.contract(.put) != nil
        let callIsRefused = callContract.map { market.quoteRefusal(contractId: $0.id) != nil } ?? false
        let callHasStandingWithoutIV = row.call.hasFigures && row.call.standingSince != nil
        let usePut = callIsAbsent
            || (row.call.impliedVolatility == nil && row.put.impliedVolatility != nil && (callIsRefused || callHasStandingWithoutIV))
        let right: OptionRight = usePut ? .put : .call
        if let named = row.contract(right) { return named }
        return try? Contract.option(underlying: underlying.symbol, expiry: expiry, strike: row.strike, right: right)
    }
}
