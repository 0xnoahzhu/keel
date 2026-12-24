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

/// What the person looks at. The days are those of New York.
public enum TradePeriod: Sendable, Hashable {
    case allTime, today, thisMonth, lastThreeMonths
    case year(Int)
    case dates(ClosedRange<TradeDate>)

    /// The days between the first and the last one there is anything about.
    public func days(today: TradeDate, first: TradeDate, last: TradeDate) -> ClosedRange<TradeDate> {
        let first = min(first, today), last = max(last, today)
        func within(_ start: TradeDate, _ end: TradeDate) -> ClosedRange<TradeDate> {
            let start = min(max(start, first), last)
            return start...max(start, min(end, last))
        }
        switch self {
        case .allTime: return first...last
        case .today: return today...today
        case .thisMonth: return within(TradeDate(year: today.year, month: today.month, day: 1), today)
        case .lastThreeMonths:
            let (year, month) = today.month > 3 ? (today.year, today.month - 3) : (today.year - 1, today.month + 9)
            return within(TradeDate(year: year, month: month, day: min(today.day, TradeDate.daysInMonth(year: year, month: month))), today)
        case .year(let year): return within(TradeDate(year: year, month: 1, day: 1), TradeDate(year: year, month: 12, day: 31))
        case .dates(let days): return within(days.lowerBound, days.upperBound)
        }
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
    /// The day in New York of each trade, and the minute of it.
    public let days: [TradeDate]
    public let minutes: [Int]
    /// The stock that each trade counts for: a share that was renamed has the name of its newest trade.
    public let stocks: [String]
    /// The years that have trades, the last one first.
    public let years: [(year: Int, sum: TradeSum)]

    public init(_ trades: [RecordedTrade] = []) {
        let isInOrder = zip(trades, trades.dropFirst()).allSatisfy { $0.time >= $1.time }
        // Two of the same second keep the order they came in.
        let sorted = isInOrder ? trades : trades.enumerated().sorted { ($1.element.time, $0.offset) < ($0.element.time, $1.offset) }.map(\.element)
        let walls = sorted.map { EasternWallTime(date: $0.time) }
        var years: [Int: TradeSum] = [:]
        for (trade, wall) in zip(sorted, walls) { years[wall.calendarDate.year, default: TradeSum()].add(trade) }
        self.trades = sorted
        days = walls.map(\.calendarDate)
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

// MARK: - The Trades of the Statements and Today's Fills

public struct JoinedTrades: Sendable {
    public let trades: [RecordedTrade]
    /// The fill behind a trade that no statement has yet.
    public let fills: [RecordedTrade.ID: String]
}

extension TradeSums {
    /// A trade that a statement has and that is among today's fills counts once, as the statement says it: that figure is IBKR's last
    /// word. A statement has one line for an order, IB Gateway one fill for each part of it, so the parts are compared together.
    public static func joined(statements: [RecordedTrade], fills: [OrderExecution]) -> JoinedTrades {
        guard !fills.isEmpty else { return JoinedTrades(trades: statements, fills: [:]) }
        let own = fills.map { (id: $0.id, order: $0.orderId, trade: RecordedTrade(fill: $0)) }
        let first = own.map(\.trade.time).min() ?? .distantFuture
        // The clock of a statement has no parts of a second.
        var lines = statements.filter { $0.time >= first.addingTimeInterval(-1) }
        var isRecorded = Set<Int>()
        let halfACent = Decimal(sign: .plus, exponent: -3, significand: 5)

        func find(_ parts: [Int]) -> Bool {
            let trades = parts.map { own[$0].trade }
            guard let one = trades.first, let start = trades.map(\.time).min(), let end = trades.map(\.time).max() else { return false }
            let quantity = trades.reduce(Decimal.zero) { $0 + $1.signedQuantity }
            guard quantity != 0 else { return false }
            let average = trades.reduce(Decimal.zero) { $0 + $1.signedQuantity * $1.price } / quantity
            guard let line = lines.firstIndex(where: { line in
                line.account == one.account && line.signedQuantity == quantity && line.contract.isSame(as: one.contract)
                    && line.time >= start.addingTimeInterval(-1) && line.time <= end.addingTimeInterval(1) && abs(line.price - average) < halfACent
            }) else { return false }
            lines.remove(at: line)
            isRecorded.formUnion(parts)
            return true
        }
        struct Order: Hashable { let id: Int, contract: RecordedContract, side: OrderSide }
        // An order that was not sent through this connection has the number 0: then each fill is looked for alone.
        let orders = Dictionary(grouping: own.indices.filter { own[$0].order != 0 }) {
            Order(id: own[$0].order, contract: own[$0].trade.contract, side: own[$0].trade.side)
        }
        for parts in orders.values.sorted(by: { ($0.first ?? 0) < ($1.first ?? 0) }) {
            // An order that went on after the statement was written stands there with its first fills only.
            let parts = parts.sorted { own[$0].trade.time < own[$1].trade.time }
            for count in stride(from: parts.count, to: 1, by: -1) where find(Array(parts.prefix(count))) { break }
        }
        for part in own.indices where !isRecorded.contains(part) { _ = find([part]) }

        var known = Set(statements.lazy.filter { $0.time >= first.addingTimeInterval(-1) }.map(\.id)), ids: [RecordedTrade.ID: String] = [:]
        var added: [RecordedTrade] = []
        for part in own.indices where !isRecorded.contains(part) {
            var trade = own[part].trade
            while known.contains(trade.id) { trade = trade.numbered(trade.number + 1) }
            known.insert(trade.id)
            ids[trade.id] = own[part].id
            added.append(trade)
        }
        return JoinedTrades(trades: added + statements, fills: ids)
    }
}

extension RecordedTrade {
    /// A fill of today as a trade of the history. IB sends the commission a moment later: until then it is zero.
    public init(fill: OrderExecution) {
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
            time: fill.timestamp, tradeDate: SessionSchedule.usEquities.tradeDate(at: fill.timestamp),
            signedQuantity: signed, price: price, amount: -signed * price * Decimal(option?.multiplier ?? 1),
            commission: -exact(fill.commission ?? 0),
            // An entry has no result; some reports say 0 for it.
            realizedProfit: fill.realizedPnL.flatMap { $0 == 0 ? nil : exact($0) }
        )
    }
}
