import Foundation
import KeelDomain

/// Marks of the day's timeline that would lie over each other, as one (`A91`).
public struct ReplayTimelineMark: Sendable, Hashable, Identifiable {
    /// Oldest first.
    public let pins: [ReplayTimelineEventPin]
    public let x: Double

    public var id: String { pins.first?.id ?? "" }

    /// The kind that gives the mark its look: what the user did comes before what only happened.
    public var kind: ReplayTimelineEventKind {
        let order: [ReplayTimelineEventKind] = [.fill, .order, .alert, .connection, .cancel, .news]
        return order.first { kind in pins.contains { $0.event.kind == kind } } ?? .news
    }

    /// The event a click takes: the first of the mark, and with each further click the next one.
    public func pin(after selectedEventId: String?) -> ReplayTimelineEventPin? {
        guard let index = pins.firstIndex(where: { $0.event.id == selectedEventId }) else { return pins.first }
        return pins[(index + 1) % pins.count]
    }
}

extension ReplayTimelineViewModel {
    /// The marks at their times. Those closer than `minGap` are joined; none is moved, so none lies after now.
    public func marks(trackWidth: Double, minGap: Double = 9) -> [ReplayTimelineMark] {
        guard trackWidth > 12 else { return [] }
        let end = min(trackWidth - 6, max(0, futureRegionStartX ?? trackWidth))
        let bounds = min(6, end)...end
        func center(_ pins: [ReplayTimelineEventPin]) -> Double {
            let middle = ((pins.first?.trueX ?? 0) + (pins.last?.trueX ?? 0)) * 0.5
            return min(bounds.upperBound, max(bounds.lowerBound, middle))
        }
        var groups: [[ReplayTimelineEventPin]] = []
        for pin in eventPins.sorted(by: { $0.trueX < $1.trueX }) {
            groups.append([pin])
            while groups.count > 1, center(groups[groups.count - 1]) - center(groups[groups.count - 2]) < minGap {
                let last = groups.removeLast()
                groups[groups.count - 1] += last
            }
        }
        return groups.map { ReplayTimelineMark(pins: $0, x: center($0)) }
    }
}

/// The day P&L of a trade date, minute by minute.
struct ReplayDayPnL {
    var values: [Int: Double] = [:]
    var highest: (minute: Int, value: Double)?
    var lowest: (minute: Int, value: Double)?

    init(minutes: [Int], values found: [Double?]) {
        for (minute, value) in zip(minutes, found) {
            guard let value, value.isFinite else { continue }
            values[minute] = value
            if highest.map({ value > $0.value }) ?? true { highest = (minute, value) }
            if lowest.map({ value < $0.value }) ?? true { lowest = (minute, value) }
        }
    }
}

extension ReplayEngine {
    /// What the timeline says at the pointer: the time, the session, the day P&L of that minute, and the highest and the lowest
    /// of the day (`DECISIONS-3`). Nothing about the time after now, and no amount where none is known.
    public func trackText(atMinute minute: Int, in timeline: ReplayTimelineViewModel, localizer: Localizer) -> String {
        let day = timeline.moment.tradeDate
        let axis = timeline.axis
        let minute = axis.clamp(minute)
        let shownClock = localizer.clock
        func time(_ minute: Int) -> String {
            let moment = ReplayMoment(tradeDate: day, relativeMinuteET: minute, isLive: false, liveTradeDate: liveTradeDate)
            if shownClock.isDefault {
                let clock = KeelFormat.timeOfDay(minute: moment.calendarMinuteET)
                // At a weekend the time needs its day.
                return axis.isInWeekend(minute) ? "\(WorkspaceDayNames(language: localizer.language).weekday(moment.calendarDate)) \(clock)" : clock
            }
            let localWall = shownClock.wallTime(of: moment.timestamp)
            let hm = shownClock.time(minute: localWall.minuteOfDay)
            let showWeekday = axis.isInWeekend(minute) || (!shownClock.isNewYork && localWall.date != day)
            return showWeekday ? "\(localizer.shortWeekday(localWall.date.weekday)) \(hm)" : hm
        }
        let headTime: String = shownClock.isDefault
            ? TradingPhrases(localizer: localizer, today: liveTradeDate).line("\(time(minute)) ET")
            : shownClock.withZone(time(minute), isChinese: localizer.isChinese)
        var parts = [headTime]
        if let band = timeline.sessionBands.first(where: { minute >= $0.startRelativeMinute && minute < $0.endRelativeMinute }) {
            parts.append(band.label)
        }
        let end = lastKnownMinute(of: day, on: axis)
        guard minute <= end else { return parts.joined(separator: localizer.string("replayBar.comma")) }
        let minutes = Array(axis.startMinute...end)
        let pnl = ReplayDayPnL(minutes: minutes, values: source?.replayDayPnLByMinute(on: day, minutes: minutes) ?? [])
        if let value = pnl.values[minute] {
            parts.append("\(localizer.string("account.dayPnL")) \(KeelFormat.signed(value, decimals: 2))")
        }
        let first = parts.joined(separator: localizer.string("replayBar.comma"))
        guard let highest = pnl.highest, let lowest = pnl.lowest else { return first }
        return localizer.format(
            "replayBar.atPointer", first,
            KeelFormat.signed(highest.value, decimals: 2), time(highest.minute),
            KeelFormat.signed(lowest.value, decimals: 2), time(lowest.minute)
        )
    }
}

extension ReplayDataSource {
    /// The same for each minute of a day; a source that remembers its curves keeps the two apart.
    public func replayDayPnLByMinute(on tradeDate: TradeDate, minutes: [Int]) -> [Double?] {
        replayDayPnLCurve(on: tradeDate, minutes: minutes)
    }
}

extension KeelStore {
    /// The text of the timeline at the pointer.
    public func replayTrackText(atMinute minute: Int, in timeline: ReplayTimelineViewModel) -> String {
        replayEngine.trackText(atMinute: minute, in: timeline, localizer: localizer)
    }

    /// What a mark says. One that stands for several events names their times and how many there are of each kind, and the first of them.
    public func replayMarkText(_ mark: ReplayTimelineMark) -> (time: String, text: String) {
        let words = mark.pins.map { replayMarkText($0) }
        guard let first = words.first, let last = words.last else { return ("", "") }
        guard words.count > 1 else { return first }
        let counts = ReplayTimelineEventKind.allCases.compactMap { kind -> String? in
            let count = mark.pins.filter { $0.event.kind == kind }.count
            guard count > 0 else { return nil }
            return localizer.format("replayBar.marks.\(kind.rawValue)\(count == 1 ? "One" : "Many")", count)
        }
        let listed = words.prefix(5).map { "\($0.time) \u{00B7} \($0.text)" }
        let rest = words.count - listed.count
        let more = rest > 0 ? [localizer.format("replayBar.marks.more", rest)] : []
        return (
            first.time == last.time ? first.time : localizer.format("replayBar.marks.fromTo", first.time, last.time),
            ([counts.joined(separator: localizer.string("replayBar.comma"))] + listed + more).joined(separator: "\n")
        )
    }
}
