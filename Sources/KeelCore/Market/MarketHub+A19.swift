import Foundation
import KeelDomain

// MARK: - A19: Volatility History

extension MarketHub {
    /// Daily volatility for `needs`: IB's own history where it gives one, else the single figure of the contract's facts.
    func volatilitySamples(
        for contract: Contract,
        kind: MarketVolatilityKind,
        lastDays: Int
    ) async throws -> (samples: [MarketVolatilitySample], missing: BrokerError?) {
        var missing: BrokerError?
        do {
            let points = try await broker.volatilityHistory(
                for: contract,
                kind: kind == .implied ? .implied : .realized,
                lastDays: lastDays
            )
            if !points.isEmpty {
                return (
                    points.sorted { $0.tradeDate < $1.tradeDate }.map { MarketVolatilitySample(tradeDate: $0.tradeDate, value: $0.value) },
                    nil
                )
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Without a history the figure of this moment still stands in the facts; the reason goes with it (`A96`).
            missing = Self.asBrokerError(error)
        }
        let facts = try await broker.contractMetadata(for: contract)
        let figure = kind == .implied ? facts.optionImpliedVolatility : facts.historicalVolatility
        guard let figure, figure.isFinite, figure > 0 else { return ([], missing) }
        return ([MarketVolatilitySample(tradeDate: facts.schedule.tradeDate(at: clock.now), timestamp: clock.now, value: figure)], missing)
    }
}

// MARK: - A19: What the Trade Page, the Option Chain and the Order Window Read

extension KeelStore {
    /// The contract of a stock, an ETF or an index: IB's own once it has answered, else the one the store knows.
    func brokerContract(forSymbol rawSymbol: String) -> Contract? {
        let symbol = (try? Contract.normalizeUSSymbol(rawSymbol)) ?? rawSymbol.uppercased()
        if let contract = market.facts(symbol).value?.contract, contract.kind != .option { return contract }
        return equityOrIndexContract(forSymbol: symbol)
    }

    /// The volatility of a stock or an ETF for 30 days (`MarketHub.newestVolatility`).
    func newestVolatility(of contract: Contract, kind: MarketVolatilityKind) -> Double? {
        market.newestVolatility(of: contract, kind: kind)
    }

    /// Why there is nothing to show, in one sentence and in the user's language.
    public func refusalText(for error: any Error) -> String {
        guard let refusal = error as? BrokerError else { return explained(error.localizedDescription) }
        switch refusal {
        case .gatewayError(let code, _) where code == MarketHub.bookLimitErrorCode:
            return localizer.string("tradeDetail.refused.threeBooks")
        case .gatewayError(let code, _) where code == MarketHub.tradesLimitErrorCode:
            return localizer.string("tradeDetail.refused.fiveTradeStreams")
        case .gatewayError(-1, _):
            return localizer.string("market.askedAgain")
        case .gatewayError(0, _) where refusal == .noAnswerInTime:
            return localizer.string("gateway.fact.noAnswer")
        case .gatewayError(let code, _) where code != 0 && MarketHub.isSilence(refusal):
            return connectionState.isConnected ? (historyAwayNote ?? localizer.string("market.historySilent")) : noConnectionText
        case _ where MarketHub.isTakenElsewhere(refusal):
            return localizer.string("market.elsewhere")
        case .notConnected:
            return localizer.string(isOnlyIBKRAway ? "tradeDetail.refused.serversAway" : "tradeDetail.refused.offline")
        case .articleIsPDF:
            return localizer.string("tradeDetail.refused.pdf")
        default:
            return explained(refusal.description)
        }
    }

    // MARK: Days

    /// The trade date of this moment, also while a past day is replayed.
    var liveTradeDate: TradeDate { SessionSchedule.usEquities.tradeDate(at: clock.now) }

    /// The place of a calendar day on the axis on which `ReplayEngine` counts days.
    func replayDayIndex(of day: TradeDate) -> Int {
        let moment = replayEngine.moment
        return moment.tradeDayOffset + day.calendarDays(from: moment.tradeDate)
    }

    func calendarDate(atReplayDayIndex index: Int) -> TradeDate {
        let moment = replayEngine.moment
        return moment.tradeDate.addingCalendarDays(index - moment.tradeDayOffset)
    }

    /// Replays the moment at which something happened.
    @discardableResult
    public func enterReplay(at timestamp: Date) -> Bool {
        let wall = EasternWallTime(date: timestamp)
        return enterReplay(on: wall.calendarDate, minuteET: wall.minuteOfDay)
    }

    /// Replays a minute of a calendar day; an evening or a weekend belongs to the next trade date and stands before its midnight.
    @discardableResult
    func enterReplay(on day: TradeDate, minuteET: Int) -> Bool {
        let owning = SessionSchedule.usEquities.tradeDate(wallTime: EasternWallTime(calendarDate: day, minuteOfDay: minuteET))
        return enterReplay(
            dayOffset: replayDayIndex(of: owning),
            relativeMinuteET: day.calendarDays(from: owning) * 1_440 + minuteET
        )
    }

    // MARK: Time and Sales

    /// How many prints came after the list was frozen. Both lists have the newest print first; the older ones may have fallen off the end.
    static func printsArrived(in current: [TradePrint], since frozen: [TradePrint]) -> Int {
        guard !frozen.isEmpty else { return current.count }
        for start in current.indices where current[start] == frozen[0] {
            let overlap = min(frozen.count, current.count - start)
            if current[start..<(start + overlap)].elementsEqual(frozen[..<overlap]) { return start }
        }
        return current.count
    }

    // MARK: News

    /// A headline whose text IB did not give: the reader keeps its frame and says why.
    static func articleWithoutText(of headline: NewsHeadline, sentence: String) -> NewsArticleBody {
        NewsArticleBody(
            id: headline.articleId,
            articleId: headline.articleId,
            providerCode: headline.providerCode,
            providerName: headline.providerName,
            timestamp: headline.timestamp,
            tradeDate: headline.tradeDate,
            dayOffset: headline.dayOffset,
            minuteET: headline.minuteET,
            timeLabel: headline.timeLabel,
            headline: headline.headline,
            relatedSymbols: headline.relatedSymbols,
            paragraphs: [sentence]
        )
    }
}

// MARK: - A19: Needs of the Details Pane

extension KeelStore {
    /// Declares what the open tab of the details pane reads, or gives everything back when the pane cannot be seen.
    public func syncTradeDetailNeeds(isVisible: Bool, symbol explicitSymbol: String? = nil) {
        guard isVisible, isStarted else {
            market.release(.tradeDetail)
            return
        }
        let symbol = explicitSymbol ?? navigation.activeSymbol
        var needs: Set<MarketNeed> = [.facts(symbol)]
        switch tradeDetailState.activeTab {
        case .book:
            if let contract = brokerContract(forSymbol: symbol) {
                needs.insert(.quote(contract))
                if contract.kind.hasOrderBook {
                    needs.insert(.book(contract, rows: 10))
                    needs.insert(.trades(contract))
                }
            }
        case .news:
            needs.insert(.headlines(symbol, limit: 12))
            needs.insert(.newsProviders)
        case .facts:
            if let contract = brokerContract(forSymbol: symbol) {
                needs.insert(.quote(contract))
                needs.insert(.volatility(contract, kind: .realized, lastDays: 252))
                if contract.kind != .index {
                    needs.insert(.volatility(contract, kind: .implied, lastDays: 252))
                }
                if contract.kind == .stock || contract.kind == .etf { needs.insert(.figures(contract)) }
                if contract.kind == .stock { needs.insert(.earnings(symbol)) }
            }
        case .activity:
            break
        }
        market.setNeeds(needs, for: .tradeDetail)
    }
}

// MARK: - A19: IB's Option Model

/// The last question to IB's option model: at which price of the underlying it was asked, and what came back.
struct OptionModelAsk: Sendable {
    var spot: Double
    var answer: MarketReading<OptionModelQuote> = .waiting
    var askedAt: Date
    /// How often IBKR has refused it in a row.
    var refusals = 0
    var isOpen = true

    /// Seconds until the question may be asked again: a price that moves does not need a new answer more often than once a second, and what
    /// is refused is refused again (`JN4-L5`).
    var pause: TimeInterval { [1, 15, 60, 300][min(refusals, 3)] }
}

extension MarketHub {
    private func modelKey(_ question: OptionModelQuestion, spot: Double) -> MarketOptionModelKey {
        MarketOptionModelKey(
            contract: question.contract,
            optionPrice: question.optionPrice,
            impliedVol: question.impliedVolatility,
            spot: spot
        )
    }

    /// The answer so far. Reading asks nothing.
    func modelReading(_ question: OptionModelQuestion, spot: Double) -> MarketReading<OptionModelQuote> {
        optionModelReadings[modelKey(question, spot: spot)] ?? .waiting
    }

    /// An answer that a newer one replaced is not kept: the price of the underlying never stops moving.
    func forgetModel(_ question: OptionModelQuestion, spot: Double) {
        optionModelReadings.removeValue(forKey: modelKey(question, spot: spot))
    }
}

extension KeelStore {
    /// A move of the underlying below two hundredths of a percent asks IB nothing new.
    private static let modelSpotTolerance = 0.000_2

    /// What IB's option model says to `questions`. A question is asked again when the underlying has moved, never while the
    /// last one is still open, and the old answer stands until the new one is there.
    public func optionModels(
        for questions: [OptionModelQuestion],
        spot: Double?
    ) -> [OptionModelQuestion: MarketReading<OptionModelQuote>] {
        let wanted = Set(questions)
        for (question, ask) in trading.modelAsks where !wanted.contains(question) {
            market.forgetModel(question, spot: ask.spot)
            trading.modelAsks[question] = nil
        }
        guard isStarted, connectionState.isConnected, let spot, spot > 0 else {
            return trading.modelAsks.mapValues(\.answer)
        }
        func send(_ question: OptionModelQuestion) {
            _ = market.optionModel(
                contract: question.contract,
                optionPrice: question.optionPrice,
                impliedVol: question.impliedVolatility,
                spot: spot
            )
        }
        for question in wanted {
            guard var ask = trading.modelAsks[question] else {
                trading.modelAsks[question] = OptionModelAsk(spot: spot, askedAt: clock.now)
                send(question)
                continue
            }
            let reading = market.modelReading(question, spot: ask.spot)
            guard !reading.isWaiting else { continue }
            if ask.isOpen {
                ask.isOpen = false
                ask.refusals = reading.error == nil ? 0 : ask.refusals + 1
            }
            ask.answer = reading
            if clock.now.timeIntervalSince(ask.askedAt) >= ask.pause, abs(spot - ask.spot) > ask.spot * Self.modelSpotTolerance {
                market.forgetModel(question, spot: ask.spot)
                ask.spot = spot
                ask.askedAt = clock.now
                ask.isOpen = true
                send(question)
            }
            trading.modelAsks[question] = ask
        }
        return trading.modelAsks.mapValues(\.answer)
    }
}

// MARK: - A19: Figures That Move While a Chain Is on Screen

extension OptionExpirationSpec {
    /// The same expiry with its days and its expected move at `now` and at the price of now. `standIn` is the volatility of the
    /// underlying, for an expiry that came before the broker knew one (`A82`). Without any the move stays as it came. `newest` is
    /// what is known now, and goes before the figure the expiry came with (`A93`).
    func counted(at now: Date, spot: Double?, volatility standIn: Double? = nil, newest: Double? = nil) -> OptionExpirationSpec {
        let days = OptionExpiryTime.daysLeft(until: tradeDate, at: now)
        var move = (dollars: expectedMove, percent: expectedMovePercent)
        let volatility = newest.flatMap { $0 > 0 ? $0 : nil } ?? volatility
        if let volatility = volatility ?? standIn, let spot, spot > 0 {
            move = OptionExpiryTime.expectedMove(
                spot: spot, volatility: volatility, years: OptionExpiryTime.yearsLeft(until: tradeDate, at: now)
            )
        }
        guard days != dte || move != (expectedMove, expectedMovePercent) else { return self }
        return OptionExpirationSpec(
            id: id,
            tradeDate: tradeDate,
            dte: days,
            kind: kind,
            expectedMove: move.dollars,
            expectedMovePercent: move.percent,
            spansEarnings: spansEarnings,
            strikes: strikes,
            multiplier: multiplier,
            tradingClass: tradingClass,
            lastTradeMinuteET: lastTradeMinuteET,
            lastTradeTimeLabel: lastTradeTimeLabel,
            volatility: volatility
        )
    }
}

extension OptionChainSnapshot {
    /// The chain at the price of now, with the days left and the expected move at `now` and the rank from IB's history of the
    /// volatility. `volatility` stands in where the options themselves gave none (`A82`). The volatility of the chain is that of its
    /// options at the money, as it is now (`A93`).
    func atThisMoment(
        spot: Double?, now: Date, rank: Int?, volatility: Double? = nil, historicalVolatility realized: Double? = nil
    ) -> OptionChainSnapshot {
        let old = chain
        let price = spot.flatMap { $0 > 0 ? $0 : nil } ?? old.spot
        let days = old.expiryDate.map { OptionExpiryTime.daysLeft(until: $0, at: now) } ?? old.dte
        let ranked = rank ?? old.ivRank
        let implied = ownVolatility(spot: spot) ?? volatility ?? 0
        let historicalVolatility = realized ?? historicalVolatility
        var move = old.expectedMove
        if let expiry = old.expiryDate, implied > 0, price > 0 {
            move = OptionExpiryTime.expectedMove(
                spot: price, volatility: implied, years: OptionExpiryTime.yearsLeft(until: expiry, at: now)
            ).dollars
        }
        let isMoved = move != old.expectedMove
        guard price != old.spot || days != old.dte || ranked != old.ivRank || implied != old.impliedVolatility || isMoved
            || historicalVolatility != self.historicalVolatility else { return self }
        let rows = price == old.spot && !isMoved ? old.rows : old.rows.map { row in
            row.replacing(spot: price, expectedMove: move)
        }
        return OptionChainSnapshot(
            chain: OptionChain(
                symbol: old.symbol,
                expiryId: old.expiryId,
                expiryDate: old.expiryDate,
                expiryLabel: old.expiryLabel,
                dte: days,
                spot: price,
                impliedVolatility: implied,
                ivRank: ranked,
                expectedMove: move,
                strikeStep: old.strikeStep,
                rows: rows,
                atmIndex: price == old.spot ? old.atmIndex : nil
            ),
            historicalVolatility: historicalVolatility,
            feedKind: feedKind,
            asOfTimestamp: asOfTimestamp
        )
    }
}

// MARK: - A19: Needs of the Option Chain

extension KeelStore {
    /// Declares what the option chain on screen reads: quotes only for the options in `visibleContracts`, which get their lines from
    /// the money outwards, and for the legs of the strategy, of whatever expiry (`A97`). A nil symbol says that the chain cannot be
    /// seen, and gives everything back.
    public func syncOptionChainNeeds(
        symbol: String?,
        expiryIds: Set<String> = [],
        visibleContracts: [Contract] = [],
        legs: [Contract] = []
    ) {
        guard let symbol, isStarted else {
            market.release(.optionChain)
            market.release(.strategyBuilder)
            return
        }
        var needs: [MarketNeed] = [.facts(symbol)]
        var hasLegs = false
        if let contract = brokerContract(forSymbol: symbol) {
            needs.append(.quote(contract))
            if contract.isTradable {
                needs.append(.expirations(contract.symbol))
                if contract.kind == .stock { needs.append(.earnings(contract.symbol)) }
                needs.append(.volatility(contract, kind: .implied, lastDays: 252))
                // The same source as in the facts: IB's tick for it stops outside regular hours (`A93`).
                needs.append(.volatility(contract, kind: .realized, lastDays: 252))
                for id in expiryIds.sorted() {
                    needs.append(.chain(contract.symbol, expiry: id))
                    // The header speaks of the options at the money, wherever the chain was scrolled to: the first line after the stock.
                    if let option = optionAtTheMoney(of: contract, expiry: id) { needs.append(.quote(option)) }
                }
                needs += market.fromTheMoney(visibleContracts, spot: liveQuote(for: contract)?.last).map { .quote($0) }
                hasLegs = !legs.isEmpty
                // Where IBKR refuses the price, the chain opens at the last close (`A98`).
                if quote(for: contract)?.last == nil, market.quoteRefusal(contractId: contract.id) != nil {
                    needs.append(.bars(Self.dailyKey(contract)))
                }
            }
        }
        // The legs first: what a new strategy takes goes to it at once.
        if hasLegs { market.setNeeds(legs.map { .quote($0) }, for: .strategyBuilder) } else { market.release(.strategyBuilder) }
        market.setNeeds(needs, for: .optionChain)
    }
}

// MARK: - A19: Needs and Bars of the Order Window

extension KeelStore {
    /// The contract on the left side of the open order window or review. Nil while neither can be seen.
    private var contractInOrderWindow: Contract? {
        if !isLocked, overlays.sheet == nil, let contract = trading.contractToClose { return contract }
        guard !isLocked, let sheet = overlays.sheet?.id,
              sheet == Self.orderWindowSheetId || sheet == Self.reviewSheetId else { return nil }
        if let order = orderInChange { return order.contract }
        if sheet == Self.orderWindowSheetId, let draft = activeOrderDraft { return draft.contract }
        if let review = trading.review { return review.review.environment.contract }
        guard let wanted = overlays.sheet?.argument else { return nil }
        return effectivePositions.first { $0.contract.id == wanted || $0.contract.symbol == wanted }?.contract
    }

    /// Declares what the open order window reads, or gives everything back once it is closed.
    public func syncOrderWindowNeeds() {
        guard isStarted, let contract = contractInOrderWindow else {
            market.release(.orderWindow)
            return
        }
        let underlying = brokerContract(forSymbol: contract.symbol) ?? contract
        var needs: Set<MarketNeed> = [.facts(underlying.symbol), .quote(contract), .quote(underlying)]
        if contract.kind == .option {
            needs.insert(.contractFacts(contract))
        } else if underlying.kind.hasOrderBook {
            needs.insert(.book(underlying, rows: 10))
            needs.insert(.trades(underlying))
        }
        if let draft = activeOrderDraft {
            for symbol in (draft.conditions + [draft.cancelCondition].compactMap { $0 }).compactMap(\.symbol) {
                if let watched = brokerContract(forSymbol: symbol) { needs.insert(.quote(watched)) }
            }
            for leg in draft.comboLegs { if let option = leg.contract { needs.insert(.quote(option)) } }
        }
        for leg in trading.review?.review.combo?.draft.comboLegs ?? [] {
            if let option = leg.contract { needs.insert(.quote(option)) }
        }
        let request = orderChartRequest(of: underlying, plotWidth: 370)
        needs.formUnion(chartSeriesNeeds(request))
        // What the order is written on comes first, then its stock, then what its conditions watch.
        market.setNeeds([.quote(contract), .quote(underlying)] + needs, for: .orderWindow)
    }

    private func orderChartSubject(of underlying: Contract) -> ChartViewedPart.Subject {
        let spec = ChartIntervalCatalog.spec(for: trading.orderChartIntervalId)
        return ChartViewedPart.Subject(
            symbol: underlying.symbol,
            intervalId: spec.id,
            showsExtendedHours: spec.barInterval.isIntraday,
            replayedDay: replayEngine.isReplaying ? replayEngine.moment.tradeDate : nil
        )
    }

    func orderChartViewedPart(of underlying: Contract) -> ChartViewedPart? {
        guard let part = trading.orderChartViewedPart,
              part.subject == orderChartSubject(of: underlying) else { return nil }
        return part
    }

    func orderChartRequest(of underlying: Contract, plotWidth: Double = 370) -> ChartSeriesRequest {
        let spec = ChartIntervalCatalog.spec(for: trading.orderChartIntervalId)
        let activeRange = trading.orderChartRangeId.map(ChartRangeCatalog.spec(for:))
        let visible = max(1, Self.fittingBarCount(plotWidth: max(0, plotWidth), interval: spec.barInterval, zoomLevel: 0))
        var request = ChartSeriesRequest(
            contract: underlying,
            spec: spec,
            range: activeRange,
            extendedHours: spec.barInterval.isIntraday,
            visibleCount: visible
        )
        if activeRange == nil, spec.barInterval.isIntraday {
            let day = 86_400 / max(60, spec.barInterval.durationSeconds ?? 300)
            request.fixedCount = max(request.fixedCount ?? 0, max(288, day))
        }
        if let viewed = orderChartViewedPart(of: underlying) {
            request.visibleCount = max(request.visibleCount, viewed.barCount)
            request.isZoomedOut = true
            request.firstBar = viewed.followsNewest ? nil : viewed.firstBar
        }
        request.warmUpCount = settings.showMovingAverages ? 50 : 0
        request.olderCount = olderOrderChartCount(chartSeriesKey(request))
        return request
    }

    /// The candles of the small chart, for the last price that Keel knows (A114).
    func orderChartSeriesKey(of underlying: Contract) -> MarketBarSeriesKey {
        chartSeriesKey(orderChartRequest(of: underlying))
    }

    /// Chooses a lookback range on the Order Window chart (`A186`), setting its paired interval and resetting manual pan/zoom.
    public func setOrderChartRange(_ rangeId: ChartRangeId) {
        let act = LoggedAct(log, "set-order-chart-range", ["rangeId": rangeId.rawValue]); defer { act.end() }
        let rangeSpec = ChartRangeCatalog.spec(for: rangeId)
        trading.orderChartRangeId = rangeSpec.id
        trading.orderChartIntervalId = rangeSpec.intervalId
        trading.orderChartViewedPart = nil
        trading.orderChartOlder = nil
        syncOrderWindowNeeds()
        scheduleWorkspaceLayoutSave()
        notifyT16StateChanged()
    }

    /// Chooses an interval on the Order Window chart (`A186`). Choosing the already-lit interval while a range is active
    /// puts the range out without jumping the visible candles.
    public func setOrderChartInterval(_ id: String, for underlying: Contract? = nil, plotWidth: Double = 370) {
        let act = LoggedAct(log, "set-order-chart-interval", ["intervalId": id]); defer { act.end() }
        let spec = ChartIntervalCatalog.spec(for: id)
        if trading.orderChartIntervalId == spec.id, let activeRangeId = trading.orderChartRangeId {
            if let underlying {
                let series = orderChartSeriesResult(of: underlying, quote: quote(for: underlying), plotWidth: plotWidth)
                if !series.bars.isEmpty {
                    let schedule = chartSchedule(for: underlying)
                    let startIdx = ChartRangeCatalog.spec(for: activeRangeId).firstBarIndex(in: series.bars, schedule: schedule)
                    let part = ChartPart(left: Double(startIdx), count: Double(series.bars.count - startIdx) + ChartViewedPart.room)
                    trading.orderChartViewedPart = ChartViewedPart(subject: orderChartSubject(of: underlying), part: part, of: series.bars)
                }
            }
            trading.orderChartRangeId = nil
        } else {
            trading.orderChartIntervalId = spec.id
            trading.orderChartRangeId = nil
            trading.orderChartViewedPart = nil
            trading.orderChartOlder = nil
        }
        syncOrderWindowNeeds()
        scheduleWorkspaceLayoutSave()
        notifyT16StateChanged()
    }

    /// Records manual pan/zoom on the Order Window chart, putting any active range out without a jump (`A186`).
    public func viewOrderChart(
        _ part: ChartPart,
        of bars: [Bar],
        for underlying: Contract,
        isAtRest: Bool = true,
        needsOlder: Bool = false,
        clearsRange: Bool = true
    ) {
        guard !bars.isEmpty else { return }
        let clearedRange = clearsRange && trading.orderChartRangeId != nil
        if clearsRange { trading.orderChartRangeId = nil }
        let viewed = ChartViewedPart(subject: orderChartSubject(of: underlying), part: part, of: bars)
        let isNew = trading.orderChartViewedPart != viewed || clearedRange
        trading.orderChartViewedPart = viewed
        if clearedRange { scheduleWorkspaceLayoutSave() }
        if needsOlder { showOlderOrderChartBars(of: underlying) }
        if isNew && isAtRest { notifyT16StateChanged() } else if clearedRange { notifyT16StateChanged() }
    }

    public func showNewestOrderChartBars() {
        trading.orderChartViewedPart = nil
        trading.orderChartOlder = nil
        syncOrderWindowNeeds()
        notifyT16StateChanged()
    }

    /// Resets manual pan/zoom offset when the Order Window closes while preserving the chosen range & interval (`A186`).
    public func clearOrderChartManualViewport() {
        trading.orderChartViewedPart = nil
        trading.orderChartOlder = nil
    }

    /// How many candles the small chart shows on `plotWidth` points: a candle is as wide as on Trade.
    public func orderChartBarCount(plotWidth: Double) -> Int {
        let interval = ChartIntervalCatalog.spec(for: trading.orderChartIntervalId).barInterval
        return Self.fittingBarCount(plotWidth: max(0, plotWidth), interval: interval, zoomLevel: 0)
    }

    public func automaticOrderChartCount(plotWidth: Double) -> Double {
        if let rangeId = trading.orderChartRangeId, ChartRangeCatalog.spec(for: rangeId).span == .allHistory {
            return .greatestFiniteMagnitude
        }
        return Double(orderChartBarCount(plotWidth: plotWidth)) + ChartViewedPart.room
    }

    /// Resolves `(part, visibleRange)` for `bars` in the Order Window chart (`viewedPart` -> active range -> newest fitting bars).
    public func orderChartViewport(
        for underlying: Contract,
        bars: [Bar],
        plotWidth: Double
    ) -> (part: ChartPart?, visibleRange: ClosedRange<Int>?) {
        guard !bars.isEmpty else { return (nil, nil) }
        if let viewed = orderChartViewedPart(of: underlying), let part = viewed.part(in: bars) {
            let from = min(max(0, Int(floor(part.left + 1e-6))), bars.count - 1)
            let to = min(max(from, Int(ceil(part.right - 1e-6)) - 1), bars.count - 1)
            return (part, from...to)
        }
        if let rangeId = trading.orderChartRangeId {
            let schedule = chartSchedule(for: underlying)
            let startIdx = ChartRangeCatalog.spec(for: rangeId).firstBarIndex(in: bars, schedule: schedule)
            return (nil, startIdx...(bars.count - 1))
        }
        let want = orderChartBarCount(plotWidth: plotWidth)
        return (nil, max(0, bars.count - want)...(bars.count - 1))
    }

    /// Complete series & viewport snapshot for the Order Window chart (`A186`).
    public struct OrderChartSeriesSnapshot: Sendable {
        public let bars: [Bar]
        public let barsBefore: [Bar]
        public let closeBefore: Double?
        public let seriesNote: String?
        public let lacksEnd: Bool
        public let endsNow: Bool
        public let part: ChartPart?
        public let visibleRange: ClosedRange<Int>?
        public let automaticCount: Double
    }

    /// Full `ChartSeries` for the Order Window chart using the single `ChartSeriesRequest` pipeline (`A186`).
    func orderChartSeriesResult(of underlying: Contract, quote: Quote?, plotWidth: Double = 370) -> ChartSeries {
        chartSeries(orderChartRequest(of: underlying, plotWidth: plotWidth), quote: quote)
    }

    /// Public snapshot of bars, MA warm-up bars, status note, and viewport for `OrderLeftChartAndBookView` (`A186`).
    public func orderChartSnapshot(
        of underlying: Contract,
        quote: Quote?,
        plotWidth: Double
    ) -> OrderChartSeriesSnapshot {
        let series = orderChartSeriesResult(of: underlying, quote: quote, plotWidth: plotWidth)
        let note: String?
        switch series.status {
        case .ready:
            note = series.lacksEnd ? (series.keelWaits ?? silentHistoryNote(lastBar: series.bars.last, of: series.key)) : nil
        case .waiting:
            note = series.keelWaits ?? waitingForCandlesText
        case .refused(let error):
            note = refusalText(for: error)
        case .unavailable(let reason):
            note = reason
        }
        let vp = orderChartViewport(for: underlying, bars: series.bars, plotWidth: plotWidth)
        return OrderChartSeriesSnapshot(
            bars: series.bars,
            barsBefore: series.barsBefore,
            closeBefore: series.closeBefore,
            seriesNote: note,
            lacksEnd: series.lacksEnd,
            endsNow: series.endsNow,
            part: vp.part,
            visibleRange: vp.visibleRange,
            automaticCount: automaticOrderChartCount(plotWidth: plotWidth)
        )
    }

    /// Why the small chart ends in the past: the newest candles are on their way (`A82`). `nil` when it has them.
    public func orderChartEndNote(of underlying: Contract) -> String? {
        let key = orderChartSeriesKey(of: underlying)
        guard market.bars(key).isWaiting, !replayEngine.isReplaying else { return nil }
        return keelWaitsNote(key, lastBar: market.keptBars(key).last) ?? silentHistoryNote(lastBar: market.keptBars(key).last, of: key)
    }

    /// The bars that are known for the small chart, up to the moment that is replayed.
    public func orderChartBars(of underlying: Contract) -> MarketReading<[Bar]> {
        let request = orderChartRequest(of: underlying)
        let series = chartSeries(request, quote: nil)
        switch series.status {
        case .ready: return .ready(series.bars, asOf: series.bars.last?.timestamp ?? clock.now)
        case .waiting: return .waiting
        case .refused(let error): return .refused(error)
        case .unavailable: return .ready([], asOf: clock.now)
        }
    }

    private func olderOrderChartCount(_ key: MarketBarSeriesKey) -> Int {
        trading.orderChartOlder.flatMap { $0.key == key ? $0.count : nil } ?? 0
    }

    /// Somebody moves the small chart to its oldest candles: older ones join there, as on Trade (`A119`).
    public func showOlderOrderChartBars(of underlying: Contract) {
        var request = orderChartRequest(of: underlying)
        let key = chartSeriesKey(request)
        let older = olderOrderChartCount(key)
        let available = market.bars(key).value?.count ?? 0
        // Those asked for last time are on their way, or there are no older ones.
        guard available > 0, (available > request.askedCount(request.wantedCount + older)) || market.mayHaveOlderBars(key) else { return }
        let step = max(request.visibleCount, 60)
        trading.orderChartOlder = (key, older + step)
        request.olderCount = older + step
        loadOlderBars(for: request)
        notifyT16StateChanged()
    }

    /// The close of the bar before the first one the small chart shows, when it is known.
    public func orderChartCloseBefore(_ shown: [Bar], of underlying: Contract) -> Double? {
        guard let first = shown.first else { return nil }
        return market.bars(orderChartSeriesKey(of: underlying)).value?.last { $0.timestamp < first.timestamp }?.close
    }
}

extension KeelStore {
    private static func dailyKey(_ contract: Contract) -> MarketBarSeriesKey { MarketBarSeriesKey(contract: contract, interval: .day1) }

    /// The last close that is known, from the quote or from the candles of the days.
    func lastDailyClose(of contract: Contract) -> Double? {
        let quote = liveQuote(for: contract)
        return [quote?.regularClose, quote?.previousClose, market.bars(Self.dailyKey(contract)).value?.last?.close].compactMap(\.self).first { $0 > 0 }
    }
}
