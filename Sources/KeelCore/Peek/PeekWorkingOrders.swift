import Foundation
import KeelDomain
import KeelStorage

// The working orders of a position in its preview: the same line and the same groups for a stock and for an option (`A93`).

extension PeekStageBuilder {
    /// The line of the overview: the first order, and how many more there are.
    static func orderFact(_ orders: [Order], riseAndFall: RiseAndFallColorChoice) -> PeekFactRowViewModel {
        guard let first = orders.first else {
            return textFact(id: "f-ord", label: "Order", value: "None working", tone: .muted, riseAndFall: riseAndFall)
        }
        let extraSuffix = orders.count > 1 ? " +\(orders.count - 1)" : ""
        return chipFact(
            id: "f-ord",
            label: orders.count > 1 ? "Orders" : "Order",
            text: "\(PeekPositionKinds.orderTitle(first)) \u{00D7} \(KeelFormat.quantity(first.remainingQuantity))\(extraSuffix)",
            tone: .accent,
            iconName: first.side == .sell ? "arrow-down-right" : "arrow-up-right"
        )
    }
}

/// The parts of a combination in its preview (A104): the name of the strategy, its legs, and the market of the legs together.
struct PeekCombination {
    let name: String
    let legs: [(side: String, name: String, bidAsk: String)]
    let market: ComboMarket
    /// How far the limit stands from the middle of the legs. `nil` without all quotes, and when money now goes the other way.
    let fromMid: Double?

    init(_ order: Order, context: PeekBuildContext) {
        let phrases = TradingPhrases(localizer: context.localizer, now: context.clock.timestamp)
        name = phrases.comboName(order.strategyName(beside: context.positions))
        let quoted = order.comboLegs.map { leg in (leg: leg, quote: leg.contract.flatMap { context.quoteOfLeg($0) }) }
        legs = quoted.map { leg, quote in
            let isOption = leg.contract?.kind == .option
            return (
                "\(context.localizer.string(leg.side == .buy ? "ticket.side.buy" : "ticket.side.sell")) \(KeelFormat.integer(leg.ratio))",
                leg.contract.map(phrases.contractLabel) ?? KeelFormat.emDash,
                "\(KeelFormat.price(quote?.bid, isOption: isOption)) \u{00D7} \(KeelFormat.price(quote?.ask, isOption: isOption))"
            )
        }
        // Without the contract of a leg, the others alone are not the market of the combination.
        let isWhole = order.comboLegs.allSatisfy { $0.contract != nil }
        market = ComboMarket(legs: isWhole ? quoted.compactMap { leg, quote in
            leg.contract.map { ComboMarket.Leg(contract: $0, side: leg.side, ratio: leg.ratio, quote: quote) }
        } : [])
        let sum = quoted.reduce(0.0) { sum, part in
            let mid = ((part.quote?.bid ?? .nan) + (part.quote?.ask ?? .nan)) / 2
            let size = Double(part.leg.ratio * (part.leg.contract?.option?.multiplier ?? 1))
            return sum + (part.leg.side == .buy ? size : -size) * mid
        }
        let limit = order.relevantLimitPrice
        fromMid = market.mid.flatMap { mid in
            guard let limit, sum.isFinite, (sum < 0) == ((order.side == .sell) == (limit >= 0)) else { return nil }
            return abs(limit) - mid
        }
    }

    /// The six places of the overview: the price, the middle of now, then the legs, and what else has room.
    func overview(price: PeekFactRowViewModel, others: [PeekFactRowViewModel]) -> [PeekFactRowViewModel] {
        let mid = PeekStageBuilder.textFact(id: "f-mid", label: "Mid of the legs", value: KeelFormat.decimal(market.mid))
        return Array(([price, mid] + legFacts + others).prefix(6))
    }

    /// The legs in the overview. What has more than four has them all in the details.
    var legFacts: [PeekFactRowViewModel] {
        legs.prefix(4).enumerated().map { index, leg in PeekStageBuilder.textFact(id: "f-leg-\(index)", label: leg.side, value: leg.name) }
    }

    var legRows: [PeekFactRowViewModel] {
        legs.enumerated().map { index, leg in
            PeekStageBuilder.textFact(id: "do-leg-\(index)", label: leg.side, value: leg.name)
        }
    }

    /// `Against the market`: the legs together, the way from the limit, and each leg with its own market.
    var againstRows: [PeekFactRowViewModel] {
        [
            PeekStageBuilder.textFact(id: "da-mid", label: "Mid of the legs", value: KeelFormat.decimal(market.mid), isWide: true),
            PeekStageBuilder.textFact(
                id: "da-net", label: "Bid \u{00D7} ask of the legs", value: "\(KeelFormat.decimal(market.bid)) \u{00D7} \(KeelFormat.decimal(market.ask))", isWide: true
            )
        ] + (fromMid.map {
            [PeekStageBuilder.textFact(id: "da-from", label: "Limit from the mid", value: KeelFormat.signed($0, decimals: 2), isWide: true)]
        } ?? []) + legs.enumerated().map { index, leg in
            PeekStageBuilder.textFact(id: "da-leg-\(index)", label: "\(leg.side) \(leg.name)", value: leg.bidAsk, isWide: true)
        }
    }
}

extension PeekBuildContext {
    /// `Dec 31 187.5 C` behind the symbol of the head, in the language of the app (`PRF-strategies-6`, A122).
    func contractWithoutSymbol(_ contract: Contract) -> String {
        let label = TradingPhrases(localizer: localizer, now: clock.timestamp).contractLabel(contract)
        return label.hasPrefix(contract.symbol + " ") ? String(label.dropFirst(contract.symbol.count + 1)) : label
    }

    /// The quote of a leg: the option's own, or that of the stock.
    func quoteOfLeg(_ contract: Contract) -> Quote? {
        contract.kind == .option ? market.optionQuote(contract).value : quote(forSymbol: contract.symbol)
    }

    /// One group of the details for each order. `quote` is that of the stock, as `orderSentence` expects it.
    func orderGroups(_ orders: [Order], quote: Quote) -> [PeekDetailGroupViewModel] {
        orders.enumerated().map { index, order in
            let described = OrderDescriber.describe(order, context: OrderDescriptionContext(quote: quote, now: clock.timestamp))
            var placedText = "IB id \(order.orderId)"
            if let placed = orderPlacedAtById[order.id] {
                let wall = EasternWallTime(date: placed)
                let day = wall.calendarDate == clock.calendarDate ? "Today" : wall.calendarDate.shortLabel
                placedText = "\(day) \(KeelFormat.timeOfDay(minute: wall.minuteOfDay)) \u{00B7} \(placedText)"
            }
            let sentence = PeekStageBuilder.nonBreakingClockAndParens(
                orderSentence(order, quote: quote, schedule: .schedule(for: order.contract))
            )
            return PeekDetailGroupViewModel(
                id: "g-ord-\(order.id)",
                title: orders.count > 1 ? "Order \(index + 1) of \(orders.count)" : "Order on this position",
                rows: [
                    PeekStageBuilder.textFact(id: "do-s-\(order.id)", label: "Order", value: sentence, isWide: true, isTall: true),
                    PeekStageBuilder.textFact(id: "do-st-\(order.id)", label: "State", value: described.state),
                    PeekStageBuilder.textFact(id: "do-id-\(order.id)", label: "Order id", value: placedText)
                ] + (described.stateNote == described.state ? [] : [
                    // The same word twice says nothing (A111).
                    PeekStageBuilder.textFact(
                        id: "do-n-\(order.id)", label: "Note", value: described.stateNote, isWide: true, isTall: true
                    )
                ])
            )
        }
    }
}
