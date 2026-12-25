import Foundation
import KeelDomain

// The columns of the positions in words (`A123`): their names, their helps, and what a cell says.

extension PortfolioColumnId {
    public func localizedLabel(using localizer: Localizer) -> String { localizer.string("portfolio.column.\(rawValue)") }

    /// What the column means. Symbol says it with its name.
    public func helpText(using localizer: Localizer) -> String? {
        self == .symbol ? nil : localizer.string("portfolio.column.\(rawValue).help")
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

    let language: SupportedLanguage
    var cells: [Cell] = []

    /// The text of a figure depends on nothing but the figure; a day and an hour also depend on now.
    func text(at place: Int, of column: PortfolioColumnId, _ value: PortfolioColumnValue) -> Cell? {
        guard cells.indices.contains(place), cells[place].column == column, cells[place].value == value else { return nil }
        return switch value {
        case .time, .dayAhead, .day, .fullDay, .lastTrade: nil
        default: cells[place]
        }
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
        if localizer.language == .english {
            return localizer.string(quantity < 0 ? "portfolio.shortPrefix" : "portfolio.longPrefix") + text
        }
        return quantity < 0 ? localizer.format("portfolio.shortQty", text) : "\(localizer.string("peek.word.held")) \(text)"
    }

    /// The words of a cell. A plus or a minus is coloured only in the columns of gains.
    func columnText(_ value: PortfolioColumnValue, isGain: Bool, isOption: Bool) -> (String, SemanticValueTone) {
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
            let wall = EasternWallTime(date: time), today = EasternWallTime(date: momentOnScreen).calendarDate
            if wall.calendarDate == today { return (KeelFormat.timeOfDay(minute: wall.minuteOfDay, second: wall.second), .neutral) }
            return ("\(words.shortDay(wall.calendarDate)) \(KeelFormat.timeOfDay(minute: wall.minuteOfDay))", .neutral)
        case .dayAhead(let day, let days): return (localizer.format("portfolio.cell.dayAhead", words.expiryDay(day, daysLeft: days), String(days)), .neutral)
        case .day(let day): return (words.shortDay(day), .neutral)
        case .fullDay(let day): return (localizer.language == .english ? "\(day.shortLabel), \(day.year)" : words.longDay(day), .neutral)
        case .lastTrade(let day, let minute):
            let date = words.shortDay(day)
            return (minute.map { localizer.format("portfolio.cell.dayAndTime", date, KeelFormat.timeOfDay(minute: $0)) } ?? date, .neutral)
        case .hours(let from, let to): return ("\(KeelFormat.timeOfDay(minute: from)) \u{2013} \(KeelFormat.timeOfDay(minute: to))", .neutral)
        }
    }
}
