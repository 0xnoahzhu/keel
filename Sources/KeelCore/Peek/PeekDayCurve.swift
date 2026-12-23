import Foundation
import KeelDomain

// MARK: - The P&L of One Trade Date

/// The day P&L of the account over one trade date, computed from the positions and fills Keel has and the prices of IB.
internal struct PeekDayCurve: Sendable {
    let sessions: [TradeDaySession]
    /// First and last moment of the trade date.
    let start: Date
    let end: Date
    /// The curve, a point every five minutes. Empty while it cannot be computed.
    let points: [(moment: Date, dayPnL: Double)]
    /// The figure at the close of the Regular session.
    let closePnL: Double?
    /// Every fill from that day until now is on record.
    let isKnown: Bool
    /// Why there is no curve; `nil` when there is one.
    let statusText: String?

    /// The curve at `moment`, straight between two points.
    func pnl(at moment: Date) -> Double? {
        guard let first = points.first, let last = points.last else { return nil }
        guard moment > first.moment else { return first.dayPnL }
        guard moment < last.moment, let next = points.firstIndex(where: { $0.moment >= moment }), next > 0 else { return last.dayPnL }
        let from = points[next - 1], to = points[next]
        let span = to.moment.timeIntervalSince(from.moment)
        guard span > 0 else { return to.dayPnL }
        return from.dayPnL + (to.dayPnL - from.dayPnL) * moment.timeIntervalSince(from.moment) / span
    }
}

/// What is held and on record now: the P&L of a past day is computed back from here, also in a replay.
internal struct PeekPresentAccount: Sendable {
    let account: AccountFigures?
    let positions: [Position]
    let executions: [OrderExecution]
    /// `nil` as long as the record has not been read.
    let knownTradeDates: Set<TradeDate>?
    let contracts: [Contract]
    let now: Date
}

extension PeekBuildContext {
    func dayCurve(_ date: TradeDate) -> PeekDayCurve {
        let schedule = clock.schedule
        let sessions = TradingCalendar(schedule: schedule, fixedNow: present.now).sessions(of: date)
        let start = sessions.first?.start.toDate() ?? date.easternDate(minuteOfDay: -240)
        let end = sessions.last?.end.toDate() ?? date.easternDate(minuteOfDay: 1_200)

        func curve(_ points: [(moment: Date, dayPnL: Double)] = [], close: Double? = nil, isKnown: Bool = true, status: String?) -> PeekDayCurve {
            PeekDayCurve(sessions: sessions, start: start, end: end, points: points, closePnL: close, isKnown: isKnown, statusText: status)
        }

        guard let account = present.account, let known = present.knownTradeDates else {
            return curve(status: phraseBook.waitingHistory)
        }
        let past = PastAccount(
            accountNow: account,
            positionsNow: present.positions,
            executions: present.executions,
            knownTradeDates: known,
            now: present.now,
            schedule: schedule
        )
        guard past.isTradeDateKnown(date) else {
            return curve(isKnown: false, status: localizer.string("peek.day.unknown"))
        }

        var prices: [String: PeekContractPrices] = [:]
        for contract in present.contracts {
            let day = market.bars(date == clock.tradeDate ? .today : .day(date), of: contract)
            let closes = market.closes(of: contract)
            if let error = day.error ?? closes.error {
                return curve(status: localizer.refusalSentence(error, now: present.now))
            }
            guard let dayBars = day.value, let closeBars = closes.value else {
                return curve(status: phraseBook.waitingHistory)
            }
            prices[contract.id] = PeekContractPrices(
                date: date,
                dayBars: dayBars,
                dayCloses: BarPriceIndex(bars: closeBars, schedule: schedule, regularHoursOf: contract),
                isPast: date < schedule.tradeDate(at: present.now),
                schedule: schedule
            )
        }

        // The last minute belongs to this trade date; the next one begins at its end.
        let last = min(end.addingTimeInterval(-60), clock.timestamp, present.now)
        func pnl(at moment: Date) -> Double? {
            past.evaluate(at: moment) { contract, asked in prices[contract.id]?.price(at: asked) }.snapshot?.account.dayPnL
        }
        var points: [(moment: Date, dayPnL: Double)] = []
        var moment = start
        while moment < last {
            if let value = pnl(at: moment) { points.append((moment, value)) }
            moment = moment.addingTimeInterval(300)
        }
        if let value = pnl(at: last) { points.append((last, value)) }
        guard !points.isEmpty else {
            return curve(status: localizer.string("peek.chart.noBars"))
        }
        let close = date.easternDate(minuteOfDay: clock.closeMinuteET(on: date))
        return curve(points, close: close <= last ? pnl(at: close) : nil, status: nil)
    }
}

/// The prices of one contract over one trade date: before its first trade, the close before.
private struct PeekContractPrices {
    private let ends: [Date]
    private let closes: [Double]
    private let dayCloses: BarPriceIndex
    private let isPast: Bool

    init(date: TradeDate, dayBars: [Bar], dayCloses: BarPriceIndex, isPast: Bool, schedule: SessionSchedule) {
        let bars = dayBars.filter { schedule.tradeDate(at: $0.timestamp) == date }.sorted { $0.timestamp < $1.timestamp }
        let lastMinute = date.easternDate(minuteOfDay: 1_199)
        // The bar that ends with the trade date counts for its last minute.
        ends = bars.map { min($0.timestamp.addingTimeInterval(300), lastMinute) }
        closes = bars.map(\.close)
        self.dayCloses = dayCloses
        self.isPast = isPast
    }

    func price(at moment: Date) -> Double? {
        // At the close of a past day it is the close of that day, as in the replay and the calendar.
        if isPast, let close = dayCloses.close(endingAt: moment) { return close }
        // The last bar that had ended by then.
        var low = 0, high = ends.count
        while low < high {
            let middle = (low + high) / 2
            if ends[middle] <= moment { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? closes[low - 1] : dayCloses.lastClose(endedBy: moment)
    }
}
