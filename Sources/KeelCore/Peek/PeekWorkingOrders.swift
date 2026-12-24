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

extension PeekBuildContext {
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
                    PeekStageBuilder.textFact(id: "do-id-\(order.id)", label: "Order id", value: placedText),
                    PeekStageBuilder.textFact(
                        id: "do-n-\(order.id)", label: "Note", value: described.stateNote, isWide: true, isTall: true
                    )
                ]
            )
        }
    }
}
