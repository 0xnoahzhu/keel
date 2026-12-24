import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain

/// `A75`: What-If prices options anew (NUM-X1), and a sum says when a part of it is missing (NUM-X4).
struct StressAndSumsTests {
    private static let now = TradeDate(year: 2026, month: 12, day: 4).easternDate(minuteOfDay: 960)

    /// A row at the price Black-Scholes gives, `days` whole days before its expiry.
    private func put(strike: Double, days: Int, volatility: Double, quantity: Int, price: Double? = nil) throws -> PositionRow {
        let expiry = TradeDate(year: 2026, month: 12, day: 4).addingCalendarDays(days)
        let contract = try Contract.option(underlying: "SPY", expiry: expiry.yyyymmdd, strike: strike, right: .put)
        let model = BlackScholes.evaluate(
            spot: 680, strike: strike, timeToExpiryYears: OptionExpiryTime.yearsLeft(until: expiry, at: Self.now), volatility: volatility, right: .put
        )
        let greeks = OptionGreeks(
            impliedVolatility: price == nil ? volatility : nil, delta: model.delta, gamma: model.gamma, theta: model.theta, vega: model.vega,
            optionPrice: price ?? model.price, underlyingPrice: 680
        )
        let position = try Position(
            contract: contract, quantity: Decimal(quantity), averagePrice: 1, marketPrice: price ?? model.price, greeks: greeks
        )
        return try #require(PortfolioCalculator.positionRows(
            positions: [position], quotesBySymbol: ["SPY": Quote(symbol: "SPY", last: 680)], betasBySymbol: ["SPY": 1],
            referenceTradeDate: TradeDate(year: 2026, month: 12, day: 4), now: Self.now, usesStoredValuation: true
        ).first)
    }

    private func profit(_ row: PositionRow, _ move: Double) -> Double {
        WhatIfEngine.rawPositionShockPnL(for: row, movePercent: move, now: Self.now) ?? .nan
    }

    @Test("A put gains what it is worth at the moved price, and never more than the stock falls")
    func longPut() throws {
        // The figures of READ-1 were reckoned at 30 days exactly: Jan 3, 2027 is a Sunday, so the expiry of the Monday is close enough here.
        let row = try put(strike: 680, days: 31, volatility: 0.18, quantity: 1)
        let gain = profit(row, -20) / 100
        #expect(gain < 136 && abs(gain - 120.88) < 1.2)
        for move in stride(from: -20.0, through: 20, by: 1) {
            #expect(abs(profit(row, move)) <= 100 * 680 * abs(move) / 100 + 0.01)
        }
    }

    @Test("A short put loses all that the fall costs, not little more than half")
    func shortPut() throws {
        let row = try put(strike: 650, days: 10, volatility: 0.20, quantity: -1)
        #expect(abs(profit(row, -10) - -3_678) < 37)
    }

    @Test("A small move is the one of delta and gamma")
    func smallMoves() throws {
        let row = try put(strike: 680, days: 31, volatility: 0.18, quantity: 1)
        let greeks = try #require(row.greeks), delta = try #require(greeks.delta), gamma = try #require(greeks.gamma)
        for move in [-1.0, 1.0] {
            let step = 6.8 * move
            #expect(abs(profit(row, move) / 100 - (delta * step + gamma * step * step / 2)) < 0.03)
        }
        #expect(profit(row, 0) == 0)
    }

    @Test("Without a volatility from IBKR the one its price speaks of is taken")
    func solvedVolatility() throws {
        let known = try put(strike: 650, days: 10, volatility: 0.20, quantity: -1)
        let price = try #require(known.lastPrice)
        let solved = try put(strike: 650, days: 10, volatility: 0.20, quantity: -1, price: price)
        #expect(solved.greeks?.impliedVolatility == nil)
        #expect(abs(profit(known, -10) - profit(solved, -10)) < 5)
    }

    @Test("PRF-strategies-3: the scenario of a deep call moves as much as the prices do, whatever two prices one tick apart would solve",
          arguments: [620.0, 630])
    func deepCall(strike: Double) throws {
        let now = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 630)
        let contract = try Contract.option(underlying: "SPY", expiry: "20270115", strike: strike, right: .call)
        var after: [Double] = [], sums: [Double] = []
        for spot in [719.3, 719.5, 719.7] {
            for beyond in [-0.6, -0.1, 0, 0.2, 0.7, 1.4] {
                let price = spot - strike + beyond
                let greeks = OptionGreeks(impliedVolatility: 0.19, delta: 0.99, gamma: 0.001, theta: -0.05, vega: 0.02, optionPrice: price, underlyingPrice: spot)
                let position = try Position(contract: contract, quantity: 1, averagePrice: 5, marketPrice: price, greeks: greeks)
                let row = try #require(PortfolioCalculator.positionRows(
                    positions: [position], quotesBySymbol: ["SPY": Quote(symbol: "SPY", last: spot)], betasBySymbol: ["SPY": 1],
                    referenceTradeDate: TradeDate(year: 2026, month: 12, day: 22), now: now, usesStoredValuation: true
                ).first)
                let change = try #require(WhatIfEngine.rawPositionShockPnL(for: row, movePercent: -10, now: now)) / 100
                after.append(price + change)
                sums.append(change)
            }
        }
        let prices = 0.4 + 2.0  // how far the prices themselves lie apart
        let spread = try #require(after.max()) - (try #require(after.min()))
        #expect(spread <= prices + 0.3, "\(after)")
        #expect(try #require(sums.max()) - (try #require(sums.min())) < 0.3 * prices, "\(sums)")
    }

    @Test("The scenario of a call holds still on the way into the money too, whether or not its price has interest in it", arguments: [0, 0.04])
    func callOnItsWay(rate: Double) throws {
        let now = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 630)
        let expiry = TradeDate(year: 2027, month: 1, day: 15)
        for strike in stride(from: 560.0, through: 720, by: 10) {
            func model(_ spot: Double) -> Double {
                BlackScholes.evaluate(
                    spot: spot, strike: strike, timeToExpiryYears: OptionExpiryTime.yearsLeft(until: expiry, at: now), volatility: 0.19,
                    right: .call, riskFreeRate: rate
                ).price
            }
            let contract = try Contract.option(underlying: "SPY", expiry: "20270115", strike: strike, right: .call)
            var after: [Double] = []
            // The price of the stock and that of the option are never of the same instant.
            for (spot, beyond) in [(679.86, -0.12), (679.86, 0.12), (680, 0), (680.14, -0.12), (680.14, 0.12)] {
                let price = max(0.01, model(680) + beyond)
                let greeks = OptionGreeks(impliedVolatility: 0.19, delta: 0.8, gamma: 0.001, theta: -0.05, vega: 0.02, optionPrice: price, underlyingPrice: spot)
                let position = try Position(contract: contract, quantity: 1, averagePrice: 5, marketPrice: price, greeks: greeks)
                let row = try #require(PortfolioCalculator.positionRows(
                    positions: [position], quotesBySymbol: ["SPY": Quote(symbol: "SPY", last: spot)], betasBySymbol: ["SPY": 1],
                    referenceTradeDate: TradeDate(year: 2026, month: 12, day: 22), now: now, usesStoredValuation: true
                ).first)
                after.append(price + (try #require(WhatIfEngine.rawPositionShockPnL(for: row, movePercent: -10, now: now))) / 100)
            }
            #expect(try #require(after.max()) - (try #require(after.min())) < 1, "\(strike): \(after)")
            #expect(abs(after[2] - max(0.01, model(680)) - (model(612) - model(680))) < 0.25, "\(strike): \(after[2])")
        }
    }

    @Test("A sum counts the figures it lacks, and is unknown without any")
    func sums() throws {
        let stock = try Position(contract: .stock("NVDA"), quantity: 100, averagePrice: 180)
        let other = try Position(contract: .stock("TSLA"), quantity: 10, averagePrice: 340)
        func totals(_ quotes: [String: Quote]) -> PortfolioTotals {
            PortfolioCalculator.totals(for: PortfolioCalculator.positionRows(
                positions: [stock, other], quotesBySymbol: quotes, referenceTradeDate: SampleDay.tradeDate
            ))
        }
        let nothing = totals([:])
        #expect(!nothing.isKnown(.dayPnL) && nothing.missing[.dayPnL] == 2)
        let one = totals(["NVDA": Quote(symbol: "NVDA", last: 184, previousClose: 180)])
        #expect(one.isKnown(.dayPnL) && one.missing[.dayPnL] == 1 && one.dayPnL == 400)
        let all = totals(["NVDA": Quote(symbol: "NVDA", last: 184, previousClose: 180), "TSLA": Quote(symbol: "TSLA", last: 340, previousClose: 341)])
        #expect(all.missing[.dayPnL] == nil && all.missing[.marketValue] == nil)
        #expect(PortfolioCalculator.totals(for: []).isKnown(.dayPnL))
    }

    @Test("The look-ahead margin names a time only when IBKR gave one")
    func lookAheadTime() throws {
        func label(_ next: String?) throws -> String? {
            var tags = [("NetLiquidation", "100000"), ("BuyingPower", "400000"), ("LookAheadInitMarginReq", "1000")]
            if let next { tags.append(("LookAheadNextChange", next)) }
            let figures = try AccountProjection.normalizeIBAccountTags(
                accountId: "DU0000000", tags: tags.map { RawIBAccountTagValue(key: $0.0, value: $0.1, currency: "USD") }
            ).figures
            let view = AccountProjection.project(snapshot: figures)
            #expect(view.marginOutlook.lookAheadWhenLabel == (figures.lookAhead?.atLabel.map { "at \($0) ET" } ?? ""))
            return try #require(figures.lookAhead).atLabel
        }
        #expect(try label(nil) == nil)
        #expect(try label("0") == nil)
        #expect(try label("1760558400") == "4:00 PM")
    }

    @Test("Prices under a dollar keep their four places in the past too")
    func smallPrices() throws {
        let moment = SampleDay.tradeDate.easternDate(minuteOfDay: 600)
        let bar = Bar(timestamp: moment, open: 0.4512, high: 0.4567, low: 0.4501, close: 0.4567, volume: 1_000, interval: .minute1, session: "regular")
        #expect(BarStatistics.price(at: moment.addingTimeInterval(60), in: [bar]) == 0.4567)
    }
}

/// `A104`: What If starts from the price that is on the screen (REH-R5).
extension StressAndSumsTests {
    @Test("An option of weeks still costs something after five percent, whatever volatility IBKR gave", arguments: [0.05, 0.11, 0.30])
    func startsFromThePrice(given: Double) throws {
        let now = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 630)
        let contract = try Contract.option(underlying: "SPY", expiry: "20270115", strike: 620, right: .call)
        let price = 6.44, spot = 612.40
        let greeks = OptionGreeks(impliedVolatility: given, delta: 0.42, gamma: 0.02, theta: -0.2, vega: 0.6, optionPrice: price, underlyingPrice: spot)
        let position = try Position(contract: contract, quantity: 1, averagePrice: 5, marketPrice: price, greeks: greeks)
        let row = try #require(PortfolioCalculator.positionRows(
            positions: [position], quotesBySymbol: ["SPY": Quote(symbol: "SPY", last: spot)], betasBySymbol: ["SPY": 1],
            referenceTradeDate: TradeDate(year: 2026, month: 12, day: 22), now: now, usesStoredValuation: true
        ).first)
        func after(_ move: Double) throws -> Double { price + (try #require(WhatIfEngine.rawPositionShockPnL(for: row, movePercent: move, now: now))) / 100 }
        // The model's own price at the volatility that 6.44 stands for.
        let years = OptionExpiryTime.yearsLeft(until: TradeDate(year: 2027, month: 1, day: 15), at: now)
        let volatility = try #require(BlackScholes.impliedVolatility(targetPrice: price, spot: spot, strike: 620, timeToExpiryYears: years, right: .call))
        for move in [-5.0, -2, 3] {
            let own = BlackScholes.evaluate(spot: spot * (1 + move / 100), strike: 620, timeToExpiryYears: years, volatility: volatility, right: .call).price
            let worth = try after(move)
            #expect(abs(worth - own) < 0.01, "\(move) %: \(worth), the model \(own)")
        }
        let low = try after(-5)
        #expect(low > 0.20 && low < 1.5, "\(low)")
    }
}
