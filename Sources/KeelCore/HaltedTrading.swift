import Foundation
import KeelDomain

// A trading halt, said wherever a price stands large (`PLAN.md` `A102`, point 7).

extension Quote {
    /// IBKR says that trading is halted, and the line is live: what was so before a line stood still is not said of now.
    public var isHaltedNow: Bool { isHalted && standstill == nil && !feedKind.isFrozen }
}

extension KeelStore {
    /// Whether trading in `contract` is halted now. An option waits with its stock.
    public func isTradingHalted(_ contract: Contract?) -> Bool {
        guard let contract, !replayEngine.isReplaying, connectionState.isConnected else { return false }
        if quote(for: contract)?.isHaltedNow == true { return true }
        guard contract.kind == .option else { return false }
        return equityOrIndexQuote(forSymbol: contract.symbol)?.isHaltedNow == true
    }

    /// The mark beside the price in the head of an order window.
    func haltedMark(of contract: Contract?) -> TicketMark? {
        contract.flatMap { isTradingHalted($0) ? localizer.haltedMark($0.symbol) : nil }
    }
}

extension Localizer {
    func haltedMark(_ symbol: String) -> TicketMark { TicketMark(title: string("trade.halted"), help: haltedHelp(symbol)) }

    public func haltedHelp(_ symbol: String) -> String { string("trade.haltedTip").replacingOccurrences(of: "{sym}", with: symbol) }
}

extension OrderReviewViewModel {
    /// A closing order that waits for the end of a halt leaves the position without the stop it takes the place of: a line to tick. An order of
    /// several legs has no sentence about its hours, so the halt is said here (`PRF-orders-1`). Every other order says it with its hours.
    var haltedWarning: [ReviewWarning] {
        guard environment.isHalted, kind == .close || kind == .combo else { return [] }
        let losesStop = kind == .close && reviewedDraft.map { !protection(among: cancelledOrders, of: $0).isEmpty } == true
        guard losesStop || kind == .combo else { return [] }
        let text = environment.localizer.string(losesStop ? "close.warning.haltedWithoutStop" : "ticket.haltedWaits")
            .replacingOccurrences(of: "{sym}", with: environment.contract.symbol)
        return [ReviewWarning(id: "halted", text: text, mustTick: losesStop)]
    }
}

extension OrderTicketEnvironment {
    /// What stands in place of `"Working now"` while trading is halted; `timing` is the sentence of the hours in English. An order whose
    /// hours have not begun keeps its own sentence.
    func statusInHalt(_ status: String, of timing: String) -> String {
        guard isHalted, timing.hasPrefix("Working now") else { return status }
        return localizer.string("ticket.haltedWaits").replacingOccurrences(of: "{sym}", with: contract.symbol)
    }
}
