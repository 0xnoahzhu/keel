import Foundation
import KeelDomain

// The first questions for prices go out in the order of their places (A118). Every line has a task of its own, and on a busy computer a
// strike was asked for before the stock of its page. Now each of them takes a turn before it asks, the highest place first. A line whose
// contract IBKR has to be asked about steps aside: nobody waits for that answer.

struct QuoteTurns {
    /// The app has said that it is going to ask for these.
    var coming: Set<String> = []
    /// Asked for, and on the way to their turn.
    var opening: Set<String> = []
    var waiting: [String: CheckedContinuation<Int, Never>] = [:]
    /// Whose turn it is, by its number.
    var current: Int?
    var last = 0
}

extension IBBroker {
    /// A turn ends after this time, also when its question waits for the pace of the messages.
    private static let longestTurn: TimeInterval = 1
    /// Whoever was announced and has not come after this time is not waited for.
    private static let longestWait: TimeInterval = 3

    public func expectQuotes(_ contractIds: [String]) async {
        guard connection.isConnected else { return }
        let new = contractIds.filter { quoteLines[$0]?.target == nil }
        guard !new.isEmpty else { return }
        quoteTurns.coming.formUnion(new)
        Task { [weak self, clock] in
            guard (try? await clock.sleep(seconds: Self.longestWait)) != nil else { return }
            await self?.waitNoLonger(for: new)
        }
    }

    private func waitNoLonger(for ids: [String]) {
        quoteTurns.coming.subtract(ids)
        giveNextTurn()
    }

    /// `id` was asked for. It keeps lower places waiting until it has asked, or steps aside.
    func quoteIsOpening(_ id: String) {
        quoteTurns.coming.remove(id)
        if connection.isConnected, let line = quoteLines[id], line.isWanted, line.target == nil { quoteTurns.opening.insert(id) }
        giveNextTurn()
    }

    /// It has asked, needs no line any more, or waits for an answer of IBKR itself.
    func quoteStepsAside(_ id: String) {
        guard quoteTurns.opening.remove(id) != nil else { return }
        giveNextTurn()
    }

    /// Returns when no higher place is about to ask. The number belongs to `endTurn`.
    func takeTurn(_ id: String) async -> Int {
        let number = await withCheckedContinuation { turn in
            quoteTurns.opening.remove(id)
            // Only the one task of its line comes here, so nobody waits under this name.
            quoteTurns.waiting[id] = turn
            giveNextTurn()
        }
        Task { [weak self, clock] in
            guard (try? await clock.sleep(seconds: Self.longestTurn)) != nil else { return }
            await self?.endTurn(number)
        }
        return number
    }

    func endTurn(_ number: Int) {
        guard quoteTurns.current == number else { return }
        quoteTurns.current = nil
        giveNextTurn()
    }

    private func giveNextTurn() {
        guard quoteTurns.current == nil, let next = quoteTurns.waiting.keys.min(by: isBefore),
              !quoteTurns.opening.contains(where: { isBefore($0, next) }), !quoteTurns.coming.contains(where: { isBefore($0, next) }),
              let turn = quoteTurns.waiting.removeValue(forKey: next) else { return }
        quoteTurns.last += 1
        quoteTurns.current = quoteTurns.last
        turn.resume(returning: quoteTurns.last)
    }

    private func isBefore(_ one: String, _ other: String) -> Bool {
        let last = QuotePlace(.left, order: .min)
        return (quotePlaces[one] ?? last, one) < (quotePlaces[other] ?? last, other)
    }
}
