import Foundation

// What the options of an underlying are worth in volatility, and how a scenario changes it (`A93`).

extension MockGateway {
    /// IB has a new volatility for the options of `symbol`: tick 24 for the next 30 days, and for those of `expiry` the model.
    public func changeVolatility(of symbol: String, to value: Double, expiry: String? = nil) {
        guard let underlying = market.instrument(symbol) else { return }
        market.instruments[underlying.id]?.hasImpliedVolatility = true
        if let expiry, let place = market.chains.firstIndex(where: { $0.underlying == underlying.id }) {
            market.chains[place].volatility[expiry] = value
        } else {
            market.instruments[underlying.id]?.impliedVolatility = value
        }
        for id in sessions.keys.sorted() {
            for (reqId, line) in (sessions[id]?.quotes ?? [:]).sorted(by: { $0.key < $1.key }) {
                if line.conId == underlying.id { sendQuote(reqId, line, to: id, parts: [.extras]) }
                if market.instrument(line.conId)?.option?.underlying == underlying.id { sendQuote(reqId, line, to: id, parts: [.model]) }
            }
        }
        flush()
    }
}

extension WireScenario {
    /// Lists an option that a corporate action adjusted, beside the standard ones.
    public mutating func listAdjusted(
        _ id: Int, of symbol: String, tradingClass: String, expiry: String, strike: Double, isCall: Bool, multiplier: Double, price: Double
    ) {
        guard let underlying = instrument(symbol), let chain = chains.first(where: { $0.underlying == underlying.id }) else { return }
        var terms = WireInstrument.Option(underlying: underlying.id, expiry: expiry, strike: strike, isCall: isCall, volatility: 0.3)
        terms.multiplier = multiplier
        terms.volatility = WireOptionMath.volatility(
            price: price, spot: underlying.quote.last, strike: strike, isCall: isCall, years: years(until: expiry, from: moment)
        ) ?? 0.3
        var quote = underlying.quote
        quote.last = price
        quote.close = price
        instruments[id] = WireInstrument(
            id: id, symbol: symbol, kind: .option, name: underlying.name, listing: "", tradingClass: tradingClass, hours: chain.hours,
            access: underlying.access, option: terms, quote: quote
        )
    }
}
