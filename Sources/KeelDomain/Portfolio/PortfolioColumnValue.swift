import Foundation

/// What stands in one cell of the table of positions, before it is written in a language (`A123`).
public enum PortfolioColumnValue: Sendable, Hashable {
    /// The column says nothing about this position (a strike, for a stock): the cell stays empty.
    case meaningless
    /// IBKR has not sent it: a dash, never a zero.
    case missing
    case price(Double)
    /// A dividend of one share: more than two decimals only below one dollar, and where it has them.
    case perShare(Double)
    /// How far one price is from another one, written with the decimals of `of`.
    case priceChange(Double, of: Double)
    case priceGap(Double, near: Double)
    case money(Double)
    case wholeMoney(Double)
    case gain(Double)
    case unrealized(Double, percent: Double?)
    case percent(Double, decimals: Int)
    case gainPercent(Double)
    /// Shares, contracts or trades: from a million on in short.
    case count(Double)
    case number(Double, decimals: Int)
    case signedNumber(Double, decimals: Int)
    case betaWeighted(Double)
    /// What is held, a word of its side before it for an option.
    case held(Decimal)
    case range(low: Double, high: Double)
    case word(PortfolioColumnWord)
    case text(String)
    case time(Date)
    /// `Feb 24 · 82 d`.
    case dayAhead(TradeDate, days: Int)
    case day(TradeDate)
    case fullDay(TradeDate)
    case lastTrade(TradeDate, minute: Int?)
    /// Minutes of the day in New York; a session that began the evening before begins later than it ends.
    case hours(from: Int, to: Int)
    /// Trading-hours span lasting more than a day (e.g. Friday 8:00 PM weekend session through Monday 8:00 PM) (`A198`).
    case hoursAcrossDays(start: EasternWallTime, end: EasternWallTime)

    /// What the table sorts by. `nil`: the row has none and stands behind the others.
    public var sortKey: SortKey? {
        switch self {
        case .meaningless, .missing: nil
        case .price(let value), .perShare(let value), .priceChange(let value, _), .priceGap(let value, _), .money(let value), .wholeMoney(let value),
             .gain(let value), .unrealized(let value, _), .percent(let value, _), .gainPercent(let value), .count(let value),
             .number(let value, _), .signedNumber(let value, _), .betaWeighted(let value): .number(value)
        case .held(let quantity): .number(Double(quantity))
        case .range(let low, let high): .number(high - low)
        case .word(let word): .number(word == .closed ? 1_440 : Double(PortfolioColumnWord.allCases.firstIndex(of: word) ?? 0))
        case .text(let text): .text(text)
        case .time(let time): .number(time.timeIntervalSince1970)
        case .dayAhead(let day, _), .day(let day), .fullDay(let day), .lastTrade(let day, _): .number(Double(day.yyyymmdd) ?? 0)
        case .hours(let from, let to): .number(Double(from >= to ? from - 1_440 : from))
        case .hoursAcrossDays(let start, let end):
            .number(Double(start.calendarDate.calendarDays(from: end.calendarDate) * 1_440 + start.minuteOfDay))
        }
    }

    public enum SortKey: Sendable, Hashable, Comparable {
        case number(Double), text(String)
    }
}

/// The words that a cell can hold. Sorted in this order.
public enum PortfolioColumnWord: String, Sendable, Hashable, CaseIterable {
    case stock, etf, option
    case no, yes
    case live, delayed, frozen, delayedFrozen
    case easyToBorrow, toLocate, notShortable
    case call, put
    case commonStock
    case closed
}

/// Where the columns take what the row itself does not hold. Every part is missing as long as IBKR has not sent it.
public struct PositionSources: Sendable {
    /// The quote of the held contract itself.
    public var quote: Quote?
    /// What IBKR said of the held contract itself.
    public var facts: ContractMetadata?
    public var today: TradeDate

    public init(quote: Quote? = nil, facts: ContractMetadata? = nil, today: TradeDate) {
        self.quote = quote
        self.facts = facts
        self.today = today
    }

    /// Nothing but the row itself.
    public static let none = PositionSources(today: TradeDate(year: 2000, month: 1, day: 1))
}

extension PositionRow {
    /// The value of one column. Only what is shown is asked for.
    public func value(of column: PortfolioColumnId, from sources: PositionSources) -> PortfolioColumnValue {
        switch column.group {
        case .position: positionValue(column, sources)
        case .quote: quoteValue(column, sources)
        case .dividends: isOption ? .meaningless : dividendValue(column, sources)
        case .statistics: isOption ? .meaningless : statisticsValue(column, sources)
        case .risk: riskValue(column)
        case .shortSelling: isOption ? .meaningless : shortValue(column, sources)
        case .options: isOption ? optionValue(column, sources) : .meaningless
        case .fund: isFund(sources) ? fundValue(column, sources) : .meaningless
        case .contract: contractValue(column, sources)
        }
    }

    private func isFund(_ sources: PositionSources) -> Bool { !isOption && (sources.facts?.contract.kind ?? kind) == .etf }

    /// The last trade. An option whose last one is of an earlier day has none.
    private func traded(_ sources: PositionSources) -> Double? {
        guard let quote = sources.quote, quote.last != nil else { return nil }
        return PortfolioCalculator.lastTrade(of: quote, isOption: isOption, on: sources.today)
    }

    private func positionValue(_ column: PortfolioColumnId, _ sources: PositionSources) -> PortfolioColumnValue {
        switch column {
        case .symbol: .text(tableSymbolTitle)
        case .name: .text(sources.facts?.contract.name.flatMap { isOption ? nil : $0 } ?? name)
        case .type: .word(isOption ? .option : isFund(sources) ? .etf : .stock)
        case .quantity: .held(quantity)
        case .averageCost: .price(averagePrice)
        case .dilutedCost: .of(dilutedCost) { .price($0) }
        case .costBasis: .money(costBasis)
        case .price: .of(valuationPrice) { .price($0) }
        case .marketValue: .of(marketValue) { .money($0) }
        case .percentOfNetLiq: .of(percentOfNetLiquidation) { .percent($0, decimals: 1) }
        case .dayPnL: .of(dayPnL) { .gain($0) }
        case .dayPnLPercent: .of(dayPnLPercent) { .gainPercent($0) }
        case .unrealized: .of(unrealizedPnL) { .unrealized($0, percent: unrealizedPercent) }
        case .unrealizedPercent: .of(unrealizedPercent) { .gainPercent($0) }
        case .realizedToday: .of(realizedTodayPnL) { .gain($0) }
        default: .meaningless
        }
    }

    /// The day's profit or loss against the value at the start of the day: Value less Day P&L.
    public var dayPnLPercent: Double? {
        guard let dayPnL, let marketValue else { return nil }
        return PortfolioColumnValue.ratio(dayPnL, abs(marketValue - dayPnL)).map { $0 * 100 }
    }

    private func quoteValue(_ column: PortfolioColumnId, _ sources: PositionSources) -> PortfolioColumnValue {
        if column == .last { return .of(lastPrice) { .price($0) } }
        guard let quote = sources.quote else { return .missing }
        func size(_ value: Int?) -> PortfolioColumnValue { .of(value.map(Double.init)) { .count($0) } }
        func price(_ value: Double?) -> PortfolioColumnValue { .of(value) { .price($0) } }
        func change(from start: Double?) -> PortfolioColumnValue {
            guard let last = traded(sources), let start, start > 0 else { return .missing }
            return .priceChange(last - start, of: last)
        }
        func changePercent(from start: Double?) -> PortfolioColumnValue {
            guard let last = traded(sources), let start, start > 0 else { return .missing }
            return .gainPercent((last / start - 1) * 100)
        }
        let close = quote.previousClose ?? position.previousClose
        switch column {
        case .change: return change(from: close)
        case .changePercent: return changePercent(from: close)
        case .changeSinceOpen: return change(from: quote.open)
        case .changeSinceOpenPercent: return changePercent(from: quote.open)
        case .lastSize: return size(quote.lastSize)
        case .lastTime: return quote.lastTradeTimestamp.map { .time($0) } ?? .missing
        case .lastExchange: return .list(quote.extras.venues?.last)
        case .bid: return price(quote.bid)
        case .ask: return price(quote.ask)
        case .bidSize: return size(quote.bidSize)
        case .askSize: return size(quote.askSize)
        case .bidExchange: return .list(quote.extras.venues?.bid)
        case .askExchange: return .list(quote.extras.venues?.ask)
        case .mid: return price(quote.midpoint)
        case .spread: return .of(quote.spread) { .priceGap($0, near: quote.ask ?? $0) }
        case .open: return price(quote.open)
        case .high: return price(quote.high)
        case .low: return price(quote.low)
        case .dayRange:
            guard let low = quote.low, let high = quote.high else { return .missing }
            return .range(low: low, high: high)
        case .previousClose: return price(close)
        case .volume: return size(quote.volume)
        case .vwap: return isOption ? .meaningless : price(quote.vwap)
        case .lastRegular: return isOption ? .meaningless : price(quote.regularClose)
        case .halted: return quote.awaitsPrices ? .missing : .word(quote.isHalted ? .yes : .no)
        case .dataKind:
            guard !quote.awaitsPrices else { return .missing }
            return switch quote.feedKind {
            case .live: .word(.live)
            case .delayed: .word(.delayed)
            case .frozen: .word(.frozen)
            case .delayedFrozen: .word(.delayedFrozen)
            }
        default: return .meaningless
        }
    }

    private func dividendValue(_ column: PortfolioColumnId, _ sources: PositionSources) -> PortfolioColumnValue {
        if column == .earnings {
            guard !isFund(sources) else { return .meaningless }
            guard let earnings = sources.facts?.earnings ?? contract.earnings else { return .missing }
            let day = earnings.tradeDate ?? sources.today.addingCalendarDays(earnings.daysToEarnings)
            // A day that is over says nothing of the next one.
            return day < sources.today ? .missing : .dayAhead(day, days: day.calendarDays(from: sources.today))
        }
        let report = sources.quote?.extras.dividend ?? sources.facts?.dividendReport
        let known = report == nil ? sources.facts?.dividend ?? contract.dividend : nil
        let next = (report?.next ?? known).flatMap { next in
            next.nextExTradeDate.map { $0 < sources.today } == true ? nil : next
        }
        let coming = report?.nextTwelveMonths ?? known?.nextTwelveMonths
        switch column {
        case .nextDividendDate: return next?.nextExTradeDate.map { .day($0) } ?? .missing
        case .nextDividend: return .of(next?.nextAmount) { .perShare($0) }
        case .dividendsNext12Months: return .of(coming) { .perShare($0) }
        case .dividendsPast12Months: return .of(report?.trailingTwelveMonths ?? known?.trailingTwelveMonths) { .perShare($0) }
        case .dividendYield:
            return .of(PortfolioColumnValue.ratio(coming, valuationPrice ?? lastPrice)) { .percent($0 * 100, decimals: 2) }
        default: return .meaningless
        }
    }

    private func statisticsValue(_ column: PortfolioColumnId, _ sources: PositionSources) -> PortfolioColumnValue {
        let quote = sources.quote, figures = quote?.extras.statistics, auction = quote?.extras.auction
        func price(_ value: Double?) -> PortfolioColumnValue { .of(value) { .price($0) } }
        func count(_ value: Double?) -> PortfolioColumnValue { .of(value) { .count($0) } }
        func size(_ value: Int?) -> PortfolioColumnValue { count(value.map(Double.init)) }
        func ratio(_ part: Double?, _ whole: Double?) -> PortfolioColumnValue {
            .of(PortfolioColumnValue.ratio(part, whole)) { .number($0, decimals: 2) }
        }
        let implied = quote?.optionImpliedVolatility ?? sources.facts?.optionImpliedVolatility
        let historical = quote?.historicalVolatility ?? sources.facts?.historicalVolatility
        return switch column {
        case .high52Weeks: price(quote?.week52High ?? sources.facts?.week52High)
        case .low52Weeks: price(quote?.week52Low ?? sources.facts?.week52Low)
        case .high26Weeks: price(figures?.week26High)
        case .low26Weeks: price(figures?.week26Low)
        case .high13Weeks: price(figures?.week13High)
        case .low13Weeks: price(figures?.week13Low)
        case .averageVolume: size(quote?.averageVolume ?? sources.facts?.averageVolume)
        case .impliedVolatility30Days: .of(implied) { .percent($0 * 100, decimals: 1) }
        case .historicalVolatility30Days: .of(historical) { .percent($0 * 100, decimals: 1) }
        case .impliedToHistorical: ratio(implied, historical)
        case .callVolume: size(figures?.callVolume)
        case .putVolume: size(figures?.putVolume)
        case .putCallVolume: ratio(figures?.putVolume.map(Double.init), figures?.callVolume.map(Double.init))
        case .callOpenInterest: size(figures?.callOpenInterest)
        case .putOpenInterest: size(figures?.putOpenInterest)
        case .putCallOpenInterest: ratio(figures?.putOpenInterest.map(Double.init), figures?.callOpenInterest.map(Double.init))
        case .averageOptionVolume: size(quote?.optionVolumeAverage)
        case .trades: size(figures?.trades)
        case .tradesPerMinute: count(figures?.tradesPerMinute)
        case .volumePerMinute: count(figures?.volumePerMinute)
        case .volume3Minutes: size(figures?.volume3Minutes)
        case .volume5Minutes: size(figures?.volume5Minutes)
        case .volume10Minutes: size(figures?.volume10Minutes)
        case .auctionPrice: price(auction?.price)
        case .auctionVolume: size(auction?.matchedShares)
        case .imbalance: size(auction?.imbalance)
        case .regulatoryImbalance: size(auction?.regulatoryImbalance)
        default: .meaningless
        }
    }

    private func riskValue(_ column: PortfolioColumnId) -> PortfolioColumnValue {
        switch column {
        case .beta: .of(beta) { .number($0, decimals: 2) }
        case .betaWeightedDelta: .of(betaWeightedDelta) { .betaWeighted($0) }
        case .delta: .of(positionDelta) { .number($0, decimals: 0) }
        case .gamma: isOption ? .of(positionGamma) { .number($0, decimals: 2) } : .meaningless
        case .theta: isOption ? .of(positionTheta) { .signedNumber($0, decimals: 2) } : .meaningless
        case .vega: isOption ? .of(positionVega) { .signedNumber($0, decimals: 2) } : .meaningless
        case .maintenanceMargin: .of(estimatedMaintenanceMargin) { .wholeMoney($0) }
        default: .meaningless
        }
    }

    private func shortValue(_ column: PortfolioColumnId, _ sources: PositionSources) -> PortfolioColumnValue {
        switch column {
        case .shortable:
            // Above 2.5 there are at least a thousand shares, above 1.5 they have to be located (IBKR's words for tick 46).
            (sources.quote?.shortableLevel ?? sources.facts?.shortableLevel)
                .map { .word($0 > 2.5 ? .easyToBorrow : $0 > 1.5 ? .toLocate : .notShortable) } ?? .missing
        case .shortableShares: .of((sources.quote?.shortableShares ?? sources.facts?.shortableShares).map(Double.init)) { .count($0) }
        case .borrowFee: .of(sources.quote?.borrowFeeRate ?? sources.facts?.borrowFeeRate) { .percent($0, decimals: 2) }
        default: .meaningless
        }
    }

    private func optionValue(_ column: PortfolioColumnId, _ sources: PositionSources) -> PortfolioColumnValue {
        guard let option = contract.option else { return .meaningless }
        return switch column {
        case .underlying: .text(underlyingSymbol)
        case .expiry: TradeDate(yyyymmdd: option.expiry).map { .fullDay($0) } ?? .missing
        case .strike: .price(option.strike)
        case .right: .word(option.right == .call ? .call : .put)
        case .daysToExpiry: .of(daysToExpiry.map(Double.init)) { .number($0, decimals: 0) }
        case .impliedVolatility: .of(impliedVolatility) { .percent($0 * 100, decimals: 1) }
        case .optionDelta: .of(greeks?.delta) { .number($0, decimals: 2) }
        case .optionGamma: .of(greeks?.gamma) { .number($0, decimals: 3) }
        case .optionTheta: .of(greeks?.theta) { .number($0, decimals: 2) }
        case .optionVega: .of(greeks?.vega) { .number($0, decimals: 2) }
        case .underlyingPrice: .of(greeks?.underlyingPrice) { .price($0) }
        case .modelPrice: .of(greeks?.optionPrice) { .price($0) }
        case .presentValueOfDividends: .of(greeks?.presentValueOfDividends) { .price($0) }
        case .openInterest: .of(sources.quote?.openInterest.map(Double.init)) { .count($0) }
        case .multiplier: .number(Double(multiplier), decimals: 0)
        case .lastTradeDay:
            TradeDate(yyyymmdd: option.expiry).map { .lastTrade($0, minute: particulars(sources)?.lastTradeMinute) } ?? .missing
        default: .meaningless
        }
    }

    private func fundValue(_ column: PortfolioColumnId, _ sources: PositionSources) -> PortfolioColumnValue {
        switch column {
        case .nav: .of(sources.quote?.indicativeNAV) { .price($0) }
        case .navHigh: .of(sources.quote?.extras.statistics?.navHigh) { .price($0) }
        case .navLow: .of(sources.quote?.extras.statistics?.navLow) { .price($0) }
        default: .meaningless
        }
    }

    private func particulars(_ sources: PositionSources) -> ContractParticulars? {
        sources.facts?.contract.particulars ?? contract.particulars
    }

    private func contractValue(_ column: PortfolioColumnId, _ sources: PositionSources) -> PortfolioColumnValue {
        let known = sources.facts?.contract, own = particulars(sources)
        func text(_ value: String?) -> PortfolioColumnValue { value.flatMap { $0.isEmpty ? nil : .text($0) } ?? .missing }
        func ofStock(_ value: String?) -> PortfolioColumnValue { isOption ? .meaningless : text(value) }
        switch column {
        case .exchange: return text(known?.primaryExchange ?? contract.primaryExchange ?? (isOption ? contract.exchange : nil))
        case .tradingClass: return text(contract.option?.tradingClass ?? own?.tradingClass)
        case .localSymbol: return text(own?.localSymbol)
        case .contractNumber: return text((contract.conId ?? known?.conId).map(String.init))
        case .industry: return ofStock(known?.industry ?? contract.industry)
        case .category: return ofStock(known?.category ?? contract.category)
        case .subcategory: return ofStock(known?.subcategory ?? contract.subcategory)
        case .stockType:
            guard !isOption else { return .meaningless }
            guard let type = own?.stockType else { return isFund(sources) ? .word(.etf) : .missing }
            return switch type.uppercased() {
            case "COMMON", "STOCK": .word(.commonStock)
            case "ETF": .word(.etf)
            default: .text(type)
            }
        case .minTick:
            // Without the details the step of a contract is an assumption.
            guard let step = known?.minTick ?? (contract.marketRuleIds.isEmpty ? nil : contract.minTick) else { return .missing }
            return .priceGap(step, near: step)
        case .tradingHours, .regularHours:
            guard let schedule = sources.facts?.schedule else { return .missing }
            let parts = schedule.segments(for: sources.today).filter { column == .tradingHours ? $0.kind != .closed : $0.kind == .regular }
            guard let first = parts.first, let last = parts.last else { return .word(.closed) }
            if SessionSegment.spansMoreThanADay(from: first.start, to: last.end) {
                return .hoursAcrossDays(start: first.start, end: last.end)
            }
            return .hours(from: first.start.minuteOfDay, to: last.end.minuteOfDay)
        default: return .meaningless
        }
    }
}

extension PortfolioColumnValue {
    static func of(_ value: Double?, _ write: (Double) -> PortfolioColumnValue) -> PortfolioColumnValue {
        guard let value, value.isFinite else { return .missing }
        return write(value)
    }

    static func list(_ names: [String]?) -> PortfolioColumnValue {
        guard let names, !names.isEmpty else { return .missing }
        return .text(names.joined(separator: ", "))
    }

    /// One figure by another one, or nothing when one is missing or there is nothing to divide by.
    static func ratio(_ part: Double?, _ whole: Double?) -> Double? {
        guard let part, let whole, whole > 0, part.isFinite, whole.isFinite else { return nil }
        return part / whole
    }
}
