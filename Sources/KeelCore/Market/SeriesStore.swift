import Foundation
import KeelDomain

/// Bounded in-memory time-series and trade-print cache owned by `MarketHub` (`PLAN.md` T27).
///
/// - Retains every needed bar series plus up to `maxUnneededSeries` (`60`) least-recently-used unneeded series.
/// - Joins older paged bars without gaps or duplicate timestamps (`loadOlder`).
/// - Applies `liveBarUpdated` events (replacing or appending the latest bar) and moves the last point
///   of non-live current series (`isLive == false && tradeDate == nil`) along with live quotes.
/// - Retains up to `maxTradesPerContract` (`500`) newest trade prints per `Contract.id`.
@MainActor
public final class SeriesStore {
    private struct SeriesRecord {
        var key: MarketBarSeriesKey { didSet { contractId = key.contract.id } }
        /// The id of the contract, which is put together each time that a contract is asked for it.
        private(set) var contractId: String
        var reading: MarketReading<[Bar]>
        var isNeeded: Bool
        var hasReachedEarliestHistory: Bool
        var lastTouchedSequence: UInt64
        /// Finished candles that are there before the answer is. Between their end and now some are missing (`A43`).
        var kept: [Bar] = []
        /// From here on `kept` was put together from candles of a day (`A205`).
        var madeOfDaysFrom: Date?
        /// When the broker answered with the end of `reading`; what came later was built from single updates.
        var answeredAt: Date?
        /// When the last candle came, or moved (`A110`).
        var cameAt: Date?
        /// Permanent refusal received while asking for older bars (e.g. `321` / `10314`), held until key/session reset.
        var olderRefusal: (earliest: Date, error: BrokerError)? = nil

        init(
            key: MarketBarSeriesKey,
            reading: MarketReading<[Bar]>,
            isNeeded: Bool,
            hasReachedEarliestHistory: Bool,
            lastTouchedSequence: UInt64,
            kept: [Bar] = [],
            answeredAt: Date? = nil,
            cameAt: Date? = nil
        ) {
            self.key = key
            self.contractId = key.contract.id
            self.reading = reading
            self.isNeeded = isNeeded
            self.hasReachedEarliestHistory = hasReachedEarliestHistory
            self.lastTouchedSequence = lastTouchedSequence
            self.kept = kept
            self.answeredAt = answeredAt
            self.cameAt = cameAt
        }
    }

    private struct TradeTapeRecord {
        var prints: [TradePrint]
        var lastUpdatedAt: Date?
        var refusal: BrokerError?
        var lastTouchedSequence: UInt64 = 0
    }

    public private(set) var maxUnneededSeries: Int
    public private(set) var maxTradesPerContract: Int
    public private(set) var maxTrackedTradeContracts: Int

    private var seriesByKey: [MarketBarSeriesKey: SeriesRecord] = [:]
    /// Index of current non-live series keys (`!key.isLive && key.tradeDate == nil`) by `Contract.id` for `O(1)` quote updates.
    private var nonLiveKeysByContractId: [String: Set<MarketBarSeriesKey>] = [:]
    private var tradesByContractId: [String: TradeTapeRecord] = [:]
    private var touchCounter: UInt64 = 0

    public init(
        maxUnneededSeries: Int = 60,
        maxTradesPerContract: Int = 500,
        maxTrackedTradeContracts: Int = 80
    ) {
        self.maxUnneededSeries = max(0, maxUnneededSeries)
        self.maxTradesPerContract = max(1, maxTradesPerContract)
        self.maxTrackedTradeContracts = max(1, maxTrackedTradeContracts)
    }

    private func indexSeries(_ key: MarketBarSeriesKey, contractId: String) {
        guard !key.isLive, key.tradeDate == nil else { return }
        nonLiveKeysByContractId[contractId, default: []].insert(key)
    }

    private func unindexSeries(_ key: MarketBarSeriesKey, contractId: String) {
        guard !key.isLive, key.tradeDate == nil else { return }
        guard var set = nonLiveKeysByContractId[contractId] else { return }
        set.remove(key)
        nonLiveKeysByContractId[contractId] = set.isEmpty ? nil : set
    }

    // MARK: - Bar Series Lifecycle & Reading

    /// Total number of bar series currently held in memory (needed + unneeded).
    public var totalSeriesCount: Int {
        seriesByKey.count
    }

    /// Number of bar series currently held in memory that no surface needs right now.
    public var unneededSeriesCount: Int {
        seriesByKey.values.reduce(0) { $0 + ($1.isNeeded ? 0 : 1) }
    }

    /// Synchronous reading for `key` (never starts a fetch; returns `.waiting` when unknown).
    public func reading(for key: MarketBarSeriesKey) -> MarketReading<[Bar]> {
        seriesByKey[key]?.reading ?? .waiting
    }

    /// The finished candles of a series whose answer has not come; empty as soon as `reading(for:)` has it.
    public func keptBars(for key: MarketBarSeriesKey) -> [Bar] {
        guard let record = seriesByKey[key], !record.reading.isReady else { return [] }
        return record.kept
    }

    /// Whether the last of the candles that stand there for an answer was put together from candles of a day (`A205`).
    func endsWithDays(_ key: MarketBarSeriesKey) -> Bool {
        guard let record = seriesByKey[key], !record.reading.isReady, let from = record.madeOfDaysFrom else { return false }
        return record.kept.last.map { $0.timestamp >= from } ?? false
    }

    /// What can be shown until the answer comes. A tile and a preview want the same candles, one with and one without the live end:
    /// what came for one serves the other (`REH-P14`).
    func barsBeforeTheAnswer(for key: MarketBarSeriesKey) -> [Bar] {
        let kept = keptBars(for: key)
        guard let there = answerOfTheOther(key), let end = there.last?.timestamp,
              end > (kept.last?.timestamp ?? .distantPast) else { return kept }
        return there
    }

    /// The answer that came for the same candles with, or without, the live end, while `key` waits for its own.
    func answerOfTheOther(_ key: MarketBarSeriesKey) -> [Bar]? {
        guard key.tradeDate == nil, reading(for: key).isWaiting else { return nil }
        return reading(for: MarketBarSeriesKey(
            contract: key.contract, interval: key.interval, extendedHours: key.extendedHours, isLive: !key.isLive
        )).value
    }

    /// Shows `bars` until the answer comes. `false` when there is one already.
    /// Those from `madeOfDaysFrom` on were put together from candles of a day.
    func storeKept(_ bars: [Bar], madeOfDaysFrom: Date? = nil, for key: MarketBarSeriesKey) -> Bool {
        guard var record = seriesByKey[key], !record.reading.isReady else { return false }
        // The disk has finished trade dates only. What was on show before a silence reaches farther: today's candles stay (`A82`).
        var kept = bars
        var madeOfDaysFrom = madeOfDaysFrom
        if let end = record.kept.last?.timestamp, end > (bars.last?.timestamp ?? .distantPast) {
            kept = KeptCandles.joined(bars, record.kept)
            madeOfDaysFrom = record.madeOfDaysFrom
        }
        guard record.kept != kept else { return false }
        record.kept = kept
        record.madeOfDaysFrom = madeOfDaysFrom
        seriesByKey[key] = record
        return true
    }

    /// The broker does not answer for the moment. What is there stays, as the part before a gap; without anything there is the reason.
    func storeSilence(_ error: BrokerError, for key: MarketBarSeriesKey) {
        guard var record = seriesByKey[key] else { return }
        if case .ready(let bars, _) = record.reading { (record.kept, record.madeOfDaysFrom) = (bars, nil) }
        record.reading = record.kept.isEmpty ? .refused(error) : .waiting
        seriesByKey[key] = record
    }

    /// There is a connection again: whoever was told that there is none waits for candles from here on (`A110`).
    func forgetMissingConnection() {
        for (key, record) in seriesByKey {
            if case .refused(.notConnected) = record.reading { seriesByKey[key]?.reading = .waiting }
        }
    }

    /// When the last candle of a series came, or moved.
    func cameAt(for key: MarketBarSeriesKey) -> Date? { seriesByKey[key]?.cameAt }

    /// The close of the newest candle there is of a contract, however old it is.
    func newestClose(ofContract contractId: String) -> Double? {
        seriesByKey.values
            .filter { $0.contractId == contractId && $0.key.tradeDate == nil }
            .compactMap { $0.reading.value?.last ?? $0.kept.last }
            .filter { $0.close.isFinite && $0.close > 0 }
            .max { $0.timestamp < $1.timestamp }?.close
    }

    func answeredAt(for key: MarketBarSeriesKey) -> Date? { seriesByKey[key]?.answeredAt }

    /// Every series of a contract but `key`: they are asked for again, or forgotten.
    func forgetBars(ofContract contractId: String, except key: MarketBarSeriesKey) -> [MarketBarSeriesKey] {
        var needed: [MarketBarSeriesKey] = []
        for (other, var record) in seriesByKey where record.contractId == contractId && other != key {
            guard record.isNeeded else {
                seriesByKey[other] = nil
                unindexSeries(other, contractId: record.contractId)
                continue
            }
            record.reading = .waiting
            record.kept = []
            seriesByKey[other] = record
            needed.append(other)
        }
        return needed
    }

    /// Whether `key` has already paged back to the earliest bar the broker can supply.
    public func hasReachedEarliestHistory(for key: MarketBarSeriesKey) -> Bool {
        seriesByKey[key]?.hasReachedEarliestHistory ?? false
    }

    /// Permanent refusal received when trying to page older bars for `key` (nil when none or reset).
    public func olderRefusal(for key: MarketBarSeriesKey) -> BrokerError? {
        seriesByKey[key]?.olderRefusal?.error
    }

    /// Records a permanent refusal when asking for older bars before `earliest`, preventing scroll-triggered loops.
    public func recordOlderRefusal(_ error: BrokerError, at earliest: Date, for key: MarketBarSeriesKey) {
        guard var record = seriesByKey[key] else { return }
        record.olderRefusal = (earliest, error)
        seriesByKey[key] = record
    }

    /// Marks `key` as having reached the earliest available history (e.g. IB `162` no data).
    public func markReachedEarliestHistory(for key: MarketBarSeriesKey) {
        guard var record = seriesByKey[key] else { return }
        record.hasReachedEarliestHistory = true
        record.olderRefusal = nil
        seriesByKey[key] = record
    }

    /// Clears recorded older-bar refusals across all cached series (e.g. on reconnect).
    public func clearAllOlderRefusals() {
        for key in seriesByKey.keys where seriesByKey[key]?.olderRefusal != nil {
            seriesByKey[key]?.olderRefusal = nil
        }
    }

    /// Earliest bar currently cached for `key`, if `.ready` and non-empty.
    public func earliestBar(for key: MarketBarSeriesKey) -> Bar? {
        seriesByKey[key]?.reading.value?.first
    }

    /// Current bar count cached for `key`, or `0` if not `.ready`.
    public func cachedBarCount(for key: MarketBarSeriesKey) -> Int {
        seriesByKey[key]?.reading.value?.count ?? 0
    }

    /// Updates which bar series keys are currently needed, preserving prior `.ready` readings and enforcing the 60-unneeded-series LRU cap.
    public func setNeededKeys(_ neededKeys: Set<MarketBarSeriesKey>) {
        for needed in neededKeys {
            touchCounter &+= 1
            if var existing = seriesByKey[needed] {
                // A refusal stays readable while the series is needed; one that comes back into sight is asked for again.
                let isNewlyNeeded = !existing.isNeeded
                existing.key = needed
                existing.isNeeded = true
                existing.lastTouchedSequence = touchCounter
                if isNewlyNeeded {
                    existing.olderRefusal = nil
                    if case .refused = existing.reading {
                        existing.reading = .waiting
                    }
                }
                seriesByKey[needed] = existing
            } else {
                let created = SeriesRecord(
                    key: needed,
                    reading: .waiting,
                    isNeeded: true,
                    hasReachedEarliestHistory: false,
                    lastTouchedSequence: touchCounter
                )
                seriesByKey[needed] = created
                indexSeries(needed, contractId: created.contractId)
            }
        }

        for existingKey in Array(seriesByKey.keys) where !neededKeys.contains(existingKey) {
            guard var record = seriesByKey[existingKey], record.isNeeded else { continue }
            touchCounter &+= 1
            record.isNeeded = false
            record.lastTouchedSequence = touchCounter
            seriesByKey[existingKey] = record
        }

        evictOverflowUnneededSeries()
    }

    /// Stores a fresh initial or refreshed bar response for `key`, sorted ascending and deduplicated by `Bar.timestamp`.
    public func storeInitialBars(
        _ incoming: [Bar],
        for key: MarketBarSeriesKey,
        asOf: Date,
        answeredAt: Date? = nil
    ) {
        let cleaned = Self.deduplicatedSortedBars(incoming)
        touchCounter &+= 1
        let wasNeeded = seriesByKey[key]?.isNeeded ?? false
        let created = SeriesRecord(
            key: key,
            reading: .ready(cleaned, asOf: asOf),
            isNeeded: wasNeeded,
            hasReachedEarliestHistory: incoming.isEmpty,
            lastTouchedSequence: touchCounter,
            answeredAt: answeredAt,
            cameAt: answeredAt ?? asOf
        )
        seriesByKey[key] = created
        indexSeries(key, contractId: created.contractId)
        evictOverflowUnneededSeries()
    }

    /// Merges an older page of bars into an existing series without gaps or duplicate timestamps.
    ///
    /// Returns `true` if the stored bar array changed or `hasReachedEarliestHistory` updated.
    @discardableResult
    public func mergeOlderBars(
        _ olderPage: [Bar],
        for key: MarketBarSeriesKey,
        asOf: Date
    ) -> Bool {
        guard var record = seriesByKey[key],
              case .ready(let existingBars, _) = record.reading else {
            return false
        }

        let cleanedOlder = Self.deduplicatedSortedBars(olderPage)
        let previousEarliest = existingBars.first?.timestamp
        let addedStrictlyOlder: Bool
        if let prevEarliest = previousEarliest {
            addedStrictlyOlder = cleanedOlder.contains { $0.timestamp < prevEarliest }
        } else {
            addedStrictlyOlder = !cleanedOlder.isEmpty
        }

        // Merge by timestamp: older page first, then existing newer bars winning on any boundary overlap.
        var byTimestamp: [Date: Bar] = [:]
        byTimestamp.reserveCapacity(cleanedOlder.count + existingBars.count)
        for bar in cleanedOlder {
            byTimestamp[bar.timestamp] = bar
        }
        for bar in existingBars {
            byTimestamp[bar.timestamp] = bar
        }
        let merged = byTimestamp.values.sorted { $0.timestamp < $1.timestamp }

        touchCounter &+= 1
        record.lastTouchedSequence = touchCounter
        if !addedStrictlyOlder {
            let changedFlag = !record.hasReachedEarliestHistory
            record.hasReachedEarliestHistory = true
            seriesByKey[key] = record
            return changedFlag
        }

        let changed = (merged != existingBars)
        record.reading = .ready(merged, asOf: asOf)
        record.olderRefusal = nil
        seriesByKey[key] = record
        return changed
    }

    /// Records a broker refusal for `key`, preserving any previously `.ready` bars during transient connection loss.
    public func storeFailure(
        _ error: BrokerError,
        for key: MarketBarSeriesKey,
        preserveExistingReadyOnDisconnect: Bool
    ) {
        if preserveExistingReadyOnDisconnect,
           case .notConnected = error,
           seriesByKey[key]?.reading.isReady == true {
            return
        }
        touchCounter &+= 1
        if var record = seriesByKey[key] {
            record.reading = .refused(error)
            record.lastTouchedSequence = touchCounter
            seriesByKey[key] = record
        } else {
            let created = SeriesRecord(
                key: key,
                reading: .refused(error),
                isNeeded: false,
                hasReachedEarliestHistory: false,
                lastTouchedSequence: touchCounter
            )
            seriesByKey[key] = created
            indexSeries(key, contractId: created.contractId)
            evictOverflowUnneededSeries()
        }
    }

    /// Applies a `liveBarUpdated` event: replaces a bar with matching timestamp or appends a newer bar (`PLAN.md` T27).
    @discardableResult
    public func applyLiveBar(
        contractId: String,
        interval: BarInterval,
        extendedHours: Bool,
        bar: Bar,
        asOf: Date
    ) -> Bool {
        var didChange = false
        for (key, var record) in seriesByKey {
            guard key.interval == interval,
                  key.extendedHours == extendedHours,
                  key.tradeDate == nil,
                  key.contract.id == contractId,
                  case .ready(var bars, _) = record.reading else {
                continue
            }

            if let lastIdx = bars.indices.last,
               bars[lastIdx].timestamp == bar.timestamp || Self.isOfSamePeriod(bar, as: bars[lastIdx], interval: interval) {
                if bars[lastIdx] != bar {
                    bars[lastIdx] = bar
                }
            } else if let last = bars.last, bar.timestamp > last.timestamp {
                bars.append(bar)
            } else if let matchIdx = bars.firstIndex(where: { $0.timestamp == bar.timestamp }) {
                bars[matchIdx] = bar
            } else if bars.isEmpty {
                bars = [bar]
            } else {
                // Out-of-order earlier bar timestamp: insert in sorted position.
                bars.append(bar)
                bars.sort { $0.timestamp < $1.timestamp }
            }

            record.reading = .ready(bars, asOf: asOf)
            record.cameAt = asOf
            seriesByKey[key] = record
            didChange = true
        }
        return didChange
    }

    /// Moves the last point of every `.ready` current series WITHOUT a live bar stream (`isLive == false && tradeDate == nil`)
    /// to follow incoming `Quote` prices (`PLAN.md` T27, "the last point of a series without a live stream follows the quote").
    @discardableResult
    public func applyQuoteToNonLiveSeries(
        contractId: String,
        quote: Quote,
        asOf: Date,
        schedule: (Contract) -> SessionSchedule = { $0.sessionSchedule() }
    ) -> Bool {
        let candidatePrice = quote.last ?? quote.markPrice
        guard let price = candidatePrice, price.isFinite, price > 0 else {
            return false
        }

        var didChange = false
        // Without the time of the trade nobody knows which candle the price belongs to.
        guard let tradeTime = quote.lastTradeTimestamp else { return false }
        // Every quote comes through here: look up only the non-live series of this contract in O(1).
        guard let keys = nonLiveKeysByContractId[contractId], !keys.isEmpty else { return false }
        for key in keys {
            guard var record = seriesByKey[key],
                  case .ready(var bars, _) = record.reading,
                  let lastIdx = bars.indices.last else {
                continue
            }

            let last = bars[lastIdx]
            let contractSchedule = schedule(key.contract)
            let tradeSession = contractSchedule.session(at: tradeTime)
            // A trade outside regular hours says nothing about a series of regular hours, and neither about the candle of a day.
            if !key.extendedHours || !key.interval.isIntraday, tradeSession != .regular {
                continue
            }
            let place = Self.candle(
                of: tradeTime,
                after: last,
                interval: key.interval,
                extendedHours: key.extendedHours,
                schedule: contractSchedule,
                bars: bars
            )
            if case .former = place { continue }
            // A trade after the end of the last bar begins the next one; it does not stretch the last bar over the time between.
            if case .next(let start) = place {
                bars.append(
                    Bar(
                        timestamp: start,
                        open: price,
                        high: price,
                        low: price,
                        close: price,
                        volume: 0,
                        interval: last.interval,
                        session: tradeSession.rawValue
                    )
                )
                record.reading = .ready(bars, asOf: asOf)
                record.cameAt = asOf
                seriesByKey[key] = record
                didChange = true
                continue
            }
            let updated = Bar(
                timestamp: last.timestamp,
                open: last.open,
                high: max(last.high, price),
                low: min(last.low, price),
                close: price,
                volume: last.volume,
                vwap: last.vwap,
                tradeCount: last.tradeCount,
                interval: last.interval,
                session: last.session,
                tradeDayOffset: last.tradeDayOffset
            )
            if updated != last {
                bars[lastIdx] = updated
            }
            record.reading = .ready(bars, asOf: asOf)
            record.cameAt = asOf
            seriesByKey[key] = record
            didChange = true
        }
        return didChange
    }

    enum CandlePlace {
        case last
        /// The one that begins then.
        case next(Date)
        /// One before the last.
        case former
    }

    /// Which candle a trade belongs to: the last one, or one that begins after it. A finished candle keeps its prices (`A74`, `A156`).
    nonisolated static func candle(
        of trade: Date,
        after last: Bar,
        interval: BarInterval,
        extendedHours: Bool = true,
        schedule: SessionSchedule = .usEquities,
        bars: [Bar] = []
    ) -> CandlePlace {
        guard interval.durationSeconds != nil, interval.isIntraday else {
            let day = TradeDate(easternCalendarDateOf: trade), lastDay = TradeDate(easternCalendarDateOf: last.timestamp)
            let period = periodNumber(of: day, interval: interval), lastPeriod = periodNumber(of: lastDay, interval: interval)
            if period == lastPeriod { return .last }
            guard period > lastPeriod else { return .former }
            return .next(day.easternDate(minuteOfDay: schedule.regularOpenMinute(on: day) ?? schedule.defaultRegularOpenMinute))
        }
        guard trade >= last.timestamp else { return .former }
        let series = (bars.last?.timestamp == last.timestamp) ? bars : [last]
        let lastEnd = ChartGeometry.candleEnd(
            of: series, at: series.count - 1, interval: interval, extendedHours: extendedHours, schedule: schedule
        )
        if trade < lastEnd { return .last }
        if let slot = ChartGeometry.candleSlot(
            containing: trade, after: series, interval: interval, extendedHours: extendedHours, schedule: schedule, allowClosed: true
        ) {
            return slot.start > last.timestamp ? .next(slot.start) : .last
        }
        return .last
    }

    /// A candle of a week or a month bears the date of its first or of its last day, as IBKR likes: it is the same one (`A110`).
    private nonisolated static func isOfSamePeriod(_ bar: Bar, as last: Bar, interval: BarInterval) -> Bool {
        guard !interval.isIntraday, interval != .day1 else { return false }
        let days = [bar, last].map { TradeDate(easternCalendarDateOf: $0.timestamp) }
        return periodNumber(of: days[0], interval: interval) == periodNumber(of: days[1], interval: interval)
    }

    /// Counts the days, weeks, months, quarters or years.
    private nonisolated static func periodNumber(of day: TradeDate, interval: BarInterval) -> Int {
        switch interval {
        // 1970-01-05 was a Monday.
        case .week1: Int((Double(day.calendarDays(from: TradeDate(year: 1970, month: 1, day: 5))) / 7).rounded(.down))
        case .month1: day.year * 12 + day.month
        case .quarter1: day.year * 4 + (day.month - 1) / 3
        case .year1: day.year
        default: day.calendarDays(from: TradeDate(year: 1970, month: 1, day: 5))
        }
    }

    private func evictOverflowUnneededSeries() {
        var unneeded: [(key: MarketBarSeriesKey, seq: UInt64)] = []
        for (key, record) in seriesByKey where !record.isNeeded {
            unneeded.append((key, record.lastTouchedSequence))
        }
        guard unneeded.count > maxUnneededSeries else { return }
        unneeded.sort { $0.seq < $1.seq }
        let excessCount = unneeded.count - maxUnneededSeries
        for item in unneeded.prefix(excessCount) {
            if let removed = seriesByKey.removeValue(forKey: item.key) {
                unindexSeries(item.key, contractId: removed.contractId)
            }
        }
    }

    private static func deduplicatedSortedBars(_ bars: [Bar]) -> [Bar] {
        guard !bars.isEmpty else { return [] }
        var byTimestamp: [Date: Bar] = [:]
        byTimestamp.reserveCapacity(bars.count)
        for bar in bars {
            byTimestamp[bar.timestamp] = bar
        }
        return byTimestamp.values.sorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - Trade Prints (`<= 500` Newest Prints per Contract)

    /// Appends a live trade print at index `0` (newest first), trimming to `maxTradesPerContract` (`500`).
    public func recordTradePrint(
        contractId: String,
        print: TradePrint,
        asOf: Date
    ) {
        touchCounter &+= 1
        var tape = tradesByContractId[contractId] ?? TradeTapeRecord(prints: [], lastUpdatedAt: nil, refusal: nil)
        tape.prints.insert(print, at: 0)
        if tape.prints.count > maxTradesPerContract {
            tape.prints.removeLast(tape.prints.count - maxTradesPerContract)
        }
        tape.lastUpdatedAt = asOf
        tape.refusal = nil
        tape.lastTouchedSequence = touchCounter
        tradesByContractId[contractId] = tape
        evictOverflowTradeTapes()
    }

    private func evictOverflowTradeTapes() {
        guard tradesByContractId.count > maxTrackedTradeContracts else { return }
        let excess = tradesByContractId.count - maxTrackedTradeContracts
        let victims = tradesByContractId
            .sorted { $0.value.lastTouchedSequence < $1.value.lastTouchedSequence }
            .prefix(excess)
        for (cid, _) in victims {
            tradesByContractId.removeValue(forKey: cid)
        }
    }

    /// Number of contracts currently holding trade prints in memory (bounded by `maxTrackedTradeContracts`).
    public var trackedTradeContractCount: Int {
        tradesByContractId.count
    }

    /// Marks `contractId`'s trade stream as refused (for example when evicted by a 6th concurrent stream),
    /// while retaining previously collected prints in memory so history is preserved if re-activated.
    public func setTradesRefusal(_ error: BrokerError?, forContractId contractId: String) {
        var tape = tradesByContractId[contractId] ?? TradeTapeRecord(prints: [], lastUpdatedAt: nil, refusal: nil)
        tape.refusal = error
        tradesByContractId[contractId] = tape
    }

    /// Synchronous reading of recent trade prints for `contractId`.
    public func tradesReading(forContractId contractId: String) -> MarketReading<[TradePrint]> {
        guard let tape = tradesByContractId[contractId] else {
            return .waiting
        }
        if let refusal = tape.refusal {
            return .refused(refusal)
        }
        guard let asOf = tape.lastUpdatedAt else {
            return .waiting
        }
        return .ready(tape.prints, asOf: asOf)
    }

    /// Number of stored trade prints for `contractId` (capped at `maxTradesPerContract`, `500`).
    public func storedTradeCount(forContractId contractId: String) -> Int {
        tradesByContractId[contractId]?.prints.count ?? 0
    }
}
