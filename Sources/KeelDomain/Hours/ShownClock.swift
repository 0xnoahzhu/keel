import Foundation
import Synchronization

/// User-selected display time zone (`TIME.md` §1, step A161).
///
/// Only what a person sees, hears or types is converted; market rules, trade dates, candles, alerts,
/// storage, logs, exports, and IB wire bytes remain in New York time.
public enum TimeZoneChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case newYork = "America/New_York"
    case system = "system"
    case chicago = "America/Chicago"
    case losAngeles = "America/Los_Angeles"
    case london = "Europe/London"
    case frankfurt = "Europe/Berlin"
    case hongKong = "Asia/Hong_Kong"
    case shanghai = "Asia/Shanghai"
    case tokyo = "Asia/Tokyo"
    case singapore = "Asia/Singapore"
    case sydney = "Australia/Sydney"
    case utc = "UTC"

    /// IANA time zone identifier for fixed choices, or `nil` for `.system`.
    public var ianaIdentifier: String? {
        self == .system ? nil : rawValue
    }

    /// Resolves this choice into a concrete `TimeZone`, consulting `system` when `.system` is selected.
    public func resolvedTimeZone(system: TimeZone = .current) -> TimeZone {
        switch self {
        case .system:
            return system
        case .utc:
            return TimeZone(secondsFromGMT: 0) ?? .gmt
        default:
            return TimeZone(identifier: rawValue) ?? TradeDate.easternTimeZone
        }
    }

    /// Canonical English label used in settings undo notes and English fallback paths.
    public var englishLabel: String {
        switch self {
        case .newYork: return "New York \u{00B7} market time"
        case .system: return "System"
        case .chicago: return "Chicago"
        case .losAngeles: return "Los Angeles"
        case .london: return "London"
        case .frankfurt: return "Frankfurt"
        case .hongKong: return "Hong Kong"
        case .shanghai: return "Shanghai"
        case .tokyo: return "Tokyo"
        case .singapore: return "Singapore"
        case .sydney: return "Sydney"
        case .utc: return "UTC"
        }
    }
}

/// User-selected clock hour format (`TIME.md` §1, step A161).
public enum TimeFormatChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case hour12 = "12h"
    case hour24 = "24h"

    public var label: String {
        switch self {
        case .hour12: return "12-hour"
        case .hour24: return "24-hour"
        }
    }
}

/// Decomposed wall-clock instant in a `ShownClock`'s chosen time zone.
public struct LocalWallTime: Sendable, Hashable, Comparable {
    public let date: TradeDate
    /// Minute since local midnight (`0..<1440`).
    public let minuteOfDay: Int
    /// Second within the minute (`0..<60`).
    public let second: Int

    public init(date: TradeDate, minuteOfDay: Int, second: Int = 0) {
        let totalSeconds = minuteOfDay * 60 + second
        let secondsPerDay = 86_400
        var dayDelta = totalSeconds / secondsPerDay
        var remainder = totalSeconds % secondsPerDay
        if remainder < 0 {
            remainder += secondsPerDay
            dayDelta -= 1
        }
        self.date = date.addingCalendarDays(dayDelta)
        self.minuteOfDay = remainder / 60
        self.second = remainder % 60
    }

    public var hour: Int { minuteOfDay / 60 }
    public var minute: Int { minuteOfDay % 60 }

    /// Continuous minute index relative to `1970-01-01 00:00` in this zone.
    public var linearMinute: Int { date.epochDay * 1_440 + minuteOfDay }

    /// Continuous second index relative to `1970-01-01 00:00:00` in this zone.
    public var linearSecond: Int { linearMinute * 60 + second }

    public static func < (lhs: LocalWallTime, rhs: LocalWallTime) -> Bool {
        lhs.linearSecond < rhs.linearSecond
    }
}

/// Classification of a repeating daily session span after converting both endpoints into `ShownClock` (`TIME.md` §4).
public struct RepeatingDailySpan: Sendable, Hashable {
    public enum Relation: Sendable, Hashable {
        /// Both endpoints fall on the same local calendar day (e.g. `9:30 AM to 4:00 PM ET`, `2:30 PM to 9:00 PM London`).
        case sameDay
        /// Start is the evening before the trade date and end is on the trade date (e.g. `9:00 PM the evening before to 8:00 PM ET`).
        case eveningBefore
        /// End falls on the local calendar day after start (e.g. `10:30 PM to 5:00 AM the next day HKT`).
        case nextDay
    }

    public let start: LocalWallTime
    public let end: LocalWallTime
    public let startText: String
    public let endText: String
    public let relation: Relation
}

/// The single display clock value type handed through `Localizer` (`TIME.md`, step A161).
///
/// Immutable, `Sendable`, and `Hashable`. Uses a precomputed per-zone DST transition table so converting
/// thousands of print timestamps or table cells per second does pure integer arithmetic with no `Calendar`
/// or `DateFormatter` calls and no locks on the hot path.
public struct ShownClock: Sendable, Hashable, Codable {
    private enum CodingKeys: String, CodingKey {
        case choice, format, zoneIdentifier, fixedOffsetSeconds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let choice = try container.decodeIfPresent(TimeZoneChoice.self, forKey: .choice) ?? .newYork
        let format = try container.decodeIfPresent(TimeFormatChoice.self, forKey: .format) ?? .hour12
        let zoneId = try container.decodeIfPresent(String.self, forKey: .zoneIdentifier)
        let fixed = try container.decodeIfPresent(Int.self, forKey: .fixedOffsetSeconds)
        let sys: TimeZone
        if let fixed {
            sys = TimeZone(secondsFromGMT: fixed) ?? .current
        } else if let zoneId, let tz = TimeZone(identifier: zoneId) {
            sys = tz
        } else {
            sys = .current
        }
        self.init(zone: choice, format: format, systemTimeZone: sys)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(choice, forKey: .choice)
        try container.encode(format, forKey: .format)
        try container.encode(zoneIdentifier, forKey: .zoneIdentifier)
        try container.encodeIfPresent(fixedOffsetSeconds, forKey: .fixedOffsetSeconds)
    }
    /// Column width tier matching `TEXT-SIZES.md` §5 (`docs/TIME.md` §6).
    public enum WidthTier: Sendable, Hashable {
        /// New York time: keeps original column widths to the exact point.
        case newYork
        /// Non-NY zone with a short zone name (<= 4 characters, e.g. `HKT`, `JST`, `CT`, `PT`, `UTC`).
        case wide
        /// Non-NY zone whose city name exceeds 4 characters (e.g. `London`, `Frankfurt`, `Shanghai`, `Singapore`, `Sydney`).
        case long
    }

    public static let newYork12Hour = ShownClock(zone: .newYork, format: .hour12)
    public static let newYork24Hour = ShownClock(zone: .newYork, format: .hour24)
    public static let `default` = newYork12Hour

    public let choice: TimeZoneChoice
    public let format: TimeFormatChoice
    public let zoneIdentifier: String
    public let shortNameEN: String
    public let shortNameZH: String
    public let cityEN: String
    public let cityZH: String
    public let isNewYork: Bool
    /// Interned integer identity for single-instruction equality, hashing, and zero-allocation cache keys (`A162`).
    public let identity: UInt64
    private let fixedOffsetSeconds: Int?
    private let table: ZoneOffsets

    private struct IdentityKey: Hashable, Sendable {
        let choice: TimeZoneChoice
        let format: TimeFormatChoice
        let zoneIdentifier: String
        let fixedOffsetSeconds: Int?
        let shortNameEN: String
        let shortNameZH: String
        let cityEN: String
        let cityZH: String
        let isNewYork: Bool
    }

    private struct IdentityRegistry: Sendable {
        var idsByKey: [IdentityKey: UInt64] = [:]
        var nextId: UInt64 = 1
    }

    private static let identityRegistry = Mutex<IdentityRegistry>(IdentityRegistry())

    private static func internIdentity(_ key: IdentityKey) -> UInt64 {
        identityRegistry.withLock { registry in
            if let existing = registry.idsByKey[key] {
                return existing
            }
            let assigned = registry.nextId
            registry.nextId &+= 1
            registry.idsByKey[key] = assigned
            return assigned
        }
    }

    public init(
        zone: TimeZoneChoice = .newYork,
        format: TimeFormatChoice = .hour12,
        systemTimeZone: TimeZone = .current
    ) {
        self.choice = zone
        self.format = format
        let resolved = zone.resolvedTimeZone(system: systemTimeZone)
        let id = resolved.identifier
        self.zoneIdentifier = id
        let names = Self.resolveNames(choice: zone, timeZone: resolved)
        self.shortNameEN = names.shortEN
        self.shortNameZH = names.shortZH
        self.cityEN = names.cityEN
        self.cityZH = names.cityZH
        let isNY = (zone == .newYork) || Self.isNewYorkIdentifier(id)
        self.isNewYork = isNY
        let isFixedCustom = zone == .system && TimeZone(identifier: id) == nil
        let fixed = isFixedCustom ? resolved.secondsFromGMT() : nil
        self.fixedOffsetSeconds = fixed
        self.table = ZoneOffsets.shared(for: resolved, fixedSeconds: fixed)
        self.identity = Self.internIdentity(
            IdentityKey(
                choice: zone,
                format: format,
                zoneIdentifier: id,
                fixedOffsetSeconds: fixed,
                shortNameEN: names.shortEN,
                shortNameZH: names.shortZH,
                cityEN: names.cityEN,
                cityZH: names.cityZH,
                isNewYork: isNY
            )
        )
    }

    /// True when the effective zone is New York and the format is 12-hour (the zero-conversion fast path).
    public var isDefault: Bool { isNewYork && format == .hour12 }
    public var is24Hour: Bool { format == .hour24 }

    /// Width tier per `TEXT-SIZES.md` §5 and `TIME.md` §6.
    public var widthTier: WidthTier {
        if isNewYork { return .newYork }
        return shortNameEN.count > 4 ? .long : .wide
    }

    /// Stable string key suitable for text caches keyed by language + clock.
    public var cacheKey: String {
        if isDefault { return "ny12" }
        let fixed = fixedOffsetSeconds.map { "|\($0)" } ?? ""
        return "\(choice.rawValue)|\(zoneIdentifier)\(fixed)|\(format.rawValue)"
    }

    /// Underlying `TimeZone` (for A162 and fallback calendar resolution outside 1970..2070).
    public var timeZone: TimeZone {
        table.timeZone
    }

    @inline(__always)
    public static func == (lhs: ShownClock, rhs: ShownClock) -> Bool {
        lhs.identity == rhs.identity
    }

    @inline(__always)
    public func hash(into hasher: inout Hasher) {
        hasher.combine(identity)
    }

    // MARK: - Names & Offset

    /// Zone name used where `"ET"` (or its Chinese Eastern equivalent) stood (`TIME.md` §2).
    public func shortName(isChinese: Bool) -> String {
        isChinese ? shortNameZH : shortNameEN
    }

    /// City name for `"System · <city>"` in Settings (`TIME.md` §1).
    public func city(isChinese: Bool) -> String {
        isChinese ? cityZH : cityEN
    }

    /// Offset from UTC in seconds on the date of `instant`.
    public func offsetSeconds(at instant: Date) -> Int {
        table.offsetSeconds(at: instant)
    }

    /// Muted UTC offset label shown at the right edge of Settings' Time zone menu (`"UTC−5"`, `"UTC+0"`, `"UTC+8"`, `"UTC+5:30"`).
    public func offsetLabel(at instant: Date) -> String {
        Self.formatOffsetLabel(seconds: offsetSeconds(at: instant))
    }

    public static func formatOffsetLabel(seconds: Int) -> String {
        let sign = seconds < 0 ? KeelFormat.minusSign : "+"
        let absMinutes = abs(seconds) / 60
        let hours = absMinutes / 60
        let minutes = absMinutes % 60
        if minutes == 0 {
            return "UTC\(sign)\(hours)"
        }
        let minText = minutes < 10 ? "0\(minutes)" : "\(minutes)"
        return "UTC\(sign)\(hours):\(minText)"
    }

    // MARK: - Instant <-> Local Wall Time

    /// Converts an absolute `Date` into local wall-clock components using the DST offset active at `instant`.
    public func wallTime(of instant: Date) -> LocalWallTime {
        let offset = table.offsetSeconds(at: instant)
        let localSeconds = Int(instant.timeIntervalSince1970.rounded(.down)) + offset
        return LocalWallTime(date: TradeDate(epochDay: 0), minuteOfDay: 0, second: localSeconds)
    }

    /// Converts an Eastern wall-clock date and minute-of-day into local wall-clock components.
    public func wallTime(easternCalendarDate: TradeDate, minuteET: Int, second: Int = 0) -> LocalWallTime {
        if isNewYork {
            return LocalWallTime(date: easternCalendarDate, minuteOfDay: minuteET, second: second)
        }
        let instant = EasternWallTime(calendarDate: easternCalendarDate, minuteOfDay: minuteET, second: second).toDate()
        return wallTime(of: instant)
    }

    /// Converts an `EasternWallTime` into local wall-clock components.
    public func wallTime(of eastern: EasternWallTime) -> LocalWallTime {
        if isNewYork {
            return LocalWallTime(date: eastern.calendarDate, minuteOfDay: eastern.minuteOfDay, second: eastern.second)
        }
        return wallTime(of: eastern.toDate())
    }

    /// Converts local wall-clock components back into an absolute `Date` (used by A162 typed time inputs and tests).
    public func date(from local: LocalWallTime) -> Date {
        if isNewYork {
            return EasternWallTime(calendarDate: local.date, minuteOfDay: local.minuteOfDay, second: local.second).toDate()
        }
        let localSeconds = Double(local.linearSecond)
        if let offset = table.offsetSeconds(aroundLocalSecond: localSeconds) {
            return Date(timeIntervalSince1970: localSeconds - Double(offset))
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = table.timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        var comps = DateComponents()
        comps.timeZone = table.timeZone
        comps.year = local.date.year
        comps.month = local.date.month
        comps.day = local.date.day
        comps.hour = local.hour
        comps.minute = local.minute
        comps.second = local.second
        if let resolved = calendar.date(from: comps) {
            return resolved
        }
        let fallbackOffset = table.offsetSeconds(at: Date(timeIntervalSince1970: localSeconds))
        return Date(timeIntervalSince1970: localSeconds - Double(fallbackOffset))
    }

    // MARK: - Formatting Times (`TIME.md` §2 & §4)

    private static let weekdaysByIndex: [TradeDate.Weekday] = [
        .sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday
    ]

    /// Short English weekday (`"Sun"`..`"Sat"`) for an epoch-day (`1970-01-01` = 0 = Thursday), pure integer lookup.
    @inline(__always)
    public static func shortWeekdayEN(forEpochDay epochDay: Int) -> String {
        let idx = (((epochDay + 4) % 7) + 7) % 7
        return weekdaysByIndex[idx].shortName
    }

    /// True when `instant` lies inside the second (repeated) pass of a fall-back DST transition in this clock's zone.
    /// Used by chart axes so no fall-back tick label is ever drawn twice (`A162`).
    @inline(__always)
    public func isRepeatedFallBackHour(at instant: Date) -> Bool {
        table.isRepeatedFallBackHour(at: instant)
    }

    /// Fast local epoch-day (days since 1970-01-01 in this clock's zone) without Gregorian decomposition.
    @inline(__always)
    public func localEpochDay(of instant: Date) -> Int {
        localDayAndTime(of: instant).epochDay
    }

    /// Fast local-day + time decomposition without computing Gregorian `(year, month, day)`.
    @inline(__always)
    public func localDayAndTime(of instant: Date) -> (epochDay: Int, minuteOfDay: Int, second: Int) {
        let offset = table.offsetSeconds(at: instant)
        let localSeconds = Int(instant.timeIntervalSince1970.rounded(.down)) + offset
        var day = localSeconds / 86_400
        var rem = localSeconds % 86_400
        if rem < 0 {
            rem += 86_400
            day -= 1
        }
        return (day, rem / 60, rem % 60)
    }

    private static let englishShortWeekdayBytes: [(UInt8, UInt8, UInt8)] = [
        (UInt8(ascii: "S"), UInt8(ascii: "u"), UInt8(ascii: "n")),
        (UInt8(ascii: "M"), UInt8(ascii: "o"), UInt8(ascii: "n")),
        (UInt8(ascii: "T"), UInt8(ascii: "u"), UInt8(ascii: "e")),
        (UInt8(ascii: "W"), UInt8(ascii: "e"), UInt8(ascii: "d")),
        (UInt8(ascii: "T"), UInt8(ascii: "h"), UInt8(ascii: "u")),
        (UInt8(ascii: "F"), UInt8(ascii: "r"), UInt8(ascii: "i")),
        (UInt8(ascii: "S"), UInt8(ascii: "a"), UInt8(ascii: "t"))
    ]

    /// Zero-allocation ASCII stack-buffer writer for `"Sat 2:52:10 AM"` / `"2:52:10 AM"` / `"13:52"`.
    private func formatTimeBytes(prefixWeekdayIndex: Int?, minute: Int, second: Int?) -> String {
        let wrapped = ((minute % 1_440) + 1_440) % 1_440
        let hour24 = wrapped / 60
        let minutePart = wrapped % 60
        let sec: Int? = second.map { (($0 % 60) + 60) % 60 }
        return String(unsafeUninitializedCapacity: 15) { buf in
            var i = 0
            if let dayIdx = prefixWeekdayIndex {
                let bytes = Self.englishShortWeekdayBytes[dayIdx]
                buf[i] = bytes.0; i += 1
                buf[i] = bytes.1; i += 1
                buf[i] = bytes.2; i += 1
                buf[i] = UInt8(ascii: " "); i += 1
            }
            switch format {
            case .hour12:
                let hour12 = (hour24 % 12 == 0) ? 12 : (hour24 % 12)
                if hour12 >= 10 {
                    buf[i] = UInt8(ascii: "1"); i += 1
                    buf[i] = UInt8(ascii: "0") &+ UInt8(hour12 - 10); i += 1
                } else {
                    buf[i] = UInt8(ascii: "0") &+ UInt8(hour12); i += 1
                }
                buf[i] = UInt8(ascii: ":"); i += 1
                buf[i] = UInt8(ascii: "0") &+ UInt8(minutePart / 10); i += 1
                buf[i] = UInt8(ascii: "0") &+ UInt8(minutePart % 10); i += 1
                if let sec {
                    buf[i] = UInt8(ascii: ":"); i += 1
                    buf[i] = UInt8(ascii: "0") &+ UInt8(sec / 10); i += 1
                    buf[i] = UInt8(ascii: "0") &+ UInt8(sec % 10); i += 1
                }
                buf[i] = UInt8(ascii: " "); i += 1
                buf[i] = hour24 < 12 ? UInt8(ascii: "A") : UInt8(ascii: "P"); i += 1
                buf[i] = UInt8(ascii: "M"); i += 1
            case .hour24:
                buf[i] = UInt8(ascii: "0") &+ UInt8(hour24 / 10); i += 1
                buf[i] = UInt8(ascii: "0") &+ UInt8(hour24 % 10); i += 1
                buf[i] = UInt8(ascii: ":"); i += 1
                buf[i] = UInt8(ascii: "0") &+ UInt8(minutePart / 10); i += 1
                buf[i] = UInt8(ascii: "0") &+ UInt8(minutePart % 10); i += 1
                if let sec {
                    buf[i] = UInt8(ascii: ":"); i += 1
                    buf[i] = UInt8(ascii: "0") &+ UInt8(sec / 10); i += 1
                    buf[i] = UInt8(ascii: "0") &+ UInt8(sec % 10); i += 1
                }
            }
            return i
        }
    }

    /// Formats a local minute-of-day (and optional seconds) according to `format` (`12-hour` vs `24-hour`).
    ///
    /// - 12-hour: `"9:30 AM"`, `"1:52:18 PM"`, `"12:00 AM"`, `"12:00 PM"`
    /// - 24-hour: `"09:30"`, `"13:52:18"`, `"00:00"`, `"12:00"`
    public func time(minute: Int, second: Int? = nil) -> String {
        formatTimeBytes(prefixWeekdayIndex: nil, minute: minute, second: second)
    }

    /// Formats `instant` as a bare local clock time (`"2:50 AM"`, `"13:50"`, `"2:52:10 AM"`).
    public func time(of instant: Date, seconds: Bool = false) -> String {
        let local = localDayAndTime(of: instant)
        return formatTimeBytes(prefixWeekdayIndex: nil, minute: local.minuteOfDay, second: seconds ? local.second : nil)
    }

    /// Fast relative time formatter with inline ASCII weekday prefix in English (zero heap allocation for `"Sat 2:52:10 AM"`).
    public func time(
        of instant: Date,
        relativeTo referenceDate: TradeDate,
        seconds: Bool = false,
        isChinese: Bool
    ) -> String {
        let local = localDayAndTime(of: instant)
        guard local.epochDay != referenceDate.epochDay else {
            return formatTimeBytes(prefixWeekdayIndex: nil, minute: local.minuteOfDay, second: seconds ? local.second : nil)
        }
        let idx = (((local.epochDay + 4) % 7) + 7) % 7
        if !isChinese {
            return formatTimeBytes(prefixWeekdayIndex: idx, minute: local.minuteOfDay, second: seconds ? local.second : nil)
        }
        let zhWeekdays = ["\u{5468}\u{65E5}", "\u{5468}\u{4E00}", "\u{5468}\u{4E8C}", "\u{5468}\u{4E09}", "\u{5468}\u{56DB}", "\u{5468}\u{4E94}", "\u{5468}\u{516D}"]
        let base = formatTimeBytes(prefixWeekdayIndex: nil, minute: local.minuteOfDay, second: seconds ? local.second : nil)
        return "\(zhWeekdays[idx]) \(base)"
    }

    /// Formats `instant` relative to `referenceDate` (the market date of its group, or market today).
    /// Prepends the short weekday when the local date differs from `referenceDate` (`"Sat 1:48 AM"`, `TIME.md` §4).
    public func time(
        of instant: Date,
        relativeTo referenceDate: TradeDate,
        seconds: Bool = false,
        weekday: (TradeDate.Weekday) -> String = { $0.shortName }
    ) -> String {
        let local = localDayAndTime(of: instant)
        let base = formatTimeBytes(prefixWeekdayIndex: nil, minute: local.minuteOfDay, second: seconds ? local.second : nil)
        guard local.epochDay != referenceDate.epochDay else { return base }
        let idx = (((local.epochDay + 4) % 7) + 7) % 7
        return "\(weekday(Self.weekdaysByIndex[idx])) \(base)"
    }

    /// Formats an Eastern wall-clock instant relative to `referenceDate`.
    public func time(
        easternCalendarDate: TradeDate,
        minuteET: Int,
        relativeTo referenceDate: TradeDate,
        second: Int? = nil,
        weekday: (TradeDate.Weekday) -> String = { $0.shortName }
    ) -> String {
        let wall = wallTime(easternCalendarDate: easternCalendarDate, minuteET: minuteET, second: second ?? 0)
        let base = time(minute: wall.minuteOfDay, second: second != nil ? wall.second : nil)
        guard wall.date != referenceDate else { return base }
        return "\(weekday(wall.date.weekday)) \(base)"
    }

    /// Places the zone name after the time in English (`"5:00 AM HKT"`, `"9:30 PM Singapore"`)
    /// or before the time in Chinese (zone name followed by time), per `TIME.md` §2.
    public func withZone(_ timeText: String, isChinese: Bool) -> String {
        let name = shortName(isChinese: isChinese)
        return isChinese ? "\(name) \(timeText)" : "\(timeText) \(name)"
    }

    /// Formats `instant` with its zone short name (`"5:00 AM HKT"` in English or zone-prefixed in Chinese).
    public func timeWithZone(of instant: Date, seconds: Bool = false, isChinese: Bool) -> String {
        withZone(time(of: instant, seconds: seconds), isChinese: isChinese)
    }

    /// Formats a tick label for an axis or coverage bar (`TIME.md` §2):
    /// - 12-hour: on the hour `"10 AM"`, between `"9:35"` (no AM/PM).
    /// - 24-hour: always `HH:MM`, `"10:00"`, `"09:35"`.
    public func tick(minute: Int) -> String {
        let wrapped = ((minute % 1_440) + 1_440) % 1_440
        let hour24 = wrapped / 60
        let minutePart = wrapped % 60
        switch format {
        case .hour12:
            let hour12 = (hour24 % 12 == 0) ? 12 : (hour24 % 12)
            if minutePart == 0 {
                let meridiem = hour24 < 12 ? "AM" : "PM"
                return "\(hour12) \(meridiem)"
            }
            let minuteStr = minutePart < 10 ? "0\(minutePart)" : "\(minutePart)"
            return "\(hour12):\(minuteStr)"
        case .hour24:
            let hourStr = hour24 < 10 ? "0\(hour24)" : "\(hour24)"
            let minuteStr = minutePart < 10 ? "0\(minutePart)" : "\(minutePart)"
            return "\(hourStr):\(minuteStr)"
        }
    }

    /// Formats a coverage-bar or axis tick at `instant`, optionally prepending the local weekday (`"Mon 10 AM"`, `"Sun 21:00"`).
    public func tick(
        of instant: Date,
        showWeekday: Bool,
        weekday: (TradeDate.Weekday) -> String = { $0.shortName }
    ) -> String {
        let wall = wallTime(of: instant)
        let label = tick(minute: wall.minuteOfDay)
        return showWeekday ? "\(weekday(wall.date.weekday)) \(label)" : label
    }

    /// Formats a compact same-day time span (`"1:45–1:50 PM"`, `"9:30 AM–4:00 PM"`, `"13:45–13:50"`, `TIME.md` §2).
    public func span(fromMinute: Int, toMinute: Int, separator: String = "\u{2013}") -> String {
        let startWrap = ((fromMinute % 1_440) + 1_440) % 1_440
        let endWrap = ((toMinute % 1_440) + 1_440) % 1_440
        let endText = time(minute: endWrap)
        // To midnight the evening is said, or the span would seem to begin in the morning.
        if format == .hour12, endWrap != 0, (startWrap < 720) == (endWrap < 720) {
            let startFull = time(minute: startWrap)
            if startFull.hasSuffix(" AM") || startFull.hasSuffix(" PM") {
                return "\(startFull.dropLast(3))\(separator)\(endText)"
            }
        }
        return "\(time(minute: startWrap))\(separator)\(endText)"
    }

    /// Formats a span between two instants with zone placement (`"5:00 PM–9:00 AM HKT"`, `"09:30–16:00 ET"`, or zone-prefixed in Chinese).
    public func spanWithZone(
        from startInstant: Date,
        to endInstant: Date,
        separator: String = "\u{2013}",
        isChinese: Bool
    ) -> String {
        let startWall = wallTime(of: startInstant)
        let endWall = wallTime(of: endInstant)
        let body = span(fromMinute: startWall.minuteOfDay, toMinute: endWall.minuteOfDay, separator: separator)
        return withZone(body, isChinese: isChinese)
    }

    /// Converts a repeating daily session span (e.g. Regular `9:30 AM–4:00 PM ET`, Extended `9:00 PM prev–8:00 PM ET`)
    /// relative to `tradeDate` and classifies whether the local span starts the evening before, stays on one day, or ends the next day (`TIME.md` §4).
    public func repeatingDailySpan(
        startET: EasternWallTime,
        endET: EasternWallTime,
        tradeDate: TradeDate
    ) -> RepeatingDailySpan {
        let start = wallTime(of: startET)
        let end = wallTime(of: endET)
        let relation: RepeatingDailySpan.Relation
        if start.date == end.date {
            relation = .sameDay
        } else if start.date < tradeDate && end.date == tradeDate {
            relation = .eveningBefore
        } else {
            relation = .nextDay
        }
        return RepeatingDailySpan(
            start: start,
            end: end,
            startText: time(minute: start.minuteOfDay),
            endText: time(minute: end.minuteOfDay),
            relation: relation
        )
    }

    // MARK: - Name Resolution Helpers

    private static let easternIdentifiers: Set<String> = [
        "America/New_York", "US/Eastern", "America/Detroit",
        "America/Indiana/Indianapolis", "America/Indiana/Marengo", "America/Indiana/Petersburg",
        "America/Indiana/Vevay", "America/Indiana/Vincennes", "America/Indiana/Winamac",
        "America/Kentucky/Louisville", "America/Kentucky/Monticello"
    ]

    private static let centralIdentifiers: Set<String> = [
        "America/Chicago", "US/Central",
        "America/Indiana/Knox", "America/Indiana/Tell_City", "America/Menominee",
        "America/North_Dakota/Beulah", "America/North_Dakota/Center", "America/North_Dakota/New_Salem"
    ]

    private static let pacificIdentifiers: Set<String> = [
        "America/Los_Angeles", "US/Pacific"
    ]

    private static let mountainIdentifiers: Set<String> = [
        "America/Denver", "America/Boise", "America/Phoenix", "US/Mountain", "US/Arizona"
    ]

    private static let alaskaIdentifiers: Set<String> = [
        "America/Anchorage", "America/Juneau", "America/Metlakatla",
        "America/Nome", "America/Sitka", "America/Yakutat", "US/Alaska"
    ]

    private static let hawaiiIdentifiers: Set<String> = [
        "Pacific/Honolulu", "US/Hawaii"
    ]

    private static let utcIdentifiers: Set<String> = [
        "UTC", "GMT", "Etc/UTC", "Etc/GMT", "Etc/GMT+0", "Etc/GMT-0", "Etc/GMT0",
        "GMT0", "GMT+0", "GMT-0", "Universal", "Zulu", "Greenwich"
    ]

    private static func isNewYorkIdentifier(_ id: String) -> Bool {
        easternIdentifiers.contains(id)
    }

    private struct ResolvedNames {
        let shortEN: String
        let shortZH: String
        let cityEN: String
        let cityZH: String
    }

    private static func resolveNames(choice: TimeZoneChoice, timeZone: TimeZone) -> ResolvedNames {
        switch choice {
        case .newYork:
            return ResolvedNames(shortEN: "ET", shortZH: "\u{7F8E}\u{4E1C}", cityEN: "New York", cityZH: "\u{7EBD}\u{7EA6}")
        case .chicago:
            return ResolvedNames(shortEN: "CT", shortZH: "\u{7F8E}\u{4E2D}", cityEN: "Chicago", cityZH: "\u{829D}\u{52A0}\u{54E5}")
        case .losAngeles:
            return ResolvedNames(shortEN: "PT", shortZH: "\u{7F8E}\u{897F}", cityEN: "Los Angeles", cityZH: "\u{6D1B}\u{6749}\u{77F6}")
        case .london:
            return ResolvedNames(shortEN: "London", shortZH: "\u{4F26}\u{6566}", cityEN: "London", cityZH: "\u{4F26}\u{6566}")
        case .frankfurt:
            return ResolvedNames(shortEN: "Frankfurt", shortZH: "\u{6CD5}\u{5170}\u{514B}\u{798F}", cityEN: "Frankfurt", cityZH: "\u{6CD5}\u{5170}\u{514B}\u{798F}")
        case .hongKong:
            return ResolvedNames(shortEN: "HKT", shortZH: "\u{9999}\u{6E2F}", cityEN: "Hong Kong", cityZH: "\u{9999}\u{6E2F}")
        case .shanghai:
            return ResolvedNames(shortEN: "Shanghai", shortZH: "\u{4E0A}\u{6D77}", cityEN: "Shanghai", cityZH: "\u{4E0A}\u{6D77}")
        case .tokyo:
            return ResolvedNames(shortEN: "JST", shortZH: "\u{4E1C}\u{4EAC}", cityEN: "Tokyo", cityZH: "\u{4E1C}\u{4EAC}")
        case .singapore:
            return ResolvedNames(shortEN: "Singapore", shortZH: "\u{65B0}\u{52A0}\u{5761}", cityEN: "Singapore", cityZH: "\u{65B0}\u{52A0}\u{5761}")
        case .sydney:
            return ResolvedNames(shortEN: "Sydney", shortZH: "\u{6089}\u{5C3C}", cityEN: "Sydney", cityZH: "\u{6089}\u{5C3C}")
        case .utc:
            return ResolvedNames(shortEN: "UTC", shortZH: "UTC", cityEN: "UTC", cityZH: "UTC")
        case .system:
            return resolveSystemNames(timeZone: timeZone)
        }
    }

    private static let cityCache = Mutex<[String: (en: String, zh: String)]>([:])

    private static func resolveSystemNames(timeZone: TimeZone) -> ResolvedNames {
        let id = timeZone.identifier
        if utcIdentifiers.contains(id) {
            return ResolvedNames(shortEN: "UTC", shortZH: "UTC", cityEN: "UTC", cityZH: "UTC")
        }
        let city = localizedCity(for: timeZone)
        if easternIdentifiers.contains(id) {
            return ResolvedNames(shortEN: "ET", shortZH: "\u{7F8E}\u{4E1C}", cityEN: city.en, cityZH: city.zh)
        }
        if centralIdentifiers.contains(id) {
            return ResolvedNames(shortEN: "CT", shortZH: "\u{7F8E}\u{4E2D}", cityEN: city.en, cityZH: city.zh)
        }
        if pacificIdentifiers.contains(id) {
            return ResolvedNames(shortEN: "PT", shortZH: "\u{7F8E}\u{897F}", cityEN: city.en, cityZH: city.zh)
        }
        if mountainIdentifiers.contains(id) {
            return ResolvedNames(shortEN: "MT", shortZH: city.zh, cityEN: city.en, cityZH: city.zh)
        }
        if alaskaIdentifiers.contains(id) {
            return ResolvedNames(shortEN: "AKT", shortZH: city.zh, cityEN: city.en, cityZH: city.zh)
        }
        if hawaiiIdentifiers.contains(id) {
            return ResolvedNames(shortEN: "HST", shortZH: city.zh, cityEN: city.en, cityZH: city.zh)
        }
        if id == "Asia/Hong_Kong" {
            return ResolvedNames(shortEN: "HKT", shortZH: "\u{9999}\u{6E2F}", cityEN: "Hong Kong", cityZH: "\u{9999}\u{6E2F}")
        }
        if id == "Asia/Tokyo" || id == "Japan" {
            return ResolvedNames(shortEN: "JST", shortZH: "\u{4E1C}\u{4EAC}", cityEN: "Tokyo", cityZH: "\u{4E1C}\u{4EAC}")
        }
        return ResolvedNames(shortEN: city.en, shortZH: city.zh, cityEN: city.en, cityZH: city.zh)
    }

    private static func localizedCity(for timeZone: TimeZone) -> (en: String, zh: String) {
        let id = timeZone.identifier
        if let cached = cityCache.withLock({ $0[id] }) {
            return cached
        }
        let fixedMap: [String: (String, String)] = [
            "America/New_York": ("New York", "\u{7EBD}\u{7EA6}"),
            "America/Chicago": ("Chicago", "\u{829D}\u{52A0}\u{54E5}"),
            "America/Los_Angeles": ("Los Angeles", "\u{6D1B}\u{6749}\u{77F6}"),
            "Europe/London": ("London", "\u{4F26}\u{6566}"),
            "Asia/Hong_Kong": ("Hong Kong", "\u{9999}\u{6E2F}"),
            "Asia/Shanghai": ("Shanghai", "\u{4E0A}\u{6D77}"),
            "Asia/Tokyo": ("Tokyo", "\u{4E1C}\u{4EAC}"),
            "Asia/Singapore": ("Singapore", "\u{65B0}\u{52A0}\u{5761}"),
            "Australia/Sydney": ("Sydney", "\u{6089}\u{5C3C}")
        ]
        if let known = fixedMap[id] {
            cityCache.withLock { $0[id] = known }
            return known
        }
        let sample = Date(timeIntervalSince1970: 1_796_392_320) // 2026-12-04
        func exemplarCity(localeIdentifier: String, unknownMarker: String) -> String? {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: localeIdentifier)
            formatter.timeZone = timeZone
            formatter.dateFormat = "VVV"
            let raw = formatter.string(from: sample).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty, !raw.contains(unknownMarker), raw != "Unknown" else { return nil }
            return raw
        }
        let fallbackCity: String
        if let slash = id.lastIndex(of: "/") {
            fallbackCity = String(id[id.index(after: slash)...]).replacingOccurrences(of: "_", with: " ")
        } else {
            fallbackCity = formatOffsetLabel(seconds: timeZone.secondsFromGMT(for: sample))
        }
        let en = exemplarCity(localeIdentifier: "en_US", unknownMarker: "Unknown") ?? fallbackCity
        let zh = exemplarCity(localeIdentifier: "zh_Hans", unknownMarker: "\u{672A}\u{77E5}") ?? en
        let resolved = (en, zh)
        cityCache.withLock { $0[id] = resolved }
        return resolved
    }
}

/// Precomputed DST transition table for one `TimeZone` over 1970..2070, shared and immutable (`Sendable`).
internal final class ZoneOffsets: Sendable {
    private static let cache = Mutex<[String: ZoneOffsets]>([:])

    let timeZone: TimeZone
    private let changes: [Double]
    private let offsets: [Int]
    private let end: Double
    private let isFixed: Bool

    static func shared(for zone: TimeZone, fixedSeconds: Int? = nil) -> ZoneOffsets {
        let key = fixedSeconds.map { "fixed:\($0)" } ?? zone.identifier
        if let cached = cache.withLock({ $0[key] }) {
            return cached
        }
        let built = ZoneOffsets(zone: zone, fixedSeconds: fixedSeconds)
        return cache.withLock { table in
            if let existing = table[key] { return existing }
            table[key] = built
            return built
        }
    }

    private init(zone: TimeZone, fixedSeconds: Int?, from start: Date = Date(timeIntervalSince1970: 0), years: Int = 100) {
        self.timeZone = zone
        if let fixedSeconds {
            self.changes = [start.timeIntervalSince1970]
            self.offsets = [fixedSeconds]
            self.end = start.addingTimeInterval(Double(years) * 365.25 * 86_400).timeIntervalSince1970
            self.isFixed = true
            return
        }
        let last = start.addingTimeInterval(Double(years) * 365.25 * 86_400)
        var changes = [start.timeIntervalSince1970]
        var offsets = [zone.secondsFromGMT(for: start)]
        var moment = start
        while let next = zone.nextDaylightSavingTimeTransition(after: moment), next > moment, next < last {
            changes.append(next.timeIntervalSince1970)
            offsets.append(zone.secondsFromGMT(for: next))
            moment = next
        }
        self.changes = changes
        self.offsets = offsets
        self.end = last.timeIntervalSince1970
        self.isFixed = (changes.count == 1)
    }

    func offsetSeconds(at date: Date) -> Int {
        if isFixed { return offsets[0] }
        if let idx = place(of: date.timeIntervalSince1970) {
            return offsets[idx]
        }
        return timeZone.secondsFromGMT(for: date)
    }

    func isRepeatedFallBackHour(at date: Date) -> Bool {
        if isFixed { return false }
        let t = date.timeIntervalSince1970
        guard let idx = place(of: t), idx > 0 else { return false }
        let delta = offsets[idx - 1] - offsets[idx]
        return delta > 0 && (t - changes[idx]) < Double(delta)
    }

    func offsetSeconds(aroundLocalSecond local: Double) -> Int? {
        if isFixed { return offsets[0] }
        guard let before = place(of: local - 86_400),
              let after = place(of: local + 2 * 86_400),
              before == after else {
            return nil
        }
        return offsets[before]
    }

    private func place(of seconds: Double) -> Int? {
        guard seconds >= changes[0], seconds < end else { return nil }
        var low = 0
        var high = changes.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if changes[middle] <= seconds { low = middle } else { high = middle - 1 }
        }
        return low
    }
}
