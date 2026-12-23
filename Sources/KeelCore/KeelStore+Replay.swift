import Foundation
import KeelDomain
import KeelStorage

// Day Replay out of what the store has: the bars of the market hub, the fills of the ledger and Keel's own messages (`PLAN.md` A17).

extension MarketSurface {
    /// The replay bar of the Trade page, while it can be seen.
    static let replayBar = MarketSurface("trade.replayBar")
}

/// Answers `ReplayEngine` for one store. Everything is read without waiting; what is missing is `nil`, never a guess.
@MainActor
public final class ReplayHistorySource: ReplayDataSource {
    /// One-minute bars of a trade date: from 6:00 PM of the evening before a Monday to 8:00 PM.
    static let minutesOfTradeDate = 1_560
    private static let recentDays = 10
    private static let mostQuotedSymbols = 40

    private weak var store: KeelStore?
    private var fills: [OrderExecution] = []
    private var knownDates: Set<TradeDate> = []
    private var statementDates: Set<TradeDate> = []
    private var countsCommissions = true
    private var loadedRevision: UInt64?
    private var loadedTradeDate: TradeDate?
    private var loadTask: Task<Void, Never>?

    private var indexes: [MarketBarSeriesKey: (stamp: Int, index: BarPriceIndex)] = [:]
    private var dayPnLs: (stamp: Int, values: [TradeDate: Double]) = (0, [:])
    private var curve: (stamp: Int, values: [Double?])?
    private var evaluated: (stamp: Int, evaluation: PastAccountEvaluation)?
    private var quotes: (stamp: Int, values: [String: Quote]) = (0, [:])
    private var schedules: (stamp: Int, schedule: SessionSchedule)?
    private var events: (stamp: Int, values: [ReplayTimelineEvent])?

    init(store: KeelStore) {
        self.store = store
    }

    // MARK: - Fills and Known Days

    /// Puts the broker's answer for today and the past it brings along into the ledger, and reads the ledger.
    func start() async {
        guard let store else { return }
        if let past = await (store.broker as? any BrokerPastFills)?.pastFillRecord() {
            countsCommissions = past.countsCommissions
            await record(past, in: store.orderLedger)
        }
        await recordTodaysAnswer(store.liveExecutions, answeredAt: store.clock.now)
        await load()
    }

    private func record(_ past: PastFillRecord, in ledger: OrderLedger) async {
        for date in past.recordedTradeDates.sorted() {
            // The answer that closed the day came right after its end.
            let answeredAt = date.easternDate(minuteOfDay: TradeDate.rollMinuteET, second: 1)
            let recorded = past.recordedFills.filter { OrderLedger.tradeDate(for: $0.contract, at: $0.timestamp) == date }
            _ = try? await ledger.recordGatewayExecutions(recorded, coveredTradeDates: [date], answeredAt: answeredAt)
        }
        _ = try? await ledger.mergeStatementExecutions(past.statementFills, coveredTradeDates: past.statementTradeDates)
    }

    private func recordTodaysAnswer(_ executions: [OrderExecution], answeredAt: Date) async {
        guard let store else { return }
        let today = SessionSchedule.usEquities.tradeDate(at: answeredAt)
        _ = try? await store.orderLedger.recordGatewayExecutions(executions, coveredTradeDates: [today], answeredAt: answeredAt)
    }

    /// The trade date rolled at 8:00 PM: one more question closes the day that is over, and today's begins.
    func tradeDateRolled(from ended: TradeDate) {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self, let store = self.store, store.isStarted else { return }
            // The new trade date has begun, so the one that is over is the second of two days.
            let executions = await store.broker.executions(lastNDays: 2)
            let today = SessionSchedule.usEquities.tradeDate(at: store.clock.now)
            guard !Task.isCancelled else { return }
            _ = try? await store.orderLedger.recordGatewayExecutions(
                executions,
                coveredTradeDates: [ended, today],
                answeredAt: store.clock.now
            )
            await self.load()
            guard !Task.isCancelled else { return }
            self.loadTask = nil
            store.notifyT16StateChanged()
        }
    }

    private func load() async {
        guard let store else { return }
        let ledger = store.orderLedger
        let revision = ledger.revision
        let today = SessionSchedule.usEquities.tradeDate(at: store.clock.now)
        fills = (try? await ledger.allExecutions(currentTradeDate: today)) ?? []
        knownDates = (try? await ledger.knownTradeDates(currentTradeDate: today)) ?? []
        statementDates = (try? await ledger.statementTradeDates()) ?? []
        loadedRevision = max(revision, ledger.revision)
        loadedTradeDate = today
        updateReplayNeeds()
    }

    /// Reads the ledger again after a new fill or an imported statement.
    private func reloadIfChanged() {
        guard let store, let loadedRevision, loadTask == nil, store.orderLedger.revision != loadedRevision else { return }
        loadTask = Task { [weak self] in
            await self?.load()
            guard let self, !Task.isCancelled else { return }
            self.loadTask = nil
            self.store?.notifyT16StateChanged()
        }
    }

    /// Changes with every fill and every day that becomes known.
    private var historyStamp: Int {
        var hasher = Hasher()
        hasher.combine(loadedRevision)
        hasher.combine(loadedTradeDate)
        for position in store?.livePositions ?? [] {
            hasher.combine(position.contract.id)
            hasher.combine(position.quantity)
            hasher.combine(position.previousClose)
        }
        return hasher.finalize()
    }

    // MARK: - What Is Needed

    /// Every contract that was held or traded on the days the fills reach.
    private var accountContracts: [Contract] {
        guard let store else { return [] }
        var seen: Set<String> = []
        return (store.livePositions.map(\.contract) + fills.map(\.contract)).filter { seen.insert($0.id).inserted }
    }

    private func minutesKey(_ contract: Contract, on tradeDate: TradeDate) -> MarketBarSeriesKey {
        let isToday = tradeDate == store?.replayEngine.liveTradeDate
        return MarketBarSeriesKey(
            contract: contract,
            interval: .minute1,
            extendedHours: true,
            isLive: isToday,
            tradeDate: isToday ? nil : tradeDate
        )
    }

    private func dayNeeds(on tradeDate: TradeDate, today: TradeDate) -> Set<MarketNeed> {
        var needs: Set<MarketNeed> = [.headlines(symbol: nil, limit: 100)]
        for contract in accountContracts {
            needs.insert(.bars(minutesKey(contract, on: tradeDate), count: Self.minutesOfTradeDate))
        }
        if let reference = scheduleContract {
            needs.insert(.pastSessions(reference, lastDays: max(35, today.calendarDays(from: tradeDate) * 5 / 7 + 3)))
        }
        return needs
    }

    /// The whole window shows the replayed day: its lists, its strip and its positions. Without a replay nothing is needed.
    func updateReplayNeeds() {
        guard let store else { return }
        guard let day = store.replayEngine.state.tradeDate else {
            store.market.release(.replay)
            return
        }
        let today = store.replayEngine.liveTradeDate
        var needs = dayNeeds(on: day, today: today)
        for contract in accountContracts {
            needs.insert(.closes(of: contract, before: day, today: today))
        }
        for contract in quotedContracts {
            needs.insert(.bars(minutesKey(contract, on: day), count: Self.minutesOfTradeDate))
            needs.insert(.closes(of: contract, before: day, today: today))
        }
        store.market.setNeeds(needs, for: .replay)
    }

    /// What the replay bar draws: the P&L of the shown day so far, the last days and, while its calendar is open, a month.
    func updateBarNeeds(isVisible: Bool, showsTrack: Bool, showsCalendar: Bool) {
        guard let store else { return }
        guard isVisible else {
            store.market.release(.replayBar)
            return
        }
        let engine = store.replayEngine
        let today = engine.liveTradeDate
        // Folded away, the bar shows today's P&L, which IB gives, and the number of marks.
        var needs = showsTrack || !engine.moment.isLive
            ? dayNeeds(on: engine.shownTradeDate, today: today)
            : [.headlines(symbol: nil, limit: 100)]
        var first = today.addingCalendarDays(-Self.recentDays - 7)
        if showsCalendar {
            let month = engine.state.calendarMonth ?? ReplayCalendarMonth(of: today)
            // The grid begins with the last days of the month before.
            first = min(first, TradeDate(year: month.year, month: month.month, day: 1).addingCalendarDays(-14))
        }
        if showsTrack || showsCalendar || !engine.moment.isLive {
            for contract in accountContracts {
                needs.insert(.closes(of: contract, since: first, today: today))
            }
        }
        store.market.setNeeds(needs, for: .replayBar)
    }

    /// The symbols whose replayed price is on screen: the shown stock, the rows of the list in sight and the market strip.
    private var quotedContracts: [Contract] {
        guard let store else { return [] }
        var seen: Set<String> = []
        return ([store.navigation.activeSymbol] + store.settings.marketStripSymbols + store.listRowsInSight)
            .compactMap(store.chartContract(forSymbol:))
            .filter { seen.insert($0.id).inserted }
            .prefix(Self.mostQuotedSymbols)
            .map { $0 }
    }

    // MARK: - Hours

    private var scheduleContract: Contract? {
        store.flatMap { $0.chartContract(forSymbol: $0.navigation.activeSymbol) }
    }

    public var replaySchedule: SessionSchedule {
        guard let store, let reference = scheduleContract, reference.kind != .index else { return .usEquities }
        let answered = store.market.pastSessions(reference)
        var hasher = Hasher()
        hasher.combine(reference.id)
        hasher.combine(answered.asOf)
        let stamp = hasher.finalize()
        if let schedules, schedules.stamp == stamp { return schedules.schedule }
        // The account's day is the stock market's; the contract only tells its past sessions.
        let schedule = SessionSchedule.usEquities.applyingPastSessions(answered.value)
        schedules = (stamp, schedule)
        return schedule
    }

    // MARK: - Prices

    private func index(_ key: MarketBarSeriesKey) -> BarPriceIndex? {
        guard let store, case .ready(let bars, _) = store.market.bars(key) else { return nil }
        var hasher = Hasher()
        hasher.combine(bars.count)
        hasher.combine(bars.first?.timestamp)
        hasher.combine(bars.last)
        let stamp = hasher.finalize()
        if let cached = indexes[key], cached.stamp == stamp { return cached.index }
        let index = BarPriceIndex(bars: bars, schedule: replaySchedule, regularHoursOf: key.extendedHours ? nil : key.contract)
        if indexes.count > 200 { indexes.removeAll() }
        indexes[key] = (stamp, index)
        return index
    }

    /// The price at `instant` of `tradeDate`: from its minutes, or the last close when the contract had not traded that day.
    private func price(of contract: Contract, at instant: Date, on tradeDate: TradeDate) -> Double? {
        guard let minutes = index(minutesKey(contract, on: tradeDate)) else { return nil }
        // At the close of a past day it is the close of that day, as in the calendar; today's was read before it was over.
        if tradeDate != store?.replayEngine.liveTradeDate, let close = index(.closes(of: contract))?.close(endingAt: instant) { return close }
        return minutes.price(at: instant) ?? close(of: contract, endedBy: instant)
    }

    private func close(of contract: Contract, endedBy instant: Date) -> Double? {
        index(.closes(of: contract))?.lastClose(endedBy: instant)
    }

    /// Changes when bars of the account's contracts arrive or a new minute begins.
    private func pricesStamp(on tradeDate: TradeDate?) -> Int {
        var hasher = Hasher()
        hasher.combine(historyStamp)
        guard let store else { return hasher.finalize() }
        for contract in accountContracts {
            var keys: [MarketBarSeriesKey] = [.closes(of: contract)]
            if let tradeDate { keys.append(minutesKey(contract, on: tradeDate)) }
            for key in keys {
                let bars = store.market.bars(key).value
                hasher.combine(bars?.count)
                hasher.combine(bars?.last?.timestamp)
            }
        }
        return hasher.finalize()
    }

    // MARK: - Account and Positions

    private var past: PastAccount? {
        guard let store, let account = store.liveAccount else { return nil }
        return PastAccount(
            accountNow: account,
            positionsNow: store.livePositions,
            executions: fills,
            knownTradeDates: knownDates,
            now: store.clock.now,
            schedule: replaySchedule,
            countsCommissions: countsCommissions
        )
    }

    private func snapshot(at moment: ReplayMoment) -> PastAccountSnapshot? {
        reloadIfChanged()
        var hasher = Hasher()
        hasher.combine(moment)
        hasher.combine(pricesStamp(on: moment.tradeDate))
        hasher.combine(store?.liveAccount?.netLiquidation)
        let stamp = hasher.finalize()
        if let evaluated, evaluated.stamp == stamp { return evaluated.evaluation.snapshot }
        guard let past else { return nil }
        let evaluation = past.evaluate(at: moment.timestamp, priceAt: priceLookup(on: moment.tradeDate, moment: moment.timestamp))
        evaluated = (stamp, evaluation)
        return evaluation.snapshot
    }

    /// Prices of `tradeDate` at `moment`, and the closes of the days before for every earlier instant.
    private func priceLookup(on tradeDate: TradeDate, moment: Date) -> (Contract, Date) -> Double? {
        { [self] contract, instant in
            instant == moment ? price(of: contract, at: instant, on: tradeDate) : close(of: contract, endedBy: instant)
        }
    }

    public func replayAccount(at moment: ReplayMoment) -> ReplayAccountPoint? {
        guard let account = snapshot(at: moment)?.account else { return nil }
        return ReplayAccountPoint(
            dayOffset: moment.calendarDayOffset,
            minuteET: moment.calendarMinuteET,
            tradeDayOffset: moment.tradeDayOffset,
            timestamp: moment.timestamp,
            netLiquidation: account.netLiquidation,
            dayPnL: account.dayPnL,
            realizedPnL: account.realizedPnL,
            isTradingDay: account.isTradingDay
        )
    }

    public func replayPositions(at moment: ReplayMoment) -> [Position]? {
        snapshot(at: moment)?.positions
    }

    public func replayDayPnL(on tradeDate: TradeDate) -> Double? {
        guard let store else { return nil }
        reloadIfChanged()
        if tradeDate == store.replayEngine.liveTradeDate {
            return store.liveAccountPnL?.dayPnL ?? store.liveAccount?.dayPnL
        }
        let stamp = pricesStamp(on: nil)
        if dayPnLs.stamp != stamp { dayPnLs = (stamp, [:]) }
        if let known = dayPnLs.values[tradeDate] { return known }
        let value = past?.dayPnL(on: tradeDate) { contract, instant in
            self.close(of: contract, endedBy: instant)
        }
        if let value { dayPnLs.values[tradeDate] = value }
        return value
    }

    public func replayDayPnLCurve(on tradeDate: TradeDate, minutes: [Int]) -> [Double?] {
        reloadIfChanged()
        var hasher = Hasher()
        hasher.combine(tradeDate)
        hasher.combine(minutes)
        hasher.combine(pricesStamp(on: tradeDate))
        let stamp = hasher.finalize()
        if let curve, curve.stamp == stamp { return curve.values }
        guard let past, past.isTradeDateKnown(tradeDate) else { return minutes.map { _ in nil } }
        let values = minutes.map { minute -> Double? in
            let instant = tradeDate.easternDate(minuteOfDay: minute)
            return past.accountAt(instant, priceAt: priceLookup(on: tradeDate, moment: instant))?.dayPnL
        }
        curve = (stamp, values)
        return values
    }

    public func replayDaySource(of tradeDate: TradeDate) -> DataSourceTag? {
        guard tradeDate != store?.replayEngine.liveTradeDate else { return .ibGateway }
        if statementDates.contains(tradeDate) { return .ibStatement }
        return knownDates.contains(tradeDate) ? .recordedByKeel : nil
    }

    // MARK: - Quotes

    public func replayQuote(symbol: String, at moment: ReplayMoment) -> Quote? {
        guard let store, let contract = store.chartContract(forSymbol: symbol) else { return nil }
        let minutesKey = minutesKey(contract, on: moment.tradeDate)
        guard case .ready(let bars, let asOf) = store.market.bars(minutesKey) else { return nil }
        let closes = store.market.bars(.closes(of: contract))
        var hasher = Hasher()
        hasher.combine(moment)
        let stamp = hasher.finalize()
        if quotes.stamp != stamp { quotes = (stamp, [:]) }
        hasher.combine(asOf)
        hasher.combine(bars.count)
        hasher.combine(closes.asOf)
        let id = "\(contract.id)|\(hasher.finalize())"
        if let known = quotes.values[id] { return known }
        let schedule = store.chartSchedule(for: contract)
        let decimals = contract.minTick < 0.009 ? 4 : 2
        guard let last = price(of: contract, at: moment.timestamp, on: moment.tradeDate) else { return nil }
        let priorDay = schedule.previousTradingDay(before: moment.tradeDate)
        let previousClose = close(of: contract, endedBy: priorDay.easternDate(minuteOfDay: TradeDate.rollMinuteET - 1))
        let stats = BarStatistics.dayStats(
            bars: bars,
            tradeDate: moment.tradeDate,
            upTo: moment.timestamp,
            previousClose: previousClose,
            schedule: schedule,
            decimals: decimals
        )
        let quote = Quote(
            symbol: contract.symbol,
            last: last,
            // IB's bars say nothing about the bid and the ask of that minute.
            lastSize: nil,
            bid: nil,
            ask: nil,
            bidSize: nil,
            askSize: nil,
            open: stats?.open,
            high: stats.map { max($0.high, last) },
            low: stats.map { min($0.low, last) },
            previousClose: previousClose,
            vwap: stats?.vwap,
            volume: stats?.volume,
            isHalted: false,
            tickDirection: 0,
            feedKind: .live,
            lastTradeTimestamp: moment.timestamp
        )
        quotes.values[id] = quote
        return quote
    }

    // MARK: - Marks

    public func replayEvents(on tradeDate: TradeDate) -> [ReplayTimelineEvent] {
        guard let store else { return [] }
        reloadIfChanged()
        let headlines = store.market.headlines(nil).value ?? []
        var hasher = Hasher()
        hasher.combine(tradeDate)
        hasher.combine(store.replayEngine.liveTradeDate)
        hasher.combine(loadedRevision)
        hasher.combine(store.notificationEntries.map(\.item.id))
        hasher.combine(store.liveCompletedOrders.map(\.id))
        hasher.combine(headlines.map(\.id))
        let stamp = hasher.finalize()
        if let events, events.stamp == stamp { return events.values }

        let today = store.replayEngine.liveTradeDate
        var found: [ReplayTimelineEvent] = []
        func add(_ timestamp: Date, _ kind: ReplayTimelineEventKind, _ symbol: String?, _ text: String, _ id: String) {
            guard SessionSchedule.usEquities.tradeDate(at: timestamp) == tradeDate else { return }
            let wall = EasternWallTime(date: timestamp)
            found.append(ReplayTimelineEvent(
                dayOffset: wall.calendarDate.calendarDays(from: today),
                minuteET: wall.minuteOfDay,
                timestamp: timestamp,
                kind: kind,
                symbol: symbol,
                text: text,
                referenceId: id
            ))
        }
        for fill in fills {
            let verb = fill.side == .buy ? "Bought" : "Sold"
            let price = KeelFormat.decimal(fill.price, decimals: 2)
            add(fill.timestamp, .fill, fill.contract.symbol, "\(verb) \(fill.quantity) \(fill.contract.displayLabel) @ \(price)", fill.id)
        }
        // IB names cancelled orders of today only.
        for completed in store.liveCompletedOrders where completed.outcome == .cancelled && tradeDate == today {
            guard let time = completed.completedAt else { continue }
            add(time, .cancel, completed.order.contract.symbol, Self.cancelText(completed), completed.id)
        }
        for entry in store.notificationEntries {
            let item = entry.item
            switch item.kind {
            case .reject, .order: add(item.timestamp, .order, item.symbol, item.title, item.id)
            case .priceAlert, .optionRisk: add(item.timestamp, .alert, item.symbol, item.title, item.id)
            case .connection, .system: add(item.timestamp, .connection, item.symbol, item.title, item.id)
            case .fill: break
            }
        }
        for headline in headlines {
            add(headline.timestamp, .news, headline.relatedSymbols.first, headline.headline, headline.id)
        }
        let sorted = found.enumerated().sorted { lhs, rhs in
            let left = (lhs.element.dayOffset, lhs.element.minuteET, lhs.offset)
            return left < (rhs.element.dayOffset, rhs.element.minuteET, rhs.offset)
        }.map(\.element)
        events = (stamp, sorted)
        return sorted
    }

    func fill(_ id: String) -> OrderExecution? {
        fills.first { $0.id == id }
    }

    private static let orderTypeWords = [
        "LMT": "limit", "MKT": "market", "STP": "stop", "STP LMT": "stop limit", "TRAIL": "trailing stop",
        "MOC": "market on close", "LOC": "limit on close"
    ]

    private static func cancelText(_ completed: CompletedOrder) -> String {
        let order = completed.order
        let price = (order.relevantLimitPrice ?? order.relevantStopPrice ?? order.relevantTriggerPrice)
            .map { " \(KeelFormat.decimal($0, decimals: 2))" } ?? ""
        let type = orderTypeWords[order.orderType] ?? order.orderType
        return "\(completed.statusText) \u{00B7} \(order.side.label) \(type)\(price) \u{00D7} \(order.totalQuantity) \(order.contract.symbol)"
    }
}

extension KeelStore {
    /// Connects the replay with the bars and fills of this store, once.
    internal func connectReplaySource() {
        guard replayEngine.source == nil else { return }
        let source = ReplayHistorySource(store: self)
        replayEngine.source = source
        replayEngine.onTradeDateChange = { [weak self, weak source] in
            source?.updateReplayNeeds()
            self?.refreshTradeChartNeeds()
        }
        replayEngine.onLiveTradeDateChange = { [weak source] ended in source?.tradeDateRolled(from: ended) }
    }

    /// Whether something of `timestamp` had happened at the moment on show: a replay shows nothing that came later.
    func isKnownYet(_ timestamp: Date) -> Bool {
        !replayEngine.isReplaying || timestamp <= replayEngine.moment.timestamp
    }

    /// What a mark of the timeline says, in the user's language. A headline stays as it was published.
    public func replayMarkText(_ pin: ReplayTimelineEventPin) -> (time: String, text: String) {
        let event = pin.event
        let clockText = "\(KeelFormat.timeOfDay(minute: event.minuteET)) ET"
        guard localizer.language != .english else { return (clockText, event.text) }
        let phrases = TradingPhrases(localizer: localizer, now: event.timestamp)
        let text: String
        if event.kind == .news {
            text = event.text
        } else if let entry = notificationEntries.first(where: { $0.item.id == event.referenceId }) {
            text = engineText.title(of: entry.item)
        } else if let fill = replayHistorySource?.fill(event.referenceId) {
            text = localizer.string(fill.side == .buy ? "portfolio.bought" : "portfolio.sold")
                + " \(fill.quantity) \(phrases.contractLabel(fill.contract)) @ \(KeelFormat.decimal(fill.price, decimals: 2))"
        } else if let completed = liveCompletedOrders.first(where: { $0.id == event.referenceId }) {
            let order = completed.order
            text = "\(phrases.line(completed.statusText)) \u{00B7} "
                + "\(phrases.title(of: OrderTicketViewModel.draft(for: order))) \u{00D7} \(order.totalQuantity) \(order.contract.symbol)"
        } else {
            text = phrases.line(phrases.withDays(ofContractsIn: event.text))
        }
        return (phrases.line(clockText), text)
    }

    /// Reads the fills of the past days; called once the broker answered.
    internal func loadReplayHistory() async {
        await replayHistorySource?.start()
    }

    private var replayHistorySource: ReplayHistorySource? { replayEngine.source as? ReplayHistorySource }

    /// The lists, the strip and the chart ask for the prices of the replayed day of what they show now.
    internal func refreshReplayNeeds() {
        guard replayEngine.isReplaying else { return }
        replayHistorySource?.updateReplayNeeds()
    }

    /// The replay bar of the Trade page came into sight, went out of it, or opened its calendar.
    public func setReplayBarVisible(_ isVisible: Bool, showsTrack: Bool = true, showsCalendar: Bool = false) {
        refreshReplayNeeds()
        replayHistorySource?.updateBarNeeds(isVisible: isVisible, showsTrack: showsTrack, showsCalendar: showsCalendar)
    }
}

extension SessionSchedule {
    /// This schedule with the sessions the broker gave for past days, from the first of them to the last.
    func applyingPastSessions(_ days: [HistoricalDaySchedule]?) -> SessionSchedule {
        guard let days, let first = days.map(\.tradeDate).min(), let last = days.map(\.tradeDate).max() else { return self }
        return applyingHistoricalSchedule(days: days, coveredRange: first...last)
    }
}

// MARK: - The Closes of the Trading Days

/// The series that every P&L of a past day takes the close of the day before from: the replay, the calendar and the preview name the same figure.
extension MarketBarSeriesKey {
    /// IB has no daily bars of options: theirs are the hours of the Regular session.
    static func closes(of contract: Contract) -> MarketBarSeriesKey {
        MarketBarSeriesKey(contract: contract, interval: contract.kind == .option ? .hour1 : .day1)
    }
}

extension MarketNeed {
    /// Hourly bars an option has on a day: its prices of past days, as IB has no daily bars of options.
    private static let optionHoursPerDay = 7

    static func closes(of contract: Contract, since first: TradeDate, today: TradeDate) -> MarketNeed {
        // Weekdays, so holidays are asked for once too often rather than too few.
        let weekdays = max(0, today.calendarDays(from: first)) * 5 / 7 + 3
        return .bars(.closes(of: contract), count: contract.kind == .option ? weekdays * optionHoursPerDay : weekdays)
    }

    /// The closes from the week before `date` on, as far as its P&L needs them.
    static func closes(of contract: Contract, before date: TradeDate, today: TradeDate) -> MarketNeed {
        closes(of: contract, since: date.addingCalendarDays(-7), today: today)
    }
}
