import Foundation

/// Trades counted together (`PLAN.md` `A59`). Exact sums: they are rounded where they are shown.
public struct TradeSum: Sendable, Hashable {
    public private(set) var count = 0
    /// Above zero for a cost.
    public private(set) var commission = Decimal.zero
    /// What was bought and what was sold, added up.
    public private(set) var amount = Decimal.zero
    /// IBKR's figure, commissions already taken off. `nil` as long as nothing was closed.
    public private(set) var realized: Decimal?

    public init(_ trades: some Sequence<RecordedTrade> = []) {
        for trade in trades { add(trade) }
    }

    public mutating func add(_ trade: RecordedTrade) {
        count += 1
        commission -= trade.commission
        amount += abs(trade.amount)
        if let profit = trade.realizedProfit { realized = (realized ?? 0) + profit }
    }
}

/// A stock with all of its trades; those of its options count with it.
public struct StockSum: Sendable, Hashable, Identifiable {
    public let symbol: String
    public let sum: TradeSum
    public var id: String { symbol }

    public init(symbol: String, sum: TradeSum) {
        self.symbol = symbol
        self.sum = sum
    }
}

/// The trade dates counted by a period and the days written for its start and end (`A200`).
public struct TradePeriodDays: Sendable, Hashable {
    /// Trade dates used to select which trades count in the period (every trade counts on its `tradeDate`).
    public let counted: ClosedRange<TradeDate>
    /// Days written as the period's start and end (open periods end at the named day).
    public let shown: ClosedRange<TradeDate>

    public init(counted: ClosedRange<TradeDate>, shown: ClosedRange<TradeDate>) {
        self.counted = counted
        self.shown = shown
    }
}

/// What the person looks at. The days are those of New York.
public enum TradePeriod: Sendable, Hashable {
    case allTime, today, thisMonth, lastThreeMonths
    case year(Int)
    case dates(ClosedRange<TradeDate>)

    /// The one canonical period rule used by History (`HistoryViewModel`) and cards (`CardBook`) (`A200`).
    ///
    /// - Parameters:
    ///   - tradeDate: the running trade date (`schedule.tradeDate(at: now)`).
    ///   - namedDay: the named day of now (`schedule.namedDay(at: now)`).
    ///   - first: earliest day in the account's history.
    ///   - last: latest trade date in the account's history.
    ///   - clampsToHistory: `true` on History (keeps the curve axis inside the history's span); `false` on cards.
    public func days(
        tradeDate: TradeDate,
        namedDay: TradeDate,
        first: TradeDate,
        last: TradeDate,
        clampsToHistory: Bool = true
    ) -> TradePeriodDays {
        let minCount = min(first, tradeDate), maxCount = max(last, tradeDate)
        let minShown = min(first, namedDay), maxShown = last > tradeDate ? last : namedDay
        func clamp(_ start: TradeDate, _ end: TradeDate, low: TradeDate, high: TradeDate) -> ClosedRange<TradeDate> {
            guard clampsToHistory else { return start...max(start, end) }
            let s = min(max(start, low), high)
            return s...max(s, min(end, high))
        }
        switch self {
        case .allTime:
            return TradePeriodDays(
                counted: minCount...maxCount,
                shown: minShown...max(minShown, maxShown)
            )
        case .today:
            return TradePeriodDays(
                counted: tradeDate...tradeDate,
                shown: namedDay...namedDay
            )
        case .thisMonth:
            let monthStart = TradeDate(year: namedDay.year, month: namedDay.month, day: 1)
            let monthEnd = TradeDate(
                year: namedDay.year, month: namedDay.month,
                day: TradeDate.daysInMonth(year: namedDay.year, month: namedDay.month)
            )
            let countEnd = min(tradeDate, monthEnd)
            return TradePeriodDays(
                counted: monthStart...max(monthStart, countEnd),
                shown: clamp(monthStart, namedDay, low: minShown, high: max(minShown, maxShown))
            )
        case .lastThreeMonths:
            let (year, month) = namedDay.month > 3 ? (namedDay.year, namedDay.month - 3) : (namedDay.year - 1, namedDay.month + 9)
            let start = TradeDate(year: year, month: month, day: min(namedDay.day, TradeDate.daysInMonth(year: year, month: month)))
            return TradePeriodDays(
                counted: start...max(start, tradeDate),
                shown: clamp(start, namedDay, low: minShown, high: max(minShown, maxShown))
            )
        case .year(let year):
            let yearStart = TradeDate(year: year, month: 1, day: 1)
            let yearEnd = TradeDate(year: year, month: 12, day: 31)
            if year < namedDay.year {
                return TradePeriodDays(
                    counted: yearStart...yearEnd,
                    shown: clamp(yearStart, yearEnd, low: minShown, high: max(minShown, maxShown))
                )
            } else if year == namedDay.year {
                return TradePeriodDays(
                    counted: yearStart...min(tradeDate, yearEnd),
                    shown: clamp(yearStart, namedDay, low: minShown, high: max(minShown, maxShown))
                )
            } else {
                let end = max(yearStart, min(tradeDate, yearEnd))
                return TradePeriodDays(
                    counted: yearStart...end,
                    shown: clamp(yearStart, end, low: minShown, high: max(minShown, maxCount))
                )
            }
        case .dates(let chosen):
            let clamped = clamp(chosen.lowerBound, chosen.upperBound, low: minCount, high: maxCount)
            return TradePeriodDays(counted: chosen, shown: clamped)
        }
    }

    /// The days between the first and the last one there is anything about (when `tradeDate == namedDay`).
    public func days(today: TradeDate, first: TradeDate, last: TradeDate) -> ClosedRange<TradeDate> {
        days(tradeDate: today, namedDay: today, first: first, last: last, clampsToHistory: true).shown
    }
}

/// All trades of an account, and what they come to for a stock and a number of days. It knows no text and no store.
public struct TradeSums: Sendable {
    /// A trade that closed something, and what had been earned with it in all.
    public struct Step: Sendable, Hashable {
        /// Its place in `trades`.
        public let place: Int
        public let profit: Decimal
        public let total: Decimal
    }

    /// Newest first.
    public let trades: [RecordedTrade]
    /// The trade date of each trade (used for counting periods and years, `A200`).
    public let days: [TradeDate]
    /// The real New York calendar day of each trade's `time`, and its minute of the day (for row timestamps and curve placement).
    public let calendarDays: [TradeDate]
    public let minutes: [Int]
    /// The stock that each trade counts for: a share that was renamed has the name of its newest trade.
    public let stocks: [String]
    /// The years that have trades (by trade date), the last one first.
    public let years: [(year: Int, sum: TradeSum)]

    public init(_ trades: [RecordedTrade] = []) {
        let isInOrder = zip(trades, trades.dropFirst()).allSatisfy { $0.time >= $1.time }
        // Two of the same second keep the order they came in.
        let sorted = isInOrder ? trades : trades.enumerated().sorted { ($1.element.time, $0.offset) < ($0.element.time, $1.offset) }.map(\.element)
        let walls = sorted.map { EasternWallTime(date: $0.time) }
        var years: [Int: TradeSum] = [:]
        for trade in sorted { years[trade.tradeDate.year, default: TradeSum()].add(trade) }
        self.trades = sorted
        days = sorted.map(\.tradeDate)
        calendarDays = walls.map(\.calendarDate)
        minutes = walls.map(\.minuteOfDay)
        stocks = Self.stocks(of: sorted)
        self.years = years.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    private static func stocks(of trades: [RecordedTrade]) -> [String] {
        // One statement can know both names of a share, an older one only the first.
        var newest: [String: String] = [:]
        for trade in trades where trade.contract.names.count > 1 {
            let known = trade.contract.names.lazy.compactMap { newest[$0] }.first ?? trade.contract.symbol
            for name in trade.contract.names where newest[name] == nil { newest[name] = known }
        }
        return trades.map { newest[$0.contract.symbol.uppercased()] ?? $0.contract.symbol }
    }

    /// The places of the trades on these days, newest first; `search`: how the symbol or another name of the share begins, in capitals.
    public func places(on range: ClosedRange<TradeDate>, search: String = "", stock: String? = nil) -> [Int] {
        trades.indices.filter { place in
            range.contains(days[place]) && (stock == nil || stocks[place] == stock) && (search.isEmpty
                || stocks[place].hasPrefix(search) || trades[place].contract.names.contains { $0.hasPrefix(search) })
        }
    }

    public func sum(of places: [Int]) -> TradeSum { TradeSum(places.lazy.map { trades[$0] }) }

    /// By symbol.
    public func stockSums(of places: [Int]) -> [StockSum] {
        var sums: [String: TradeSum] = [:]
        for place in places { sums[stocks[place], default: TradeSum()].add(trades[place]) }
        return sums.map { StockSum(symbol: $0.key, sum: $0.value) }.sorted { $0.symbol < $1.symbol }
    }

    /// What had been earned in all, trade by trade, the first one first.
    public func steps(of places: [Int]) -> [Step] {
        var total = Decimal.zero
        return places.reversed().compactMap { place in
            guard let profit = trades[place].realizedProfit else { return nil }
            total += profit
            return Step(place: place, profit: profit, total: total)
        }
    }
}

// MARK: - The Trades of the Statements, Kept Fills, and Today's Fills

public struct JoinedTrades: Sendable {
    public let trades: [RecordedTrade]
    /// The live fill behind a trade that no statement has yet (`OrderExecution.id`).
    public let fills: [RecordedTrade.ID: String]
    /// The kept fill behind a trade that no statement has yet and that is not among live fills (`KeptFill.fillId`).
    public let keptFills: [RecordedTrade.ID: String]

    public init(trades: [RecordedTrade], fills: [RecordedTrade.ID: String], keptFills: [RecordedTrade.ID: String] = [:]) {
        self.trades = trades
        self.fills = fills
        self.keptFills = keptFills
    }
}

extension TradeSums {
    /// A trade that a statement has and that is among today's fills counts once, as the statement says it: that figure is IBKR's last
    /// word. A statement has one line for an order, IB Gateway one fill for each part of it, so the parts are compared together.
    public static func joined(statements: [RecordedTrade], fills: [OrderExecution], schedule: SessionSchedule = .usEquities) -> JoinedTrades {
        joined(statements: statements, keptFills: [], fills: fills, schedule: schedule)
    }

    /// Joins statement trades, uncovered kept fills from `history.sqlite`, and live fills (`A247`).
    /// A live fill wins over a kept fill with the same `fillId`; a matching statement trade wins over both.
    public static func joined(
        statements: [RecordedTrade],
        keptFills: [KeptFill],
        fills: [OrderExecution] = [],
        schedule: SessionSchedule = .usEquities
    ) -> JoinedTrades {
        guard !fills.isEmpty || !keptFills.isEmpty else { return JoinedTrades(trades: statements, fills: [:], keptFills: [:]) }
        enum Source { case live(String), kept(String) }
        struct Candidate {
            let source: Source
            let order: Int
            let trade: RecordedTrade
        }
        let liveFillIds = Set(fills.map(\.fillId))
        var own: [Candidate] = fills.map {
            Candidate(source: .live($0.id), order: $0.orderId, trade: RecordedTrade(fill: $0, schedule: schedule))
        }
        for kept in keptFills where !liveFillIds.contains(kept.fillId) {
            own.append(Candidate(source: .kept(kept.fillId), order: kept.orderId, trade: kept.recordedTrade))
        }
        guard !own.isEmpty else { return JoinedTrades(trades: statements, fills: [:], keptFills: [:]) }

        let first = own.map(\.trade.time).min() ?? .distantFuture
        // Bucket candidate statement lines by UTC day so a year of kept fills matches in O(N) without missing renamed stocks or midnight boundaries.
        func bucket(of time: Date) -> Int64 { Int64(floor(time.timeIntervalSince1970 / 86_400.0)) }
        var linesByBucket: [Int64: [RecordedTrade]] = [:]
        var known = Set<RecordedTrade.ID>()
        let earliest = first.addingTimeInterval(-1)
        for line in statements where line.time >= earliest {
            linesByBucket[bucket(of: line.time), default: []].append(line)
            known.insert(line.id)
        }
        var isRecorded = Set<Int>()
        let halfACent = Decimal(sign: .plus, exponent: -3, significand: 5)

        func find(_ parts: [Int]) -> Bool {
            let trades = parts.map { own[$0].trade }
            guard let one = trades.first, let start = trades.map(\.time).min(), let end = trades.map(\.time).max() else { return false }
            let quantity = trades.reduce(Decimal.zero) { $0 + $1.signedQuantity }
            guard quantity != 0 else { return false }
            let average = trades.reduce(Decimal.zero) { $0 + $1.signedQuantity * $1.price } / quantity
            let lowTime = start.addingTimeInterval(-1), highTime = end.addingTimeInterval(1)
            let lowBucket = bucket(of: lowTime), highBucket = bucket(of: highTime)
            for dayBucket in lowBucket...highBucket {
                guard var bucketLines = linesByBucket[dayBucket] else { continue }
                if let index = bucketLines.firstIndex(where: { line in
                    line.account == one.account && line.signedQuantity == quantity && line.contract.isSame(as: one.contract)
                        && line.time >= lowTime && line.time <= highTime && abs(line.price - average) < halfACent
                }) {
                    bucketLines.remove(at: index)
                    linesByBucket[dayBucket] = bucketLines
                    isRecorded.formUnion(parts)
                    return true
                }
            }
            return false
        }
        struct Order: Hashable {
            let account: AccountNumber
            let id: Int
            let contract: RecordedContract
            let side: OrderSide
            let tradeDate: TradeDate
        }
        // An order that was not sent through this connection has the number 0: then each fill is looked for alone.
        let orders = Dictionary(grouping: own.indices.filter { own[$0].order != 0 }) {
            Order(
                account: own[$0].trade.account, id: own[$0].order, contract: own[$0].trade.contract,
                side: own[$0].trade.side, tradeDate: own[$0].trade.tradeDate
            )
        }
        for parts in orders.values.sorted(by: { ($0.first ?? 0) < ($1.first ?? 0) }) {
            // An order that went on after the statement was written stands there with its first fills only.
            let parts = parts.sorted { own[$0].trade.time < own[$1].trade.time }
            for count in stride(from: parts.count, to: 1, by: -1) where find(Array(parts.prefix(count))) { break }
        }
        for part in own.indices where !isRecorded.contains(part) { _ = find([part]) }

        var ids: [RecordedTrade.ID: String] = [:], keptIds: [RecordedTrade.ID: String] = [:]
        var added: [RecordedTrade] = []
        for part in own.indices where !isRecorded.contains(part) {
            var trade = own[part].trade
            while known.contains(trade.id) { trade = trade.numbered(trade.number + 1) }
            known.insert(trade.id)
            switch own[part].source {
            case .live(let id): ids[trade.id] = id
            case .kept(let fillId): keptIds[trade.id] = fillId
            }
            added.append(trade)
        }
        return JoinedTrades(trades: added + statements, fills: ids, keptFills: keptIds)
    }
}

extension RecordedTrade {
    /// A fill of today as a trade of the history. IB sends the commission a moment later: until then it is zero.
    public init(fill: OrderExecution, schedule: SessionSchedule = .usEquities) {
        func exact(_ value: Double) -> Decimal { Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(value) }
        let option = fill.contract.option.flatMap { option in
            TradeDate(yyyymmdd: option.expiry).map {
                RecordedContract.Option(expiry: $0, strike: exact(option.strike), right: option.right, multiplier: option.multiplier)
            }
        }
        let signed = fill.side == .buy ? fill.quantity : -fill.quantity, price = exact(fill.price)
        self.init(
            account: fill.accountId,
            contract: RecordedContract(symbol: fill.contract.symbol, conId: fill.contract.conId, option: option),
            time: fill.timestamp, tradeDate: schedule.tradeDate(at: fill.timestamp),
            signedQuantity: signed, price: price, amount: -signed * price * Decimal(option?.multiplier ?? 1),
            commission: -exact(fill.commission ?? 0),
            // An entry has no result; some reports say 0 for it.
            realizedProfit: fill.realizedPnL.flatMap { $0 == 0 ? nil : exact($0) }
        )
    }
}
