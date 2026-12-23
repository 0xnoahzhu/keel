import Foundation
import KeelDomain
import KeelStorage

/// What the list was made for: with the same key it is the same list.
struct HistoryViewModelKey: Sendable, Hashable {
    let revision: Int
    let query: String
    let language: SupportedLanguage
}

/// Trades counted together: all that are shown, a month, a day. Exact sums, shown to the cent.
public struct HistorySum: Sendable, Hashable {
    public private(set) var count = 0
    public private(set) var realized: Decimal?
    /// Above zero for a cost.
    public private(set) var commission = Decimal.zero

    init(_ trades: some Sequence<RecordedTrade> = []) {
        for trade in trades { add(trade) }
    }

    mutating func add(_ trade: RecordedTrade) {
        count += 1
        commission -= trade.commission
        if let profit = trade.realizedProfit { realized = (realized ?? 0) + profit }
    }
}

/// The tab History: months with their trades, or a tile for each trade date (`PLAN.md` A42).
///
/// A history can hold many thousand trades. The words of a row are made when the row comes into sight.
public struct HistoryViewModel: Sendable {
    public struct Heading: Sendable, Hashable {
        public let countText: String
        /// `nil` when nothing was closed.
        public let realizedText: String?
        public let realizedTone: SemanticValueTone
        public let commissionText: String
    }

    public struct Month: Sendable, Hashable {
        public let title: String
        public let heading: Heading
    }

    public enum Entry: Sendable, Hashable {
        case month(Int)
        /// A place in `trades`.
        case trade(Int)
    }

    public struct Row: Sendable, Hashable, Identifiable {
        public let id: RecordedTrade.ID
        public let symbol: String
        public let time: String
        public let instrument: String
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
            [time, side, quantity, instrument, price, amount, commission, realized].filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    /// The trades of one trade date.
    public struct Day: Sendable, Hashable, Identifiable {
        public let tradeDate: TradeDate
        /// Places in `trades`, newest first.
        public let trades: [Int]
        public let sum: HistorySum
        public var id: TradeDate { tradeDate }
    }

    public struct Line: Sendable, Hashable, Identifiable {
        public let id: RecordedTrade.ID
        public let time: String
        public let text: String
        public let value: String
        public let tone: SemanticValueTone
        /// Where it stands in the trade date, from 0 to 1.
        public let place: Double
        public let isEnd: Bool
        public let side: OrderSide
    }

    public struct Tile: Sendable, Hashable, Identifiable {
        public let id: TradeDate
        public let title: String
        public let heading: Heading
        public let noProfitText: String
        /// All of them, for the strip. The tile writes the first `linesShown`.
        public let lines: [Line]
        public let moreText: String?
        /// The regular session within the trade date, from 0 to 1.
        public let regularHours: ClosedRange<Double>?
        public let stripHelp: String

        public static let linesShown = 5
    }

    public struct Statement: Sendable, Hashable, Identifiable {
        public let id: Int
        public let period: String
        public let countText: String
        public let help: String
        public let statement: ImportedStatement
    }

    let key: HistoryViewModelKey
    public let localizer: Localizer
    /// Those that the search finds, newest first.
    public let trades: [RecordedTrade]
    public let entries: [Entry]
    public let months: [Month]
    public let days: [Day]
    public let total: Heading
    /// From the first imported day to the last.
    public let periodText: String
    public let statements: [Statement]
    /// `nil` when all days are there, and while one symbol is searched.
    public let missingText: String?
    /// Nothing is imported: the page tells where trades come from.
    public let hasNothing: Bool
    /// `"No trades in XYZ."`
    public let noMatchText: String?
    private let entryByTrade: [RecordedTrade.ID: Int]
    private let dayByTrade: [RecordedTrade.ID: Int]
    private let words: HistoryWords

    init(content: TradeHistory.Content, key: HistoryViewModelKey, localizer: Localizer) {
        let words = HistoryWords(localizer: localizer)
        let search = key.query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let found = search.isEmpty
            ? content.trades
            : content.trades.filter { trade in trade.contract.names.contains { $0.hasPrefix(search) } }

        var entries: [Entry] = [], months: [Month] = [], entryByTrade: [RecordedTrade.ID: Int] = [:]
        var openMonth: (year: Int, month: Int, sum: HistorySum)?
        func closeMonth() {
            guard let openMonth else { return }
            months.append(Month(
                title: words.days.monthAndYear(year: openMonth.year, month: openMonth.month),
                heading: words.heading(openMonth.sum)
            ))
        }
        var tradesByDay: [TradeDate: [Int]] = [:]
        var sum = HistorySum()
        entries.reserveCapacity(found.count + 64)
        entryByTrade.reserveCapacity(found.count)
        for (place, trade) in found.enumerated() {
            let day = EasternWallTime(date: trade.time).calendarDate
            if openMonth?.year != day.year || openMonth?.month != day.month {
                closeMonth()
                openMonth = (day.year, day.month, HistorySum())
                entries.append(.month(months.count))
            }
            openMonth?.sum.add(trade)
            sum.add(trade)
            entryByTrade[trade.id] = entries.count
            entries.append(.trade(place))
            tradesByDay[trade.tradeDate, default: []].append(place)
        }
        closeMonth()
        let days = tradesByDay.keys.sorted(by: >).map { date in
            let places = tradesByDay[date] ?? []
            return Day(tradeDate: date, trades: places, sum: HistorySum(places.map { found[$0] }))
        }
        var dayByTrade: [RecordedTrade.ID: Int] = [:]
        for (place, day) in days.enumerated() { for trade in day.trades { dayByTrade[found[trade].id] = place } }

        self.key = key
        self.localizer = localizer
        self.words = words
        self.trades = found
        self.entries = entries
        self.months = months
        self.days = days
        self.entryByTrade = entryByTrade
        self.dayByTrade = dayByTrade
        total = words.heading(sum)
        let periods = content.statements.map(\.period)
        if let first = periods.map(\.lowerBound).min(), let last = periods.map(\.upperBound).max() {
            periodText = words.period(first...last)
        } else {
            periodText = ""
        }
        statements = content.statements.sorted { $0.period.upperBound > $1.period.upperBound }.map { words.statement($0) }
        missingText = search.isEmpty ? words.missing(content.missingDays) : nil
        hasNothing = content.trades.isEmpty && content.statements.isEmpty
        noMatchText = found.isEmpty && !content.trades.isEmpty ? localizer.format("history.noMatch", search) : nil
    }

    public func place(of id: RecordedTrade.ID) -> Int? { entryByTrade[id] }

    public func dayPlace(of id: RecordedTrade.ID) -> Int? { dayByTrade[id] }

    public func row(_ place: Int) -> Row { words.row(trades[place]) }

    public func row(of id: RecordedTrade.ID) -> Row? {
        guard let entry = entryByTrade[id], case .trade(let place) = entries[entry] else { return nil }
        return row(place)
    }

    public func tile(_ place: Int, currentYear: Int) -> Tile {
        let day = days[place]
        return words.tile(day, trades: day.trades.map { trades[$0] }, currentYear: currentYear)
    }

    /// The heights of tiles are known without their words.
    public static func lineCount(of day: Day) -> Int { min(day.trades.count, Tile.linesShown) + (day.trades.count > Tile.linesShown ? 1 : 0) }
}

/// The words of the history, in the language on show.
public struct HistoryWords: Sendable {
    let localizer: Localizer
    let days: WorkspaceDayNames
    static let nothing = "\u{2013}"

    init(localizer: Localizer) {
        self.localizer = localizer
        days = WorkspaceDayNames(language: localizer.language)
    }

    func count(_ number: Int) -> String {
        number == 1 ? localizer.string("history.tradesOne") : localizer.format("history.trades", KeelFormat.integer(number))
    }

    func heading(_ sum: HistorySum) -> HistoryViewModel.Heading {
        HistoryViewModel.Heading(
            countText: count(sum.count),
            realizedText: sum.realized.map { localizer.format("portfolio.realizedSum", KeelFormat.money($0, signed: true)) },
            realizedTone: tone(sum.realized),
            commissionText: localizer.format("portfolio.commissionSum", KeelFormat.money(sum.commission))
        )
    }

    func tone(_ value: Decimal?) -> SemanticValueTone {
        value.map { $0 < 0 ? .negative : .positive } ?? .neutral
    }

    func dayAndTime(_ date: Date) -> String {
        let wall = EasternWallTime(date: date)
        return localizer.slotted("history.dayAndTime", ["day": days.date(wall.calendarDate), "time": KeelFormat.timeOfDay(minute: wall.minuteOfDay)])
    }

    /// `"NVDA"`, `"NVDA Nov 20 200 C"`; with the year when the option ran into another one.
    func instrument(_ trade: RecordedTrade) -> String {
        guard let option = trade.contract.option else { return trade.contract.symbol }
        let expiry = option.expiry.year == trade.tradeDate.year
            ? days.date(option.expiry)
            : days.translated("\(option.expiry.shortLabel) \(option.expiry.year)")
        return "\(trade.contract.symbol) \(expiry) \(KeelFormat.exact(option.strike, digits: 0...4)) \(option.right.rawValue)"
    }

    func side(_ trade: RecordedTrade) -> String {
        switch trade.optionEnd {
        case .expired: localizer.string("history.expired")
        case .assigned: localizer.string("history.assigned")
        case .exercised: localizer.string("history.exercised")
        case nil: localizer.string(trade.side == .buy ? "portfolio.bought" : "portfolio.sold")
        }
    }

    /// `"Bought 50 NVDA @ 178.21"`, `"Expired 2 NVDA Nov 20 200 C"`: a mark of the timeline, and the text of Copy.
    func sentence(_ trade: RecordedTrade) -> String {
        let start = "\(side(trade)) \(quantity(trade)) \(instrument(trade))"
        return trade.optionEnd == nil ? "\(start) @ \(price(trade))" : start
    }

    func quantity(_ trade: RecordedTrade) -> String { KeelFormat.exact(trade.quantity, digits: 0...4) }

    func price(_ trade: RecordedTrade) -> String { KeelFormat.price(Double(trade.price), isOption: trade.contract.option != nil) }

    func row(_ trade: RecordedTrade) -> HistoryViewModel.Row {
        let isEnd = trade.optionEnd != nil
        return HistoryViewModel.Row(
            id: trade.id,
            symbol: trade.contract.symbol,
            time: dayAndTime(trade.time),
            instrument: instrument(trade),
            side: side(trade),
            sideTone: isEnd ? .neutral : trade.side == .buy ? .positive : .negative,
            quantity: quantity(trade),
            price: isEnd ? Self.nothing : price(trade),
            amount: isEnd ? Self.nothing : KeelFormat.money(abs(trade.amount)),
            commission: isEnd && trade.commission == 0 ? Self.nothing : KeelFormat.money(-trade.commission),
            realized: trade.realizedProfit.map { KeelFormat.money($0, signed: true) } ?? "",
            realizedTone: tone(trade.realizedProfit),
            noReplayReason: noReplayReason(trade)
        )
    }

    /// An option on an index, or a name that is none, cannot be looked up at IB.
    func noReplayReason(_ trade: RecordedTrade) -> String? {
        trade.contract.contract == nil ? localizer.format("history.noPrices", instrument(trade)) : nil
    }

    func tile(_ day: HistoryViewModel.Day, trades: [RecordedTrade], currentYear: Int) -> HistoryViewModel.Tile {
        let schedule = SessionSchedule.usEquities
        // Fills of a weekend stand at the beginning of Monday.
        let evening = day.tradeDate.addingCalendarDays(-1)
        let start = evening.easternDate(minuteOfDay: TradeDate.rollMinuteET)
        let length = day.tradeDate.easternDate(minuteOfDay: TradeDate.rollMinuteET).timeIntervalSince(start)
        func place(_ date: Date) -> Double { min(1, max(0, date.timeIntervalSince(start) / length)) }
        let open = schedule.regularOpenMinute(on: day.tradeDate), close = schedule.regularCloseMinute(on: day.tradeDate)
        let roll = KeelFormat.timeOfDay(minute: TradeDate.rollMinuteET)
        var regular: ClosedRange<Double>?
        var help = localizer.slotted("history.strip", ["start": "\(days.weekday(evening)) \(roll)", "end": roll])
        if let open, let close, open < close {
            regular = place(day.tradeDate.easternDate(minuteOfDay: open))...place(day.tradeDate.easternDate(minuteOfDay: close))
            help = localizer.slotted("history.stripOpen", [
                "start": "\(days.weekday(evening)) \(roll)", "end": roll,
                "open": KeelFormat.timeOfDay(minute: open), "close": KeelFormat.timeOfDay(minute: close)
            ])
        }
        let more = day.trades.count - HistoryViewModel.Tile.linesShown
        let title = days.weekdayAndDate(day.tradeDate)
        return HistoryViewModel.Tile(
            id: day.tradeDate,
            title: day.tradeDate.year == currentYear ? title : localizer.slotted(
                "history.dayOfYear", ["day": title, "year": String(day.tradeDate.year)]
            ),
            heading: heading(day.sum),
            noProfitText: localizer.string("portfolio.noRealizedPnL"),
            lines: trades.map { line($0, in: day.tradeDate, place: place($0.time)) },
            moreText: more > 0 ? localizer.format(more == 1 ? "history.moreOne" : "history.more", KeelFormat.integer(more)) : nil,
            regularHours: regular,
            stripHelp: help
        )
    }

    private func line(_ trade: RecordedTrade, in tradeDate: TradeDate, place: Double) -> HistoryViewModel.Line {
        let wall = EasternWallTime(date: trade.time)
        let time = KeelFormat.timeOfDay(minute: wall.minuteOfDay)
        let isEnd = trade.optionEnd != nil
        var text = "\(trade.side == .buy ? KeelFormat.plusSign : KeelFormat.minusSign)\(quantity(trade)) \(trade.contract.symbol)"
        if let option = trade.contract.option {
            text += " \(KeelFormat.exact(option.strike, digits: 0...4)) \(option.right.rawValue)"
        }
        return HistoryViewModel.Line(
            id: trade.id,
            time: wall.calendarDate == tradeDate ? time : "\(days.weekday(wall.calendarDate)) \(time)",
            text: text,
            value: isEnd ? side(trade).lowercased() : price(trade),
            tone: isEnd ? .neutral : trade.side == .buy ? .positive : .negative,
            place: place,
            isEnd: isEnd,
            side: trade.side
        )
    }

    // MARK: Statements

    /// `"Apr 1 – Nov 30, 2026"`.
    func period(_ range: ClosedRange<TradeDate>) -> String {
        let (first, last) = (range.lowerBound, range.upperBound)
        let slots = [
            "first": days.date(first), "last": days.date(last), "firstYear": String(first.year), "year": String(last.year)
        ]
        if first == last { return localizer.slotted("history.period.day", slots) }
        return localizer.slotted(first.year == last.year ? "history.period.year" : "history.period.years", slots)
    }

    func statement(_ statement: ImportedStatement) -> HistoryViewModel.Statement {
        HistoryViewModel.Statement(
            id: statement.id,
            period: period(statement.period),
            countText: count(statement.tradeCount),
            help: [statement.generatedAt.map { ("history.made", $0) }, ("history.imported", statement.importedAt)]
                .compactMap(\.self).map { localizer.format($0.0, dayAndTime($0.1)) }.joined(separator: "\n"),
            statement: statement
        )
    }

    /// `"Dec 1 – Dec 3 are not imported yet."`
    func missing(_ ranges: [ClosedRange<TradeDate>]) -> String? {
        guard let last = ranges.last else { return nil }
        // The latest gaps matter most; a history with many holes is not listed to the end.
        let named = ranges.suffix(3).map { range in
            range.lowerBound == range.upperBound
                ? days.date(range.lowerBound)
                : localizer.slotted("history.days", ["first": days.date(range.lowerBound), "last": days.date(range.upperBound)])
        }
        let isOneDay = ranges.count == 1 && last.lowerBound == last.upperBound
        let list = (ranges.count == 4 ? [localizer.string("history.moreGapsOne")]
            : ranges.count > 4 ? [localizer.format("history.moreGaps", ranges.count - 3)] : []) + named
        return localizer.format(isOneDay ? "history.missingOne" : "history.missing", list.joined(separator: localizer.string("history.listComma")))
    }
}

// MARK: - What an Import Brought, and Why One Brought Nothing

public struct HistoryNoteViewModel: Sendable, Hashable {
    public let text: String
    public let isProblem: Bool
    /// The entry that `Undo` takes back.
    public let undo: Int?
    /// The trades are in this account: a button goes there.
    public var account: AccountNumber?
}

public struct ImportStatementViewModel: Sendable, Hashable {
    public let isReading: Bool
    public let problem: String?
    /// The step that helps, from 1.
    public let markedStep: Int?
}

/// The line above the statements of an account that is only looked at (`PLAN.md` `H03`).
public struct LookedAtAccountViewModel: Sendable, Hashable {
    public let text: String
    public let backTitle: String
}

extension TradeHistory {
    public func lookedAtViewModel(localizer: Localizer) -> LookedAtAccountViewModel? {
        guard let lookedAt else { return nil }
        let words = PhraseBook(localizer: localizer)
        return LookedAtAccountViewModel(
            text: localizer.format("markets.history.text", words.accountName(lookedAt)),
            backTitle: content.account.map { localizer.format("markets.history.back", words.accountName($0)) } ?? localizer.string("markets.history.close")
        )
    }

    public func noteViewModel(localizer: Localizer) -> HistoryNoteViewModel? {
        let words = HistoryWords(localizer: localizer)
        switch note {
        case nil: return nil
        case .failed: return HistoryNoteViewModel(text: localizer.string("history.failed"), isProblem: true, undo: nil)
        case .removed(let period, let undo):
            return HistoryNoteViewModel(text: localizer.format("history.removed", words.period(period)), isProblem: false, undo: undo)
        case .imported(let summary, let count, let other):
            var sentences: [String] = []
            func number(_ value: Int, _ one: String, _ many: String) -> String {
                value == 1 ? localizer.string(one) : localizer.format(many, KeelFormat.integer(value))
            }
            if let other {
                sentences.append(localizer.format("history.note.ofAccount", PhraseBook(localizer: localizer).accountName(other)))
                sentences.append(number(summary.new, "history.note.newOtherOne", "history.note.newOther"))
            } else if summary.new > 0 {
                sentences.append(number(summary.new, "history.note.newOne", "history.note.new"))
            }
            if summary.new == 0, summary.changed == 0, summary.takenOut == 0, other == nil {
                sentences.append(count == 0 ? localizer.string("history.note.noTrades") : number(count, "history.note.nothingNewOne", "history.note.nothingNew"))
            } else if summary.alreadyThere > 0 {
                sentences.append(number(summary.alreadyThere, "history.note.hereOne", "history.note.here"))
            }
            if summary.changed > 0 { sentences.append(number(summary.changed, "history.note.changedOne", "history.note.changed")) }
            if summary.takenOut > 0 { sentences.append(number(summary.takenOut, "history.note.goneOne", "history.note.gone")) }
            if !summary.leftOut.isEmpty {
                var reasons: [String] = []
                for line in summary.leftOut {
                    let reason = switch line.reason {
                    case .otherKind(let kind): kind
                    case .otherCurrency(let currency): currency
                    case .unreadable: localizer.format("history.note.unreadableLine", line.line)
                    }
                    if !reasons.contains(reason) { reasons.append(reason) }
                }
                let named = reasons.prefix(4).joined(separator: localizer.string("history.listComma")) + (reasons.count > 4 ? " \u{2026}" : "")
                sentences.append(localizer.slotted(
                    summary.leftOut.count == 1 ? "history.note.leftOutOne" : "history.note.leftOut",
                    ["n": KeelFormat.integer(summary.leftOut.count), "why": named]
                ))
            }
            return HistoryNoteViewModel(
                text: sentences.joined(separator: localizer.language == .english ? " " : ""), isProblem: false, undo: nil, account: other
            )
        }
    }

    public func importViewModel(localizer: Localizer) -> ImportStatementViewModel {
        func shown(_ text: String?, _ step: Int?) -> ImportStatementViewModel {
            ImportStatementViewModel(isReading: isReading, problem: text, markedStep: step)
        }
        switch problem {
        case nil: return shown(nil, nil)
        case .unreadable: return shown(localizer.string("history.problem.unreadable"), nil)
        case .notSaved: return shown(localizer.string("history.problem.notSaved"), nil)
        case .refused(let error):
            switch error {
            case .transactionsExport: return shown(localizer.string("history.problem.transactions"), 2)
            case .otherStatement(let title): return shown(localizer.format("history.problem.otherStatement", title), 2)
            case .noStatement: return shown(localizer.string("history.problem.noStatement"), 3)
            case .unknownTable: return shown(localizer.string("history.problem.unknownTable"), 3)
            case .otherBaseCurrency(let currency): return shown(localizer.format("history.problem.currency", currency), nil)
            case .severalAccounts: return shown(localizer.string("history.problem.severalAccounts"), 2)
            }
        }
    }
}
