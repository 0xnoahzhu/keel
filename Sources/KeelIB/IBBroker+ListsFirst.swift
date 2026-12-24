import Foundation
import KeelDomain
import KeelWire

// A closing order and an exercise go by the lists of this connection (`PLAN.md` A114, point 4): while IBKR has not sent them again, nothing
// is cancelled for them and nothing leaves.

extension IBBroker {
    /// How long a confirmed order waits for a list that has not come.
    private static let patienceWithLists: TimeInterval = 5

    /// The positions and the open orders of this connection, or a refusal before anything has left. Who has ticked in the review that the
    /// open orders are not known does not wait for them any more (`A116`).
    func requireLists(symbol: String, acceptsUnknownOrders: Bool = false) async throws {
        if !hasReached(.positions) {
            await reach(.positions, within: Self.patienceWithLists)
            guard hasReached(.positions) else {
                log.write(.order, "held-back", ["symbol": symbol, "why": "the positions of this connection have not come"])
                throw BrokerError.invalidOrderRequest(BrokerError.positionsNotSent)
            }
        }
        guard !hasReadOrders else { return }
        if acceptsUnknownOrders {
            log.write(.order, "without-the-list", ["symbol": symbol, "why": "the open orders have not come, and that was ticked"])
            return
        }
        // The question can be on its way for a minute; the order does not wait that long.
        let question = Task { await self.sweepOpenOrders() }
        let start = clock.now
        while !hasReadOrders, connection.isConnected, clock.now.timeIntervalSince(start) < Self.patienceWithLists, !Task.isCancelled {
            try? await clock.sleep(for: .milliseconds(100))
        }
        _ = question
        guard connection.isConnected else { throw BrokerError.notConnected }
        guard hasReadOrders else {
            log.write(.order, "held-back", ["symbol": symbol, "why": "the open orders of this connection have not come"])
            throw BrokerError.invalidOrderRequest(BrokerError.ordersNotSent)
        }
    }

    /// After `1102` the list of before the outage still counts, unless something filled meanwhile: then IBKR is asked for the positions anew,
    /// and nothing is closed on the old ones.
    func askForPositionsAfterFills() async {
        guard let known = outage?.knownFills, hasReached(.positions), fills.keys.contains(where: { !known.contains($0) }) else { return }
        forget(.positions)
        await askForPositionsAgain()
        await reach(.positions, within: Self.patienceWithLists)
    }
}

extension BrokerError {
    /// Said before the first cancel: nothing has left.
    public static let positionsNotSent = "IB Gateway has not sent the positions yet. Nothing was sent."
    public static let ordersNotSent = "IB Gateway has not sent the orders yet. Nothing was sent."
}
