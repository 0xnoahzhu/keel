import Foundation

/// One segment of a trade date's coverage bar (`HOURS-SPEC.md` §2).
public struct CoverageSegment: Sendable, Hashable, Codable {
    public let kind: SessionKind
    public let label: String
    /// Normalized start fraction in `0.0...1.0` across the trade date (`8:00 PM` to `8:00 PM`; a weekend at its beginning or its end is as wide as seven hours).
    public let from: Double
    /// Normalized end fraction in `0.0...1.0` across the trade date.
    public let to: Double
    /// Start minute of the Eastern calendar day (`0..<1440`).
    public let startMinute: Int
    /// End minute of the Eastern calendar day (`0..<1440`).
    public let endMinute: Int
    /// Formatted 12-hour start label (e.g. `"8:00 PM"`, of a weekend `"Fri 8:00 PM"`).
    public let startLabel: String
    /// Formatted 12-hour end label (e.g. `"9:00 PM"` or `"4:00 PM"`).
    public let endLabel: String
    /// Exact UTC instant of the segment's start (nil only when constructed without calendar context).
    public let startInstant: Date?
    /// Exact UTC instant of the segment's end (nil only when constructed without calendar context).
    public let endInstant: Date?
    /// Length of this segment in hours (e.g. `1.0`, `7.0`, `5.5`, `6.5`, `4.0`; `49.0` for a weekend).
    public let hoursLong: Double
    /// Whether the inspected `TradingHoursChoice` is active during this segment (`false` for `.closed` segments).
    public let isCovered: Bool

    public init(
        kind: SessionKind,
        label: String,
        from: Double,
        to: Double,
        startMinute: Int,
        endMinute: Int,
        startLabel: String,
        endLabel: String,
        startInstant: Date? = nil,
        endInstant: Date? = nil,
        hoursLong: Double,
        isCovered: Bool
    ) {
        self.kind = kind
        self.label = label
        self.from = from
        self.to = to
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.startLabel = startLabel
        self.endLabel = endLabel
        self.startInstant = startInstant
        self.endInstant = endInstant
        self.hoursLong = hoursLong
        self.isCovered = isCovered
    }

    /// Fractional width (`to - from`) of this segment on `[0, 1]`.
    public var widthFraction: Double {
        to - from
    }

    /// Accessible tooltip sentence matching `mockup-src/app/parts/hours.js`.
    public var tooltip: String {
        let base = "\(label), \(startLabel) to \(endLabel) ET"
        if kind == .closed || isCovered {
            return base
        }
        return "\(base) (not in this choice)"
    }
}

/// Labeled tick mark positioned underneath a `CoverageBar` (`"8 PM"`, `"9 PM"`, `"4 AM"`, `"9:30"`, `"4 PM"`, `"8 PM"`).
public struct CoverageTick: Sendable, Hashable, Codable {
    /// Normalized horizontal position in `0.0...1.0`.
    public private(set) var position: Double
    /// Eastern minute of the day this tick stands at (`570` = `9:30 AM`).
    public let minuteOfDay: Int
    /// The day that the tick names: the Friday at which a weekend begins, the Sunday at which it ends.
    public let weekday: TradeDate.Weekday?
    /// Exact UTC instant of this tick (nil only when constructed without calendar context).
    public let instant: Date?
    /// Compact tick text (`"8 PM"` for whole hours, `"9:30"` without meridiem for fractional hours, `"Fri 8 PM"`, per `HOURS-SPEC.md` §2).
    public private(set) var label: String

    public init(position: Double, minuteOfDay: Int, weekday: TradeDate.Weekday? = nil, instant: Date? = nil) {
        self.position = position
        self.minuteOfDay = minuteOfDay
        self.weekday = weekday
        self.instant = instant
        let time = Self.formatTickLabel(minuteOfDay: minuteOfDay)
        self.label = weekday.map { "\($0.shortName) \(time)" } ?? time
    }

    /// Returns a copy with `label` replaced (used when formatting ticks in a `ShownClock`).
    public func withLabel(_ newLabel: String) -> CoverageTick {
        var tick = self
        tick.label = newLabel
        return tick
    }

    /// The same tick at another place of the bar.
    public func standing(at position: Double) -> CoverageTick {
        var tick = self
        tick.position = position
        return tick
    }

    /// The same tick with its day in the user's words. A tick without a day stays as it is.
    public func naming(_ day: (TradeDate.Weekday) -> String) -> CoverageTick {
        guard let weekday else { return self }
        var tick = self
        tick.label = "\(day(weekday)) \(Self.formatTickLabel(minuteOfDay: minuteOfDay))"
        return tick
    }

    /// Formats an Eastern minute-of-day as a coverage-bar tick (`1200` -> `"8 PM"`, `570` -> `"9:30"`).
    public static func formatTickLabel(minuteOfDay: Int) -> String {
        let full = KeelFormat.timeOfDay(minute: minuteOfDay)
        let wrapped = ((minuteOfDay % 1_440) + 1_440) % 1_440
        if wrapped % 60 != 0 {
            if full.hasSuffix(" AM") || full.hasSuffix(" PM") {
                return String(full.dropLast(3))
            }
            return full
        }
        return full.replacingOccurrences(of: ":00", with: "")
    }
}

/// Proportional visual model of one trade date's sessions (`8:00 PM` to `8:00 PM` ET, of a Monday from Friday `8:00 PM` ET on) for a `TradingHoursChoice`.
public struct CoverageBar: Sendable, Hashable, Codable {
    /// A weekend of 48 to 50 hours is drawn as wide as seven (`HOURS-SPEC.md` §2).
    public static let weekendWidthMinutes = 420.0

    public let choice: TradingHoursChoice
    public let tradeDate: TradeDate
    /// Weekday and short date label for `tradeDate` (e.g. `"Fri, Dec 4"`).
    public let label: String
    /// Ordered proportional segments tiling `0.0...1.0` (empty when `tradeDate` is not a trading day).
    public let segments: [CoverageSegment]
    /// Boundary tick labels under the bar (`8 PM`, `9 PM`, `4 AM`, `9:30`, `4 PM`, `8 PM`).
    public let ticks: [CoverageTick]
    /// Total duration of the bar in hours (`24.0` on Tue–Fri including half-days, `72.0` on a Monday after a weekend, `0.0` on a closed day), without the weekend that follows a Friday.
    public let totalHours: Double
    /// Normalized `[0.0, 1.0)` position of `now` when `now` falls inside this trade date's bar span, or `nil` for past/future trade dates.
    public let nowPosition: Double?

    public init(
        choice: TradingHoursChoice,
        tradeDate: TradeDate,
        label: String,
        segments: [CoverageSegment],
        ticks: [CoverageTick],
        totalHours: Double,
        nowPosition: Double?
    ) {
        self.choice = choice
        self.tradeDate = tradeDate
        self.label = label
        self.segments = segments
        self.ticks = ticks
        self.totalHours = totalHours
        self.nowPosition = nowPosition
    }

    public var isEmpty: Bool {
        segments.isEmpty
    }
}
