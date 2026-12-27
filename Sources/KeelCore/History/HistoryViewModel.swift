import Foundation
import KeelDomain
import KeelStorage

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

    func tone(_ value: Decimal?) -> SemanticValueTone {
        // Less than half a cent is shown as zero.
        value.map { abs($0) < Decimal(sign: .plus, exponent: -3, significand: 5) ? .neutral : $0 < 0 ? .negative : .positive } ?? .neutral
    }

    func dayAndTime(_ date: Date) -> String {
        let wall = localizer.clock.wallTime(of: date)
        return localizer.slotted("history.dayAndTime", [
            "day": days.date(wall.date),
            "time": localizer.clock.time(minute: wall.minuteOfDay)
        ])
    }

    /// `"NVDA"`, `"NVDA Nov 20 200 C"`; with the year when the option ran into another one.
    func instrument(_ trade: RecordedTrade) -> String { instrument(trade, namesYear: true) }

    /// Without the year for a narrow column: strike and right say more than the year of the expiry (A111).
    func instrument(_ trade: RecordedTrade, namesYear: Bool) -> String {
        guard let option = trade.contract.option else { return trade.contract.symbol }
        let expiry = !namesYear || option.expiry.year == trade.tradeDate.year
            ? days.date(option.expiry)
            : days.translated("\(option.expiry.shortLabel) \(option.expiry.year)")
        let strike = KeelFormat.exact(option.strike, digits: 0...4)
        guard localizer.language == .english else {
            return localizer.format("ticket.contract.\(option.right == .call ? "call" : "put")", trade.contract.symbol, expiry, strike)
        }
        return "\(trade.contract.symbol) \(expiry) \(strike) \(option.right.rawValue)"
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

    /// `today`: the day in New York of the moment that is.
    func row(_ trade: RecordedTrade, stock: String, on day: TradeDate, today: TradeDate) -> HistoryViewModel.Row {
        let isEnd = trade.optionEnd != nil, none = KeelFormat.emDash
        let wall = localizer.clock.wallTime(of: trade.time)
        let whole = dayAndTime(trade.time)
        let time = localizer.clock.time(minute: wall.minuteOfDay)
        let shownDay = wall.date
        let date = shownDay == today
            ? localizer.slotted("history.dayAndTime", ["day": localizer.string("history.today"), "time": time])
            : shownDay.year == today.year ? whole : period(shownDay...shownDay)
        let wholeTime: String?
        if shownDay.year == today.year {
            wholeTime = nil
        } else if localizer.clock.isDefault {
            wholeTime = localizer.format("portfolio.dayAndTimeET", period(shownDay...shownDay), time)
        } else {
            wholeTime = localizer.formattedDateAndTime(of: trade.time, includeWeekday: false, includeZone: true, relativeToYear: today.year)
        }
        return HistoryViewModel.Row(
            id: trade.id,
            stock: stock,
            time: date,
            wholeTime: wholeTime,
            instrument: instrument(trade),
            shortInstrument: instrument(trade, namesYear: false),
            side: side(trade),
            sideTone: isEnd ? .neutral : trade.side == .buy ? .positive : .negative,
            quantity: quantity(trade),
            price: isEnd ? none : price(trade),
            amount: isEnd ? none : KeelFormat.money(abs(trade.amount)),
            commission: isEnd && trade.commission == 0 ? none : KeelFormat.money(-trade.commission),
            realized: trade.realizedProfit.map { KeelFormat.money($0, signed: true) } ?? none,
            realizedTone: tone(trade.realizedProfit),
            noReplayReason: noReplayReason(trade)
        )
    }

    /// An option on an index, or a name that is none, cannot be looked up at IB.
    func noReplayReason(_ trade: RecordedTrade) -> String? {
        trade.contract.contract == nil ? localizer.format("history.noPrices", instrument(trade)) : nil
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
        let helpEntries: [(String, Date)] = [
            statement.generatedAt.map { (localizer.clock.isDefault ? "history.made" : "time.history.made", $0) },
            (localizer.clock.isDefault ? "history.imported" : "time.history.imported", statement.importedAt)
        ].compactMap(\.self)
        let help = helpEntries.map { key, date in
            let stamp = localizer.clock.isDefault
                ? dayAndTime(date)
                : localizer.formattedDateAndTime(of: date, includeWeekday: false, includeZone: true)
            return localizer.format(key, stamp)
        }.joined(separator: "\n")
        return HistoryViewModel.Statement(
            id: statement.id,
            period: period(statement.period),
            countText: count(statement.tradeCount),
            help: help,
            statement: statement
        )
    }

    /// `"Dec 1 – Dec 3 are not imported yet."`
    /// The running day has no statement yet, and nothing of it is missing (`A103`).
    func missing(_ all: [ClosedRange<TradeDate>], today: TradeDate) -> String? {
        let ranges = all.filter { $0.lowerBound < today }.map { $0.lowerBound...min($0.upperBound, today.addingCalendarDays(-1)) }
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
}

public struct ImportStatementViewModel: Sendable, Hashable {
    public let isReading: Bool
    public let problem: String?
    /// The step that helps, from 1.
    public let markedStep: Int?
}

/// Whose trades the page shows: the menu beside the period, and the line under the bar.
public struct HistoryAccountViewModel: Sendable, Hashable {
    public struct Choice: Sendable, Hashable, Identifiable {
        public let number: AccountNumber
        public let title: String
        public let isShown: Bool
        public var id: String { number.text }
    }

    /// Empty unless more than one account has trades.
    public let choices: [Choice]
    /// Only when it is not the account of the login. While there is no connection it names no login.
    public let line: String?
}

extension TradeHistory {
    public func accountViewModel(localizer: Localizer) -> HistoryAccountViewModel {
        guard let store else { return HistoryAccountViewModel(choices: [], line: nil) }
        let choices = choices, shown = shown.account
        var line: String?
        if isOfAnotherAccount, let shown {
            let name = store.fullName(of: shown)
            line = if store.isDemo {
                localizer.format("history.otherAccount.demo", name)
            } else if store.connectionState.isConnected, let login = store.shownAccount {
                localizer.format("history.otherAccount", name, store.fullName(of: login))
            } else {
                localizer.format("history.otherAccount.notConnected", name)
            }
        }
        return HistoryAccountViewModel(
            choices: choices.count > 1 ? choices.map { .init(number: $0, title: store.fullName(of: $0), isShown: $0 == shown) } : [],
            line: line
        )
    }

    public func noteViewModel(localizer: Localizer) -> HistoryNoteViewModel? {
        let words = HistoryWords(localizer: localizer)
        switch note {
        case nil: return nil
        case .failed: return HistoryNoteViewModel(text: localizer.string("history.failed"), isProblem: true, undo: nil)
        case .removed(let period, let undo):
            return HistoryNoteViewModel(text: localizer.format("history.removed", words.period(period)), isProblem: false, undo: undo)
        case .imported(let summary, let count):
            var sentences: [String] = []
            func number(_ value: Int, _ one: String, _ many: String) -> String {
                value == 1 ? localizer.string(one) : localizer.format(many, KeelFormat.integer(value))
            }
            if summary.new > 0 {
                sentences.append(number(summary.new, "history.note.newOne", "history.note.new"))
            }
            if summary.new == 0, summary.changed == 0, summary.takenOut == 0 {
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
                text: sentences.joined(separator: localizer.language == .english ? " " : ""), isProblem: false, undo: nil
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
