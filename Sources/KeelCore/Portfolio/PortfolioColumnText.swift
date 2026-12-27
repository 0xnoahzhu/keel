import Foundation
import KeelDomain

// The columns of the positions in words (`A123`): their names, their helps, and what a cell says.

extension PortfolioColumnId {
    public func localizedLabel(using localizer: Localizer) -> String { localizer.string("portfolio.column.\(rawValue)") }

    /// What the column means. Symbol says it with its name.
    public func helpText(using localizer: Localizer) -> String? {
        switch self {
        case .symbol: return nil
        case .tradingHours: return localizer.tradingHoursColumnHelp
        case .regularHours: return localizer.regularHoursColumnHelp
        default: return localizer.string("portfolio.column.\(rawValue).help")
        }
    }
}

extension PortfolioColumnGroup {
    public func localizedTitle(using localizer: Localizer) -> String { localizer.string("portfolio.columnGroup.\(rawValue)") }
}

/// The cells of one position as they were written last.
struct WrittenCells {
    struct Cell {
        let column: PortfolioColumnId
        let value: PortfolioColumnValue
        let text: String
        let tone: SemanticValueTone
    }

    let localizer: Localizer
    let todayET: TradeDate
    let localTodayEpochDay: Int
    var cells: [Cell] = []

    /// Every cell (including `.hours`, `.time`, `.day`, `.fullDay`, `.dayAhead`, `.lastTrade`) is valid as long as
    /// `localizer` (language + clock identity), `todayET`, and `localTodayEpochDay` match.
    func text(at place: Int, of column: PortfolioColumnId, _ value: PortfolioColumnValue) -> Cell? {
        guard cells.indices.contains(place), cells[place].column == column, cells[place].value == value else { return nil }
        return cells[place]
    }
}

extension KeelStore {
    /// Where the columns of a row take what the row does not hold itself.
    func columnSources(of row: PositionRow) -> PositionSources {
        PositionSources(
            quote: row.isOption ? quote(for: row.contract) : equityOrIndexQuote(forSymbol: row.underlyingSymbol),
            facts: row.isOption ? market.facts(row.contract).value : market.facts(row.underlyingSymbol).value,
            today: currentReferenceTradeDate()
        )
    }

    func columnValue(_ row: PositionRow, _ column: PortfolioColumnId) -> PortfolioColumnValue {
        row.value(of: column, from: columnSources(of: row))
    }

    func textOfHeld(_ quantity: Decimal, isOption: Bool) -> String {
        guard isOption else { return KeelFormat.quantity(quantity) }
        let text = KeelFormat.quantity(abs(quantity))
        return localizer.string(quantity < 0 ? "portfolio.shortPrefix" : "portfolio.longPrefix") + text
    }

    /// The words of a cell. A plus or a minus is coloured only in the columns of gains.
    func columnText(
        _ value: PortfolioColumnValue,
        isGain: Bool,
        isOption: Bool,
        todayET: TradeDate? = nil,
        localTodayEpochDay: Int? = nil
    ) -> (String, SemanticValueTone) {
        let dash = KeelFormat.emDash
        // Only the days need them.
        var words: TradingPhrases { TradingPhrases(localizer: localizer, now: momentOnScreen) }
        func toned(_ text: String, _ figure: Double) -> (String, SemanticValueTone) { (text, isGain ? .forSignedNumber(figure) : .neutral) }
        switch value {
        case .meaningless: return ("", .neutral)
        case .missing: return (dash, .neutral)
        case .price(let price): return (KeelFormat.price(price, isOption: isOption), .neutral)
        case .perShare(let amount):
            // Like every amount: more than two decimals only below one dollar.
            guard abs(amount) < 1 else { return (KeelFormat.decimal(amount, decimals: 2), .neutral) }
            var text = KeelFormat.decimal(amount, decimals: 4)
            for _ in 0..<2 where text.hasSuffix("0") { text.removeLast() }
            return (text, .neutral)
        case .priceChange(let change, let price): return toned(KeelFormat.priceChange(change, of: price, isOption: isOption), change)
        case .priceGap(let gap, let price): return (KeelFormat.priceDistance(gap, near: price), .neutral)
        case .money(let amount): return (KeelFormat.decimal(amount, decimals: 2), .neutral)
        case .wholeMoney(let amount): return (KeelFormat.decimal(amount, decimals: 0), .neutral)
        case .gain(let amount): return toned(KeelFormat.signed(amount, decimals: 2), amount)
        case .unrealized(let amount, let percent):
            return toned(KeelFormat.signed(amount, decimals: 2) + (percent.map { " \(KeelFormat.percent($0, decimals: 2))" } ?? ""), amount)
        case .percent(let part, let decimals): return ("\(KeelFormat.decimal(part, decimals: decimals))%", .neutral)
        case .gainPercent(let part): return toned(KeelFormat.percent(part, decimals: 2), part)
        case .count(let count): return (abs(count) >= 999_950 ? KeelFormat.volume(count) : KeelFormat.decimal(count, decimals: 0), .neutral)
        case .number(let number, let decimals): return (KeelFormat.decimal(number, decimals: decimals), .neutral)
        case .signedNumber(let number, let decimals): return (KeelFormat.signed(number, decimals: decimals), .neutral)
        case .betaWeighted(let shares): return ("\(KeelFormat.decimal(shares, decimals: 0)) SPY", .neutral)
        case .held(let quantity): return (textOfHeld(quantity, isOption: isOption), .neutral)
        case .range(let low, let high):
            return ("\(KeelFormat.price(low, isOption: isOption)) \u{2013} \(KeelFormat.price(high, isOption: isOption))", .neutral)
        case .word(let word): return (localizer.string("portfolio.cell.\(word.rawValue)"), .neutral)
        case .text(let text): return (text, .neutral)
        case .time(let time):
            let localTodayDay = localTodayEpochDay ?? localizer.clock.localEpochDay(of: momentOnScreen)
            if localizer.clock.localEpochDay(of: time) == localTodayDay {
                return (localizer.clock.time(of: time, seconds: true), .neutral)
            }
            let local = localizer.clock.wallTime(of: time)
            return ("\(words.shortDay(local.date)) \(localizer.clock.time(minute: local.minuteOfDay))", .neutral)
        case .dayAhead(let day, let days): return (localizer.format("portfolio.cell.dayAhead", words.expiryDay(day, daysLeft: days), String(days)), .neutral)
        case .day(let day): return (words.shortDay(day), .neutral)
        case .fullDay(let day): return (localizer.language == .english ? "\(day.shortLabel), \(day.year)" : words.longDay(day), .neutral)
        case .lastTrade(let day, let minute):
            guard let minute else { return (words.shortDay(day), .neutral) }
            let local = localizer.clock.wallTime(easternCalendarDate: day, minuteET: minute)
            let date = words.shortDay(local.date)
            return (localizer.format("portfolio.cell.dayAndTime", date, localizer.clock.time(minute: local.minuteOfDay)), .neutral)
        case .hours(let from, let to):
            let today = todayET ?? EasternWallTime(date: momentOnScreen).calendarDate
            let startDate = from > to ? today.addingCalendarDays(-1) : today
            let startLocal = localizer.clock.wallTime(easternCalendarDate: startDate, minuteET: from)
            let endLocal = localizer.clock.wallTime(easternCalendarDate: today, minuteET: to)
            return ("\(localizer.clock.time(minute: startLocal.minuteOfDay)) \u{2013} \(localizer.clock.time(minute: endLocal.minuteOfDay))", .neutral)
        case .hoursAcrossDays(let start, let end):
            let (s, e) = phraseBook.sessionEdges(from: start, to: end)
            return ("\(s) \u{2013} \(e)", .neutral)
        }
    }
}
