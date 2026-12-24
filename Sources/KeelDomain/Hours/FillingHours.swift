import Foundation

// The hours in which an order can fill, beside those that were chosen for it (`PLAN.md` A114, point 2). IBKR ignores the wish for extended
// hours on a market order (its notice 2109) and works it in regular hours only. A stop or a trailing stop becomes a market order when it is
// triggered: the same holds for it. What IBKR does with a stop outside regular hours is not measured (`docs/dev/HOOKUP.md`).

extension TradingHoursChoice {
    /// The order types that are a market order when they fill.
    private static let marketTypes: Set<String> = ["MKT", "STP", "TRAIL", "MIT", "TRAIL MIT"]

    /// The hours of an order of `type` for which these were chosen. 24/7 takes no such order at all: that is a problem of the ticket.
    public func filling(_ type: String) -> TradingHoursChoice {
        self == .extended && Self.marketTypes.contains(type.trimmingCharacters(in: .whitespaces).uppercased()) ? .regular : self
    }
}

extension Order {
    /// The hours in which it can fill.
    public var fillingHours: TradingHoursChoice { effectiveTradingHoursChoice.filling(orderType) }
}

extension OrderDraft {
    /// The hours in which it can fill.
    public var fillingHours: TradingHoursChoice { tradingHours.filling(orderType) }

    /// Extended hours were chosen for an order that fills in regular hours only: what the order window and the review say about it.
    public var ignoredHoursText: String? { HoursSentences.ignoredExtendedHours(of: orderType, chosen: tradingHours) }
}

extension HoursSentences {
    public static let stopInExtendedWarning =
        "A stop order becomes a market order when it is triggered, and that fills in regular hours only. Use a stop limit to trade outside them."
    public static let trailInExtendedWarning =
        "A trailing stop becomes a market order when it is triggered, and that fills in regular hours only. Use a trailing stop limit to trade outside them."

    static func ignoredExtendedHours(of type: String, chosen: TradingHoursChoice) -> String? {
        guard chosen.filling(type) != chosen else { return nil }
        return switch type.trimmingCharacters(in: .whitespaces).uppercased() {
        case "STP": stopInExtendedWarning
        case "TRAIL": trailInExtendedWarning
        default: marketInExtendedWarning
        }
    }
}
