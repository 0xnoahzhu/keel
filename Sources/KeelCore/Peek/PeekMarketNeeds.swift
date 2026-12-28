import Foundation
import KeelDomain
import KeelStorage

// MARK: - The Needs of the Open Tab

extension KeelStore {

    /// Tells the hub what the open tab of the panel shows, or gives everything back when the panel cannot be seen.
    ///
    /// Asking twice for the same costs nothing. As long as the contract of a symbol is unknown only its facts are asked for;
    /// the rest follows when they have arrived.
    ///
    /// - Returns: whether the needs changed.
    @discardableResult
    public func updatePeekMarketNeeds(isVisible: Bool = true) -> Bool {
        guard isVisible, overlays.isPeekOpen, !isLocked else {
            let held = market.needs(for: .peek)
            guard !held.isEmpty else { return false }
            rememberReturned(held)
            market.release(.peek)
            return true
        }
        let needs = peekMarketNeeds()
        let held = market.needs(for: .peek)
        guard needs != held else { return false }
        rememberReturned(held.subtracting(needs))
        market.setNeeds(needs, for: .peek)
        // The panel shows what it asked for: another set of needs is another picture.
        cachedPeekPanelEntry = nil
        return true
    }

    /// What is given back stops moving. When it is asked for again, its last value is not shown as if it were new.
    private func rememberReturned(_ needs: Set<MarketNeed>) {
        let heldElsewhere = Set(
            market.activeSurfaces.filter { $0 != .peek }.flatMap { market.needs(for: $0).compactMap(PeekMarketData.movingKey(of:)) }
        )
        for need in needs {
            guard let key = PeekMarketData.movingKey(of: need), !heldElsewhere.contains(key) else { continue }
            let asOf: Date? = switch need {
            case .quote(let contract): market.quote(contract).asOf
            case .book(let contract, _): market.book(contract).asOf
            case .bars(let series, _): market.bars(series).asOf
            case .chain(let symbol, let expiry): market.chain(symbol, expiry: expiry).asOf
            default: nil
            }
            peekState.returnedReadings[key] = asOf.map { PeekReturnedReading(asOf: $0, returnedAt: clock.now) }
        }
    }

    /// The readings that stopped moving after they were given back: the hub keeps them for a moment, and asks again afterwards.
    internal func stalePeekReadings() -> [String: Date] {
        let kept = market.configuration.releaseGraceSeconds + 1.0
        return peekState.returnedReadings.compactMapValues { returned in
            clock.now.timeIntervalSince(returned.returnedAt) > kept ? returned.asOf : nil
        }
    }

    /// What the open tab of the panel shows, for the row that is selected now.
    internal func peekMarketNeeds() -> Set<MarketNeed> {
        let positions = effectivePositions
        let executions = resolvedAllExecutionsForPeek()
        let completed = effectiveCompletedOrders
        let target = resolvePeekTarget(
            positions: positions,
            openOrders: effectiveOpenOrders,
            completedOrders: completed,
            executions: executions
        )
        var needs = PeekNeedBuilder(
            replayDate: replayEngine.isReplaying ? replayEngine.moment.tradeDate : nil,
            contract: { [market] in market.knownContract($0) }
        )
        let range = peekState.selectedRange
        let schedule = SessionSchedule.usEquities
        let today = needs.replayDate ?? schedule.tradeDate(at: clock.now)

        func rangeSeries(_ range: PeekChartRange) -> PeekBarSeries {
            switch range {
            case .oneDay: .today
            case .fiveDays: .fiveDays
            case .oneMonth, .oneYear: .daily
            }
        }
        /// The chart of something that happened at `moment`: on 1D the day itself, when it is a past one.
        func eventSeries(at moment: Date) -> Set<PeekBarSeries> {
            let date = schedule.tradeDate(at: moment)
            let day: PeekBarSeries = date == today ? .today : .day(date)
            return range == .oneDay ? [day] : [day, rangeSeries(range)]
        }

        switch target {
        case .stockPosition(_, let symbol):
            switch peekState.preferredTab {
            case .overview: needs.add(symbol, [rangeSeries(range)])
            case .details:
                needs.add(symbol, [.today, .daily])
                needs.addEarnings(symbol)
                needs.addVolatility(symbol)
            case .book: needs.addBook(symbol)
            case .news: needs.addNews(symbol, isOwnEmpty: hasNoOwnPeekHeadlines(symbol))
            }

        case .symbol(let symbol):
            switch peekState.preferredTab {
            case .overview:
                needs.add(symbol, [rangeSeries(range), .daily])
                needs.addVolatility(symbol)
            case .details:
                needs.add(symbol, [.today, .daily])
                needs.addEarnings(symbol)
                needs.addVolatility(symbol)
            case .book: needs.addBook(symbol)
            case .news: needs.addNews(symbol, isOwnEmpty: hasNoOwnPeekHeadlines(symbol))
            }

        case .optionPosition(let id, let symbol):
            needs.add(symbol, peekState.preferredTab == .details ? [] : [rangeSeries(range)])
            if let contract = positions.first(where: { $0.id == id })?.contract, let option = contract.option {
                needs.addOption(contract)
                needs.addChain(symbol, expiry: option.expiry)
            }

        case .optionContract(let contract):
            let showsPrice = peekState.contractPictureMode == .price && peekState.preferredTab != .details
            needs.add(contract.symbol, showsPrice ? [.today] : [])
            if let option = contract.option {
                needs.addOption(contract)
                needs.addChain(contract.symbol, expiry: option.expiry)
            }

        case .severalPositions(let ids, _):
            let selected = ids.compactMap { id in positions.first { $0.id == id } }
            let stocks = selected.filter { $0.contract.kind != .option }
            for position in selected {
                let isDrawn = position.contract.kind != .option || (stocks.isEmpty && position.id == selected.first?.id)
                needs.add(position.contract.symbol, isDrawn ? [rangeSeries(range)] : [])
            }

        case .index(let symbol):
            needs.add(symbol, [rangeSeries(range), .daily])
            if let proxy = PeekInstrument(symbol: symbol, contract: market.knownContract(symbol), facts: market.facts(symbol).value, today: today).proxyETFSymbol {
                needs.add(proxy, [])
            }
            needs.add(PeekMarketAndNoticeKinds.companionIndex(of: symbol), [])

        case .workingOrder(let id, let symbol):
            var series: Set<PeekBarSeries> = [.today]
            if peekState.preferredTab != .details { series.insert(rangeSeries(range)) }
            if let placed = peekState.sessionOrderPlacedAtById[id], schedule.tradeDate(at: placed) < today { series.insert(.daily) }
            needs.add(symbol, series)
            // An option is compared with its own price, a combination with those of its legs (A104).
            if let order = effectiveOpenOrders.first(where: { $0.id == id }) {
                for contract in order.isCombo ? order.comboLegs.compactMap(\.contract) : [order.contract] where contract.kind == .option {
                    needs.addOption(contract)
                }
            }

        case .fill(let id, let symbol):
            guard let fill = executions.first(where: { $0.id == id || $0.execId == id }) else { break }
            needs.add(symbol, eventSeries(at: fill.timestamp))

        case .cancelledOrder(let id, let symbol):
            guard let order = completed.first(where: { $0.id == id || $0.order.id == id }) else { break }
            needs.add(symbol, eventSeries(at: order.completedAt ?? clock.now))

        case .notification(let id, let symbol):
            guard let entry = notificationEntries.first(where: { $0.id == id }) else { break }
            needs.add(symbol, eventSeries(at: entry.item.timestamp))

        case .trade(let trade):
            // Without a contract there is nothing to ask for: the panel says so.
            if trade.contract.contract != nil { needs.add(trade.contract.symbol, eventSeries(at: trade.time)) }

        case .tradingDay(let date):
            for contract in peekDayContracts(date, executions: fillsOfRunningDay) {
                needs.addDay(contract, date: date, today: today, liveDate: schedule.tradeDate(at: clock.now))
            }

        case .alert(let id, let symbol):
            guard let rule = alertEngineState.rules.first(where: { $0.id == id }) else { break }
            // Account alerts invent no stock and need zero market data lines.
            guard rule.subject.category != .account, let symbol else { break }
            let spec = ChartIntervalCatalog.spec(for: resolvedAlertPreviewChartIntervalId(for: rule))
            needs.addAlert(
                symbol: symbol,
                rule: rule,
                intervalSpec: spec
            )
        }
        return needs.needs
    }

    /// Bar series key and bar count for the Alert preview chart (goes strictly through `PeekMarketNeeds`, never adding extra lines).
    internal func alertPreviewChartSeries(of underlying: Contract, intervalId: String? = nil) -> (key: MarketBarSeriesKey, count: Int) {
        let spec = ChartIntervalCatalog.spec(for: intervalId ?? peekState.alertPreviewChartIntervalId)
        let replayDate = replayEngine.isReplaying ? replayEngine.moment.tradeDate : nil
        return Self.alertPreviewSeriesSpec(for: underlying, spec: spec, replayDate: replayDate)
    }

    nonisolated internal static func alertPreviewSeriesSpec(
        for contract: Contract,
        spec: ChartIntervalSpec,
        replayDate: TradeDate?
    ) -> (key: MarketBarSeriesKey, count: Int) {
        let extended = true
        let isLive = replayDate == nil
        if spec.barInterval == .minute5 {
            return PeekBarSeries.today.request(for: contract, replayDate: replayDate)
        }
        let isIntraday = spec.barInterval.isIntraday
        let key = MarketBarSeriesKey(
            contract: contract,
            interval: spec.barInterval.composition?.part ?? spec.barInterval,
            extendedHours: isIntraday ? extended : false,
            isLive: isIntraday && isLive,
            tradeDate: replayDate
        )
        let count: Int
        if isIntraday {
            count = ChartSeriesRequest.askedCount(
                alertPreviewCandleCount(spec.barInterval), of: spec.barInterval, extendedHours: extended, schedule: .usEquities
            )
        } else {
            count = PeekBarSeries.dailyCount
        }
        return (key, count)
    }

    private nonisolated static func alertPreviewCandleCount(_ interval: BarInterval) -> Int {
        guard interval.isIntraday else { return PeekBarSeries.dailyCount }
        return max(PeekBarSeries.dayCount, 86_400 / max(60, interval.durationSeconds ?? 300))
    }

    /// Candles for the Alert preview chart, cut at the replayed moment if replaying.
    public func alertPreviewChartBars(of underlying: Contract, intervalId: String? = nil) -> MarketReading<[Bar]> {
        let series = alertPreviewChartSeries(of: underlying, intervalId: intervalId)
        var reading = market.bars(series.key)
        if case .waiting = reading, !replayEngine.isReplaying, let last = market.keptBars(series.key).last {
            reading = .ready(market.keptBars(series.key), asOf: last.timestamp)
        }
        guard case .ready(var bars, let asOf) = reading else { return reading }
        if replayEngine.isReplaying {
            let minutesKey = PeekBarSeries.minutes.request(for: underlying, replayDate: replayEngine.moment.tradeDate).key
            let dailyKey = PeekBarSeries.daily.request(for: underlying, replayDate: replayEngine.moment.tradeDate).key
            let minutes = market.bars(minutesKey)
            guard case .ready(let minuteBars, _) = minutes else { return minutes }
            bars = ReplayBars.cut(
                bars,
                at: replayEngine.moment.timestamp,
                minutes: minuteBars,
                dailyBars: market.bars(dailyKey).value ?? [],
                regularHoursOnly: !series.key.extendedHours && series.key.interval.isIntraday,
                schedule: market.facts(underlying).value?.schedule ?? .usEquities
            )
        }
        let interval = ChartIntervalCatalog.spec(for: intervalId ?? peekState.alertPreviewChartIntervalId).barInterval
        guard interval.composition != nil else { return .ready(Array(bars.suffix(series.count)), asOf: asOf) }
        // The first one may lack its beginning: the last ones of more than are shown.
        let candles = BarFolding.fold(bars, into: interval, schedule: chartSchedule(for: underlying))
        return .ready(Array(candles.suffix(Self.alertPreviewCandleCount(interval))), asOf: asOf)
    }

    public func alertPreviewChartBarCount(plotWidth: Double, intervalId: String? = nil) -> Int {
        let spec = ChartIntervalCatalog.spec(for: intervalId ?? peekState.alertPreviewChartIntervalId)
        return Self.fittingBarCount(plotWidth: max(0, plotWidth), interval: spec.barInterval, zoomLevel: 0)
    }

    public func alertPreviewChartCloseBefore(_ shown: [Bar], of underlying: Contract, intervalId: String? = nil) -> Double? {
        guard let first = shown.first else { return nil }
        let key = alertPreviewChartSeries(of: underlying, intervalId: intervalId).key
        return market.bars(key).value?.last { $0.timestamp < first.timestamp }?.close
    }

    public func alertPreviewChartEndNote(of underlying: Contract, intervalId: String? = nil) -> String? {
        let key = alertPreviewChartSeries(of: underlying, intervalId: intervalId).key
        guard market.bars(key).isWaiting, !replayEngine.isReplaying else { return nil }
        return keelWaitsNote(key, lastBar: market.keptBars(key).last) ?? silentHistoryNote(lastBar: market.keptBars(key).last, of: key)
    }

    /// The symbol's own headlines have been answered, and there are none.
    private func hasNoOwnPeekHeadlines(_ symbol: String) -> Bool {
        let reading = market.headlines(symbol)
        return reading.value?.isEmpty == true || reading.error != nil
    }

    // MARK: - Fills of Today

    /// The contracts whose prices the P&L of `date` needs: what is held now, and what was traded since.
    internal func peekDayContracts(_ date: TradeDate, executions: [OrderExecution]) -> [Contract] {
        guard let account = liveAccount?.accountId else { return [] }
        var seen = Set<String>()
        let held = livePositions.filter { $0.accountId == account && $0.quantity != 0 }.map(\.contract)
        let traded = executions
            .filter { $0.accountId == account && SessionSchedule.usEquities.tradeDate(at: $0.timestamp) >= date }
            .map(\.contract)
        return (held + traded).filter { seen.insert($0.id).inserted }
    }

    /// Asks for the quote at the moment of the fill whose details are open. It costs a historical request, so nothing is
    /// asked before somebody looks, and a quote that has come is kept.
    public func loadPeekFillQuote() async {
        guard overlays.isPeekOpen, !isLocked, connectionState.isConnected, peekState.preferredTab == .details,
              case .fill(let id, _) = resolvePeekTarget(
                  positions: effectivePositions,
                  openOrders: effectiveOpenOrders,
                  completedOrders: effectiveCompletedOrders,
                  executions: resolvedAllExecutionsForPeek()
              ) else {
            if peekState.fillQuoteAskedFor != nil { peekState.fillQuoteAskedFor = nil }
            return
        }
        guard peekState.fillQuoteAskedFor != id,
              let fill = resolvedAllExecutionsForPeek().first(where: { $0.id == id || $0.execId == id }),
              peekState.fillQuotes[fill.id] == nil else { return }
        peekState.fillQuoteAskedFor = id
        guard let quote = await broker.quoteAtFill(contract: fill.contract, at: fill.timestamp) else { return }
        peekState.fillQuotes[fill.id] = quote
        notifyT16StateChanged()
    }

    /// Waits until everything the open tab of the panel asks for has been answered. For pictures and tests.
    public func settlePeek() async {
        await loadPeekFillQuote()
        for _ in 0..<6 {
            let changed = updatePeekMarketNeeds()
            await market.settled()
            if !changed { break }
        }
        cachedPeekPanelEntry = nil
    }
}

/// A quote, book, chain or running series of the panel that was given back.
public struct PeekReturnedReading: Sendable, Hashable, Codable {
    /// When its last value arrived.
    let asOf: Date
    let returnedAt: Date
}

// MARK: - Collecting Needs

private struct PeekNeedBuilder {
    let replayDate: TradeDate?
    let contract: (String) -> Contract?
    private(set) var needs: Set<MarketNeed> = []

    init(replayDate: TradeDate?, contract: @escaping (String) -> Contract?) {
        self.replayDate = replayDate
        self.contract = contract
    }

    /// The head's price and `series`. In a replay the price is made of the bars of the day and the close before it.
    mutating func add(_ rawSymbol: String, _ series: Set<PeekBarSeries>) {
        let symbol = PeekBuildContext.normalized(rawSymbol)
        needs.insert(.facts(symbol))
        guard let contract = contract(symbol) else { return }
        if replayDate == nil {
            needs.insert(.quote(contract))
        }
        for one in replayDate == nil ? series : series.union([.minutes, .today, .daily]) {
            needs.insert(one.need(for: contract, replayDate: replayDate))
        }
    }

    /// The estimated day of the next earnings, of the one stock the panel is about.
    mutating func addEarnings(_ rawSymbol: String) {
        let symbol = PeekBuildContext.normalized(rawSymbol)
        guard replayDate == nil, contract(symbol)?.kind == .stock else { return }
        needs.insert(.earnings(symbol))
    }

    /// IB keeps no book of the past: a replay asks for none.
    mutating func addBook(_ rawSymbol: String) {
        add(rawSymbol, [])
        let symbol = PeekBuildContext.normalized(rawSymbol)
        guard replayDate == nil, let contract = contract(symbol) else { return }
        needs.insert(.book(contract, rows: 10))
        needs.insert(.trades(contract))
    }

    /// The symbol's own headlines, and those of the whole market when it has none.
    mutating func addNews(_ rawSymbol: String, isOwnEmpty: Bool) {
        add(rawSymbol, [])
        needs.insert(.headlines(symbol: PeekBuildContext.normalized(rawSymbol), limit: PeekStageBuilder.newsLimit))
        if isOwnEmpty {
            needs.insert(.headlines(symbol: nil, limit: PeekStageBuilder.newsLimit))
        }
    }

    /// The option's own line (`A93`). The past has no quotes of options.
    mutating func addOption(_ contract: Contract) {
        guard replayDate == nil else { return }
        needs.insert(.quote(contract))
    }

    /// The volatility of 30 days, from the same history as the facts of Trade: IB's tick for the historical one stops outside
    /// regular hours (`A93`).
    mutating func addVolatility(_ rawSymbol: String) {
        guard replayDate == nil, let contract = contract(PeekBuildContext.normalized(rawSymbol)), contract.isTradable else { return }
        needs.insert(.volatility(contract, kind: .realized, lastDays: 252))
    }

    mutating func addChain(_ rawSymbol: String, expiry: String) {
        guard replayDate == nil, !expiry.isEmpty else { return }
        needs.insert(.chain(PeekBuildContext.normalized(rawSymbol), expiry: expiry))
    }

    /// What an alert preview needs: at most one quote line for the symbol (plus the option's own quote when on an option)
    /// and the single bar series for the chosen candle length — never more lines than the symbol preview asks for (`A164`).
    mutating func addAlert(symbol rawSymbol: String, rule: AlertRule, intervalSpec: ChartIntervalSpec) {
        let symbol = PeekBuildContext.normalized(rawSymbol)
        needs.insert(.facts(symbol))
        if let contract = contract(symbol) {
            if replayDate == nil {
                needs.insert(.quote(contract))
            }
            let series = KeelStore.alertPreviewSeriesSpec(for: contract, spec: intervalSpec, replayDate: replayDate)
            needs.insert(.bars(series.key, count: series.count))
            if replayDate != nil {
                needs.insert(PeekBarSeries.minutes.need(for: contract, replayDate: replayDate))
                needs.insert(PeekBarSeries.daily.need(for: contract, replayDate: replayDate))
            } else if rule.condition.kind == .movingAverage || rule.condition.kind == .exponentialMovingAverage {
                // Historical daily bars (`isLive: false`, 0 live lines) for daily MA/EMA `now …` reading.
                needs.insert(PeekBarSeries.daily.need(for: contract, replayDate: nil))
            }
        }
        if case .option(let optContract, _) = rule.subject {
            addOption(optContract)
        }
    }

    /// The prices of one contract on `date`, and its close on the trading day before.
    ///
    /// - Parameter liveDate: the trade date now, also in a replay: the closes are counted back from it.
    mutating func addDay(_ contract: Contract, date: TradeDate, today: TradeDate, liveDate: TradeDate) {
        let day: PeekBarSeries = date == today ? .today : .day(date)
        needs.insert(day.need(for: contract, replayDate: replayDate))
        needs.insert(.closes(of: contract, before: date, today: liveDate))
    }
}
