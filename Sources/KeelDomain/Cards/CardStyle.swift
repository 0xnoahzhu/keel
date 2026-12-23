import Foundation

/// One of the 30 looks of a result card, by its number in the design. Its name and its drawing come from the app.
public struct CardStyle: Sendable, Hashable, Codable, Identifiable {
    public let number: Int

    public var id: Int { number }
    /// Without Wick, the blue candle in a boat.
    public var isQuiet: Bool { Self.quiet.contains(number) }
    private static let quiet = Array(15...24) + [29, 30]
    /// Draws the days of a trade, so it needs their candles. A card about several trades draws the sum of their results instead.
    /// Horizon is not among them: the approved drawing takes nothing from the prices but how high the sun stands.
    public var drawsCandles: Bool { [15, 17, 18, 19].contains(number) }
    /// Follows the candles where they are there. Without them its path goes straight from the first price to the last, so it is never dimmed.
    public var followsCandles: Bool { number == 29 || number == 30 }

    /// In the order of the window: the quiet ones first.
    public static let all = (quiet + Array(1...14) + Array(25...28)).map { CardStyle(number: $0) }
    public static let chart = CardStyle(number: 15)

    private init(number: Int) { self.number = number }

    public init?(_ number: Int) {
        guard let style = Self.all.first(where: { $0.number == number }) else { return nil }
        self = style
    }

    public init(from decoder: any Decoder) throws {
        self = Self(try decoder.singleValueContainer().decode(Int.self)) ?? .chart
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(number)
    }
}

/// What the person chose last: it is there again when the next card is made.
public struct CardChoices: Sendable, Hashable, Codable {
    public var style: CardStyle
    public var showsAmount: Bool
    public var showsQuantity: Bool

    public init(style: CardStyle = .chart, showsAmount: Bool = true, showsQuantity: Bool = true) {
        self.style = style
        self.showsAmount = showsAmount
        self.showsQuantity = showsQuantity
    }
}

/// Finished daily candles for the drawing of a card, between the days of a trade.
public enum CardCandles {
    /// What fits side by side on a card.
    public static let most = 46

    /// The candles of these days, several days in one when there are too many. `nil` when there are none, or when they are at
    /// other prices than the trade: after a split IBKR gives the old days at new prices.
    public static func candles(
        from first: TradeDate, through last: TradeDate, endingAt price: Decimal, in bars: [Bar], schedule: SessionSchedule = .usEquities
    ) -> [Bar]? {
        let whole = bars.filter { bar in
            let day = schedule.tradeDate(at: bar.timestamp)
            return day >= first && day <= last && [bar.open, bar.high, bar.low, bar.close].allSatisfy { $0.isFinite && $0 >= 0 } && bar.high > 0
        }.sorted { $0.timestamp < $1.timestamp }
        // IBKR has no daily candles of options: the hours of a day make one.
        var days: [Bar] = [], hours: [Bar] = []
        for bar in whole {
            if let before = hours.last, schedule.tradeDate(at: before.timestamp) != schedule.tradeDate(at: bar.timestamp) {
                days.append(joined(hours[...]))
                hours = []
            }
            hours.append(bar)
        }
        if !hours.isEmpty { days.append(joined(hours[...])) }
        guard let end = days.last else { return nil }
        let price = NSDecimalNumber(decimal: price).doubleValue
        guard price >= end.low * 0.7, price <= end.high * 1.4 else { return nil }
        guard days.count > most else { return days }
        return (0..<most).map { place in
            joined(days[(place * days.count / most)..<((place + 1) * days.count / most)])
        }
    }

    /// - Parameter part: never empty.
    private static func joined(_ part: ArraySlice<Bar>) -> Bar {
        let start = part[part.startIndex]
        return Bar(
            timestamp: start.timestamp, open: start.open, high: part.map(\.high).max() ?? start.high, low: part.map(\.low).min() ?? start.low,
            close: part[part.endIndex - 1].close, volume: 0, interval: .day1
        )
    }
}
