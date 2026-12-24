import Foundation
import KeelDomain

// The position of now decides whether a closing order leaves (A105, JN3-C9, JN3-C-X1).

extension IBBroker {
    /// How long a fill counts as ahead of the position. IBKR sends the new position within moments of a fill; when none comes, the
    /// position that Keel knows has it already.
    static let patienceWithPosition: TimeInterval = 3
    /// IBKR counts the time of a fill in whole seconds, and the clock of this Mac may differ: only a fill that is clearly old is no news.
    private static let oldestNews: TimeInterval = 60

    /// A fill came: until IBKR names the position again, the one that Keel knows may still be the one before it.
    func noteFill(of contract: Contract, at moment: Date) {
        guard clock.now.timeIntervalSince(moment) < Self.oldestNews else { return }
        fillsAheadOfPosition[contract.holdingKey] = clock.now
    }

    /// IBKR has named the position in a contract.
    func notePosition(ofConId conId: Int) {
        guard !fillsAheadOfPosition.isEmpty, let contract = book.contract(conId: conId) else { return }
        fillsAheadOfPosition[contract.holdingKey] = nil
    }

    /// Waits until the position has every fill of the contract that is known, then looks at it.
    func waitForPosition(behind request: BrokerOrderRequest) async throws {
        guard request.closesPosition else { return }
        while let filledAt = fillsAheadOfPosition[request.contract.holdingKey], !Task.isCancelled {
            guard clock.now.timeIntervalSince(filledAt) < Self.patienceWithPosition else {
                fillsAheadOfPosition[request.contract.holdingKey] = nil
                break
            }
            try? await clock.sleep(for: .milliseconds(100))
        }
        try requirePosition(behind: request)
    }

    /// A closing order is made for a position on one side and of at least its size. Anything else would open a new one.
    func requirePosition(behind request: BrokerOrderRequest) throws {
        guard request.closesPosition else { return }
        // Asked anew while the orders in front of it were being cancelled: the ones that Keel has may be old (A114).
        guard hasReached(.positions) else {
            log.write(.order, "held-back", ["symbol": request.contract.symbol, "why": "the positions of this connection have not come"])
            throw BrokerError.invalidOrderRequest(BrokerError.positionsNotSent)
        }
        let held = currentPositions().filter { $0.contract.holdingKey == request.contract.holdingKey }.reduce(Decimal.zero) { $0 + $1.quantity }
        let closable = request.side == .sell ? held : -held
        guard closable >= Decimal(request.quantity) else {
            log.write(.order, "held-back", ["symbol": request.contract.symbol, "why": "the position is smaller than the closing order"])
            throw BrokerError.invalidOrderRequest(BrokerError.positionChanged)
        }
    }

    /// Refuses a limit order without a limit before anything is cancelled for it (JN3-S1).
    static func requireLimit(_ request: BrokerOrderRequest, type: String) throws {
        guard IBOrderMapper.limitTypes.contains(type), request.comboLegs.allSatisfy({ $0.perLegPrice == nil }) else { return }
        // A combination can cost nothing or bring money in; anything else has a price above zero.
        if let limit = request.limitPrice, limit.isFinite, limit > 0 || !request.comboLegs.isEmpty { return }
        throw BrokerError.invalidOrderRequest(BrokerError.limitMissing)
    }
}
