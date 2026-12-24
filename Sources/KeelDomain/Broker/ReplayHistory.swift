import Foundation

// What Day Replay shows of a past trade date, whatever broker it comes from (`PLAN.md` A17).

/// Event kind on the 24-hour Day Replay timeline bar.
public enum ReplayTimelineEventKind: String, Sendable, Hashable, Codable, CaseIterable {
    case fill
    case order
    case cancel
    case alert
    case connection
    case news
}

/// One mark on the 24-hour Day Replay timeline bar.
public struct ReplayTimelineEvent: Sendable, Hashable, Codable, Identifiable {
    /// Calendar days from today's trade date to the day the event happened on (`0`, or negative).
    public let dayOffset: Int
    public let minuteET: Int
    public let timestamp: Date
    public let kind: ReplayTimelineEventKind
    public let symbol: String?
    public let text: String
    public let referenceId: String
    /// The times without a connection that a mark of the connection stands for (`A102`).
    public var interruptions: [DateInterval] = []

    /// The full minute in which it stands.
    public var minuteStart: Date {
        Date(timeIntervalSince1970: (timestamp.timeIntervalSince1970 / 60).rounded(.down) * 60)
    }

    public init(
        dayOffset: Int,
        minuteET: Int,
        timestamp: Date,
        kind: ReplayTimelineEventKind,
        symbol: String?,
        text: String,
        referenceId: String
    ) {
        self.dayOffset = dayOffset
        self.minuteET = minuteET
        self.timestamp = timestamp
        self.kind = kind
        self.symbol = symbol
        self.text = text
        self.referenceId = referenceId
    }

    public var id: String { "\(kind.rawValue)-\(referenceId)-\(dayOffset)-\(minuteET)" }
}

/// The account at one replayed moment. The three amounts are not a number (shown as `—`) when the fills or the prices of that
/// day are not known: an unknown day never looks like a day without profit or loss.
public struct ReplayAccountPoint: Sendable, Hashable, Codable {
    public let dayOffset: Int
    public let minuteET: Int
    public let tradeDayOffset: Int
    public let timestamp: Date
    public let netLiquidation: Double
    public let dayPnL: Double
    public let realizedPnL: Double
    public let isTradingDay: Bool

    public init(
        dayOffset: Int,
        minuteET: Int,
        tradeDayOffset: Int,
        timestamp: Date,
        netLiquidation: Double,
        dayPnL: Double,
        realizedPnL: Double,
        isTradingDay: Bool
    ) {
        self.dayOffset = dayOffset
        self.minuteET = minuteET
        self.tradeDayOffset = tradeDayOffset
        self.timestamp = timestamp
        self.netLiquidation = netLiquidation
        self.dayPnL = dayPnL
        self.realizedPnL = realizedPnL
        self.isTradingDay = isTradingDay
    }

    public var isKnown: Bool { dayPnL.isFinite && netLiquidation.isFinite }
}
