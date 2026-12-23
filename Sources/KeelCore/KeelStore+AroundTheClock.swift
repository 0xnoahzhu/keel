import Foundation
import KeelDomain

// What the store knows about trading day and night, weekends too (`HOURS-SPEC.md` §1).

extension KeelStore {
    /// The sessions of the stock market as the broker gives them, for the places that name the session of this moment. The calendar of
    /// the exchanges until the broker has described a stock.
    public var marketSchedule: SessionSchedule {
        if let contract = equityOrIndexContract(forSymbol: navigation.activeSymbol), let hours = stockHours(market.facts(contract).value) {
            return hours
        }
        for (_, facts) in trading.facts.sorted(by: { $0.key < $1.key }) {
            if let hours = stockHours(facts) { return hours }
        }
        for position in livePositions {
            if let hours = stockHours(market.facts(position.contract).value) { return hours }
        }
        return .usEquities
    }

    private func stockHours(_ facts: ContractMetadata?) -> SessionSchedule? {
        guard let facts, facts.contract.kind == .stock || facts.contract.kind == .etf else { return nil }
        return facts.schedule
    }

    /// What IBKR said on this trade date about trading `contract` day and night; `nil` until it has answered.
    public func aroundTheClockHours(of contract: Contract) -> AroundTheClockHours? {
        guard let answer = trading.aroundTheClock[contract.id], answer.day == currentTradeDate else { return nil }
        return answer.hours
    }

    /// Asks IBKR once a trade date whether it trades a stock day and night. Nothing waits for the answer: it reaches the open window
    /// when it comes. A question that failed is asked again with the next window.
    public func loadAroundTheClockHours(of contract: Contract) {
        guard contract.kind == .stock || contract.kind == .etf, aroundTheClockHours(of: contract) == nil,
              trading.aroundTheClockQuestions[contract.id] == nil else { return }
        let day = currentTradeDate
        trading.aroundTheClockQuestions[contract.id] = Task { [weak self, broker] in
            let hours = try? await broker.aroundTheClockHours(for: contract)
            guard let self else { return }
            self.trading.aroundTheClockQuestions[contract.id] = nil
            guard let hours else { return }
            self.trading.aroundTheClock[contract.id] = (day, hours)
            self.tradingDidChange()
        }
    }
}
