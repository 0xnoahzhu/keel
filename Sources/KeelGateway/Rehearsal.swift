import Foundation
import KeelDomain

/// A run of the hidden hand on the mock gateway of `Tests/KeelRehearsal`, on this Mac only (`docs/dev/PLAN.md` A77).
///
/// Such a run reaches nothing else: a place other than the one that `KEEL_TEST_REHEARSAL` names is refused before a socket is made. With
/// the word `orders` behind the port Keel may send, and then only the account that no real login has is let in.
public struct Rehearsal: Sendable, Equatable {
    public static let host = "127.0.0.1"
    /// The invented accounts that such a run may send orders to: the one of every rehearsal, and the second one of `two`.
    public static let accounts = ["DU0000000", "DU0000001"]
    /// The ports of IB Gateway and TWS.
    public static let gatewayPorts: Set<Int> = [4001, 4002, 7496, 7497]

    public let port: Int
    public let maySend: Bool
    /// The moment the clock shows, and when it shows it on the clock of the Mac; `nil` for the time of the Mac.
    public let start: (shown: Date, at: Date)?

    /// `nil` for every run that is none: without the hidden hand no word counts. A word that is not understood, one that names a port of a
    /// real Gateway among them, leaves a run that reaches nothing, only reads and has the time of the Mac.
    public init?(environment: [String: String], now: Date = SystemClock().now) {
        guard environment["KEEL_HAND"]?.isEmpty == false, let word = environment["KEEL_TEST_REHEARSAL"] else { return nil }
        let words = word.split(separator: " ")
        guard let port = words.first.flatMap({ Int($0) }), Self.isUsable(port), words.count == 1 || words.count == 2 && words[1] == "orders" else {
            (self.port, maySend, start) = (0, false, nil)
            return
        }
        self.port = port
        maySend = words.count == 2 && environment["KEEL_READ_ONLY"] != "1"
        start = environment["KEEL_TEST_CLOCK"].flatMap { Self.start(from: $0, now: now) }
    }

    public static func == (one: Rehearsal, two: Rehearsal) -> Bool {
        one.port == two.port && one.maySend == two.maySend && one.start?.shown == two.start?.shown && one.start?.at == two.start?.at
    }

    public static func isUsable(_ port: Int) -> Bool { (1_024...65_535).contains(port) && !gatewayPorts.contains(port) }

    /// Whether this run may connect to a place at all.
    public func admits(_ place: GatewayPlace) -> Bool { place.host == Self.host && place.port == port && Self.isUsable(port) }

    /// The clock of the run: from the moment on, at the speed of the clock on the wall.
    public var clock: (any KeelClock)? { start.map { Self.clock(from: $0) } }

    // MARK: - The word of the clock

    /// `2026-12-22T10:30` or with seconds, New York time, from now on; or `2026-12-22T10:30:00@1798000000.5` for a clock that showed this
    /// moment at that second since 1970, so that two programs that did not start together agree.
    public static func start(from word: String, now: Date = SystemClock().now) -> (shown: Date, at: Date)? {
        let parts = word.split(separator: "@", omittingEmptySubsequences: false)
        guard let shown = parts.first.flatMap({ moment(from: String($0)) }) else { return nil }
        switch parts.count {
        case 1: return (shown, now)
        case 2:
            guard let at = Double(parts[1]), at.isFinite, at > 0 else { return nil }
            return (shown, Date(timeIntervalSince1970: at))
        default: return nil
        }
    }

    public static func word(for start: (shown: Date, at: Date)) -> String {
        let wall = EasternWallTime(date: start.shown)
        let second = Int(start.shown.timeIntervalSince1970) % 60
        let day = wall.calendarDate
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d@%.3f", day.year, day.month, day.day, wall.minuteOfDay / 60, wall.minuteOfDay % 60, second,
            start.at.timeIntervalSince1970
        )
    }

    public static func clock(from start: (shown: Date, at: Date), now: Date = SystemClock().now) -> any KeelClock {
        SampleDayClock(startDate: start.shown.addingTimeInterval(now.timeIntervalSince(start.at)))
    }

    private static func moment(from text: String) -> Date? {
        guard let found = text.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2})(?::([0-9]{2}))?/),
              let day = TradeDate(yyyymmdd: "\(found.1)\(found.2)\(found.3)"), let hour = Int(found.4), let minute = Int(found.5),
              hour < 24, minute < 60 else { return nil }
        let second = found.6.flatMap { Int($0) } ?? 0
        guard second < 60 else { return nil }
        return day.easternDate(minuteOfDay: hour * 60 + minute).addingTimeInterval(Double(second))
    }
}
