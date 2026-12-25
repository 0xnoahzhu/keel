import Foundation
import KeelDomain

/// The market of the legs of a combination together, per share, as it is now: what its review shows beside the limit (`PLAN.md` `A98`).
/// All three are above zero when money comes in as well, as in the strategy builder.
public struct ComboMarket: Sendable, Hashable {
    public struct Leg: Sendable, Hashable {
        public let contract: Contract
        public let side: OrderSide
        public let ratio: Int
        public let quote: Quote?
    }

    public let legs: [Leg]
    /// `nil` while a leg has no bid or no ask.
    public let bid: Double?
    public let mid: Double?
    public let ask: Double?

    public init(legs: [Leg]) {
        self.legs = legs
        var low = 0.0, high = 0.0
        for leg in legs {
            guard let bid = leg.quote?.bid, let ask = leg.quote?.ask else {
                (bid, mid, ask) = (nil, nil, nil)
                return
            }
            let size = Double(leg.ratio * (leg.contract.option?.multiplier ?? 1)) / 100
            low += leg.side == .buy ? size * bid : -size * ask
            high += leg.side == .buy ? size * ask : -size * bid
        }
        guard !legs.isEmpty else {
            (bid, mid, ask) = (nil, nil, nil)
            return
        }
        let isCredit = low + high < 0
        bid = isCredit ? -high : low
        ask = isCredit ? -low : high
        mid = abs(low + high) / 2
    }

    /// The oldest of the prices that stand still.
    public var standing: QuoteStanding? {
        legs.compactMap { $0.quote?.standstill }.min { ($0.since ?? .distantPast) < ($1.since ?? .distantPast) }
    }

    public var isDelayed: Bool { legs.contains { $0.quote?.feedKind.isDelayed == true } }
}

extension KeelStore {
    /// The market of the combination in this order; `nil` for an order of one contract.
    public func comboMarket(of draft: OrderDraft?) -> ComboMarket? {
        guard let draft, draft.isCombo else { return nil }
        // Without the contract of a leg, the others alone are not the market of the combination.
        guard !draft.comboLegs.contains(where: { $0.contract == nil }) else { return ComboMarket(legs: []) }
        return ComboMarket(legs: draft.comboLegs.compactMap { leg in
            leg.contract.map { ComboMarket.Leg(contract: $0, side: leg.side, ratio: leg.ratio, quote: quote(for: $0)) }
        })
    }

    /// `Closed`, as in the head of the chain, when this option is not traded at this hour; without a connection `Frozen` says enough.
    public func closedOptionMark(of contract: Contract) -> TicketMark? {
        guard contract.kind == .option, connectionState.isConnected, !replayEngine.isReplaying else { return nil }
        let named = (trading.facts[contract.id] ?? market.facts(contract).value)?.schedule
        let schedule = named ?? contract.sessionSchedule()
        return OptionChainViewModel.areClosed(schedule, isNamed: named != nil, at: clock.now) ? localizer.closedOptionMark : nil
    }

    /// The marks beside a price in the head of a window: `Frozen` with the time and the reason, and `Delayed`.
    public func priceMarks(standing: QuoteStanding?, isDelayed: Bool, of contract: Contract? = nil) -> [TicketMark] {
        guard !replayEngine.isReplaying else {
            return [TicketMark(title: localizer.string("ticket.mark.replay"), help: localizer.string("ticket.mark.replayHelp"))]
        }
        var marks: [TicketMark] = []
        if let standing {
            marks.append(TicketMark(title: localizer.string("phrase.frozen"), help: localizer.standingHelp(standing, now: clock.now)))
        } else if !connectionState.isConnected {
            marks.append(TicketMark(title: localizer.string("phrase.frozen"), help: localizer.string("common.frozenHelp")))
        }
        if let closed = contract.flatMap(closedOptionMark) { marks.append(closed) }
        if let halted = haltedMark(of: contract) { marks.append(halted) }
        if isDelayed { marks.append(TicketMark(title: localizer.string("phrase.delayed"), help: localizer.string("ticket.mark.delayedHelp"))) }
        return marks
    }

    /// `Bid`, `Mid`, `Ask` of the combination, then each leg with its own market.
    public func rows(of market: ComboMarket) -> [(title: String, value: String, help: String)] {
        let phrases = TradingPhrases(localizer: localizer, now: clock.now)
        let whole = [("bid", market.bid), ("mid", market.mid), ("ask", market.ask)].map { word, price in
            (title: localizer.string("ticket.word.\(word)"), value: KeelFormat.decimal(price, decimals: 2), help: "")
        }
        return whole + market.legs.map { leg in
            let side = localizer.string(leg.side == .buy ? "ticket.side.buy" : "ticket.side.sell")
            let isOption = leg.contract.kind == .option
            return (
                title: "\(side) \(KeelFormat.integer(leg.ratio)) \(phrases.contractName(leg.contract))",
                value: "\(KeelFormat.price(leg.quote?.bid, isOption: isOption)) \u{00D7} \(KeelFormat.price(leg.quote?.ask, isOption: isOption))",
                help: standingHelp(leg.quote) ?? ""
            )
        }
    }
}

extension Localizer {
    var closedOptionMark: TicketMark { TicketMark(title: string("strip.closedTag"), help: string("options.closed.help")) }
}
