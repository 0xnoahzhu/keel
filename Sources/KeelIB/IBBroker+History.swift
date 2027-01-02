import Foundation
import KeelDomain
import KeelWire

/// Bars, past sessions, volatility and volume by price.
extension IBBroker {
    struct BarLine {
        let contract: Contract
        let interval: BarInterval
        let extendedHours: Bool
        let schedule: SessionSchedule
        /// The history a line begins with, until it is whole.
        var history: [Bar] = []
        var isComplete = false
        var waiter: CheckedContinuation<[Bar], any Error>?
        var readers = 1
        /// Asked for again after an outage, and the history has not come yet.
        var isReplaying = false
        /// When the series lost its line outside an outage.
        var stoodStillAt: Date?
        /// The limit of the wait for the first history.
        var limit: Task<Void, Never>?
        /// An error has ended the series: how often in a row, and whether it waits to be asked for again.
        var endings = 0
        var waitsToAsk = false
        /// Another line of the same series may follow this one: what is left of the first must not touch it (`A96`).
        let id = UUID()
        let openedAt: Date
        /// The Gateway has answered: before that an outage of IB's servers takes the question with it.
        var isHeard = false
        /// The history of IBKR has gone away under the running series (`165`), and nothing has come over it since then (`A110`).
        var cutOffAt: Date?
        /// Then its last question found no trade at all: the next one asks again (`A110`).
        var foundNothingAt: Date?
        /// IBKR ended it because it counts another session of the login (`A218`).
        var isTakenElsewhere = false
        /// IBKR has said with this answer that the newest candles are missing (`2188`).
        var isLate = false
    }

    /// Running bars of one second. IB keeps none up to date under five seconds, so they are built from the trades of the tape.
    struct SecondLine {
        let contract: Contract
        let extendedHours: Bool
        let schedule: SessionSchedule
        var readers = 1
        /// The bar of the newest trade. The history brings the first one.
        var bar: Bar?
        /// `bar` was built here and not by IB.
        var isOwn = false
        /// The trades that came before the history did.
        var waiting: [TradePrint]? = []
    }

    struct SecondKey: Hashable {
        let contractId: String
        let extendedHours: Bool
    }

    /// What to ask IB for, and what to keep of the answer.
    struct HistoryPlan: Equatable {
        var end: Date?
        var duration: String
        var tradeDate: TradeDate?
        var count: Int?
        var maxTradingDays: Int? = nil
    }

    // MARK: - Bars

    public func bars(
        contract: Contract, interval: BarInterval, query: BarQuery, extendedHours: Bool, keepUpToDate: Bool
    ) async throws -> [Bar] {
        try await barAnswer(
            contract: contract, interval: interval, query: query, extendedHours: extendedHours, keepUpToDate: keepUpToDate
        ).bars
    }

    public func barAnswer(
        contract: Contract, interval: BarInterval, query: BarQuery, extendedHours: Bool, keepUpToDate: Bool
    ) async throws -> BarAnswer {
        try requireConnected()
        let known = try await resolved(contract)
        let hours = extendedHours && interval.isIntraday
        let schedule = await self.schedule(for: known)
        let plan = Self.plan(query, interval: interval, extendedHours: hours, schedule: schedule, now: clock.now)
        if keepUpToDate, plan.end == nil, interval == .second1, known.kind == .stock || known.kind == .etf {
            return BarAnswer(bars: try await openSeconds(contract, known: known, extendedHours: hours, plan: plan, schedule: schedule))
        }
        let keepUpToDate = keepUpToDate && interval != .second1
        // On SMART the night begins at 9:00 PM; the hour before and the weekend are traded, and kept, on the exchange EARLY. Finished
        // trade dates are kept (`A43`), so each of them is asked for whole, also in a long answer.
        let isStock = known.kind == .stock || known.kind == .etf
        let secondsSpan = Self.seconds(of: plan.duration)
        let reachesEarlyVenue = hours && isStock && (
            plan.tradeDate != nil
                || plan.duration.hasSuffix(" D")
                || plan.duration.hasSuffix(" Y")
                || Self.secondsDurationReachesEarly(plan, schedule: schedule, now: clock.now)
        )
        let running = keepUpToDate ? liveKey(contract, interval, hours) : nil
        let line = running.flatMap { barLines[$0]?.id }
        if let running { barLines[running]?.readers += 1 }
        // In the Early hour and at weekends the candle that runs is traded there as well (`A100`).
        if hours, isStock, plan.end == nil, plan.tradeDate == nil, quoteVenue(for: known) != nil, let answer = try await barsWhileEarly(
            contract, known: known, interval: interval, plan: plan, schedule: schedule, isGap: query.since != nil,
            opensLine: keepUpToDate && running == nil
        ) { return answer }
        async let earlyAnswer = reachesEarlyVenue ? earlyVenueBars(of: known, interval: interval, plan: plan, schedule: schedule) : []
        var bars: [Bar]
        if keepUpToDate, plan.end == nil, running == nil {
            bars = try await openLiveBars(contract, known: known, interval: interval, extendedHours: hours, plan: plan, schedule: schedule)
        } else {
            do {
                bars = try await history(IBContractMapper.wire(known), interval: interval, plan: plan, extendedHours: hours, schedule: schedule)
            } catch {
                // Whoever gets no answer reads nothing (`A96`).
                if let running, barLines[running]?.id == line { await endReader(of: running) }
                throw error
            }
        }
        let early = await earlyAnswer
        bars = Self.joined(early ?? [], bars, secondsDuration: secondsSpan, interval: interval)
        let misses = early == nil
        return BarAnswer(
            bars: Self.keep(plan, of: bars, schedule: schedule, now: clock.now), misses: misses,
            isDelayed: known.conId.map { lateCandles.contains(Int32($0)) } ?? false
        )
    }

    public func stopLiveBars(contract: Contract, interval: BarInterval, extendedHours: Bool) async {
        let hours = extendedHours && interval.isIntraday
        if interval == .second1 {
            await closeSeconds(SecondKey(contractId: contract.id, extendedHours: hours), of: contract)
            return
        }
        guard let key = liveKey(contract, interval, hours) else { return }
        await endReader(of: key)
    }

    private func endReader(of key: IBLiveBarStreamKey) async {
        guard let line = barLines[key] else { return }
        guard line.readers <= 1 else {
            barLines[key]?.readers -= 1
            return
        }
        barLines[key] = nil
        if !barLines.values.contains(where: \.isReplaying) { arrive(.bars) }
        line.limit?.cancel()
        line.waiter?.resume(throwing: CancellationError())
        let wasPresent = (try? await client.releaseLiveBarLine(streamKey: key)) ?? false
        if wasPresent {
            barOpens[line.id] = nil
        } else {
            switch barOpens[line.id] {
            case .opening:
                barOpens[line.id] = .endedBeforeSubscribe
            case .opened:
                barOpens[line.id] = nil
                try? await client.unsubscribeLiveBars(streamKey: key)
            case .endedBeforeSubscribe, nil:
                break
            }
        }
    }

    /// The candles of `EARLY` and those of SMART in one row.
    static func joined(_ early: [Bar], _ bars: [Bar], secondsDuration: Int? = nil, interval: BarInterval? = nil) -> [Bar] {
        guard !early.isEmpty else { return bars }
        let taken = Set(bars.map(\.timestamp))
        if let secondsDuration {
            let barStep = max(1, interval?.durationSeconds ?? bars.first?.interval.durationSeconds ?? 1)
            let filteredEarly: [Bar]
            if let firstSmart = bars.first {
                let before = early.filter { $0.timestamp < firstSmart.timestamp && !taken.contains($0.timestamp) }
                let after = early.filter { $0.timestamp >= firstSmart.timestamp && !taken.contains($0.timestamp) }
                let touchesBefore = before.last.map { firstSmart.timestamp.timeIntervalSince($0.timestamp) <= Double(max(barStep, 60)) } ?? false
                filteredEarly = (touchesBefore ? before : []) + after
            } else {
                filteredEarly = early
            }
            let combined = (filteredEarly + bars).sorted { $0.timestamp < $1.timestamp }
            let maxBars = max(1, (secondsDuration + barStep - 1) / barStep)
            return combined.count > maxBars ? Array(combined.suffix(maxBars)) : combined
        }
        // The question reaches back over weekends, so it can bring trade dates from before the first one of this answer.
        let firstDay = bars.first?.tradeDayOffset ?? .min
        return (early.filter { !taken.contains($0.timestamp) && ($0.tradeDayOffset ?? 0) >= firstDay } + bars).sorted { $0.timestamp < $1.timestamp }
    }

    static func seconds(of duration: String) -> Int? {
        duration.hasSuffix(" S") ? Int(duration.dropLast(2)) : nil
    }

    /// True when a seconds-based request crosses into the Early hour (`8:00–9:00 PM`) or a weekend on `EARLY`.
    static func secondsDurationReachesEarly(_ plan: HistoryPlan, schedule: SessionSchedule, now: Date) -> Bool {
        guard let secs = seconds(of: plan.duration) else { return false }
        let end = plan.end ?? now
        let session = schedule.session(at: end.addingTimeInterval(-1))
        if session == .early || session == .weekend { return true }
        let day = schedule.tradeDate(at: end.addingTimeInterval(-1))
        let smartStart = day.addingCalendarDays(-1).easternDate(minuteOfDay: 1_260)
        return end.timeIntervalSince(smartStart) < Double(secs) + 60
    }

    private func liveKey(_ contract: Contract, _ interval: BarInterval, _ extendedHours: Bool) -> IBLiveBarStreamKey? {
        barLines.first {
            $0.value.contract.id == contract.id && $0.value.interval == interval && $0.value.extendedHours == extendedHours
        }?.key
    }

    func openLiveBars(
        _ contract: Contract, known: Contract, venue: String? = nil, interval: BarInterval, extendedHours: Bool, plan: HistoryPlan,
        schedule: SessionSchedule
    ) async throws -> [Bar] {
        try Task.checkCancellation()
        guard let size = Self.barSize(interval) else { throw BrokerError.noBars(of: interval) }
        let key = IBLiveBarStreamKey(
            target: IBSubscriptionTarget(wireContract: IBContractMapper.wire(known, exchange: venue), contractId: known.id),
            barSizeSetting: size, duration: plan.duration, useRTH: !extendedHours, whatToShow: "TRADES"
        )
        let opened = BarLine(contract: contract, interval: interval, extendedHours: extendedHours, schedule: schedule, openedAt: clock.now)
        barLines[key] = opened
        let line = opened.id
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    barLines[key]?.waiter = continuation
                    openAtClient(key, line: line) { broker, error in
                        if let error { broker.finishBarHistory(key, line: line, error: error) } else { broker.limitBarHistory(key, line: line) }
                    }
                }
            } onCancel: {
                Task { await self.finishBarHistory(key, line: line, error: CancellationError()) }
            }
        } catch {
            await openerLeft(key, line: line, after: error)
            throw Self.brokerError(error)
        }
    }

    func setBeforeSubscribeLiveBars(_ hook: (@Sendable () async -> Void)?) {
        onBeforeSubscribeLiveBars = hook
    }

    /// Opens a series at the client, in a task of its own: the turn of a question for history can be minutes away. One that everybody has
    /// left by then is not opened. It would run without a reader, and whoever asked for the same candles later would share it and wait
    /// for an answer that has gone by, for as long as the connection lasts.
    func openAtClient(_ key: IBLiveBarStreamKey, line id: UUID, then: @escaping @Sendable (isolated IBBroker, (any Error)?) -> Void) {
        let client = self.client
        Task {
            guard self.barLines[key]?.id == id else { return }
            self.barOpens[id] = .opening
            if let hook = self.onBeforeSubscribeLiveBars { await hook() }
            do {
                _ = try await client.subscribeLiveBars(streamKey: key)
                if self.barLines[key]?.id == id {
                    self.barOpens[id] = nil
                    then(self, nil)
                } else if self.barOpens[id] == .endedBeforeSubscribe {
                    self.barOpens[id] = nil
                    try? await client.unsubscribeLiveBars(streamKey: key)
                } else if self.barOpens[id] == .opening {
                    self.barOpens[id] = .opened
                }
            } catch {
                self.barOpens[id] = nil
                then(self, error)
            }
        }
    }

    // MARK: - Bars of one second

    private func openSeconds(
        _ contract: Contract, known: Contract, extendedHours: Bool, plan: HistoryPlan, schedule: SessionSchedule
    ) async throws -> [Bar] {
        let key = SecondKey(contractId: contract.id, extendedHours: extendedHours)
        let isFirst = secondLines[key] == nil
        if isFirst {
            secondLines[key] = SecondLine(contract: contract, extendedHours: extendedHours, schedule: schedule)
            await subscribeTimeAndSales(contract)
        } else {
            secondLines[key]?.readers += 1
        }
        let reachesEarly = extendedHours && (quoteVenue(for: known) != nil || Self.secondsDurationReachesEarly(plan, schedule: schedule, now: clock.now))
        async let earlyAnswer = reachesEarly ? earlyVenueBars(of: known, interval: .second1, plan: plan, schedule: schedule) : []
        var bars: [Bar]
        do {
            bars = try await history(
                IBContractMapper.wire(known), interval: .second1, plan: plan, extendedHours: extendedHours, schedule: schedule
            )
        } catch {
            await closeSeconds(key, of: contract)
            throw error
        }
        let early = await earlyAnswer
        bars = Self.joined(early ?? [], bars, secondsDuration: Self.seconds(of: plan.duration), interval: .second1)
        if let waiting = secondLines[key]?.waiting {
            secondLines[key]?.waiting = nil
            secondLines[key]?.bar = bars.last
            for print in waiting {
                guard let bar = addToSecond(print, key: key) else { continue }
                if bars.last?.timestamp == bar.timestamp { bars[bars.count - 1] = bar } else { bars.append(bar) }
            }
        }
        return Self.keep(plan, of: bars, schedule: schedule, now: clock.now)
    }

    private func closeSeconds(_ key: SecondKey, of contract: Contract) async {
        guard let readers = secondLines[key]?.readers else { return }
        if readers > 1 {
            secondLines[key]?.readers = readers - 1
        } else {
            secondLines[key] = nil
            await unsubscribeTimeAndSales(contract)
        }
    }

    /// A trade of the tape, for the charts of one second that are open.
    func tradePrinted(_ print: TradePrint, contractId: String) {
        guard !print.isUnreported else { return }
        for (key, line) in secondLines where key.contractId == contractId {
            if line.waiting != nil {
                secondLines[key]?.waiting?.append(print)
            } else if let bar = addToSecond(print, key: key) {
                publishLine(.liveBarUpdated(contract: line.contract, interval: .second1, extendedHours: line.extendedHours, bar: bar))
            }
        }
    }

    /// The bar the trade belongs to, with the trade in it. The second the history ended in stays as IB gave it.
    private func addToSecond(_ print: TradePrint, key: SecondKey) -> Bar? {
        guard let line = secondLines[key], line.extendedHours || print.session == SessionKind.regular.rawValue else { return nil }
        let bar: Bar
        if let last = line.bar, print.timestamp <= last.timestamp {
            guard print.timestamp == last.timestamp, line.isOwn else { return nil }
            bar = last.with(print)
        } else {
            let day = line.schedule.tradeDate(at: print.timestamp).calendarDays(from: line.schedule.tradeDate(at: clock.now))
            bar = Bar(
                timestamp: print.timestamp, open: print.price, high: print.price, low: print.price, close: print.price, volume: print.size,
                vwap: print.price, tradeCount: 1, interval: .second1, session: print.session, tradeDayOffset: day
            )
            secondLines[key]?.isOwn = true
        }
        secondLines[key]?.bar = bar
        return bar
    }

    /// The Gateway has the question now. While it waited in Keel's own queue nobody could answer it.
    private func limitBarHistory(_ key: IBLiveBarStreamKey, line id: UUID) {
        guard let line = barLines[key], line.id == id, !line.isComplete else { return }
        let clock = self.clock
        let timeout = configuration.answerSeconds
        barLines[key]?.limit = Task { [weak self] in
            guard (try? await clock.sleep(seconds: timeout)) != nil else { return }
            await self?.finishBarHistory(key, line: id, error: IBClientError.answerTimedOut)
        }
    }

    private func finishBarHistory(_ key: IBLiveBarStreamKey, line id: UUID? = nil, error: (any Error)? = nil) {
        guard var line = barLines[key], !line.isComplete, id == nil || id == line.id else { return }
        line.limit?.cancel()
        line.limit = nil
        let waiter = line.waiter
        line.waiter = nil
        line.isComplete = true
        let history = line.history
        line.history = []
        if error == nil {
            (line.isReplaying, line.stoodStillAt, line.waitsToAsk) = (false, nil, false)
            noteCandlesComeLate(key.target.wireContract.conId, line.isLate, reachesNow: Self.isOfMinutes(key.barSizeSetting))
        }
        barLines[key] = line
        if let error { waiter?.resume(throwing: error) } else { waiter?.resume(returning: history) }
    }

    func handleBars(_ key: IBLiveBarStreamKey, _ event: IBEvent) {
        guard let line = barLines[key] else { return }
        let now = clock.now
        switch event {
        case .historicalData(let data):
            let bars = data.bars.compactMap { Self.bar($0, interval: line.interval, schedule: line.schedule, now: now) }
            noteCandles(key.target.wireContract, interval: line.interval, came: data.bars.count, bars: bars, until: nil)
            if line.isComplete { barsCameAgain(bars, key: key) } else { barLines[key]?.history += bars }
        case .historicalDataEnd:
            barLines[key]?.isHeard = true
            barLines[key]?.cutOffAt = nil
            barLines[key]?.foundNothingAt = nil
            barLines[key]?.isTakenElsewhere = false
            historyAnswered()
            askForTakenBars()
            if !line.isComplete { finishBarHistory(key) }
        case .historicalDataUpdate(let update):
            barLines[key]?.isHeard = true
            guard let bar = Self.bar(update.bar, interval: line.interval, schedule: line.schedule, now: now) else {
                log.missed("a running candle that Keel cannot use", ["symbol": line.contract.symbol, "date": update.bar.date])
                return
            }
            barLines[key]?.endings = 0
            barLines[key]?.cutOffAt = nil
            barLines[key]?.foundNothingAt = nil
            publishLine(.liveBarUpdated(contract: line.contract, interval: line.interval, extendedHours: line.extendedHours, bar: bar))
        case .errorMessage(let message):
            let error = IBErrorClassifier.classify(message)
            guard !error.isNonFailingNotice else {
                if error.code == Self.candlesComeLate { barLines[key]?.isLate = true }
                if Self.saysHistoryIsCutOff(error), line.cutOffAt == nil { barsCutOff(key, line: line.id, at: now) }
                return
            }
            barLines[key]?.isHeard = true
            barLines[key]?.isTakenElsewhere = error.category == .competingLiveSession
            // No trade yet, right after a session has begun: there is nothing to show, but the question has ended with it (`A110`).
            let isEmpty = error.category == .historicalNoData
            barLines[key]?.foundNothingAt = isEmpty ? now : nil
            if isEmpty { historyAnswered() }
            if !line.isComplete {
                finishBarHistory(key, error: isEmpty ? nil : IBClientError.classifiedGatewayError(error))
                guard isEmpty else { return }
                barLines[key]?.stoodStillAt = line.openedAt.addingTimeInterval(-60)
                barsEnded(key)
            } else {
                barsEnded(key)
                if !isEmpty { publishLine(.brokerNotice(code: error.code, message: error.message, timestamp: now)) }
            }
        default: break
        }
    }

    /// The one who opened a series got no answer. Others may read it by now: then it goes on without him (`A96`).
    private func openerLeft(_ key: IBLiveBarStreamKey, line id: UUID, after error: any Error) async {
        guard let line = barLines[key], line.id == id else { return }
        await endReader(of: key)
        guard line.readers > 1, barLines[key]?.id == id else { return }
        if outage != nil {
            if !(error is CancellationError) { barLines[key]?.stoodStillAt = line.stoodStillAt ?? line.openedAt }
            waitsForTheEndOfTheOutage(key)
        } else if !(error is CancellationError) {
            // The error was one of the line itself: the others get the candles since then as soon as it runs again.
            barsEnded(key)
        } else if !line.isHeard {
            // The answer is still on its way, and the others get what it has.
            barLines[key]?.stoodStillAt = line.openedAt
            barLines[key]?.isReplaying = true
        }
    }

    /// Its question got no answer before IB's servers went away, or it had ended and waited to be asked for again.
    private func waitsForTheEndOfTheOutage(_ key: IBLiveBarStreamKey) {
        guard let line = barLines[key], !line.isHeard || line.stoodStillAt != nil else { return }
        barLines[key]?.stoodStillAt = line.stoodStillAt ?? line.openedAt
        barLines[key]?.isReplaying = false
        barLines[key]?.waitsToAsk = true
    }

    /// `1102`: IBKR kept the lines that ran, and only those. In every other case the client opens all of them again.
    func askForBarsThatWereNotKept(preserved: Bool) {
        guard preserved else {
            // The client has opened the tapes again too.
            historyAwaySince = nil
            for (key, line) in barLines {
                barLines[key]?.waitsToAsk = false
                limitReplay(key, line: line.id)
            }
            return
        }
        for (key, line) in barLines where line.stoodStillAt == nil { barLines[key]?.isReplaying = false }
        askForEndedBars()
        askForSilentTapes()
    }

    /// The pauses before a series that an error has ended is asked for again.
    static let barPauses: [TimeInterval] = [5, 15, 60, 300]

    /// IB has ended a running series. It is asked for again under a new number, and the candles since then come with it.
    func barsEnded(_ key: IBLiveBarStreamKey) {
        guard let line = barLines[key] else { return }
        barLines[key]?.isReplaying = false
        if line.stoodStillAt == nil { barLines[key]?.stoodStillAt = clock.now }
        if !barLines.values.contains(where: \.isReplaying) { arrive(.bars) }
        guard !line.waitsToAsk else { return }
        barLines[key]?.endings = line.endings + 1
        barLines[key]?.waitsToAsk = true
        let pause = Self.barPauses[min(line.endings, Self.barPauses.count - 1)]
        let clock = self.clock
        log.write(.line, "candles-ended", LogFields(contract: line.contract).with(["interval": line.interval, "pause": pause]))
        Task { [weak self] in
            guard (try? await clock.sleep(seconds: pause)) != nil else { return }
            await self?.askForEndedBars(key)
        }
    }

    /// The history farm is back: nobody has to wait any longer.
    func askForEndedBars() {
        for key in barLines.keys where barLines[key]?.waitsToAsk == true { Task { await self.askForEndedBars(key) } }
    }

    /// The login has its data again: another series was answered, or the prices came back. Nobody waits for the end of a long pause.
    func askForTakenBars() {
        for (key, line) in barLines where line.isTakenElsewhere && line.waitsToAsk { Task { await self.askForEndedBars(key) } }
    }

    func askForEndedBars(_ key: IBLiveBarStreamKey) async {
        // In an outage it goes on waiting: its end asks (`askForBarsThatWereNotKept`), or the new line that the client opens for it.
        // The same while the farm of the history is away: its return asks (`A110`).
        guard connection.isConnected, !isHistoryAway, let line = barLines[key], line.waitsToAsk else { return }
        barLines[key]?.waitsToAsk = false
        guard !line.isReplaying, let since = line.stoodStillAt else { return }
        // The exchange can have changed while it waited: at 8:00 and at 9:00 PM.
        guard !isOnFormerVenue(key, line) else { return await moveBars(key, line, since: since) }
        barLines[key]?.isReplaying = true
        let isAsked = await log.attempt("ask for ended candles again") { try await client.renewLiveBars(streamKey: key) }
        // Without a line there is nothing to ask for: the series goes on when it gets one.
        guard isAsked == true else {
            barLines[key]?.isReplaying = false
            return
        }
        limitReplay(key, line: line.id)
    }

    /// The history of a line that was asked for again after an outage: the bars since then fill the gap.
    private func barsCameAgain(_ bars: [Bar], key: IBLiveBarStreamKey) {
        guard let line = barLines[key], line.isReplaying else { return }
        line.limit?.cancel()
        barLines[key]?.isReplaying = false
        barLines[key]?.stoodStillAt = nil
        barLines[key]?.limit = nil
        if let lostAt = line.stoodStillAt ?? outage?.lostAt {
            let length = TimeInterval(line.interval.durationSeconds ?? 86_400)
            let missed = bars.filter { $0.timestamp.addingTimeInterval(length) > lostAt }
            // The minutes that were missing, however many charts show them.
            if line.interval == .minute1 { outage?.minutesFilledIn.formUnion(missed.map(\.timestamp)) }
            publishLines(missed.map {
                .liveBarUpdated(contract: line.contract, interval: line.interval, extendedHours: line.extendedHours, bar: $0)
            })
        }
        if !barLines.values.contains(where: \.isReplaying) { arrive(.bars) }
    }

    /// A running series that has lost its line stands still; its history comes again with the next one.
    func barLineChanged(_ key: IBLiveBarStreamKey, hasLine: Bool) {
        if hasLine { barLines[key]?.waitsToAsk = false }
        guard let line = barLines[key], line.isComplete else { return }
        if hasLine {
            guard line.stoodStillAt != nil else { return }
            barLines[key]?.isReplaying = true
            limitReplay(key, line: line.id)
            if isOnFormerVenue(key, line) { Task { await self.followBarVenues() } }
        } else {
            if line.stoodStillAt == nil { barLines[key]?.stoodStillAt = clock.now }
            // Nobody waits for its history as long as it has no line.
            log.write(.line, "stands-still", LogFields(contract: line.contract).with(["for": "candles", "interval": line.interval]))
            barLines[key]?.isReplaying = false
            if !barLines.values.contains(where: \.isReplaying) { arrive(.bars) }
            tellNoLine(101, "No market data line is left for the chart of \(line.contract.symbol).")
        }
    }

    /// The safety net ended and asked for the market data lines again after silence (`A250`): running candles fill their hole since the
    /// loss, and tapes expect earlier prints again without duplicating what already arrived.
    func marketDataLinesRenewed(since lossAt: Date) {
        for (key, line) in barLines where line.isComplete {
            if line.stoodStillAt == nil { barLines[key]?.stoodStillAt = lossAt }
            barLines[key]?.isReplaying = true
            barLines[key]?.waitsToAsk = false
            limitReplay(key, line: line.id)
        }
        for id in tapeLines.keys where tapeLines[id]?.isHeld == true {
            tapeLines[id]?.awaitsEarlier = true
        }
    }

    func expectBarHistories() {
        forget(.bars)
        for key in barLines.keys where barLines[key]?.isComplete == true && barLines[key]?.stoodStillAt == nil {
            barLines[key]?.isReplaying = true
        }
        for key in barLines.keys { waitsForTheEndOfTheOutage(key) }
    }

    func waitForBarHistories() async {
        guard barLines.values.contains(where: \.isReplaying) else { return }
        await reach(.bars, within: configuration.loadSeconds)
    }

    /// After a disconnection the client has forgotten its lines.
    func openBarsAgain() async {
        // The turn of a question for history can be minutes away: nobody waits for it here, and none holds up the next.
        for (old, line) in barLines where line.isComplete || line.waitsToAsk {
            // One whose question never got an answer has no candles: it is asked for whole.
            let key = gapKey(of: old, line, since: line.isComplete ? line.stoodStillAt ?? outage?.lostAt : nil)
            if key != old, barLines[key] == nil {
                barLines[old] = nil
                barLines[key] = line
            }
            let now = barLines[key] == nil ? old : key
            openAtClient(now, line: line.id) { broker, _ in broker.limitReplay(now, line: line.id) }
        }
    }

    func history(
        _ wire: IBWireContract, interval: BarInterval, plan: HistoryPlan, extendedHours: Bool, schedule: SessionSchedule
    ) async throws -> [Bar] {
        guard let size = Self.barSize(interval) else { throw BrokerError.noBars(of: interval) }
        let raw = try await rawBars(
            wire, end: plan.end, duration: plan.duration, size: size, show: "TRADES", useRTH: !extendedHours
        )
        let now = clock.now
        let bars = raw.compactMap { Self.bar($0, interval: interval, schedule: schedule, now: now) }
        noteCandles(wire, interval: interval, came: raw.count, bars: bars, until: plan.end)
        return bars
    }

    /// "Up-to-the-second historical data requires additional subscription for the API." The candles come all the same, without the
    /// newest minutes. IBKR says it with the answer that it is true of.
    static let candlesComeLate = 2_188

    /// - Parameter reachesNow: whether the answer would have brought the newest minutes. An answer without the note says nothing about them
    ///   when it is of an earlier time, of whole days or of a volatility.
    private func noteCandlesComeLate(_ conId: Int32?, _ isLate: Bool, reachesNow: Bool) {
        guard let conId, conId > 0 else { return }
        if isLate { lateCandles.insert(conId) } else if reachesNow { lateCandles.remove(conId) }
    }

    private static func isOfMinutes(_ size: String) -> Bool { ["sec", "min", "hour"].contains { size.contains($0) } }

    /// One history request. No data is an empty list.
    private func rawBars(
        _ wire: IBWireContract, end: Date?, duration: String, size: String, show: String, useRTH: Bool
    ) async throws -> [IBHistoricalDataBar] {
        let reqId = await client.allocateRequestId()
        let request = IBHistoricalDataRequest(
            reqId: reqId, contract: wire, endDateTime: end.map(IBTimeText.utc) ?? "", barSizeSetting: size, duration: duration,
            useRTH: useRTH, whatToShow: show, formatDate: 1, keepUpToDate: false
        )
        let answer: [IBEvent]
        do {
            answer = try await client.answer(to: .reqHistoricalData(request), reqId: reqId, timeoutSeconds: configuration.answerSeconds) {
                switch $0 {
                case .historicalData(let data) where data.reqId == reqId: .take
                case .historicalDataEnd(let end) where end.reqId == reqId: .end
                case .errorMessage(let note) where note.id == reqId && note.errorCode == Self.candlesComeLate: .take
                default: .pass
                }
            }
        } catch IBClientError.classifiedGatewayError(let error) where error.category == .historicalNoData {
            historyAnswered()
            return []
        } catch {
            throw Self.brokerError(error)
        }
        historyAnswered()
        let isOfNow = end == nil && Self.isOfMinutes(size) && show == "TRADES" && wire.exchange != Self.earlyVenue
        noteCandlesComeLate(
            wire.conId, answer.contains { if case .errorMessage = $0 { true } else { false } }, reachesNow: isOfNow
        )
        return answer.flatMap { event -> [IBHistoricalDataBar] in if case .historicalData(let data) = event { data.bars } else { [] } }
    }

    static func bar(_ raw: IBHistoricalDataBar, interval: BarInterval, schedule: SessionSchedule, now: Date) -> Bar? {
        guard raw.open > 0, raw.high > 0, raw.low > 0, raw.close > 0 else { return nil }
        let moment: Date
        let day: TradeDate
        let session: SessionKind
        if let date = TradeDate(yyyymmdd: raw.date) {
            (moment, day, session) = (date.easternDate(minuteOfDay: 570), date, .regular)
        } else if let start = IBTimeText.moment(raw.date) {
            let classified = schedule.session(at: start)
            let resolvedSession: SessionKind
            if classified != .closed {
                resolvedSession = classified
            } else {
                let wall = EasternWallTime(date: start)
                if wall.minuteOfDay < 240 || wall.minuteOfDay >= 1_260 {
                    resolvedSession = .overnight
                } else if wall.minuteOfDay < 570 {
                    resolvedSession = .pre
                } else if wall.minuteOfDay < 960 {
                    resolvedSession = .regular
                } else if wall.minuteOfDay < 1_200 {
                    resolvedSession = .after
                } else {
                    resolvedSession = .early
                }
            }
            (moment, day, session) = (start, schedule.tradeDate(at: start), resolvedSession)
        } else {
            return nil
        }
        // An index has neither a volume nor an average: IB sends -1.
        let volume = IBOrderMapper.whole(raw.volume) ?? 0
        let average = raw.wap.map { NSDecimalNumber(decimal: $0).doubleValue }
        return Bar(
            timestamp: moment, open: raw.open, high: raw.high, low: raw.low, close: raw.close, volume: max(0, volume),
            vwap: average.flatMap { $0 > 0 ? $0 : nil }, tradeCount: raw.barCount.flatMap { $0 >= 0 ? Int($0) : nil }, interval: interval,
            session: session.rawValue, tradeDayOffset: day.calendarDays(from: schedule.tradeDate(at: now))
        )
    }

    /// The size in IB's words; `nil` for a length that IB does not have.
    static func barSize(_ interval: BarInterval) -> String? {
        switch interval {
        case .second1: "1 secs"
        case .second5: "5 secs"
        case .second10: "10 secs"
        case .second15: "15 secs"
        case .second30: "30 secs"
        case .minute1: "1 min"
        case .minute2: "2 mins"
        case .minute3: "3 mins"
        case .minute5: "5 mins"
        case .minute10: "10 mins"
        case .minute15: "15 mins"
        case .minute20: "20 mins"
        case .minute30: "30 mins"
        case .hour1: "1 hour"
        case .hour2: "2 hours"
        case .hour3: "3 hours"
        case .hour4: "4 hours"
        case .hour8: "8 hours"
        case .day1: "1 day"
        case .week1: "1 week"
        case .month1: "1 month"
        case .second45, .quarter1, .year1: nil
        }
    }

    /// A chart of years that is made small has room for centuries. How many years IB takes in one question is not known, only that a
    /// chart of twenty is answered; what is left out here comes when somebody goes on to the left (`A205`).
    static let mostYears = 60

    /// Formats a day count for IBKR's `durationStr`: up to 365 days in `D`, above 365 in years (`Y`) rounded up.
    static func daysDuration(_ days: Int, isCalendarDays: Bool = false) -> String {
        let clamped = max(1, days)
        guard clamped > 365 else { return "\(clamped) D" }
        let perYear = isCalendarDays ? 365 : 252
        return "\((clamped + perYear - 1) / perYear) Y"
    }

    /// The duration that surely holds what a query wants. IB counts days as trading days here, and answers with whole ones.
    static func plan(
        _ query: BarQuery, interval: BarInterval, extendedHours: Bool, schedule: SessionSchedule, now: Date
    ) -> HistoryPlan {
        var end = query.endTimestamp
        if let day = query.tradeDate, end == nil {
            // From 8:00 PM on a minute belongs to the evening before.
            let minute = query.untilMinuteET ?? 1_200
            end = (query.untilMinuteET != nil && minute > 1_200 ? day.addingCalendarDays(-1) : day).easternDate(minuteOfDay: minute)
        }
        if let moment = end, moment >= now { end = nil }
        var plan = HistoryPlan(end: end, duration: "1 D", tradeDate: nil, count: query.maxCount)
        if let since = query.since, end == nil {
            plan.duration = gapDuration(since: since, interval: interval, schedule: schedule, now: now)
            return plan
        }
        guard interval.isIntraday, let length = interval.durationSeconds else {
            let count = max(1, query.maxCount ?? query.durationTradingDays ?? 252)
            if query.maxCount == nil, let days = query.durationTradingDays {
                plan.maxTradingDays = max(1, days)
            }
            switch interval {
            case .week1: plan.duration = count <= 52 ? "\(count) W" : "\(min(mostYears, (count + 51) / 52)) Y"
            case .month1: plan.duration = count <= 12 ? "\(count) M" : "\(min(mostYears, (count + 11) / 12)) Y"
            default: plan.duration = Self.daysDuration(count)
            }
            return plan
        }
        if let days = query.durationTradingDays {
            plan.maxTradingDays = max(1, days)
            plan.duration = Self.daysDuration(days)
        } else if query.tradeDate != nil {
            plan.tradeDate = query.tradeDate
        } else if let count = query.maxCount {
            // A day too many rather than one too few: half days are short, and the running day has only begun.
            let perDay = schedule.normalDayTradingSeconds(extendedHours: extendedHours)
            let days = (max(1, count) * length + perDay - 1) / perDay + 1
            plan.duration = Self.daysDuration(days)
        } else {
            plan.tradeDate = schedule.tradeDate(at: end ?? now)
        }
        // Seconds: IB gives at most 2,000 of the shortest bars at once, and no whole day of bars under a minute.
        switch interval {
        case .second1: plan.duration = "2000 S"
        case .second5: plan.duration = "10000 S"
        case .second10: plan.duration = "14400 S"
        case .second15, .second30: plan.duration = "28800 S"
        default: break
        }
        return plan
    }

    static func keep(_ plan: HistoryPlan, of bars: [Bar], schedule: SessionSchedule, now: Date) -> [Bar] {
        var kept = bars
        if let end = plan.end { kept = kept.filter { $0.timestamp < end } }
        if let day = plan.tradeDate {
            let offset = day.calendarDays(from: schedule.tradeDate(at: now))
            kept = kept.filter { $0.tradeDayOffset == offset }
        }
        if let maxDays = plan.maxTradingDays, !kept.isEmpty {
            let dates = kept.map { BarStatistics.barTradeDate(of: $0, schedule: schedule) }
            let distinct = Set(dates).sorted()
            if distinct.count > maxDays, let firstAllowed = distinct.suffix(maxDays).first {
                kept = kept.enumerated().compactMap { dates[$0.offset] >= firstAllowed ? $0.element : nil }
            }
        }
        if let count = plan.count { kept = Array(kept.suffix(max(0, count))) }
        return kept
    }

    // MARK: - Past sessions

    public func tradingSchedule(for contract: Contract, lastDays: Int) async throws -> [HistoricalDaySchedule] {
        try requireConnected()
        guard lastDays > 0 else { return [] }
        let known = try await resolved(contract)
        // Options have no schedule of their own (`162`): they trade on the days of their underlying, at their own hours.
        let listing = known.kind == .option ? try await resolved(listing: known.symbol) : known
        let wire = IBContractMapper.wire(listing)
        let duration = Self.daysDuration(lastDays)
        // Another listing with the same hours may have been asked for them already (`sharedSchedule`).
        let details = book.details(of: listing)
        async let whole = pastDays(wire, duration: duration, useRTH: false, details: details)
        async let regular = pastDays(wire, duration: duration, useRTH: true, details: details)
        let (all, liquid) = try await (whole, regular)
        if known.kind == .option {
            let own = await schedule(for: known)
            return Array(liquid.map { Self.optionDay($0, schedule: own) }.suffix(lastDays))
        }
        let regularByDay = Dictionary(liquid.map { ($0.tradeDate, $0) }) { first, _ in first }
        return Array(all.map { day in
            guard let hours = regularByDay[day.tradeDate] else { return day }
            return HistoricalDaySchedule(
                tradeDate: day.tradeDate, tradingIntervals: day.tradingIntervals, liquidIntervals: hours.liquidIntervals,
                regularOpenMinute: hours.regularOpenMinute, regularCloseMinute: hours.regularCloseMinute,
                extendedCloseMinute: day.extendedCloseMinute ?? hours.regularCloseMinute,
                includesEarlyInTradingHours: day.includesEarlyInTradingHours, hasEarlyPauseGap: day.hasEarlyPauseGap
            )
        }.suffix(lastDays))
    }

    private func pastDays(
        _ wire: IBWireContract, duration: String, useRTH: Bool, details: IBWireContractDetails?
    ) async throws -> [HistoricalDaySchedule] {
        do {
            let event = try await client.sharedSchedule(
                of: wire, duration: duration, useRTH: useRTH, hours: details.map { [$0.tradingHours, $0.liquidHours, $0.timeZoneId] }
            )
            return IBHistoricalScheduleConverter.parse(event, ofRegularHours: useRTH).days
        } catch {
            throw Self.brokerError(error)
        }
    }

    /// A day of the underlying with the hours of an option: some close at 4:15 PM, and at 1:15 PM on a half day.
    static func optionDay(_ day: HistoricalDaySchedule, schedule: SessionSchedule) -> HistoricalDaySchedule {
        let date = day.tradeDate
        let isHalf = (day.regularCloseMinute ?? 960) < 960
        let extra = schedule.defaultRegularCloseMinute - 960
        let close = isHalf ? (day.regularCloseMinute ?? 780) + extra : schedule.defaultRegularCloseMinute
        func interval(_ from: Int, _ to: Int) -> [HoursInterval] {
            (try? HoursInterval(
                start: EasternWallTime(calendarDate: date, minuteOfDay: from), end: EasternWallTime(calendarDate: date, minuteOfDay: to)
            )).map { [$0] } ?? []
        }
        let open = schedule.defaultRegularOpenMinute
        guard schedule.hasExtendedSessions else {
            let hours = interval(open, close)
            return HistoricalDaySchedule(
                tradeDate: date, tradingIntervals: hours, liquidIntervals: hours, regularOpenMinute: open, regularCloseMinute: close,
                extendedCloseMinute: close, includesEarlyInTradingHours: false, hasEarlyPauseGap: false
            )
        }
        let end = isHalf ? 795 : schedule.defaultExtendedCloseMinute
        return HistoricalDaySchedule(
            tradeDate: date,
            tradingIntervals: interval(schedule.defaultPreMarketOpenMinute, schedule.defaultPreMarketCloseMinute) + interval(open, end),
            liquidIntervals: interval(open, close), regularOpenMinute: open, regularCloseMinute: close, extendedCloseMinute: end,
            includesEarlyInTradingHours: false, hasEarlyPauseGap: false
        )
    }

    // MARK: - Volatility and volume by price

    public func volatilityHistory(for contract: Contract, kind: VolatilityKind, lastDays: Int) async throws -> [VolatilityPoint] {
        try requireConnected()
        guard lastDays > 0 else { return [] }
        // The volatility of an option is that of its underlying: IB keeps it with the listing.
        let known = contract.kind == .option ? try await resolved(listing: contract.symbol) : try await resolved(contract)
        return try await dailyPoints(IBContractMapper.wire(known), show: kind.ibWhatToShow, days: lastDays)
    }

    /// One value for each of the last trading days, oldest first.
    func dailyPoints(_ wire: IBWireContract, show: String, days: Int) async throws -> [VolatilityPoint] {
        let raw = try await rawBars(
            wire, end: nil, duration: Self.daysDuration(days), size: "1 day", show: show, useRTH: true
        )
        return raw.compactMap { bar in
            guard let day = TradeDate(yyyymmdd: String(bar.date.prefix(8))), bar.close > 0 else { return nil }
            return VolatilityPoint(tradeDate: day, value: bar.close, open: bar.open, high: bar.high, low: bar.low)
        }.suffix(days)
    }

    public func volumeProfile(contract: Contract, regularHoursOnly: Bool) async throws -> [VolumePriceBucket] {
        try requireConnected()
        let known = try await resolved(contract)
        guard known.kind != .index else { return [] }
        let reqId = await client.allocateRequestId()
        let request = IBHistogramDataRequest(
            reqId: reqId, contract: IBContractMapper.wire(known), useRTH: regularHoursOnly, timePeriod: "5 days"
        )
        let answer = try await ask(.reqHistogramData(request), reqId: reqId) { event in
            if case .histogramData(let data) = event, data.reqId == reqId { .takeLast } else { .pass }
        }
        let buckets = answer.flatMap { event -> [VolumePriceBucket] in
            guard case .histogramData(let data) = event else { return [] }
            return data.entries.compactMap { entry in
                entry.size.map { VolumePriceBucket(price: entry.price, size: NSDecimalNumber(decimal: $0).doubleValue) }
            }
        }
        // IB answers with every price that traded.
        return BarStatistics.mergeVolumeBuckets(buckets)
    }
}

private extension Bar {
    func with(_ print: TradePrint) -> Bar {
        let total = volume + print.size
        return Bar(
            timestamp: timestamp, open: open, high: max(high, print.price), low: min(low, print.price), close: print.price, volume: total,
            vwap: total > 0 ? ((vwap ?? close) * Double(volume) + print.price * Double(print.size)) / Double(total) : nil,
            tradeCount: (tradeCount ?? 0) + 1, interval: interval, session: session, tradeDayOffset: tradeDayOffset
        )
    }
}
