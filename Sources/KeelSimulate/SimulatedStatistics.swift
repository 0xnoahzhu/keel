import Foundation
import KeelDomain

/// Invented figures of a line beside its prices (`A123`), for every column of the positions: the same symbol always gets the same ones.
enum SimulatedStatistics {
    static func statistics(
        of symbol: String, kind: AssetKind, last: Double, week52: (low: Double, high: Double)?,
        volume: Int, averageVolume: Int?, optionVolume: Int?, nav: Double?
    ) -> QuoteStatistics? {
        guard kind != .index else { return nil }
        let share = Double(symbol.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 997 }) / 997
        var figures = QuoteStatistics()
        if let week52 {
            // Half a year and a quarter lie inside the range of the year.
            func narrower(_ part: Double, _ end: Double) -> Double { KDMath.r2(end + (last - end) * part) }
            figures.week26High = narrower(0.15 + 0.2 * share, week52.high)
            figures.week26Low = narrower(0.35 + 0.2 * share, week52.low)
            figures.week13High = narrower(0.4 + 0.2 * share, week52.high)
            figures.week13Low = narrower(0.65 + 0.2 * share, week52.low)
        }
        if let optionVolume {
            let puts = Int(Double(optionVolume) * (0.3 + 0.25 * share))
            figures.putVolume = puts
            figures.callVolume = optionVolume - puts
            figures.putOpenInterest = Int(Double(optionVolume) * (2.1 + share))
            figures.callOpenInterest = Int(Double(optionVolume) * (3.2 + share))
        }
        figures.trades = volume / Int(70 + 60 * share)
        if let averageVolume {
            // A day has 390 minutes; the last ones are a little busier.
            let perMinute = (Double(averageVolume) / 390 * (0.8 + 0.5 * share)).rounded()
            figures.volumePerMinute = perMinute
            figures.tradesPerMinute = (perMinute / (70 + 60 * share)).rounded()
            figures.volume3Minutes = Int(perMinute * 3.1)
            figures.volume5Minutes = Int(perMinute * 5.3)
            figures.volume10Minutes = Int(perMinute * 10.8)
        }
        if let nav {
            figures.navHigh = KDMath.r2(nav * 1.004)
            figures.navLow = KDMath.r2(nav * 0.995)
        }
        return figures
    }

    static func particulars(of symbol: String, kind: AssetKind) -> ContractParticulars {
        switch kind {
        case .stock: ContractParticulars(localSymbol: symbol, tradingClass: "NMS", stockType: "COMMON")
        case .etf: ContractParticulars(localSymbol: symbol, tradingClass: symbol, stockType: "ETF")
        default: ContractParticulars(localSymbol: symbol)
        }
    }

    /// `AAPL  261218C00280000`, and trading until 4 PM of the last day.
    static func particulars(of option: OptionSpec, underlying: String) -> ContractParticulars {
        let root = underlying.padding(toLength: 6, withPad: " ", startingAt: 0)
        let strike = String(format: "%08d", Int((option.strike * 1000).rounded()))
        return ContractParticulars(
            localSymbol: "\(root)\(option.expiry.suffix(6))\(option.right == .call ? "C" : "P")\(strike)",
            tradingClass: underlying, lastTradeMinute: 16 * 60
        )
    }
}
