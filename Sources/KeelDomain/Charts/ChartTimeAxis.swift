import Foundation
import Synchronization

/// What the candles of a chart say about time, worked out once for all of them: moving a chart changes none of it (`PLAN.md` A119).
internal struct CandleDays: Sendable {
    private let times: [Date]
    private let sessionNames: [String?]
    private let interval: BarInterval
    private let schedule: SessionSchedule

    let walls: [EasternWallTime]
    /// The trade date of each candle; for days and longer the calendar day it carries.
    let days: [TradeDate]
    let sessions: [SessionKind]
    /// The second of the day from which the round times of its session are counted.
    let bases: [Int]
    /// The first candles of another trade date, and for days and longer of another month or year.
    let turns: [Int]
    /// Of these the first of a week, and the first of a month.
    let weekTurns: [Int]
    let monthTurns: [Int]
    /// The sessions the chart shows.
    let kinds: Set<SessionKind>
    let barSeconds: Int

    private init(bars: [Bar], interval: BarInterval, schedule: SessionSchedule) {
        times = bars.map(\.timestamp)
        sessionNames = bars.map(\.session)
        self.interval = interval
        self.schedule = schedule
        let isIntraday = interval.isIntraday
        let seconds = isIntraday ? max(1, interval.durationSeconds ?? ChartGeometry.inferredIntradaySeconds(bars)) : 86_400
        barSeconds = seconds

        let walls = times.map { EasternWallTime(date: $0) }
        self.walls = walls
        let days = isIntraday ? walls.map { schedule.tradeDate(wallTime: $0) } : walls.map(\.calendarDate)
        self.days = days
        guard isIntraday else {
            sessions = []
            bases = []
            weekTurns = []
            monthTurns = []
            kinds = []
            turns = days.indices.dropFirst().filter { Self.group(days[$0], interval) != Self.group(days[$0 - 1], interval) }
            return
        }
        var cuts: [TradeDate: [Int]] = [:]
        bases = walls.map { wall in
            let known = cuts[wall.calendarDate] ?? ChartGeometry.sessionCutMinutes(on: wall.calendarDate, schedule: schedule)
            cuts[wall.calendarDate] = known
            return Self.base(of: wall, cuts: known, barSeconds: seconds)
        }
        sessions = zip(sessionNames, walls).map { name, wall in name.flatMap(SessionKind.init) ?? schedule.session(wallTime: wall) }
        kinds = Set(sessions).union([.regular]).subtracting([.closed])
        turns = days.indices.dropFirst().filter { days[$0] != days[$0 - 1] }
        weekTurns = turns.filter { ChartGeometry.mondayEpochDay(of: days[$0]) != ChartGeometry.mondayEpochDay(of: days[$0 - 1]) }
        monthTurns = turns.filter { days[$0].month != days[$0 - 1].month || days[$0].year != days[$0 - 1].year }
    }

    static func base(of wall: EasternWallTime, cuts: [Int], barSeconds: Int) -> Int {
        let open = (cuts.last { $0 <= wall.minuteOfDay } ?? 0) * 60
        return open % barSeconds != 0 ? open : 0
    }

    /// What a longer candle belongs to: its month, or its year.
    static func group(_ day: TradeDate, _ interval: BarInterval) -> Int {
        switch interval {
        case .year1: 0
        case .month1, .quarter1: day.year
        default: day.year * 12 + day.month
        }
    }

    private func isOf(_ bars: [Bar], interval: BarInterval, schedule: SessionSchedule) -> Bool {
        guard times.count == bars.count, self.interval == interval, self.schedule == schedule else { return false }
        for index in bars.indices where bars[index].timestamp != times[index] || bars[index].session != sessionNames[index] { return false }
        return true
    }

    /// Those of the last charts, newest first.
    private static let known = Mutex<[CandleDays]>([])

    static func of(_ bars: [Bar], interval: BarInterval, schedule: SessionSchedule) -> CandleDays {
        let kept = known.withLock { known -> CandleDays? in
            guard let place = known.firstIndex(where: { $0.isOf(bars, interval: interval, schedule: schedule) }) else { return nil }
            let found = known[place]
            if place > 0 {
                known.remove(at: place)
                known.insert(found, at: 0)
            }
            return found
        }
        if let kept { return kept }
        let new = CandleDays(bars: bars, interval: interval, schedule: schedule)
        known.withLock { known in
            known.insert(new, at: 0)
            if known.count > 24 { known.removeLast() }
        }
        return new
    }

    // MARK: - Behind the Newest Candle

    private struct FutureKey: Equatable, Sendable {
        let last: Date
        let interval: BarInterval
        let kinds: Set<SessionKind>
        let schedule: SessionSchedule
    }

    private static let futures = Mutex<[(key: FutureKey, starts: [EasternWallTime])]>([])

    /// When the next `count` candles behind the newest one will begin.
    func startsToCome(_ count: Int) -> [EasternWallTime] {
        guard count > 0, let last = times.last, let from = walls.last else { return [] }
        let key = FutureKey(last: last, interval: interval, kinds: kinds, schedule: schedule)
        let known = Self.futures.withLock { $0.first { $0.key == key }?.starts } ?? []
        if known.count >= count { return Array(known.prefix(count)) }
        var starts = known
        // More than asked for, so that a chart that moves on does not ask at every point.
        while starts.count < count + 64, let next = start(after: starts.last ?? from) { starts.append(next) }
        Self.futures.withLock { all in
            all.removeAll { $0.key == key }
            all.insert((key, starts), at: 0)
            if all.count > 12 { all.removeLast() }
        }
        return Array(starts.prefix(count))
    }

    private func start(after wall: EasternWallTime) -> EasternWallTime? {
        guard !interval.isIntraday else {
            var next = ChartGeometry.candleEnd(of: wall, barSeconds: barSeconds, schedule: schedule)
            // Over what is closed or not shown, from one session to the next; no pause is longer than some days.
            for _ in 0..<120 {
                if kinds.contains(schedule.session(wallTime: next)) { return next }
                next = EasternWallTime(
                    calendarDate: TradeDate(epochDay: 0), minuteOfDay: 0, second: ChartGeometry.nextSessionCutLinearSecond(from: next, schedule: schedule)
                )
            }
            return nil
        }
        let day = wall.calendarDate
        let next: TradeDate
        switch interval {
        case .week1:
            next = schedule.nextTradingDay(after: TradeDate(epochDay: ChartGeometry.mondayEpochDay(of: day) + 6))
        case .month1, .quarter1, .year1:
            let months = interval == .month1 ? 1 : interval == .quarter1 ? 3 : 12
            let month = (day.year * 12 + day.month - 1) / months * months + months
            next = schedule.nextTradingDay(after: TradeDate(year: month / 12, month: month % 12 + 1, day: 1).addingCalendarDays(-1))
        default:
            next = schedule.nextTradingDay(after: day)
        }
        return EasternWallTime(calendarDate: next, minuteOfDay: wall.minuteOfDay, second: wall.second)
    }
}

extension ChartGeometry {
    /// A trade date narrower than this has no line of its own.
    public static let narrowestDayWithLine = 90.0

    struct TimeAxis: Sendable {
        var ticks: [TimeTick] = []
        var bands: [ChartSessionBand] = []
        var separators: [ChartDaySeparator] = []
    }

    // MARK: - Spans

    /// When the candle that begins at `start` ends: a session boundary, midnight and an early close cut it short.
    static func candleEnd(of start: EasternWallTime, barSeconds: Int, schedule: SessionSchedule) -> EasternWallTime {
        let cuts = sessionCutMinutes(on: start.calendarDate, schedule: schedule)
        let open = (cuts.last { $0 <= start.minuteOfDay } ?? 0) * 60
        let second = start.minuteOfDay * 60 + start.second
        let end = start.linearSecond + barSeconds - (second - open) % max(1, barSeconds)
        return EasternWallTime(
            calendarDate: TradeDate(epochDay: 0), minuteOfDay: 0, second: min(end, nextSessionCutLinearSecond(from: start, schedule: schedule))
        )
    }

    /// `"3:45–4:00 PM"`, and with both halves of the day `"11:30 AM–12:30 PM"`: from when to when a candle runs, so that nobody has to
    /// ask which of the two a time means. A candle of a minute or less has one time.
    public static func spanLabel(_ start: EasternWallTime, interval: BarInterval, schedule: SessionSchedule = .usEquities) -> String {
        guard let seconds = interval.durationSeconds, seconds > 60, interval.isIntraday else { return clockLabel(start, interval: interval) }
        let end = candleEnd(of: start, barSeconds: seconds, schedule: schedule)
        let (from, to) = (start.timeLabel, end.timeLabel)
        // To midnight the evening is said, or the span would seem to begin in the morning.
        let sharesHalf = from.suffix(3) == to.suffix(3) && end.minuteOfDay != 0
        return "\(sharesHalf ? String(from.dropLast(3)) : from)\u{2013}\(to)"
    }

    /// When candle `index` begins; behind the newest one, when it will. `nil` before the oldest.
    public static func candleStart(
        bars: [Bar], at index: Int, interval: BarInterval, schedule: SessionSchedule = .usEquities
    ) -> EasternWallTime? {
        guard index >= 0, !bars.isEmpty else { return nil }
        if index < bars.count { return EasternWallTime(date: bars[index].timestamp) }
        guard index - bars.count < 20_000 else { return nil }
        return CandleDays.of(bars, interval: interval, schedule: schedule).startsToCome(index - bars.count + 1).dropFirst(index - bars.count).first
    }

    // MARK: - The Axis

    /// The times, the lines of the days and the shaded sessions of the candles `from...to` of a chart that shows `part`.
    static func timeAxis(
        bars: [Bar], part: ChartPart, from: Int, to: Int, step: Double, plot: ChartBox, options: ChartFrameOptions
    ) -> TimeAxis {
        let interval = options.interval ?? bars[from].interval
        let days = CandleDays.of(bars, interval: interval, schedule: options.schedule)
        let toCome = options.namesTimesToCome ? days.startsToCome(max(0, min(20_000, Int(ceil(part.right)) - bars.count))) : []
        let drawing = AxisDrawing(bars: bars, days: days, toCome: toCome, part: part, from: from, to: to, step: step, plot: plot, interval: interval, options: options)
        return interval.isIntraday ? drawing.ofTheDay() : drawing.ofLongerCandles()
    }

    private struct AxisDrawing {
        let bars: [Bar]
        let days: CandleDays
        let toCome: [EasternWallTime]
        let part: ChartPart
        let from: Int
        let to: Int
        let step: Double
        let plot: ChartBox
        let interval: BarInterval
        let options: ChartFrameOptions

        private struct Tick {
            var index: Int
            var x: Double
            var label: String
            var isMajor: Bool
        }

        private var gap: Double { ChartGeometry.minTimeTickGap }

        /// The left edge of candle `index`.
        private func edge(_ index: Int) -> Double { plot.x + (Double(index) - part.left) * step }
        private func wall(_ index: Int) -> EasternWallTime { index < bars.count ? days.walls[index] : toCome[index - bars.count] }
        private func day(_ index: Int) -> TradeDate {
            if index < bars.count { return days.days[index] }
            return interval.isIntraday ? options.schedule.tradeDate(wallTime: toCome[index - bars.count]) : toCome[index - bars.count].calendarDate
        }

        private func dayText(_ day: TradeDate) -> String { options.customDayLabels[day.epochDay] ?? day.shortLabel }

        private func fits(_ tick: Tick) -> Bool {
            let inset = max(ChartGeometry.minTimeEdgeInset, Double(tick.label.count) * 3.3)
            return tick.x >= plot.minX + inset && tick.x <= plot.maxX - inset
        }

        /// The turns that get a label, from the newest back: each of `first`, and of the others what has room between them. It does not
        /// depend on what is in view, so the labels stand still under a chart that moves.
        private func labelled(_ turns: [Int], first: [Int], x: (Int) -> Double) -> [Int] {
            var kept: [Int] = []
            for turn in first.reversed() where kept.last.map({ x($0) - x(turn) >= gap }) ?? true { kept.append(turn) }
            let anchors = Array(kept.reversed())
            guard anchors.count < turns.count else { return anchors }
            var all: [Int] = []
            var next = anchors.count - 1
            for turn in turns.reversed() {
                if next >= 0, turn == anchors[next] {
                    all.append(turn)
                    next -= 1
                } else if (all.last.map { x($0) - x(turn) >= gap } ?? true), next < 0 || x(turn) - x(anchors[next]) >= gap {
                    all.append(turn)
                }
                if x(turn) < plot.minX - 400 { break }
            }
            return all.reversed()
        }

        private func finished(_ ticks: [Tick]) -> [TimeTick] {
            ticks.map { TimeTick(x: ChartGeometry.round1($0.x), label: $0.label, isMajor: $0.isMajor, barIndex: $0.index) }
        }

        // MARK: Candles of Minutes and Hours

        /// The days that have a line: all of them, or the first of each week, or the first of each month, as far as they are wide enough.
        private func turnsWithLine() -> [Int] {
            func width(_ turns: [Int], otherwise: Double) -> Double {
                guard turns.count > 1, let first = turns.first, let last = turns.last else { return otherwise }
                return Double(last - first) / Double(turns.count - 1) * step
            }
            let ofDay = width(days.turns, otherwise: .infinity)
            if ofDay >= ChartGeometry.narrowestDayWithLine { return days.turns }
            if width(days.weekTurns, otherwise: ofDay * 5) >= ChartGeometry.narrowestDayWithLine { return days.weekTurns }
            return width(days.monthTurns, otherwise: ofDay * 21) >= ChartGeometry.narrowestDayWithLine ? days.monthTurns : []
        }

        func ofTheDay() -> TimeAxis {
            var axis = TimeAxis()
            let lines = turnsWithLine()
            let named = labelled(days.turns, first: lines, x: edge)
            let namedOnes = Set(named)

            let every = ChartGeometry.intradayTickStridesSeconds.first {
                $0 >= days.barSeconds && Double($0) * step / Double(days.barSeconds) >= ($0 < 60 ? ChartGeometry.minSecondsTickGap : gap)
            } ?? 0
            func clock(_ wall: EasternWallTime) -> String {
                every < 60 ? KeelFormat.timeOfDay(minute: wall.minuteOfDay, second: wall.second) : ChartGeometry.shortClockLabel(minuteOfDay: wall.minuteOfDay)
            }
            func slot(_ wall: EasternWallTime, base: Int) -> Int {
                base + Int(floor(Double(wall.minuteOfDay * 60 + wall.second - base) / Double(every))) * every
            }

            // Past candles from the right to the left: the names of the days first, the times where they have room.
            var ticks: [Tick] = []
            let end = min(bars.count - 1, to + Int(ceil(200 / step)))
            var nextNamed = named.last { $0 <= end }.flatMap { named.firstIndex(of: $0) } ?? -1
            var nextX = named.first { $0 > end }.map(edge) ?? .infinity
            var index = end
            while index >= from {
                let x = edge(index)
                if nextNamed >= 0, index == named[nextNamed] {
                    ticks.append(Tick(index: index, x: x, label: dayText(days.days[index]), isMajor: true))
                    nextX = x
                    nextNamed -= 1
                } else if every > 0 {
                    let wall = days.walls[index]
                    let here = slot(wall, base: days.bases[index])
                    let isTime: Bool
                    if index > 0 {
                        // At a weekend a trade date has more than one day: the same hour of another day is another tick.
                        isTime = (here != slot(days.walls[index - 1], base: days.bases[index - 1])
                            || wall.calendarDate != days.walls[index - 1].calendarDate) && days.days[index] == days.days[index - 1]
                    } else {
                        isTime = here == wall.minuteOfDay * 60 + wall.second
                    }
                    if isTime, nextX - x >= gap, nextNamed < 0 || x - edge(named[nextNamed]) >= gap {
                        ticks.append(Tick(index: index, x: x, label: clock(wall), isMajor: false))
                        nextX = x
                    }
                }
                index -= 1
            }
            ticks.reverse()

            // The times to come from the left to the right; a day that begins goes before a time.
            var cuts: [TradeDate: [Int]] = [:]
            func base(_ wall: EasternWallTime) -> Int {
                let known = cuts[wall.calendarDate] ?? ChartGeometry.sessionCutMinutes(on: wall.calendarDate, schedule: options.schedule)
                cuts[wall.calendarDate] = known
                return CandleDays.base(of: wall, cuts: known, barSeconds: days.barSeconds)
            }
            for index in bars.count..<(bars.count + toCome.count) where index >= from {
                let (wall, before, x) = (wall(index), wall(index - 1), edge(index))
                let isTurn = day(index) != day(index - 1)
                guard isTurn || (every > 0 && (slot(wall, base: base(wall)) != slot(before, base: base(before)) || wall.calendarDate != before.calendarDate)) else {
                    continue
                }
                if isTurn { while let last = ticks.last, last.index >= bars.count, !last.isMajor, x - last.x < gap { ticks.removeLast() } }
                guard x - (ticks.last?.x ?? -.infinity) >= gap else { continue }
                ticks.append(Tick(index: index, x: x, label: isTurn ? dayText(day(index)) : clock(wall), isMajor: isTurn))
            }
            ticks = ticks.filter(fits)

            sayHalves(in: &ticks, every: every)
            // Whoever has gone back reads the day, or the year, at the left end (`A102`), and so does whoever sees another day than today.
            if let first = ticks.first {
                let today = options.today ?? days.days[bars.count - 1]
                let day = day(first.index)
                if day != today, !first.isMajor || day.year != today.year {
                    ticks[0].label = day.year == today.year ? dayText(day) : CandleDateWords.dateAndYear(day)
                    ticks[0].isMajor = true
                }
            }
            axis.ticks = finished(ticks)

            let labels = Dictionary(axis.ticks.map { ($0.barIndex, $0.label) }, uniquingKeysWith: { first, _ in first })
            axis.separators = lines.filter { $0 >= from && $0 <= to && edge($0) > plot.minX + 0.5 }.map {
                ChartDaySeparator(
                    x: ChartGeometry.round1(edge($0)), label: namedOnes.contains($0) ? labels[$0] ?? "" : "", tradeDate: days.days[$0]
                )
            }
            axis.bands = bands()
            return axis
        }

        /// The words for morning and evening stand on full hours. Where a session starts at another minute, no tick may fall on one: then
        /// the first time names its half of the day, and each one where another half begins.
        private func sayHalves(in ticks: inout [Tick], every: Int) {
            guard every >= 60 else { return }
            let times = ticks.indices.filter { !ticks[$0].isMajor }
            guard !times.contains(where: { wall(ticks[$0].index).minuteOfDay.isMultiple(of: 60) }) else { return }
            var half: Bool?
            for index in times {
                let isMorning = wall(ticks[index].index).minuteOfDay < 720
                if half != isMorning { ticks[index].label += isMorning ? " AM" : " PM" }
                half = isMorning
            }
        }

        /// Everything outside the regular session, one band for each run of candles, no wider than the plot.
        private func bands() -> [ChartSessionBand] {
            var bands: [ChartSessionBand] = []
            var start = from
            func close(at end: Int) {
                let session = days.sessions[start]
                guard session != .regular, session != .closed else { return }
                let left = ChartGeometry.round1(max(plot.minX, edge(start)))
                let right = ChartGeometry.round1(min(plot.maxX, edge(end + 1)))
                bands.append(ChartSessionBand(x: left, width: ChartGeometry.round1(right - left), session: session))
            }
            for index in from...to where days.sessions[index] != days.sessions[start] {
                close(at: index - 1)
                start = index
            }
            close(at: to)
            return bands
        }

        // MARK: Candles of a Day and Longer

        private func middle(_ index: Int) -> Double { edge(index) + step / 2 }

        func ofLongerCandles() -> TimeAxis {
            var chosen: [(index: Int, isMajor: Bool)] = []
            let named = labelled(days.turns, first: [], x: middle)
            let stride = max(1, Int(ceil(gap / max(1e-9, step))))
            let end = bars.count + toCome.count

            // Between two names every so many candles, counted from the older one, so that no label wanders under a chart that moves.
            func addTimes(after start: Int, before stop: Int, stopsAtName: Bool) {
                guard start < stop else { return }
                // Not from the first one of a long run that lies far to the left.
                let skipped = max(0, (from - 2 * stride - start) / stride)
                var index = start + (skipped + 1) * stride
                while index < stop, !stopsAtName || middle(stop) - middle(index) >= gap, index <= to + max(1, toCome.count) + 1 {
                    chosen.append((index, false))
                    index += stride
                }
            }
            if let first = named.first {
                if middle(first) - middle(0) >= gap { chosen.append((0, false)) }
                addTimes(after: 0, before: first, stopsAtName: true)
                for (place, name) in named.enumerated() {
                    chosen.append((name, true))
                    addTimes(after: name, before: place + 1 < named.count ? named[place + 1] : end, stopsAtName: place + 1 < named.count)
                }
            } else {
                chosen.append((0, false))
                addTimes(after: 0, before: end, stopsAtName: false)
            }

            var ticks: [Tick] = []
            var before: Int?
            for (index, isMajor) in chosen where index < end {
                defer { before = index }
                guard middle(index) >= plot.minX - 200, middle(index) <= plot.maxX else { continue }
                ticks.append(Tick(index: index, x: middle(index), label: label(index, before: before), isMajor: isMajor))
            }
            ticks = ticks.filter(fits)
            if let first = ticks.first, interval == .day1 || interval == .week1 {
                let yearOfNow = (options.today ?? days.days[bars.count - 1]).year
                // Another label tells the year of the first one when it names the same year or the next.
                let named = ticks.first { $0.label.wholeMatch(of: #/.*\d{4}/#) != nil }.map { day($0.index).year }
                if day(first.index).year != yearOfNow, (named ?? .max) > day(first.index).year + 1 { ticks[0].label = CandleDateWords.dateAndYear(day(first.index)) }
            }
            var axis = TimeAxis()
            axis.ticks = finished(ticks)
            return axis
        }

        private func label(_ index: Int, before: Int?) -> String {
            let date = wall(index).calendarDate
            switch interval {
            case .year1: return String(date.year)
            case .month1, .quarter1: return "\(CandleDateWords.monthName(date)) \(date.year)"
            default:
                // The first label of another year carries it: the month where the year has just begun, else the day.
                guard let before, wall(before).calendarDate.year != date.year else { return date.shortLabel }
                let isFirstOfYear = index > 0 && wall(index - 1).calendarDate.year != date.year
                return isFirstOfYear ? "\(CandleDateWords.monthName(date)) \(date.year)" : CandleDateWords.dateAndYear(date)
            }
        }
    }
}
