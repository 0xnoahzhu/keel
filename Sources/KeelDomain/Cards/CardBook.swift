import Foundation

/// A statement's own rate of return: the number of IBKR and the days it is about.
public struct CardReturn: Sendable, Hashable {
    public let period: ClosedRange<TradeDate>
    /// In percent.
    public let percent: Decimal

    public init(period: ClosedRange<TradeDate>, percent: Decimal) {
        self.period = period
        self.percent = percent
    }
}

/// What the broker says about the account at this moment, as far as a card needs it.
public struct CardAccount: Sendable, Hashable {
    public var positions: [Position]
    public var dayResult: Decimal?
    public var netLiquidation: Decimal?
    /// Diluted cost of a share, by the identity of the position (`TrueCost`, step `A58`).
    public var dilutedCosts: [String: Decimal]
    /// The close of the day before out of the quotes, by the identity of the position: IBKR sends none with a position.
    public var previousCloses: [String: Double]

    public init(
        positions: [Position] = [], dayResult: Decimal? = nil, netLiquidation: Decimal? = nil, dilutedCosts: [String: Decimal] = [:],
        previousCloses: [String: Double] = [:]
    ) {
        self.positions = positions
        self.dayResult = dayResult
        self.netLiquidation = netLiquidation
        self.dilutedCosts = dilutedCosts
        self.previousCloses = previousCloses
    }

    func previousClose(of position: Position) -> Decimal? {
        (position.previousClose ?? previousCloses[position.id]).flatMap(CardBook.decimal).flatMap { $0 > 0 ? $0 : nil }
    }
}

/// Makes the facts of a card out of the history and the account.
public struct CardBook: Sendable {
    /// In the order of time.
    public let trades: [RecordedTrade]
    public let returns: [CardReturn]
    /// The running trade date (used for counting trades, candles, and IBKR's rates).
    public let today: TradeDate
    /// The named day of now (`A200`: calendar day during a weekend session, else `today`).
    public let namedDay: TradeDate
    public let closings: CardClosings
    public let schedule: SessionSchedule

    /// - Parameters:
    ///   - trades: of one account. Trades of today that are in no statement yet stand among them.
    ///   - turned: what was held before a trade of today that turned the holding (`CardClosings.turning`).
    public init(
        trades: [RecordedTrade], returns: [CardReturn] = [], turned: [RecordedTrade.ID: Decimal] = [:],
        today: TradeDate, namedDay: TradeDate? = nil, schedule: SessionSchedule = .usEquities
    ) {
        self.trades = trades.sorted { $0.time < $1.time }
        self.returns = returns
        self.today = today
        self.namedDay = namedDay ?? today
        self.schedule = schedule
        closings = CardClosings(self.trades, turned: turned, schedule: schedule)
    }

    /// Convenience resolving `today` and `namedDay` from `now` using `schedule`.
    public init(
        trades: [RecordedTrade], returns: [CardReturn] = [], turned: [RecordedTrade.ID: Decimal] = [:],
        now: Date, schedule: SessionSchedule = .usEquities
    ) {
        self.init(
            trades: trades, returns: returns, turned: turned,
            today: schedule.tradeDate(at: now), namedDay: schedule.namedDay(at: now), schedule: schedule
        )
    }

    /// The years that have trades (by trade date), the latest first.
    public var years: [Int] { Set(trades.map(\.tradeDate.year)).sorted(by: >) }

    public func facts(_ subject: CardSubject, account: CardAccount = CardAccount()) -> Result<CardFacts, CardRefusal> {
        switch subject {
        case .trade(let id): trade(id)
        case .position(let id): position(id, account)
        case .stock(let symbol): stock(symbol)
        case .today: day(account)
        case .month: month()
        case .year(let year): self.year(year)
        case .allTime: allTime()
        case .days(let days): period(TradePeriodDays(counted: days, shown: days), title: .days, subtitle: .span)
        }
    }

    /// Facts for any `TradePeriod` using the same canonical period rule as History (`A200`).
    public func facts(period: TradePeriod, account: CardAccount = CardAccount()) -> Result<CardFacts, CardRefusal> {
        switch period {
        case .allTime: return allTime()
        case .today: return day(account)
        case .thisMonth: return month()
        case .year(let year): return self.year(year)
        case .lastThreeMonths:
            let range = TradePeriod.lastThreeMonths.days(tradeDate: today, namedDay: namedDay, first: today, last: today, clampsToHistory: false)
            return self.period(range, title: .days, subtitle: .span)
        case .dates(let chosen):
            return self.period(TradePeriodDays(counted: chosen, shown: chosen), title: .days, subtitle: .span)
        }
    }

    /// Facts for a History period whose written days differ from its counted trade dates (such as Last 3 Months or a right-edge curve mark on a weekend).
    public func facts(days shown: ClosedRange<TradeDate>, counted: ClosedRange<TradeDate>) -> Result<CardFacts, CardRefusal> {
        period(TradePeriodDays(counted: counted, shown: shown), title: .days, subtitle: .span)
    }

    // MARK: - One Trade

    private func trade(_ id: RecordedTrade.ID) -> Result<CardFacts, CardRefusal> {
        guard let trade = trades.first(where: { $0.id == id }) else { return .failure(.gone) }
        // Before the result: IBKR writes one of zero beside an exercise.
        if trade.optionEnd == .exercised || trade.optionEnd == .assigned { return .failure(.exercisedOrAssigned) }
        guard let closing = closings[id] else { return .failure(.opensOnly) }
        let option = trade.contract.option, expired = trade.optionEnd == .expired
        let first: CardLine = closing.isLong ? .boughtAt(closing.averageCost)
            : option != nil ? .premiumReceived(closing.averageCost) : .shortedAt(closing.averageCost)
        let second: CardLine = expired ? .atExpiry(trade.price * 200 < 1 ? nil : trade.price)
            : closing.isLong ? .soldAt(trade.price) : option != nil ? .boughtBackAt(trade.price) : .coveredAt(trade.price)
        let writtenLast = schedule.namedDay(of: trade)
        let writtenFirst = closing.beganWritten.map { min($0, writtenLast) }
        let third: CardLine = closing.left > 0 ? (closing.isLong ? .stillHeld(closing.left) : .stillShort(closing.left))
            : writtenFirst.map { .held(days: max(0, writtenLast.calendarDays(from: $0))) } ?? .commission(-trade.commission)
        let isGain = closing.realized > 0
        let mood: CardFacts.Mood? = CardFacts.isFlat(closing.realized) ? .flat
            : expired && closing.isLong && !isGain ? .expiredWorthless
            : expired && !closing.isLong && isGain ? .premiumKept
            : closing.isLong ? nil : isGain ? .shortGain : .shortLoss
        return .success(CardFacts(
            title: .symbol(trade.contract.symbol),
            subtitle: option.map { .option(strike: $0.strike, expiry: $0.expiry) } ?? .company(trade.contract.symbol),
            tag: Self.tag(isLong: closing.isLong, right: option?.right), isShort: !closing.isLong,
            percent: closing.percent, amount: closing.realized, amountKind: .realized, lines: [first, second, third],
            quantity: closing.quantity, unit: option == nil ? .shares : .contracts,
            firstDay: closing.began, lastDay: trade.tradeDate,
            writtenFirstDay: writtenFirst, writtenLastDay: writtenLast, mood: mood,
            path: .prices(from: closing.averageCost, to: expired ? 0 : trade.price)
        ))
    }

    private static func tag(isLong: Bool, right: OptionRight?) -> CardFacts.Tag? {
        switch right {
        case .call: isLong ? .call : .shortCall
        case .put: isLong ? .put : .shortPut
        case nil: isLong ? nil : .short
        }
    }

    // MARK: - What Is Still Held

    private func position(_ id: String, _ account: CardAccount) -> Result<CardFacts, CardRefusal> {
        guard let position = account.positions.first(where: { $0.id == id }), position.quantity != 0 else { return .failure(.gone) }
        guard let last = position.marketPrice.flatMap(Self.decimal), let average = Self.decimal(position.averagePrice) else { return .failure(.noPrice) }
        let option = position.contract.option, isLong = position.quantity > 0, symbol = position.contract.symbol
        let basis = abs(average * position.quantity * Decimal(option?.multiplier ?? 1))
        guard let result = position.unrealizedPnL.flatMap(Self.decimal) else { return .failure(.noPrice) }
        let began = CardClosings.beginningDays(of: RecordedContract(position.contract), holding: position.quantity, in: trades, schedule: schedule)
        let change = account.previousClose(of: position).map { (last - $0) / $0 * 100 }
        let third: CardLine = account.dilutedCosts[id].map { .dilutedCost($0) } ?? option.flatMap { TradeDate(yyyymmdd: $0.expiry) }.map { .expires($0) } ?? .changeToday(change)
        return .success(CardFacts(
            title: .symbol(symbol),
            subtitle: isLong ? .notSold(symbol: symbol, strike: option.flatMap { Self.decimal($0.strike) })
                : .notBoughtBack(symbol: symbol, strike: option.flatMap { Self.decimal($0.strike) }),
            tag: Self.tag(isLong: isLong, right: option?.right), isShort: !isLong,
            percent: basis > 0 ? result / basis * 100 : nil, amount: result, amountKind: .unrealized,
            lines: [isLong ? .averageCost(average) : option != nil ? .premiumReceived(average) : .shortedAt(average), .lastPrice(last), third],
            quantity: abs(position.quantity), unit: option == nil ? .shares : .contracts,
            firstDay: began?.tradeDate, lastDay: today,
            writtenFirstDay: began.map { min($0.written, namedDay) }, writtenLastDay: namedDay,
            mood: CardFacts.isFlat(result) ? .flat : isLong ? nil : result > 0 ? .shortGain : .shortLoss,
            path: .prices(from: average, to: last), isLive: true
        ))
    }

    // MARK: - Several Trades

    private struct Sum {
        var count = 0
        var realized: Decimal = 0
        var commission: Decimal = 0
        var basis: Decimal = 0
        var hasClosed = false
        var stocks = Set<String>()
        var best: CardClosing?
        var path: [Decimal] = [0]
    }

    private func sum(_ trades: [RecordedTrade]) -> Sum {
        var sum = Sum()
        for trade in trades {
            sum.count += 1
            sum.commission -= trade.commission
            sum.stocks.insert(trade.contract.symbol)
            guard let realized = trade.realizedProfit else { continue }
            sum.realized += realized
            guard let closing = closings[trade.id], !closing.isDelivery else { continue }
            sum.hasClosed = true
            sum.basis += max(0, closing.basis)
            sum.path.append(sum.realized)
            if realized > (sum.best?.realized ?? 0) { sum.best = closing }
        }
        return sum
    }

    private func stock(_ symbol: String) -> Result<CardFacts, CardRefusal> {
        let own = trades.filter { $0.contract.symbol == symbol }, all = sum(own)
        guard let first = own.map(\.tradeDate).min(), let last = own.map(\.tradeDate).max(), all.hasClosed else { return .failure(.noTrades) }
        let writtenDays = own.map { schedule.namedDay(of: $0) }
        let writtenFirst = writtenDays.min() ?? first, writtenLast = writtenDays.max() ?? last
        return .success(CardFacts(
            title: .symbol(symbol), subtitle: .allTrades(symbol),
            percent: all.basis > 0 ? all.realized / all.basis * 100 : nil, amount: all.realized, amountKind: .realized,
            lines: [.trades(all.count), .commission(all.commission), .over(days: max(0, writtenLast.calendarDays(from: writtenFirst)))],
            firstDay: first, lastDay: last, writtenFirstDay: writtenFirst, writtenLastDay: writtenLast,
            mood: CardFacts.isFlat(all.realized) ? .flat : nil, path: .results(all.path)
        ))
    }

    private func month() -> Result<CardFacts, CardRefusal> {
        let range = TradePeriod.thisMonth.days(tradeDate: today, namedDay: namedDay, first: today, last: today, clampsToHistory: false)
        return period(range, title: .month(namedDay), subtitle: .yearOfMonth(namedDay.year))
    }

    private func year(_ year: Int) -> Result<CardFacts, CardRefusal> {
        let range = TradePeriod.year(year).days(tradeDate: today, namedDay: namedDay, first: today, last: today, clampsToHistory: false)
        guard year < namedDay.year else { return period(range, title: .year(year), subtitle: .soFar) }
        return period(range, title: .year(year), subtitle: .span, percent: percent(of: range.counted))
    }

    private func allTime() -> Result<CardFacts, CardRefusal> {
        guard let first = trades.map(\.tradeDate).min(), let last = trades.map(\.tradeDate).max() else { return .failure(.noTrades) }
        let range = TradePeriod.allTime.days(tradeDate: today, namedDay: namedDay, first: first, last: last, clampsToHistory: false)
        let firstWritten = min(trades.map { schedule.namedDay(of: $0) }.min() ?? range.shown.lowerBound, range.shown.upperBound)
        let shown = firstWritten...range.shown.upperBound
        return period(TradePeriodDays(counted: range.counted, shown: shown), title: .allTime, subtitle: .span, percent: percent(of: first...last))
    }

    /// IBKR's rate for these days: of a statement that is about them, or about more days of which none could be traded on.
    /// For a whole history a statement that reaches further says the same.
    private func percent(of days: ClosedRange<TradeDate>) -> Decimal? {
        let isYear = days.lowerBound.month == 1 && days.lowerBound.day == 1
        return returns.filter { given in
            guard isYear else { return given.period.lowerBound <= days.lowerBound && given.period.upperBound >= days.upperBound }
            return isQuiet(from: days.lowerBound, to: given.period.lowerBound) && isQuiet(from: given.period.lowerBound, to: days.lowerBound)
                && isQuiet(from: given.period.upperBound.addingCalendarDays(1), to: days.upperBound.addingCalendarDays(1))
                && isQuiet(from: days.upperBound.addingCalendarDays(1), to: given.period.upperBound.addingCalendarDays(1))
        }.min { $0.period.upperBound < $1.period.upperBound }?.percent
    }

    /// Whether no trading day lies from the first day up to the second one. A few days at most; more are never quiet.
    private func isQuiet(from first: TradeDate, to end: TradeDate) -> Bool {
        let days = end.calendarDays(from: first)
        guard days > 0 else { return true }
        return days < 7 && !(0..<days).contains { schedule.isTradingDay(first.addingCalendarDays($0)) }
    }

    private func period(
        _ range: TradePeriodDays, title: CardFacts.Title, subtitle: CardFacts.Subtitle, percent: Decimal? = nil
    ) -> Result<CardFacts, CardRefusal> {
        let all = sum(trades.filter { range.counted.contains($0.tradeDate) })
        guard all.count > 0 else { return .failure(.noTrades) }
        let best = all.best.map { CardLine.bestTrade(symbol: $0.trade.contract.symbol, percent: $0.percent) }
        return .success(CardFacts(
            title: title, subtitle: percent == nil ? subtitle : .accountReturn, percent: percent,
            amount: all.realized, amountKind: .realizedOfPeriod,
            lines: [.trades(all.count), .stocks(all.stocks.count), best ?? .noBestTrade(anythingClosed: all.hasClosed)],
            firstDay: range.counted.lowerBound, lastDay: range.counted.upperBound,
            writtenFirstDay: range.shown.lowerBound, writtenLastDay: range.shown.upperBound,
            mood: CardFacts.isFlat(all.realized) && percent == nil ? .flat : nil,
            path: .results(all.path)
        ))
    }

    private func day(_ account: CardAccount) -> Result<CardFacts, CardRefusal> {
        guard let result = account.dayResult, let value = account.netLiquidation else { return .failure(.noDayResult) }
        let before = value - result
        let best = account.positions.filter { $0.contract.option == nil && ($0.dayPnL ?? 0) > 0 }.max { ($0.dayPnL ?? 0) < ($1.dayPnL ?? 0) }
        let change = best.flatMap { best -> Decimal? in
            guard let last = best.marketPrice.flatMap(Self.decimal), let close = account.previousClose(of: best), last > close
            else { return nil }
            return (last - close) / close * 100
        }
        return .success(CardFacts(
            title: .today, subtitle: .day(today), percent: before > 0 ? result / before * 100 : nil, amount: result, amountKind: .day,
            lines: [
                .trades(trades.count { $0.tradeDate == today }), .positions(account.positions.count { $0.quantity != 0 }),
                best.map { .bestToday(symbol: $0.contract.symbol, percent: change) } ?? .noBestToday
            ],
            firstDay: today, lastDay: today, writtenFirstDay: namedDay, writtenLastDay: namedDay,
            mood: CardFacts.isFlat(result) ? .flat : nil, path: .results([0, result]), isLive: true
        ))
    }

    static func decimal(_ value: Double) -> Decimal? { value.isFinite ? Decimal(string: String(value)) : nil }
}

extension RecordedContract {
    /// The same thing, as the broker names it.
    public init(_ contract: Contract) {
        self.init(symbol: contract.symbol, conId: contract.conId, option: contract.option.flatMap { option in
            TradeDate(yyyymmdd: option.expiry).flatMap { expiry in
                CardBook.decimal(option.strike).map { Option(expiry: expiry, strike: $0, right: option.right, multiplier: option.multiplier) }
            }
        })
    }
}

extension RecordedTrade {
    /// A fill of today, which is in no statement yet. The broker says what it realized; `nil` for one that only opened.
    public init?(_ fill: OrderExecution, tradeDate: TradeDate) {
        guard let price = CardBook.decimal(fill.price) else { return nil }
        let contract = RecordedContract(fill.contract), signed = fill.side == .sell ? -abs(fill.quantity) : abs(fill.quantity)
        // IB writes zero beside a fill that only opened; a sale at cost always loses its commission.
        let realized = fill.realizedPnL.flatMap(CardBook.decimal).flatMap { $0 == 0 ? nil : $0 }
        self.init(
            account: fill.accountId, contract: contract, time: fill.timestamp, tradeDate: tradeDate, signedQuantity: signed, price: price,
            amount: -signed * price * Decimal(contract.multiplier), commission: -(fill.commission.flatMap(CardBook.decimal) ?? 0),
            realizedProfit: realized, codes: [realized == nil ? "O" : "C"]
        )
    }
}
