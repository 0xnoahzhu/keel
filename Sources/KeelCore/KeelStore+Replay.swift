import Foundation
import KeelDomain
import KeelStorage

// Day Replay out of what the store has: the bars of the market hub, today's fills, the imported trades and Keel's own
// messages (`PLAN.md` A17, A42).

extension MarketSurface {
    /// The replay bar of the Trade page, while it can be seen.
    static let replayBar = MarketSurface("trade.replayBar")
}

/// Answers `ReplayEngine` for one store. Everything is read without waiting; what is missing is `nil`, never a guess.
@MainActor
public final class ReplayHistorySource: ReplayDataSource {
    /// One-minute bars of a trade date: from 6:00 PM of the evening before a Monday to 8:00 PM.
    static let minutesOfTradeDate = 1_560
    private static let mostQuotedSymbols = 40

    private weak var store: KeelStore?
    private var indexes: [MarketBarSeriesKey: (stamp: Int, index: BarPriceIndex)] = [:]
    private var curve = ReplayCurveMemory()
    /// The same minute by minute, for the words at the pointer.
    private var minuteCurve = ReplayCurveMemory()
    /// The balance of the account beside its positions, and what it was worked out from: a trade, or another cash figure (`A110`).
    private var balance: (stamp: Int, value: Double)?
    private var evaluated: (stamp: Int, evaluation: PastAccountEvaluation, holdings: PastHoldings?)?
    private var quotes: (stamp: Int, values: [String: Quote]) = (0, [:])
    private var schedules: (stamp: Int, schedule: SessionSchedule)?
    private var events: (stamp: Int, values: [ReplayTimelineEvent])?

    init(store: KeelStore) {
        self.store = store
    }

    // MARK: - What Is Known

    /// Those since midnight in New York, and of the evening before what counts to the running trade date.
    private var fills: [OrderExecution] { store?.liveExecutions ?? [] }

    /// Trade dates with fills that IB gives: today, and after 8:00 PM the one that has begun. The account is worked back to midnight.
    private var knownDates: Set<TradeDate> {
        guard let store else { return [] }
        let schedule = SessionSchedule.usEquities
        return [schedule.tradeDate(at: midnight(store)), schedule.tradeDate(at: store.clock.now)]
    }

    private func midnight(_ store: KeelStore) -> Date { store.newYorkDay.easternDate(minuteOfDay: 0) }

    /// Changes with every fill, every midnight and every import.
    private var historyStamp: Int {
        var hasher = Hasher()
        hasher.combine(fills)
        hasher.combine(store?.newYorkDay)
        hasher.combine(store?.replayEngine.liveTradeDate)
        for position in store?.livePositions ?? [] {
            hasher.combine(position.contract.id)
            hasher.combine(position.quantity)
            hasher.combine(position.previousClose)
        }
        return hasher.finalize()
    }

    // MARK: - What Is Needed

    /// Every contract that is held or was traded today.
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
        if knownDates.contains(tradeDate) {
            for contract in accountContracts {
                needs.insert(.bars(minutesKey(contract, on: tradeDate), count: Self.minutesOfTradeDate))
            }
        }
        if let reference = scheduleContract {
            needs.insert(.pastSessions(reference, lastDays: max(35, today.calendarDays(from: tradeDate) * 5 / 7 + 3)))
        }
        return needs
    }

    /// What the line of today's P&L is made of, for a card about today (A117).
    func needsOfTodaysCourse() -> Set<MarketNeed> {
        guard let today = store?.replayEngine.liveTradeDate else { return [] }
        return dayNeeds(on: today, today: today).union(accountContracts.map { .closes(of: $0, before: today, today: today) })
    }

    /// The prices of today are asked for, and those of one contract at least have not come yet.
    var isTodaysCourseOnItsWay: Bool {
        guard let store, store.connectionState.isConnected, knownDates.contains(store.replayEngine.liveTradeDate) else { return false }
        return accountContracts.contains { contract in
            let reading = store.market.bars(minutesKey(contract, on: store.replayEngine.liveTradeDate))
            return reading.value == nil && reading.error == nil
        }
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
        if knownDates.contains(day) {
            for contract in accountContracts {
                needs.insert(.closes(of: contract, before: day, today: today))
            }
        }
        for contract in quotedContracts {
            needs.insert(.bars(minutesKey(contract, on: day), count: Self.minutesOfTradeDate))
            needs.insert(.closes(of: contract, before: day, today: today))
        }
        store.market.setNeeds(needs, for: .replay)
    }

    /// What the replay bar draws: the marks of the shown day and, today, its P&L so far.
    func updateBarNeeds(isVisible: Bool, showsTrack: Bool) {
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
        if showsTrack || !engine.moment.isLive, knownDates.contains(engine.shownTradeDate) {
            for contract in accountContracts {
                needs.insert(.closes(of: contract, before: engine.shownTradeDate, today: today))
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
        guard let store else { return nil }
        let candidates = [store.chartContract(forSymbol: store.navigation.activeSymbol)].compactMap { $0 }
            + quotedContracts + accountContracts
        return candidates.first { $0.kind == .stock || $0.kind == .etf }
    }

    public var replaySchedule: SessionSchedule {
        guard let store else { return .usEquities }
        let weekends = store.marketSchedule.weekendTrading
        guard let reference = scheduleContract, reference.kind == .stock || reference.kind == .etf else {
            return SessionSchedule.usEquities.applying(weekendTrading: weekends)
        }
        let answered = store.market.pastSessions(reference)
        var hasher = Hasher()
        hasher.combine(reference.id)
        hasher.combine(weekends)
        hasher.combine(answered.asOf)
        let stamp = hasher.finalize()
        if let schedules, schedules.stamp == stamp { return schedules.schedule }
        // The account's day is the stock market's; the contract only tells its past sessions.
        let schedule = SessionSchedule.usEquities.applying(weekendTrading: weekends).applyingPastSessions(answered.value)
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
        let barSchedule = key.contract.kind == .index ? store.chartSchedule(for: key.contract) : replaySchedule
        let index = BarPriceIndex(bars: bars, schedule: barSchedule, regularHoursOf: key.extendedHours ? nil : key.contract)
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
            // The figures of an invented account take no notice of commissions.
            countsCommissions: !(store.broker is any BrokerSampleHistory)
        )
    }

    private func snapshot(at moment: ReplayMoment) -> PastAccountSnapshot? { evaluation(at: moment)?.evaluation.snapshot }

    /// It stands as long as nothing is traded and no cash comes or goes.
    private func balance(of past: PastAccount, _ prices: (Contract, Date) -> Double?) -> Double? {
        var hasher = Hasher()
        hasher.combine(past.accountNow.accountId)
        hasher.combine(past.accountNow.cash)
        hasher.combine(past.executions.count)
        let named = past.accountNow.stockMarketValue + past.accountNow.optionMarketValue
        // IBKR's own values come with its net liquidation: after a trade they are right with the next account update at the latest.
        hasher.combine(named == 0 ? 0 : ((past.accountNow.netLiquidation - named) * 100).rounded())
        for position in past.positionsNow { hasher.combine([position.contract.id, "\(position.quantity)"]) }
        let stamp = hasher.finalize()
        if let balance, balance.stamp == stamp { return balance.value }
        balance = past.balanceNow(priceAt: prices).map { (stamp, $0) }
        return balance?.value
    }

    /// The account at the moment and, where a price is missing for it, what the fills alone say (`A108`).
    private func evaluation(at moment: ReplayMoment) -> (evaluation: PastAccountEvaluation, holdings: PastHoldings?)? {
        // Before midnight IB's fills are missing.
        guard let store, moment.timestamp >= midnight(store) else { return nil }
        var hasher = Hasher()
        hasher.combine(moment)
        hasher.combine(pricesStamp(on: moment.tradeDate))
        hasher.combine(store.liveAccount?.netLiquidation)
        let stamp = hasher.finalize()
        if let evaluated, evaluated.stamp == stamp { return (evaluated.evaluation, evaluated.holdings) }
        guard var past else { return nil }
        let prices = priceLookup(on: moment.tradeDate, moment: moment.timestamp)
        past.balance = balance(of: past, prices)
        let evaluation = past.evaluate(at: moment.timestamp, priceAt: prices)
        let holdings = evaluation.snapshot == nil ? past.holdings(at: moment.timestamp, priceAt: prices) : nil
        evaluated = (stamp, evaluation, holdings)
        return (evaluation, holdings)
    }

    /// Prices of `tradeDate` at `moment`, and the closes of the days before for every earlier instant.
    private func priceLookup(on tradeDate: TradeDate, moment: Date) -> (Contract, Date) -> Double? {
        { [self] contract, instant in
            instant == moment ? price(of: contract, at: instant, on: tradeDate) : close(of: contract, endedBy: instant)
        }
    }

    public func replayAccount(at moment: ReplayMoment) -> ReplayAccountPoint? {
        guard let account = snapshot(at: moment)?.account else {
            // Without every price there is no net liquidation and no day; what was realized stands in the fills.
            guard let holdings = evaluation(at: moment)?.holdings, let store else { return nil }
            return ReplayAccountPoint(
                dayOffset: moment.calendarDayOffset,
                minuteET: moment.calendarMinuteET,
                tradeDayOffset: moment.tradeDayOffset,
                timestamp: moment.timestamp,
                netLiquidation: .nan,
                dayPnL: .nan,
                realizedPnL: holdings.realizedPnL,
                isTradingDay: replaySchedule.isTradingDay(store.newYorkDay)
            )
        }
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
        let known = evaluation(at: moment)
        return known?.evaluation.snapshot?.positions ?? known?.holdings?.positions
    }

    public func replayDayPnLCurve(on tradeDate: TradeDate, minutes: [Int]) -> [Double?] {
        dayPnL(on: tradeDate, minutes: minutes, memory: \.curve)
    }

    public func replayDayPnLByMinute(on tradeDate: TradeDate, minutes: [Int]) -> [Double?] {
        dayPnL(on: tradeDate, minutes: minutes, memory: \.minuteCurve)
    }

    private func dayPnL(
        on tradeDate: TradeDate, minutes: [Int], memory: ReferenceWritableKeyPath<ReplayHistorySource, ReplayCurveMemory>
    ) -> [Double?] {
        guard let store, let past, past.isTradeDateKnown(tradeDate) else { return minutes.map { _ in nil } }
        let midnight = midnight(store)
        var hasher = Hasher()
        hasher.combine(tradeDate)
        hasher.combine(pricesStamp(on: nil))
        hasher.combine(past.schedule)
        let bars = Dictionary(uniqueKeysWithValues: accountContracts.map { ($0.id, store.market.bars(minutesKey($0, on: tradeDate)).value) })
        return self[keyPath: memory].curve(
            base: hasher.finalize(), bars: bars, minutes: minutes, instant: { tradeDate.easternDate(minuteOfDay: $0) },
            point: { instant in
                guard instant >= midnight else { return nil }
                return past.accountAt(instant, priceAt: priceLookup(on: tradeDate, moment: instant))?.dayPnL
            }
        )
    }

    /// IB's fills of the date. Those of the evening before count only until a statement has them.
    private func ibFills(on tradeDate: TradeDate) -> [OrderExecution] {
        guard let store else { return [] }
        let midnight = midnight(store), isImported = !store.tradeHistory.statementTrades(on: tradeDate).isEmpty
        return fills.filter {
            SessionSchedule.usEquities.tradeDate(at: $0.timestamp) == tradeDate && ($0.timestamp >= midnight || !isImported)
        }
    }

    /// The imported trades and uncovered kept fills of the date and, as far as it is today, IB's fills.
    public func replayTradeCount(on tradeDate: TradeDate) -> Int {
        guard let store else { return 0 }
        return importedTrades(on: tradeDate).count + (store.isPortfolioKnown && knownDates.contains(tradeDate)
            ? ibFills(on: tradeDate).count { store.isKnownYet($0.timestamp) } : 0)
    }

    /// Statement trades and uncovered kept fills of `tradeDate`, without fills already covered by live `ibFills`.
    private func importedTrades(on tradeDate: TradeDate) -> [RecordedTrade] {
        guard let store else { return [] }
        let live = knownDates.contains(tradeDate) && store.isPortfolioKnown ? ibFills(on: tradeDate) : []
        let midnight = midnight(store)
        let statements = store.tradeHistory.statementTrades(on: tradeDate).filter { live.isEmpty || $0.time < midnight }
        let liveIds = Set(live.map(\.fillId))
        let kept = store.tradeHistory.keptFills(on: tradeDate).filter { !liveIds.contains($0.fillId) }
        return TradeSums.joined(statements: statements, keptFills: kept).trades.sorted { ($0.time, $0.number) > ($1.time, $1.number) }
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
        let headlines = store.market.headlines(nil).value ?? []
        var hasher = Hasher()
        hasher.combine(tradeDate)
        hasher.combine(store.replayEngine.liveTradeDate)
        hasher.combine(fills)
        hasher.combine(store.tradeHistory.revision)
        hasher.combine(store.notificationEntries.map(\.item.id))
        hasher.combine(store.notificationEntries.map(\.item.interruptions))
        hasher.combine(store.liveCompletedOrders.map(\.id))
        hasher.combine(headlines.map(\.id))
        let stamp = hasher.finalize()
        if let events, events.stamp == stamp { return events.values }

        let today = store.replayEngine.liveTradeDate
        var found: [ReplayTimelineEvent] = []
        func add(
            _ timestamp: Date, _ kind: ReplayTimelineEventKind, _ symbol: String?, _ text: String, _ id: String
        ) {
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
        for fill in ibFills(on: tradeDate) {
            let verb = fill.side == .buy ? "Bought" : "Sold"
            let price = KeelFormat.price(fill.price, isOption: fill.contract.kind == .option)
            add(fill.timestamp, .fill, fill.contract.symbol, "\(verb) \(KeelFormat.quantity(fill.quantity)) \(fill.contract.displayLabel) @ \(price)", fill.id)
        }
        let words = HistoryWords(localizer: .english)
        for trade in importedTrades(on: tradeDate) {
            add(trade.time, .fill, trade.contract.symbol, words.sentence(trade), Self.markId(trade))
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

    public func replayInterruptions() -> [DateInterval] { store?.notificationEntries.flatMap(\.item.interruptions) ?? [] }

    func fill(_ id: String) -> OrderExecution? {
        fills.first { $0.id == id }
    }

    private static func markId(_ trade: RecordedTrade) -> String {
        "history-\(trade.time.timeIntervalSince1970)-\(HistoryWords(localizer: .english).sentence(trade))-\(trade.number)"
    }

    /// The imported trade that a mark stands for.
    func trade(of event: ReplayTimelineEvent) -> RecordedTrade? {
        guard event.referenceId.hasPrefix("history-") else { return nil }
        return importedTrades(on: SessionSchedule.usEquities.tradeDate(at: event.timestamp)).first { Self.markId($0) == event.referenceId }
    }

    private static let orderTypeWords = [
        "LMT": "limit", "MKT": "market", "STP": "stop", "STP LMT": "stop limit", "TRAIL": "trailing stop",
        "MOC": "market on close", "LOC": "limit on close"
    ]

    private static func cancelText(_ completed: CompletedOrder) -> String {
        let order = completed.order
        let price = (order.relevantLimitPrice ?? order.relevantStopPrice ?? order.relevantTriggerPrice)
            .map { " \(KeelFormat.price($0, isOption: completed.order.contract.kind == .option))" } ?? ""
        let type = orderTypeWords[order.orderType] ?? order.orderType
        return "\(completed.displayStatusText) \u{00B7} \(order.side.label) \(type)\(price) \u{00D7} \(KeelFormat.quantity(order.totalQuantity)) \(order.contract.symbol)"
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
    }

    /// Whether something of `timestamp` had happened at the moment on show: a replay shows nothing that came later.
    func isKnownYet(_ timestamp: Date) -> Bool {
        !replayEngine.isReplaying || timestamp <= replayEngine.moment.timestamp
    }

    /// What a mark of the timeline says, in the user's language. A headline stays as it was published.
    public func replayMarkText(_ pin: ReplayTimelineEventPin) -> (time: String, text: String) {
        let event = pin.event
        let shownClock = localizer.clock
        // At a weekend the time needs its day; in a non-NY zone any time on another local day needs its weekday too.
        let isAtWeekend = marketSchedule.session(at: event.timestamp) == .weekend
        let formattedClock: String
        if shownClock.isDefault {
            let day = isAtWeekend ? EasternWallTime(date: event.timestamp).calendarDate.weekday.shortName + " " : ""
            let clockText = "\(day)\(KeelFormat.timeOfDay(minute: event.minuteET)) ET"
            formattedClock = localizer.language == .english ? clockText : TradingPhrases(localizer: localizer, now: event.timestamp).line(clockText)
        } else {
            let td = marketSchedule.tradeDate(at: event.timestamp)
            let localWall = shownClock.wallTime(of: event.timestamp)
            let hm = shownClock.time(minute: localWall.minuteOfDay)
            let showWeekday = isAtWeekend || (!shownClock.isNewYork && localWall.date != td)
            let body = showWeekday ? "\(localizer.shortWeekday(localWall.date.weekday)) \(hm)" : hm
            formattedClock = shownClock.withZone(body, isChinese: localizer.isChinese)
        }
        if localizer.language == .english && shownClock.isDefault {
            return (formattedClock, event.text)
        }
        let phrases = TradingPhrases(localizer: localizer, now: event.timestamp)
        let text: String
        if event.kind == .news {
            text = event.text
        } else if let entry = notificationEntries.first(where: { $0.item.id == event.referenceId }) {
            text = engineText.title(of: entry.item)
        } else if localizer.language == .english {
            text = phrases.line(event.text)
        } else if let fill = replayHistorySource?.fill(event.referenceId) {
            text = localizer.string(fill.side == .buy ? "portfolio.bought" : "portfolio.sold")
                + " \(KeelFormat.quantity(fill.quantity)) \(phrases.contractLabel(fill.contract)) @ \(KeelFormat.price(fill.price, isOption: fill.contract.kind == .option))"
        } else if let trade = replayHistorySource?.trade(of: event) {
            text = HistoryWords(localizer: localizer).sentence(trade)
        } else if let completed = liveCompletedOrders.first(where: { $0.id == event.referenceId }) {
            let order = completed.order
            text = "\(phrases.reason(completed.displayStatusText)) \u{00B7} "
                + "\(phrases.title(of: OrderTicketViewModel.draft(for: order))) \u{00D7} \(KeelFormat.quantity(order.totalQuantity)) \(order.contract.symbol)"
        } else {
            text = phrases.line(phrases.withDays(ofContractsIn: event.text))
        }
        return (formattedClock, text)
    }

    /// The imported trade that a mark of the timeline stands for.
    func importedTrade(of event: ReplayTimelineEvent) -> RecordedTrade? { replayHistorySource?.trade(of: event) }

    var replayHistorySource: ReplayHistorySource? { replayEngine.source as? ReplayHistorySource }

    /// The lists, the strip and the chart ask for the prices of the replayed day of what they show now.
    internal func refreshReplayNeeds() {
        guard replayEngine.isReplaying else { return }
        replayHistorySource?.updateReplayNeeds()
    }

    /// The replay bar of the Trade page came into sight or went out of it.
    public func setReplayBarVisible(_ isVisible: Bool, showsTrack: Bool = true) {
        refreshReplayNeeds()
        replayHistorySource?.updateBarNeeds(isVisible: isVisible, showsTrack: showsTrack)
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

/// The series that every P&L of a past day takes the close of the day before from: the replay and the preview name the same figure.
extension MarketBarSeriesKey {
    /// IB has no daily bars of options: theirs are the half hours of the Regular session.
    static func closes(of contract: Contract) -> MarketBarSeriesKey {
        MarketBarSeriesKey(contract: contract, interval: contract.kind == .option ? .minute30 : .day1)
    }
}

extension MarketNeed {
    /// Half hours an option has on a day, to 4:15 PM: its prices of past days, as IB has no daily bars of options.
    private static let optionHalfHoursPerDay = 14

    static func closes(of contract: Contract, since first: TradeDate, today: TradeDate) -> MarketNeed {
        // Weekdays, so holidays are asked for once too often rather than too few.
        let weekdays = max(0, today.calendarDays(from: first)) * 5 / 7 + 3
        return .bars(.closes(of: contract), count: contract.kind == .option ? weekdays * optionHalfHoursPerDay : weekdays)
    }

    /// The closes from the week before `date` on, as far as its P&L needs them.
    static func closes(of contract: Contract, before date: TradeDate, today: TradeDate) -> MarketNeed {
        closes(of: contract, since: date.addingCalendarDays(-7), today: today)
    }
}
