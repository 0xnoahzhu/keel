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
        /// The line as one sentence for VoiceOver.
        public let spoken: String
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
        guard case .number(let cost) = cost else {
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
        since = history.statements.map(\.period.lowerBound).min().map {
            localizer.slotted("dilutedCost.since", ["day": words.history.period($0...$0)])
        } ?? localizer.string("dilutedCost.since.today")
        lines = words.lines(of: cost, name: name)
        var sentences: [String] = []
        if cost.perShare < 0 {
            let key = cost.quantity > 0 ? "dilutedCost.belowZero.long" : "dilutedCost.belowZero.short"
            sentences.append(localizer.slotted(key, ["symbol": position.contract.symbol]))
        }
        sentences.append(localizer.string("dilutedCost.notCounted"))
        if let missing {
            sentences.append(missing)
        } else if history.statements.isEmpty {
            sentences.append(localizer.string("dilutedCost.earlierNotImported"))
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

    func price(_ value: Decimal) -> String { KeelFormat.averagePrice(Double(value)) }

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
