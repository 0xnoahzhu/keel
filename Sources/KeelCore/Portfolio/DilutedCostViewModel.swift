import Foundation
import KeelDomain
import KeelStorage

/// The diluted cost of a stock position in words, in the user's language (`design/r13/DILUTED-COST.md`, "Words").
public struct DilutedCostViewModel: Sendable, Hashable, Codable {
    /// One line of the explanation: `"Apr 8 – Jul 7"`, `"Bought 400 @ 216.59, sold @ 274.05"`, `"+22,978.15"`.
    public struct Line: Sendable, Hashable, Codable, Identifiable {
        public let id: String
        public let days: String
        public let text: String
        public let value: String
        /// Above or below zero for what a round earned, else 0.
        public let sign: Int
        /// The last line, the calculation itself.
        public let isSum: Bool
        /// The line below the sum: with options and dividends (`.qp-tc-l.more`).
        public let isMore: Bool
        /// The line as one sentence for VoiceOver.
        public let spoken: String

        public init(
            id: String, days: String, text: String, value: String, sign: Int, isSum: Bool, isMore: Bool = false, spoken: String
        ) {
            self.id = id
            self.days = days
            self.text = text
            self.value = value
            self.sign = sign
            self.isSum = isSum
            self.isMore = isMore
            self.spoken = spoken
        }
    }

    /// `"145.46"`, or a dash.
    public let text: String
    /// Why there is no number. `nil` when there is one.
    public let reason: String?
    /// `"Diluted cost 145.46"`, in the head of the preview.
    public let headText: String
    /// The head for VoiceOver: a dash is its reason.
    public let spoken: String
    public let groupTitle: String
    /// `"Since Apr 1, 2026, commissions included"`.
    public let since: String?
    /// At most ten.
    public let lines: [Line]
    /// What stands under the lines, or the reason in their place.
    public let note: String

    init(_ cost: DilutedCost, position: Position, history: TradeHistory.Content, today: TradeDate, localizer: Localizer) {
        let words = DilutedCostWords(localizer: localizer, today: today)
        let missing = words.history.missing(history.missingDays, today: today)
        let name = localizer.string("portfolio.col.dilutedCost")
        guard case .number(let cost, let extras) = cost else {
            let reason = words.reason(cost, missing: missing)
            text = KeelFormat.emDash
            self.reason = reason
            headText = "\(name) \(KeelFormat.emDash)"
            spoken = localizer.slotted("dilutedCost.spoken.none", ["reason": reason])
            groupTitle = name
            since = nil
            lines = []
            note = reason
            return
        }
        let number = words.price(cost.perShare)
        text = number
        reason = nil
        headText = "\(name) \(number)"
        spoken = headText
        groupTitle = localizer.string("dilutedCost.title")
        let firstStatementDay = history.statements.map(\.period.lowerBound).min()
        let firstEarlierKeptDay = history.keptFills.map(\.tradeDate).filter { $0 < today }.min()
        let firstDay = [firstStatementDay, firstEarlierKeptDay].compactMap(\.self).min()
        since = firstDay.map {
            localizer.slotted("dilutedCost.since", ["day": words.history.period($0...$0)])
        } ?? localizer.string("dilutedCost.since.today")
        let extraLine = words.moreLine(of: cost, extras: extras, missing: missing, hasStatements: !history.statements.isEmpty)
        lines = words.lines(of: cost, name: name) + (extraLine.map { [$0.line] } ?? [])
        var sentences: [String] = []
        if cost.perShare < 0 {
            let key = cost.quantity > 0 ? "dilutedCost.belowZero.long" : "dilutedCost.belowZero.short"
            sentences.append(localizer.slotted(key, ["symbol": position.contract.symbol]))
        }
        if extras.hasOpenOptions {
            sentences.append(localizer.string("dilutedCost.openOptions"))
        }
        if let missingDividends = words.missingDividends(history.missingDividendDays) {
            sentences.append(missingDividends)
        }
        if extraLine?.namedGap != true {
            if let missing {
                sentences.append(missing)
            } else if history.statements.isEmpty {
                sentences.append(localizer.string("dilutedCost.earlierNotImported"))
            }
        }
        note = words.joined(sentences)
    }
}

struct DilutedCostWords {
    let localizer: Localizer
    let today: TradeDate
    let history: HistoryWords

    /// With more closed rounds the last four keep their lines and the older ones become one.
    private static let closedRoundsShown = 5

    init(localizer: Localizer, today: TradeDate) {
        self.localizer = localizer
        self.today = today
        history = HistoryWords(localizer: localizer)
    }

    func price(_ value: Decimal) -> String { KeelFormat.price(Double(value)) }

    func joined(_ sentences: [String]) -> String {
        sentences.joined(separator: localizer.language == .english ? " " : "")
    }

    func reason(_ cost: DilutedCost, missing: String?) -> String {
        switch cost {
        case .number, .reading: return localizer.string("dilutedCost.reading")
        case .unreadable: return localizer.string("dilutedCost.unreadable")
        case .nothingImported: return localizer.string("dilutedCost.nothingImported")
        case .mismatch(let sum, let held):
            return joined([
                localizer.slotted(sum == 1 ? "dilutedCost.mismatch.one" : "dilutedCost.mismatch", [
                    "sum": KeelFormat.quantity(sum), "held": KeelFormat.quantity(held)
                ]),
                missing ?? localizer.string("dilutedCost.importEarlier")
            ])
        }
    }

    func lines(of cost: TrueCost, name: String) -> [DilutedCostViewModel.Line] {
        let closed = cost.closedRounds, isMany = closed.count > Self.closedRoundsShown
        let older = isMany ? Array(closed.dropLast(Self.closedRoundsShown - 1)) : []
        var lines: [DilutedCostViewModel.Line] = []
        if let first = older.first, let last = older.last {
            lines.append(earned(
                id: "tc-old", days: days(first.firstDay, last.lastDay),
                text: localizer.slotted("dilutedCost.earlierRounds", ["n": KeelFormat.integer(older.count)]),
                net: older.reduce(0) { $0 + $1.net }
            ))
        }
        for (place, round) in closed.dropFirst(older.count).enumerated() {
            lines.append(earned(id: "tc-r\(place)", days: days(round.firstDay, round.lastDay), text: trades(of: round), net: round.net))
        }
        lines.append(current(cost.currentRound))
        lines.append(sum(of: cost, name: name))
        return lines
    }

    func moreLine(
        of cost: TrueCost, extras: TrueCostExtras, missing: String?, hasStatements: Bool
    ) -> (line: DilutedCostViewModel.Line, namedGap: Bool)? {
        guard extras.isShown else { return nil }
        switch extras.options {
        case .mismatch:
            let label = localizer.string(extras.hasDividends ? "dilutedCost.withOptionsAndDividends" : "dilutedCost.withOptions")
            let tail: String
            let namedGap: Bool
            if let missing {
                tail = missing
                namedGap = true
            } else if !hasStatements {
                tail = localizer.string("dilutedCost.earlierNotImported")
                namedGap = true
            } else {
                tail = localizer.string("dilutedCost.importEarlier")
                namedGap = false
            }
            let detail = joined([localizer.string("dilutedCost.optionsMismatch"), tail])
            let line = DilutedCostViewModel.Line(
                id: "tc-opt", days: label, text: detail, value: KeelFormat.emDash, sign: 0, isSum: true, isMore: true,
                spoken: localizer.slotted("dilutedCost.spoken.moreNone", ["name": label, "reason": detail])
            )
            return (line, namedGap)
        case .settled(let optionNet, let hasSettled):
            guard let totalPerShare = cost.perShare(with: extras) else { return nil }
            let label: String
            let detail: String
            if hasSettled && extras.hasDividends {
                label = localizer.string("dilutedCost.withOptionsAndDividends")
                detail = localizer.slotted("dilutedCost.more.both", [
                    "options": KeelFormat.money(optionNet, signed: true),
                    "dividends": KeelFormat.money(extras.dividends, signed: true)
                ])
            } else if hasSettled {
                label = localizer.string("dilutedCost.withOptions")
                detail = localizer.slotted("dilutedCost.more.options", [
                    "options": KeelFormat.money(optionNet, signed: true)
                ])
            } else {
                label = localizer.string("dilutedCost.withDividends")
                detail = localizer.slotted("dilutedCost.more.dividends", [
                    "dividends": KeelFormat.money(extras.dividends, signed: true)
                ])
            }
            let value = price(totalPerShare)
            let line = DilutedCostViewModel.Line(
                id: "tc-opt", days: label, text: detail, value: value, sign: 0, isSum: true, isMore: true,
                spoken: localizer.slotted("dilutedCost.spoken.more", ["name": label, "amount": value, "detail": detail])
            )
            return (line, false)
        }
    }

    /// `"Dividends for Apr 1 – Nov 30 are not imported yet."` for statements imported before A238.
    func missingDividends(_ ranges: [ClosedRange<TradeDate>]) -> String? {
        guard !ranges.isEmpty else { return nil }
        let named = ranges.suffix(3).map { range -> String in
            if range.lowerBound.year != today.year || range.upperBound.year != today.year {
                return history.period(range)
            }
            return range.lowerBound == range.upperBound
                ? history.days.date(range.lowerBound)
                : localizer.slotted("history.days", [
                    "first": history.days.date(range.lowerBound), "last": history.days.date(range.upperBound)
                ])
        }
        let list = (ranges.count == 4 ? [localizer.string("history.moreGapsOne")]
            : ranges.count > 4 ? [localizer.format("history.moreGaps", ranges.count - 3)] : []) + named
        return localizer.slotted("dilutedCost.dividendsNotImported", [
            "days": list.joined(separator: localizer.string("history.listComma"))
        ])
    }

    private func earned(id: String, days: String, text: String, net: Decimal) -> DilutedCostViewModel.Line {
        DilutedCostViewModel.Line(
            id: id, days: days, text: text, value: KeelFormat.money(net, signed: true), sign: net > 0 ? 1 : net < 0 ? -1 : 0, isSum: false,
            spoken: localizer.slotted(net < 0 ? "dilutedCost.spoken.lost" : "dilutedCost.spoken.earned", [
                "days": days, "trades": text, "amount": KeelFormat.money(abs(net))
            ])
        )
    }

    private func current(_ round: TrueCost.Round) -> DilutedCostViewModel.Line {
        let since = round.firstDay == today ? localizer.string("dilutedCost.today")
            : localizer.slotted("dilutedCost.sinceDay", ["day": day(round.firstDay)])
        let text = trades(of: round)
        let value = localizer.slotted(round.net < 0 ? "dilutedCost.paid" : "dilutedCost.received", ["amount": KeelFormat.money(abs(round.net))])
        return DilutedCostViewModel.Line(
            id: "tc-cur", days: since, text: text, value: value, sign: 0, isSum: false,
            spoken: localizer.slotted("dilutedCost.spoken.current", ["days": since, "trades": text, "amount": value])
        )
    }

    /// `"(105,720.25 − 18,441.67) ÷ 600 shares"`: for a short position what was received counts up, for a long one what was paid.
    private func sum(of cost: TrueCost, name: String) -> DilutedCostViewModel.Line {
        let isLong = cost.quantity > 0
        let own = isLong ? -cost.currentRound.net : cost.currentRound.net
        let others = isLong ? -cost.closedNet : cost.closedNet
        var text = KeelFormat.money(own)
        if !cost.closedRounds.isEmpty {
            text = "(\(text) \(others < 0 ? KeelFormat.minusSign : KeelFormat.plusSign) \(KeelFormat.money(abs(others))))"
        }
        let held = abs(cost.quantity)
        text = localizer.slotted(held == 1 ? "dilutedCost.perShare.one" : "dilutedCost.perShare", [
            "sum": text, "quantity": KeelFormat.quantity(held)
        ])
        let value = price(cost.perShare)
        return DilutedCostViewModel.Line(
            id: "tc-sum", days: name, text: text, value: value, sign: 0, isSum: true,
            spoken: localizer.slotted("dilutedCost.spoken.sum", ["name": name, "calculation": text, "amount": value])
        )
    }

    private func trades(of round: TrueCost.Round) -> String {
        let (first, second) = round.isLong ? (round.bought, round.sold) : (round.sold, round.bought)
        var slots = ["quantity": KeelFormat.quantity(first.quantity), "price": first.averagePrice.map(price) ?? KeelFormat.emDash]
        let key = round.isLong ? "dilutedCost.bought" : "dilutedCost.sold"
        guard let price = second.averagePrice.map(price) else { return localizer.slotted(key, slots) }
        slots["otherQuantity"] = KeelFormat.quantity(second.quantity)
        slots["otherPrice"] = price
        // Of a round that has ended as many went as had come.
        return localizer.slotted(first.quantity == second.quantity ? "\(key).all" : "\(key).part", slots)
    }

    private func day(_ day: TradeDate) -> String {
        let date = history.days.date(day)
        return day.year == today.year ? date : localizer.slotted("dilutedCost.dayOfYear", ["day": date, "year": String(day.year)])
    }

    private func days(_ first: TradeDate, _ last: TradeDate) -> String {
        if first == last { return first == today ? localizer.string("dilutedCost.today") : day(first) }
        // Two days of another year name it once.
        if first.year == last.year, first.year != today.year { return history.period(first...last) }
        return localizer.slotted("dilutedCost.days", [
            "first": day(first), "last": last == today ? localizer.string("dilutedCost.today.within") : day(last)
        ])
    }
}
