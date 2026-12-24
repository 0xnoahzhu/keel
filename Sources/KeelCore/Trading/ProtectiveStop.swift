import Foundation
import KeelDomain
import KeelStorage

// The stop of a position (A87): the menu Trade and the preview find the working one and propose a new one in the same way.

public enum ProtectiveStop {
    /// How far from the market a new stop starts.
    static let distance = 0.02

    /// The stop at work for a position, one of Keel's own before that of another program.
    static func working(for position: Position, in orders: [Order], clientId: Int) -> Order? {
        let exit: OrderSide = position.quantity > 0 ? .sell : .buy
        let stops = orders.filter { order in
            guard order.status.isWorking, order.side == exit, order.isProtectiveStopOrder, !order.isCombo,
                  // The part of an entry that has not filled protects nothing yet.
                  !OrderWaitingReason.hasChildHold(order.whyHeld) else { return false }
            return position.contract.kind == .option
                ? order.contract.id == position.contract.id
                : order.isOnShares && order.contract.symbol == position.contract.symbol
        }
        return stops.first { $0.isPlacedByKeel(clientId: clientId) } ?? stops.first
    }

    /// Two percent below the bid, or above the ask for a short position; from the last price where there is neither. `nil` without one.
    /// An option's stop needs more room (`REH-O34`): ten percent, and at least three times the spread.
    static func proposedPrice(
        for position: Position, quote: Quote?, last: Double? = nil, rule: PriceIncrementRule? = nil
    ) -> Double? {
        let isLong = position.quantity > 0
        guard let start = (isLong ? quote?.bid : quote?.ask) ?? quote?.last ?? last, start.isFinite, start > 0 else { return nil }
        if position.contract.kind == .option {
            // From the near side as well: the last trade of an option can be hours old.
            let near = Quote(symbol: position.contract.symbol, last: start, bid: quote?.bid, ask: quote?.ask)
            return OrderDraft.defaultStopPrice(side: isLong ? .sell : .buy, quote: near, contract: position.contract, rule: rule)
        }
        return OrderPriceGrid.snap(start * (isLong ? 1 - distance : 1 + distance), contract: position.contract, rule: rule)
    }
}

extension KeelStore {
    /// The stop that `Modify Stop…` of the menu Trade changes; `nil`: the menu says `Add Stop…`.
    var stopForTradeMenu: Order? { positionForTradeMenu.flatMap(workingStop(of:)) }

    func workingStop(of position: Position) -> Order? {
        ProtectiveStop.working(for: position, in: effectiveOpenOrders, clientId: gatewayInfo?.clientId ?? 0)
    }

    /// `Add Stop…`: a stop that stays until it is cancelled, for all that is held. `Modify Stop…` when one works already: the change of
    /// that order. A new one takes the place of a draft of the same contract, which undo brings back.
    func openProtectiveStopTicket() async -> Bool {
        guard let position = positionForTradeMenu else { return false }
        return await openProtectiveStopTicket(of: position)
    }

    func openProtectiveStopTicket(of position: Position) async -> Bool {
        let act = LoggedAct(log, "open-protective-stop-ticket"); defer { act.end() }
        if let stop = workingStop(of: position) { return act.said(openModifyOrderReview(orderId: stop.id)) }
        guard let environment = orderTicketEnvironment(for: position.contract) else { return act.no("the account is not known yet") }
        let whole = abs(position.quantity.wholeShares)
        guard whole > 0 else { return act.no("less than one share is held") }
        return await openOrderTicket(draft: OrderDraft(
            contract: position.contract,
            side: position.quantity > 0 ? .sell : .buy,
            orderType: "STP",
            quantity: whole,
            riskDollars: settings.riskPerTrade(in: shownAccount),
            stopPrice: ProtectiveStop.proposedPrice(for: position, quote: environment.quote, rule: environment.priceIncrementRule),
            tif: .gtc,
            isTouched: true
        ), reviews: false)
    }

    /// The option that `B` and `S`, as keys and in the menu Trade, are about: the one of the selected row of Portfolio, as the buttons of the
    /// row and the preview have it (A87). On Trade and Charts they are about the symbol in sight.
    var optionForTradeMenu: Contract? {
        guard navigation.page == .portfolio else { return nil }
        guard case .position(let id)? = markedSelection else { return optionOfSelectedRow }
        let held = effectivePositions.first { $0.id == id }?.contract
        return held?.kind == .option ? held : nil
    }

    /// The option that the selected row of an order or a fill is about.
    var optionOfSelectedRow: Contract? {
        let contract: Contract? = switch markedSelection {
        case .order(let id)?: effectiveOpenOrders.first { $0.id == id && !$0.isCombo }?.contract
        case .cancelledOrder(let id)?: effectiveCompletedOrders.first { $0.order.id == id && !$0.order.isCombo }?.order.contract
        case .fill(let id)?: resolvedAllExecutionsForPeek().first { $0.id == id || $0.execId == id }?.contract
        default: nil
        }
        return contract?.kind == .option ? contract : nil
    }
}
