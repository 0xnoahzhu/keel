import Foundation

// How a price is written, the same everywhere: in a table, an order, a notice, a preview and at the axis of a chart.
// Money (a value, a profit, a commission) is not a price: it keeps its two decimals.

extension KeelFormat {
    /// The decimals of a price: two, or four when it is below a dollar or has more than cents.
    public static func priceDecimals(_ value: Double?) -> Int {
        guard let value, value.isFinite, value != 0 else { return 2 }
        return abs(value) < 1 || hasMoreThanCents(value) ? 4 : 2
    }

    /// A price that somebody asks, bids, paid or typed: `184.35`, `184.3550`, `0.4567`.
    public static func price(_ value: Double?) -> String {
        decimal(value, decimals: priceDecimals(value))
    }

    /// A price that comes out of a division, as an average cost does. It nearly always has a remainder, which says nothing: from a
    /// dollar on it keeps two decimals.
    public static func averagePrice(_ value: Double?) -> String {
        decimal(value, decimals: averagePriceDecimals(value))
    }

    public static func averagePriceDecimals(_ value: Double?) -> Int {
        guard let value, value.isFinite, value != 0 else { return 2 }
        return abs(value) < 1 ? 4 : 2
    }

    /// A part of a price: how far a stop trails, the offset of a limit, a price step. Small as a rule, so that only what has more than
    /// cents takes four decimals: `0.10`, `0.0050`.
    public static func priceDistance(_ value: Double?) -> String {
        decimal(value, decimals: value.map(hasMoreThanCents) == true ? 4 : 2)
    }

    /// Four decimals are what counts: the rest of a binary fraction is none of the price.
    private static func hasMoreThanCents(_ value: Double) -> Bool {
        let parts = (abs(value) * 10_000).rounded()
        return parts.isFinite && parts.truncatingRemainder(dividingBy: 100) != 0
    }
}
