import Foundation
import KeelDomain
import KeelStorage

/// What the person has chosen on the page History (`PLAN.md` `A59`).
public struct HistoryPageState: Sendable, Hashable {
    public enum StockColumn: String, Sendable, Hashable, CaseIterable {
        case symbol, trades, commission, realized
    }

    public enum TradeColumn: String, Sendable, Hashable, CaseIterable {
        case date, symbol, side, quantity, price, amount, commission, realized
    }

    public struct Order<Column: Hashable & Sendable>: Sendable, Hashable {
        public var column: Column
        public var isAscending: Bool

        /// A click on a head: the same one turns the order round, another one begins with what is looked for first.
        mutating func choose(_ next: Column, startsAscending: Bool) {
            self = column == next ? Order(column: next, isAscending: !isAscending) : Order(column: next, isAscending: startsAscending)
        }
    }

    public var period = TradePeriod.allTime
    /// What the two date fields say. While somebody types, the first can be the later one: the period goes from one to the other all the same.
    public var fields: Fields?
    public struct Fields: Sendable, Hashable { public var first: TradeDate, last: TradeDate }
    /// The days marked in the curve.
    public var marked: ClosedRange<TradeDate>?
    /// The stock on the right. `nil`: all of them.
    public var stock: String?
    public var stockOrder = Order(column: StockColumn.realized, isAscending: false)
    public var tradeOrder = Order(column: TradeColumn.date, isAscending: false)

    public init() {}
}

/// The shares that the account holds, as far as anybody knows.
enum HistoryHoldings: Sendable, Hashable {
    case known([String: Decimal])
    /// Nobody is connected to this account.
    case notConnected
    /// IB Gateway has not sent the positions of this connection yet (A114).
    case awaited
    /// IB Gateway is signed in to another account.
    case otherAccount
}

/// What the page was made for: with the same key it is the same page.
struct HistoryViewModelKey: Sendable, Hashable {
    let trades: HistoryTradesKey
    let query: String
    let state: HistoryPageState
    /// Running trade date (`schedule.tradeDate(at: now)`), for counting periods (`A200`).
    let tradeDate: TradeDate
    /// Named day of now (`schedule.namedDay(at: now)`), for the written end of periods (`A200`).
    let today: TradeDate
    /// Today on the clock that was chosen, for `"Today"` in a row (`A161`).
    let localToday: TradeDate
    /// Real New York calendar day of now (`newYorkDay`), for the missing-day cutoff.
    let calendarDay: TradeDate
    let holdings: HistoryHoldings
    /// What a share of the picked stock costs after all its trades. `nil` without one, and while none is held.
    let cost: DilutedCost?
    let localizer: Localizer
}

struct HistoryTradesKey: Sendable, Hashable {
    let revision: Int
    let fills: [OrderExecution]
    let schedule: SessionSchedule

    init(revision: Int, fills: [OrderExecution], schedule: SessionSchedule = .usEquities) {
        self.revision = revision
        self.fills = fills
        self.schedule = schedule
    }
}

/// The trades of the statements, uncovered kept fills, and today's fills together, with what stands behind each.
struct HistoryTrades: Sendable {
    let key: HistoryTradesKey
    let sums: TradeSums
    let selections: [WorkspaceSelection]
    let places: [WorkspaceSelection: Int]
    let keptFillIds: Set<RecordedTrade.ID>

    init(content: TradeHistory.Content, key: HistoryTradesKey) {
        let joined = TradeSums.joined(
            statements: content.effectiveStatementTrades,
            keptFills: content.keptFills,
            fills: key.fills,
            schedule: key.schedule
        )
        self.key = key
        sums = TradeSums(joined.trades)
        keptFillIds = Set(joined.keptFills.keys)
        selections = sums.trades.map { trade in joined.fills[trade.id].map { .fill(id: $0) } ?? .trade(trade.id) }
        places = Dictionary(zip(selections, selections.indices), uniquingKeysWith: { first, _ in first })
    }
}

/// The page History: every stock with its trades, what it earned and what its commissions came to.
///
/// A history can hold many thousand trades. The words of a row are made when the row comes into sight.
public struct HistoryViewModel: Sendable {
    public struct Row: Sendable, Hashable, Identifiable {
        public let id: RecordedTrade.ID
        public let stock: String
        public let time: String
        /// With the time, for a trade of another year.
        public let wholeTime: String?
        public let instrument: String
        /// The same without the year, for a column in which the whole name has no room.
        public let shortInstrument: String
        public let side: String
        public let sideTone: SemanticValueTone
        public let quantity: String
        public let price: String
        public let amount: String
        public let commission: String
        public let realized: String
        public let realizedTone: SemanticValueTone
        /// Why `Replay This Moment` cannot be chosen.
        public let noReplayReason: String?

        /// For VoiceOver, and for Copy.
        public var spoken: String {
            [wholeTime ?? time, side, quantity, instrument, price, amount, commission, realized]
                .filter { !$0.isEmpty && $0 != KeelFormat.emDash }.spokenList()
        }
    }

    /// A row on the left. Without a symbol: all of them.
    public struct Stock: Sendable, Hashable, Identifiable {
        public let symbol: String?
        public let name: String
        public let trades: String
        public let commission: String
        public let realized: String
        public let tone: SemanticValueTone
        public var id: String { symbol ?? "" }
        public var spoken: String { [name, trades, commission, realized].spokenList() }
    }

    public struct Tile: Sendable, Hashable, Identifiable {
        public let id: String
        public let title: String
        public let value: String
        public let tone: SemanticValueTone
        public let help: String?
    }

    public struct Choice: Sendable, Hashable, Identifiable {
        public let id: String
        public let title: String
        public let result: String?
        public let isChosen: Bool
        /// It stands below a line.
        public let beginsGroup: Bool
        public let period: TradePeriod
    }

    /// A trade that closed something, in the curve.
    public struct Step: Sendable, Hashable {
        /// Where it stands in the period, from 0 to 1.
        public let x: Double
        public let total: Double
        public let isLoss: Bool
    }

    public struct Statement: Sendable, Hashable, Identifiable {
        public let id: Int
        public let period: String
        public let countText: String
        public let help: String
        public let statement: ImportedStatement
    }

    let key: HistoryViewModelKey
    public var state: HistoryPageState { key.state }
    public func isSame(as other: HistoryViewModel) -> Bool { key == other.key }
    public let localizer: Localizer
    private let trades: HistoryTrades
    private let words: HistoryWords

    /// The written days of the period, and those marked in it.
    public let days: ClosedRange<TradeDate>
    /// The trade dates counted for the rows and totals currently on show (`A200`).
    public let countedDays: ClosedRange<TradeDate>
    public let marked: ClosedRange<TradeDate>?
    public let markedText: String?
    public let periodTitle: String
    public let choices: [Choice]
    /// The two date fields are there, with these days.
    public let dates: HistoryPageState.Fields?

    public let stocks: [Stock]
    public let tiles: [Tile]
    /// The trades on the right in their order: places in `trades`.
    private let places: [Int]
    private let rowByPlace: [Int: Int]
    /// Names of options are longer than the usual column of the symbols.
    public let namesOptions: Bool
    /// The widest text of the column Qty.
    public let longestQuantity: String
    /// The widest formatted figure in each numeric trade column, so no figure is ever cut.
    public let longestFigures: [HistoryPageState.TradeColumn: String]
    /// The widest formatted figure in each numeric stock summary column.
    public let longestStockFigures: [HistoryPageState.StockColumn: String]
    public let steps: [Step]
    private let totals: [Decimal]
    private let stepDays: [TradeDate]
    /// The days that have trades of what the curve shows, the first one first.
    public let tradeDays: [TradeDate]

    /// From the first imported day to the last.
    public let periodText: String
    public let statements: [Statement]
    /// `nil` when all days are there, and while one stock is shown.
    public let missingText: String?
    /// Nothing is imported, and nothing was traded today: the page tells where trades come from.
    public let hasNothing: Bool
    /// `"No trades here in this period."`, `"No trades in XYZ."`
    public let emptyText: String?

    init(content: TradeHistory.Content, trades: HistoryTrades, key: HistoryViewModelKey, localizer: Localizer) {
        let words = HistoryWords(localizer: localizer), state = key.state, sums = trades.sums, today = key.today
        let search = key.query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.key = key
        self.localizer = localizer
        self.trades = trades
        self.words = words

        // The days (`A200`: one rule in `TradePeriod` for counted trade dates and written days).
        let covered = content.statements.map(\.period)
        let first = [sums.days.min(), covered.map(\.lowerBound).min()].compactMap(\.self).min() ?? today
        let last = sums.days.max() ?? key.tradeDate
        let periodDays = state.period.days(tradeDate: key.tradeDate, namedDay: today, first: first, last: last, clampsToHistory: true)
        let days = periodDays.shown
        let marked = state.marked.flatMap { mark -> ClosedRange<TradeDate>? in
            let part = mark.clamped(to: days)
            return part == days ? nil : part
        }
        let shown = marked ?? days
        let counted: ClosedRange<TradeDate>
        if let marked {
            let low = marked.lowerBound == days.lowerBound ? min(marked.lowerBound, periodDays.counted.lowerBound) : marked.lowerBound
            let high = marked.upperBound == days.upperBound ? max(marked.upperBound, periodDays.counted.upperBound) : marked.upperBound
            counted = low...max(low, high)
        } else {
            counted = periodDays.counted
        }
        self.days = days
        countedDays = counted
        self.marked = marked
        markedText = marked.map(words.period)
        dates = if case .dates(let chosen) = state.period { state.fields ?? .init(first: chosen.lowerBound, last: chosen.upperBound) } else { nil }

        // The period.
        func choice(_ id: String, _ title: String, _ period: TradePeriod, result: String? = nil, beginsGroup: Bool = false) -> Choice {
            Choice(id: id, title: title, result: result, isChosen: state.period == period, beginsGroup: beginsGroup, period: period)
        }
        var choices = [
            choice("all", localizer.string("history.per.all"), .allTime), choice("today", localizer.string("history.per.today"), .today),
            choice("month", localizer.string("history.per.month"), .thisMonth), choice("three", localizer.string("history.per.threeMonths"), .lastThreeMonths)
        ]
        for (place, year) in sums.years.enumerated() {
            choices.append(choice(
                "\(year.year)", localizer.format("history.per.year", String(year.year)), .year(year.year),
                result: KeelFormat.money(year.sum.realized ?? 0, signed: true), beginsGroup: place == 0
            ))
        }
        choices.append(choice("dates", localizer.string("history.per.choose"), .dates({ if case .dates(let chosen) = state.period { chosen } else { shown } }()), beginsGroup: true))
        self.choices = choices
        periodTitle = dates != nil ? localizer.string("history.per.chosen") : choices.first(where: \.isChosen)?.title
            // The last trade of the year that was chosen has gone.
            ?? { if case .year(let year) = state.period { localizer.format("history.per.year", String(year)) } else { "" } }()

        // The stocks.
        let found = sums.places(on: counted, search: search)
        var rows = sums.stockSums(of: found)
        // What is shown on the right stays in the list, also when it has no trade on these days.
        if let stock = state.stock, !rows.contains(where: { $0.symbol == stock }) { rows.append(StockSum(symbol: stock, sum: TradeSum())) }
        let realized = { (sum: TradeSum) in sum.realized ?? 0 }
        func before<Value: Comparable>(_ value: (StockSum) -> Value, _ one: StockSum, _ other: StockSum) -> Bool {
            let (a, b) = (value(one), value(other))
            return a == b ? one.symbol < other.symbol : (a < b) == state.stockOrder.isAscending
        }
        rows.sort {
            switch state.stockOrder.column {
            case .symbol: before(\.symbol, $0, $1)
            case .trades: before(\.sum.count, $0, $1)
            case .commission: before(\.sum.commission, $0, $1)
            case .realized: before({ realized($0.sum) }, $0, $1)
            }
        }
        func stock(_ symbol: String?, _ name: String, _ sum: TradeSum) -> Stock {
            Stock(
                symbol: symbol, name: name, trades: KeelFormat.integer(sum.count), commission: KeelFormat.money(sum.commission),
                realized: KeelFormat.money(realized(sum), signed: true), tone: words.tone(sum.realized)
            )
        }
        let stockCount = rows.count { $0.sum.count > 0 }
        stocks = [stock(nil, localizer.format("history.allStocks", KeelFormat.integer(stockCount)), sums.sum(of: found))]
            + rows.map { stock($0.symbol, $0.symbol, $0.sum) }

        // The trades.
        let own = state.stock.map { stock in found.filter { sums.stocks[$0] == stock } } ?? found
        places = Self.sorted(own, of: sums, by: state.tradeOrder, words: words)
        rowByPlace = Dictionary(uniqueKeysWithValues: places.enumerated().map { ($0.element, $0.offset) })
        namesOptions = own.contains { sums.trades[$0].contract.option != nil }
        // Few are fractions, and each is written once.
        let quantities = Set(own.map { sums.trades[$0].quantity }), whole = quantities.filter { $0.exponent >= 0 }.max()
        longestQuantity = (quantities.filter { $0.exponent < 0 } + [whole].compactMap(\.self)).map { KeelFormat.exact($0, digits: 0...4) }
            .max { $0.count < $1.count } ?? ""
        var maxStockPrice: RecordedTrade?, maxOptionPrice: RecordedTrade?, subDollarPrice: RecordedTrade?
        var maxAmount: Decimal?, minCommission: Decimal?, maxCommission: Decimal?, minRealized: Decimal?, maxRealized: Decimal?
        for place in own {
            let trade = sums.trades[place]
            if trade.optionEnd == nil {
                if trade.contract.option != nil {
                    if maxOptionPrice.map({ trade.price > $0.price }) ?? true { maxOptionPrice = trade }
                } else {
                    if maxStockPrice.map({ trade.price > $0.price }) ?? true { maxStockPrice = trade }
                }
                if trade.price > 0, trade.price < 1, subDollarPrice == nil { subDollarPrice = trade }
                let amt = abs(trade.amount)
                if maxAmount.map({ amt > $0 }) ?? true { maxAmount = amt }
            }
            if !(trade.optionEnd != nil && trade.commission == 0) {
                let comm = -trade.commission
                if minCommission.map({ comm < $0 }) ?? true { minCommission = comm }
                if maxCommission.map({ comm > $0 }) ?? true { maxCommission = comm }
            }
            if let realizedValue = trade.realizedProfit {
                if minRealized.map({ realizedValue < $0 }) ?? true { minRealized = realizedValue }
                if maxRealized.map({ realizedValue > $0 }) ?? true { maxRealized = realizedValue }
            }
        }
        var tradeFigures: [HistoryPageState.TradeColumn: String] = [:]
        if !longestQuantity.isEmpty { tradeFigures[.quantity] = longestQuantity }
        if let longestPrice = [maxStockPrice, maxOptionPrice, subDollarPrice].compactMap({ $0.map(words.price) }).max(by: { $0.count < $1.count }) {
            tradeFigures[.price] = longestPrice
        }
        if let maxAmount { tradeFigures[.amount] = KeelFormat.money(maxAmount) }
        if let longestCommission = [minCommission, maxCommission].compactMap({ $0.map { KeelFormat.money($0) } }).max(by: { $0.count < $1.count }) {
            tradeFigures[.commission] = longestCommission
        }
        if let longestRealized = [minRealized, maxRealized].compactMap({ $0.map { KeelFormat.money($0, signed: true) } }).max(by: { $0.count < $1.count }) {
            tradeFigures[.realized] = longestRealized
        }
        longestFigures = tradeFigures
        var stockFigures: [HistoryPageState.StockColumn: String] = [:]
        if let t = stocks.map(\.trades).max(by: { $0.count < $1.count }) { stockFigures[.trades] = t }
        if let c = stocks.map(\.commission).max(by: { $0.count < $1.count }) { stockFigures[.commission] = c }
        if let r = stocks.map(\.realized).max(by: { $0.count < $1.count }) { stockFigures[.realized] = r }
        longestStockFigures = stockFigures
        let sum = sums.sum(of: own)
        tiles = [
            Tile(
                id: "realized", title: localizer.string("history.tile.realized"), value: KeelFormat.money(realized(sum), signed: true),
                tone: words.tone(sum.realized), help: localizer.string("history.tile.realized.tip")
            ),
            Tile(id: "commission", title: localizer.string("history.col.commission"), value: KeelFormat.money(sum.commission), tone: .neutral, help: nil),
            Tile(id: "amount", title: localizer.string("history.tile.amount"), value: KeelFormat.money(sum.amount), tone: .neutral, help: nil),
            Tile(id: "trades", title: localizer.string("history.tile.trades"), value: KeelFormat.integer(sum.count), tone: .neutral, help: nil),
            Self.heldTile(key, content: content, localizer: localizer)
        ]

        // The curve goes through the whole period: the mark only says which part of it is counted.
        // Every step stays inside [0, 1]: an evening-before trade stands at the left edge of its trade date,
        // and a day marked on the curve selects the exact same trades as the rows below it (`A200`).
        let course = marked == nil ? own : sums.places(on: periodDays.counted, search: search, stock: state.stock)
        func axisDay(for place: Int) -> TradeDate {
            min(days.upperBound, max(days.lowerBound, sums.days[place]))
        }
        let closings = sums.steps(of: course), length = Double(days.upperBound.calendarDays(from: days.lowerBound) + 1)
        steps = closings.map { step in
            let onAxis = axisDay(for: step.place)
            let cal = sums.calendarDays[step.place]
            let day = Double(onAxis.calendarDays(from: days.lowerBound))
            let withinDay: Double = if cal < onAxis {
                0
            } else if cal > onAxis {
                1
            } else {
                Double(sums.minutes[step.place]) / 1_440
            }
            let x = min(1, max(0, (day + withinDay) / length))
            return Step(x: x, total: NSDecimalNumber(decimal: step.total).doubleValue, isLoss: step.profit < 0)
        }
        totals = closings.map(\.total)
        stepDays = closings.map { axisDay(for: $0.place) }
        var tradeDays: [TradeDate] = []
        var outOfOrder = false
        for place in course.reversed() {
            let d = axisDay(for: place)
            if let prev = tradeDays.last {
                if d == prev { continue }
                if d < prev { outOfOrder = true }
            }
            tradeDays.append(d)
        }
        self.tradeDays = outOfOrder ? Array(Set(tradeDays)).sorted() : tradeDays

        // The statements.
        if let first = covered.map(\.lowerBound).min(), let last = covered.map(\.upperBound).max() {
            periodText = words.period(first...last)
        } else {
            periodText = ""
        }
        statements = content.statements.sorted { $0.period.upperBound > $1.period.upperBound }.map { words.statement($0) }
        let missingCutoff = min(key.calendarDay, key.tradeDate)
        missingText = search.isEmpty && state.stock == nil
            ? words.missing(content.missingDays.filter { $0.overlaps(shown) }.map { $0.clamped(to: shown) }, today: missingCutoff) : nil
        hasNothing = sums.trades.isEmpty && content.statements.isEmpty
        let allRange = TradePeriod.allTime.days(tradeDate: key.tradeDate, namedDay: today, first: first, last: last, clampsToHistory: true).counted
        emptyText = !own.isEmpty ? nil
            : !search.isEmpty && !sums.trades.isEmpty && sums.places(on: allRange, search: search).isEmpty ? localizer.format("history.noMatch", search)
            : localizer.string("history.noTrades")
    }

    private static func sorted(
        _ places: [Int], of sums: TradeSums, by order: HistoryPageState.Order<HistoryPageState.TradeColumn>, words: HistoryWords
    ) -> [Int] {
        // `places` begin with the newest; trades that are alike in the column stay in this order.
        func by<Value: Comparable>(_ value: (RecordedTrade) -> Value) -> [Int] {
            let isAscending = order.isAscending
            let keyed: [(place: Int, value: Value)] = places.map { ($0, value(sums.trades[$0])) }
            return keyed.sorted { first, second in
                if first.value == second.value { return first.place < second.place }
                return (first.value < second.value) == isAscending
            }.map(\.place)
        }
        let last: Decimal = order.isAscending ? .greatestFiniteMagnitude : -.greatestFiniteMagnitude
        return switch order.column {
        case .date: order.isAscending ? places.reversed() : places
        case .symbol: by(words.instrument)
        case .side: by { $0.optionEnd == nil ? ($0.side == .buy ? 0 : 1) : 2 }
        case .quantity: by(\.quantity)
        case .price: by { $0.optionEnd == nil ? $0.price : -1 }
        case .amount: by { $0.optionEnd == nil ? abs($0.amount) : -1 }
        case .commission: by { -$0.commission }
        // An entry has no result: it stands behind every figure, whichever way they go.
        case .realized: by { $0.realizedProfit ?? last }
        }
    }

    /// The fifth tile. A stock that is held says what a share of it costs after all its trades (`A58`): "Diluted cost of 600".
    private static func heldTile(_ key: HistoryViewModelKey, content: TradeHistory.Content, localizer: Localizer) -> Tile {
        func tile(_ value: String, title: String? = nil, help: String) -> Tile {
            Tile(id: "held", title: title ?? localizer.string("history.tile.held"), value: value, tone: .neutral, help: help)
        }
        switch key.holdings {
        case .notConnected: return tile(KeelFormat.emDash, help: localizer.string("history.tile.held.notConnected"))
        case .awaited: return tile(KeelFormat.emDash, help: localizer.string("portfolio.positionsAwaited"))
        case .otherAccount: return tile(KeelFormat.emDash, help: localizer.string("history.tile.held.otherAccount"))
        case .known(let shares):
            guard let stock = key.state.stock else {
                return tile(KeelFormat.integer(shares.count), help: localizer.string("history.tile.held.stocks"))
            }
            let held = KeelFormat.exact(shares[stock] ?? 0, digits: 0...4), words = DilutedCostWords(localizer: localizer, today: key.calendarDay)
            guard let cost = key.cost else { return tile(held, help: localizer.string("history.tile.held.shares")) }
            if let number = cost.cost {
                return tile(
                    words.price(number.perShare), title: localizer.format("history.tile.diluted", held), help: localizer.string("history.tile.diluted.tip")
                )
            }
            let reason = words.reason(cost, missing: words.history.missing(content.missingDays, today: key.calendarDay))
            return tile(held, help: localizer.slotted("dilutedCost.spoken.none", ["reason": reason]))
        }
    }

    // MARK: Rows

    public var rowCount: Int { places.count }

    public func trade(_ row: Int) -> RecordedTrade { trades.sums.trades[places[row]] }

    public func selection(_ row: Int) -> WorkspaceSelection { trades.selections[places[row]] }

    public func row(of selection: WorkspaceSelection) -> Int? { trades.places[selection].flatMap { rowByPlace[$0] } }

    public func row(_ row: Int) -> Row {
        let place = places[row]
        return words.row(
            trades.sums.trades[place],
            stock: trades.sums.stocks[place],
            on: trades.sums.calendarDays[place],
            today: key.localToday
        )
    }

    // MARK: The Curve

    /// The day at a place of the curve, from 0 to 1.
    public func day(at x: Double) -> TradeDate {
        let length = days.upperBound.calendarDays(from: days.lowerBound) + 1
        return days.lowerBound.addingCalendarDays(min(length - 1, max(0, Int(x * Double(length)))))
    }

    /// Where a day begins and ends in the curve.
    public func place(of day: TradeDate) -> ClosedRange<Double> {
        let length = Double(days.upperBound.calendarDays(from: days.lowerBound) + 1), start = Double(day.calendarDays(from: days.lowerBound))
        return start / length...(start + 1) / length
    }

    /// `"Jul 7: +22,978.15"`: what had been earned at the end of that day. A period of one day goes by the minute.
    public func reading(at x: Double) -> (text: String, tone: SemanticValueTone, day: TradeDate) {
        let day = day(at: x), isOneDay = days.lowerBound == days.upperBound
        let last = isOneDay ? steps.lastIndex { $0.x <= x } : stepDays.lastIndex { $0 <= day }
        let total = last.map { totals[$0] } ?? 0
        let when = isOneDay
            ? localizer.formattedTime(easternCalendarDate: day, minuteET: min(1_439, max(0, Int(x * 1_440))), relativeTo: day)
            : day.year == key.today.year ? words.days.date(day) : words.period(day...day)
        return (localizer.slotted("history.curve.at", ["day": when, "sum": KeelFormat.money(total, signed: true)]), words.tone(total), day)
    }

    /// The names under the curve: months, or days in a short period, never closer together than `spacing`.
    public func ticks(width: Double, spacing: Double) -> [(x: Double, text: String)] {
        let length = days.upperBound.calendarDays(from: days.lowerBound) + 1, perDay = width / Double(length)
        guard width > spacing else { return [] }
        // One day is named too: without it nothing says of when the line is (A111).
        guard length > 1 else { return [(0, words.days.date(days.lowerBound))] }
        var ticks: [(x: Double, text: String)] = []
        func add(_ day: TradeDate, _ text: String) {
            let x = Double(day.calendarDays(from: days.lowerBound)) * perDay
            if x >= 0, x < width - spacing * 0.9 { ticks.append((x, text)) }
        }
        if length <= 62 {
            let step = max(length <= 10 ? 1 : 7, Int((spacing * 1.2 / perDay).rounded(.up)))
            for offset in stride(from: 0, to: length, by: step) {
                let day = days.lowerBound.addingCalendarDays(offset)
                add(day, words.days.date(day))
            }
            return ticks
        }
        let months = [1, 2, 3, 6].first { Double($0) * 30.4 * perDay >= spacing } ?? 12
        let years = months < 12 ? 1 : max(1, Int((spacing / (365 * perDay)).rounded(.up)))
        for year in days.lowerBound.year...days.upperBound.year where year.isMultiple(of: years) {
            for month in stride(from: 1, through: 12, by: months) {
                add(TradeDate(year: year, month: month, day: 1), month == 1 ? localizer.format("history.per.year", String(year)) : words.days.shortMonth(month))
            }
        }
        // No named month begins in the period: its first day says where it lies.
        if ticks.isEmpty { add(days.lowerBound, words.days.date(days.lowerBound)) }
        return ticks
    }
}

private extension WorkspaceDayNames {
    /// `"Jul"`; in Chinese the number with the sign for a month.
    func shortMonth(_ month: Int) -> String {
        language == .english ? String(TradeDate(year: 2_001, month: month, day: 1).shortLabel.prefix(3)) : "\(month)\u{6708}"
    }
}
