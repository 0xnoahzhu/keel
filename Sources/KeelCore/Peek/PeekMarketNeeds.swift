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
        }
        return needs.needs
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

    /// The prices of one contract on `date`, and its close on the trading day before.
    ///
    /// - Parameter liveDate: the trade date now, also in a replay: the closes are counted back from it.
    mutating func addDay(_ contract: Contract, date: TradeDate, today: TradeDate, liveDate: TradeDate) {
        let day: PeekBarSeries = date == today ? .today : .day(date)
        needs.insert(day.need(for: contract, replayDate: replayDate))
        needs.insert(.closes(of: contract, before: date, today: liveDate))
    }
}
