import Foundation

// How a price is written, the same everywhere: in a table, an order, a notice, a preview and at the axis of a chart.
// Money (a value, a profit, a commission) is not a price: it keeps its two decimals.
//
// The owner, 2026-12-24: "For amounts it is enough to show two decimals." This file is the one place that decides it. What is written
// is only shown: Keel calculates with what IBKR sent, and a field in which a price is typed writes it with `typedPrice`.

extension KeelFormat {
    /// The decimals of a price: two. A price below a dollar has up to four, as its steps are parts of a cent. An option is quoted in
    /// cents below a dollar too: it has two as in the option chain, and more only when the price has more (`0.45`, `0.455`).
    public static func priceDecimals(_ value: Double?, isOption: Bool = false) -> Int {
        // 0.99999 is written as a dollar.
        guard let value, value.isFinite, value != 0, abs(value) < 0.999_95 else { return 2 }
        return isOption ? fineDecimals(value) : 4
    }

    /// A price that somebody asks, bids, paid or that comes out of a division, as an average cost and a midpoint do: `184.36`, `0.4567`.
    public static func price(_ value: Double?, isOption: Bool = false) -> String {
        // What is left of a binary fraction is not a part of the price: 184.35499999999 is 184.355.
        let whole = value.map { abs($0) < 1e9 ? ($0 * 10_000).rounded() / 10_000 : $0 }
        return decimal(whole, decimals: priceDecimals(value, isOption: isOption))
    }

    /// How much a price moved, or how far it is from another one: with the decimals of the price itself.
    public static func priceChange(_ change: Double?, of price: Double?, isOption: Bool = false) -> String {
        signed(change, decimals: decimals(of: change, upTo: priceDecimals(price, isOption: isOption)))
    }

    /// A price of a chart, a book or a tape whose prices have `limit` decimals: a stock that is below a dollar today and was above it
    /// last month has both kinds on one scale.
    public static func price(_ value: Double?, upTo limit: Int) -> String {
        decimal(value, decimals: decimals(of: value, upTo: limit))
    }

    public static func decimals(of value: Double?, upTo limit: Int) -> Int {
        guard let value, abs(value) >= 0.999_95 else { return limit }
        return min(limit, 2)
    }

    /// A part of a price: how far a stop trails, the offset of a limit, a price step, the gap to another price. Small as a rule, so
    /// that only what has more than cents takes four decimals, and only beside a price below a dollar: `0.10`, `0.0050`. Without a
    /// price to compare with the distance itself has to be below a dollar.
    public static func priceDistance(_ value: Double?, near price: Double? = nil) -> String {
        guard let value, priceDecimals(price ?? value) == 4 else { return decimal(value) }
        return decimal(value, decimals: fineDecimals(value) == 2 ? 2 : 4)
    }

    /// A price in a field, without the commas of a printed one and with everything it has: what stands there is what is sent when
    /// nobody changes it.
    public static func typedPrice(_ value: Double, isOption: Bool = false) -> String {
        let fine = isOption ? fineDecimals(value) : fineDecimals(value) > 2 ? 4 : 2
        return decimal(value, decimals: max(priceDecimals(value, isOption: isOption), fine)).replacingOccurrences(of: ",", with: "")
    }

    /// A distance in a field, with everything it has: `0.10`, `0.0050`.
    public static func typedDistance(_ value: Double) -> String {
        decimal(value, decimals: fineDecimals(value) > 2 ? 4 : 2)
    }

    /// Two, three or four: what the price has. Four decimals are what counts, the rest of a binary fraction is none of the price.
    private static func fineDecimals(_ value: Double) -> Int {
        let parts = (abs(value) * 10_000).rounded()
        guard parts.isFinite else { return 2 }
        return parts.truncatingRemainder(dividingBy: 100) == 0 ? 2 : parts.truncatingRemainder(dividingBy: 10) == 0 ? 3 : 4
    }
}
