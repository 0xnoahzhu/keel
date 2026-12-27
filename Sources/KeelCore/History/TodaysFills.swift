import Foundation
import KeelDomain

/// A fill with its trade date and the time as the tab Filled shows it (`HOURS-SPEC.md` §1).
public struct FillRow: Sendable, Hashable, Codable, Identifiable {
    public let execution: OrderExecution
    public let tradeDate: TradeDate
    public let easternCalendarDate: TradeDate
    public let easternTimeLabel: String
    public let session: SessionKind

    /// `marketSchedule` names the sessions of a stock as the broker gives them.
    public init(_ execution: OrderExecution, marketSchedule: SessionSchedule = .usEquities) {
        let wall = EasternWallTime(date: execution.timestamp)
        let own = execution.contract.sessionSchedule()
        let schedule = own.profile == .usEquities ? marketSchedule : own
        self.execution = execution
        self.tradeDate = schedule.tradeDate(at: execution.timestamp)
        self.easternCalendarDate = wall.calendarDate
        self.easternTimeLabel = wall.timeLabel
        self.session = schedule.session(at: execution.timestamp)
    }

    public var id: String { execution.id }

    /// Wednesday 8:14 PM belongs to Thursday's trade date.
    public var isPriorEveningFill: Bool { easternCalendarDate != tradeDate }

    /// `"Wed 8:14 PM"` for a fill of the evening before, else `"12:48 PM"`.
    public var displayTimeLabel: String {
        isPriorEveningFill ? "\(easternCalendarDate.weekday.shortName) \(easternTimeLabel)" : easternTimeLabel
    }

    /// Why a fill of the evening stands under the next day.
    public var priorEveningExplanation: String? {
        guard isPriorEveningFill else { return nil }
        let fill = "This fill at \(easternCalendarDate.weekday.shortName) \(easternTimeLabel) ET belongs to the trade date \(tradeDate.label)"
        switch easternCalendarDate.weekday {
        case .sunday where WeekendTrading.ibkr.firstFriday.map({ easternCalendarDate < $0 }) == true:
            return "\(fill): a trade date starts at 6:00 PM on Sunday"
        case .friday, .saturday, .sunday:
            return "\(fill): the weekend from 8:00 PM on Friday counts to it"
        default:
            return "\(fill): a trade date starts at 8:00 PM the evening before"
        }
    }
}

/// The fills of one trade date with their sums. IB gives those since midnight in New York; after 8:00 PM they belong to two trade dates.
public struct TradeDayFillGroup: Sendable, Hashable, Codable, Identifiable {
    public let tradeDate: TradeDate
    public let rows: [FillRow]
    public let totalCommission: Double
    public let totalRealizedPnL: Double
    public let hasRealizedPnL: Bool

    init(tradeDate: TradeDate, rows: [FillRow]) {
        func cents(_ values: [Double]) -> Double {
            var sum = values.reduce(Decimal.zero) { $0 + (Decimal(string: String($1)) ?? 0) }
            var rounded = Decimal()
            NSDecimalRound(&rounded, &sum, 2, .plain)
            return NSDecimalNumber(decimal: rounded).doubleValue
        }
        let realized = rows.compactMap(\.execution.realizedPnL)
        self.tradeDate = tradeDate
        self.rows = rows
        totalCommission = cents(rows.compactMap(\.execution.commission))
        totalRealizedPnL = cents(realized)
        hasRealizedPnL = !realized.isEmpty
    }

    public var id: String { String(format: "%04d-%02d-%02d", tradeDate.year, tradeDate.month, tradeDate.day) }

    public var fills: [OrderExecution] { rows.map(\.execution) }

    /// The latest trade date first, and in it the latest fill.
    public static func groups(of executions: [OrderExecution], marketSchedule: SessionSchedule = .usEquities) -> [TradeDayFillGroup] {
        let rows = executions.map { FillRow($0, marketSchedule: marketSchedule) }.sorted {
            ($0.execution.timestamp, $0.id) > ($1.execution.timestamp, $1.id)
        }
        return Dictionary(grouping: rows, by: \.tradeDate).sorted { $0.key > $1.key }.map { TradeDayFillGroup(tradeDate: $0.key, rows: $0.value) }
    }
}

extension KeelStore {
    /// The calendar day in New York. The fills that IB gives begin with it, at midnight.
    var newYorkDay: TradeDate { EasternWallTime(date: clock.now).calendarDate }

    /// Whether the account at the moment on show is known: now, and in a replay from midnight in New York on. Before the first
    /// connection nobody has told anything about it (`G04`): neither "no positions" nor a sum of zero is true then.
    /// IB keeps no positions, orders and fills of earlier days (`docs/DECISIONS.md`, 2026-12-22).
    public var isPortfolioKnown: Bool {
        guard !isAwaitingFirstConnection else { return false }
        return !replayEngine.isReplaying || EasternWallTime(date: replayEngine.moment.timestamp).calendarDate >= newYorkDay
    }

    /// On an earlier day the lists of the account are one sentence, and there is nothing to preview; the same goes for a day
    /// without notifications, and for a history without trades.
    public var isPreviewPossible: Bool {
        if isBellPreviewActive { return true }
        return switch navigation.page {
        case .portfolio: isPortfolioKnown && !isAccountUnknownWithoutConnection
        case .history: !tradeHistory.rowSelections(localizer: localizer).isEmpty
        case .notifications: previewSelection != nil
        case .trade, .charts: true
        }
    }

    /// The fills of today, at the moment on show.
    var shownFills: [OrderExecution] {
        isPortfolioKnown ? todaysFills.filter { isKnownYet($0.timestamp) } : []
    }

    /// With those of the evening before that count to the running trade date: what the curve of the day is worked back with.
    var fillsOfRunningDay: [OrderExecution] {
        isPortfolioKnown ? liveExecutions.filter { isKnownYet($0.timestamp) } : []
    }

    /// Those of the calendar day. `liveExecutions` keeps the ones of the evening before too, as long as their trade date runs: the day's
    /// result and Realized today count from 8:00 PM.
    var todaysFills: [OrderExecution] {
        let day = newYorkDay
        return liveExecutions.filter { EasternWallTime(date: $0.timestamp).calendarDate >= day }
    }

    /// The fills of today on the page History, which a replay does not change (`A89`): it always shows all trades.
    var historyFills: [OrderExecution] { isAwaitingFirstConnection ? [] : liveExecutions }

    /// At midnight in New York IB begins its lists of fills and of ended orders anew. Keel asks for them again then, whether or
    /// not the trade date changes: that one begins at 8:00 PM. The same clock wait also wakes at a weekend session's start or end
    /// (`A198`) so Filled, Activity, Facts and the timeline redraw without a new fill arriving.
    func beginNewDayAtMidnight() {
        midnightTask?.cancel()
        midnightTask = Task { [weak self, clock] in
            while !Task.isCancelled {
                let now = clock.now
                let midnight = EasternWallTime(date: now).calendarDate.addingCalendarDays(1).easternDate(minuteOfDay: 0)
                let wakeAt = self?.nextWeekendEdge(after: now, before: midnight) ?? midnight
                do { try await clock.sleep(until: wakeAt) } catch { return }
                guard !Task.isCancelled, let self else { return }
                if self.clock.now >= midnight {
                    await self.readTodaysLists()
                } else {
                    self.replayEngine.updateLiveClock(date: self.liveMoment)
                    self.bumpVersion()
                }
            }
        }
    }

    private func nextWeekendEdge(after now: Date, before midnight: Date) -> Date? {
        let day = EasternWallTime(date: now).calendarDate
        let upcoming = marketSchedule.nextTradingDay(after: day)
        guard let weekend = marketSchedule.weekend(before: upcoming) else { return nil }
        return [weekend.start.toDate(), weekend.end.toDate()]
            .filter { $0 > now && $0 < midnight }
            .min()
    }

    /// The history has changed, or what is shown of it.
    func historyChanged() {
        if case .trade(let id) = selection, tradeHistory.trade(id) == nil { setSelection(nil) }
        settlePreviewSelection()
        notifyT16StateChanged()
    }

    /// The tab Filled.
    var shownFillGroups: [TradeDayFillGroup] { TradeDayFillGroup.groups(of: shownFills, marketSchedule: marketSchedule) }
}
