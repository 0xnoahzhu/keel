import Foundation
import KeelDomain

/// What Keel can say about the diluted cost of a stock position (`design/r13/DILUTED-COST.md`).
public enum DilutedCost: Sendable, Hashable {
    case number(TrueCost)
    /// The trades known add up to `sum`, not to the shares held.
    case mismatch(sum: Decimal, held: Decimal)
    /// Without a statement, and the fills of today are not all.
    case nothingImported
    /// The history is being read, or belongs to another account still.
    case reading
    case unreadable

    public var cost: TrueCost? {
        if case .number(let cost) = self { cost } else { nil }
    }

    /// The trades known do not explain the shares held.
    var isIncomplete: Bool {
        switch self {
        case .mismatch, .nothingImported: true
        case .number, .reading, .unreadable: false
        }
    }
}

/// Works out the diluted cost of each stock position once for every change of the imported trades, the fills, the shares held or the
/// moment on show, never for a price.
@MainActor
final class DilutedCostDesk {
    /// How long the last number stays while a position and its fill come one after the other.
    static let patience: Duration = .seconds(2)

    private struct Key: Equatable {
        let account: AccountNumber?
        let history: Int
        let fills: Int
        let fillCount: Int
        let held: Decimal
        let isReplaying: Bool
    }

    private struct Entry {
        var key: Key
        var shown: DilutedCost
        /// Runs while `shown` is the last number and not what the trades say now.
        var wait: Task<Void, Never>?
    }

    /// The imported trades of stocks by name and by contract number: places in the history.
    private struct Index {
        let history: Int
        var byName: [String: [Int]] = [:]
        var byNumber: [Int: [Int]] = [:]
    }

    weak var store: KeelStore?
    private var entries: [String: Entry] = [:]
    private var index: Index?
    private var fillsRevision = 0
    /// How often a cost was worked out: the tests see that prices do not do it.
    private(set) var calculations = 0

    func fillsChanged() { fillsRevision += 1 }

    /// `nil` for an option. `isOfNow`: what a replay does not change, for the page History.
    func cost(of position: Position, isOfNow: Bool = false) -> DilutedCost? {
        guard position.contract.kind != .option, position.quantity != 0, let store else { return nil }
        let isReplaying = store.replayEngine.isReplaying && !isOfNow
        let history = store.tradeHistory, fills = isOfNow ? store.historyFills : store.shownFills
        // In a replay the page and the panels beside it each keep their own.
        let place = isOfNow && store.replayEngine.isReplaying ? "\(position.id)|now" : position.id
        let key = Key(
            account: store.shownAccount, history: history.revision, fills: fillsRevision, fillCount: fills.count,
            held: position.quantity, isReplaying: isReplaying
        )
        let last = entries[place]
        if let last, last.key == key { return last.shown }

        let found = workOut(position, history: history, fills: fills, isReplaying: isReplaying, store: store)
        var entry = Entry(key: key, shown: found)
        if found.isIncomplete, let last, last.shown.cost != nil, last.key.account == key.account, last.key.history == key.history,
           !key.isReplaying, !last.key.isReplaying {
            // The other half of the change is on its way.
            entry.shown = last.shown
            entry.wait = last.wait ?? wait(for: place, on: store.clock)
        } else {
            last?.wait?.cancel()
        }
        if last == nil {
            let held = Set(store.livePositions.flatMap { [$0.id, "\($0.id)|now"] })
            for id in entries.keys where !held.contains(id) { entries.removeValue(forKey: id)?.wait?.cancel() }
        }
        entries[place] = entry
        note(entry.shown, of: position, in: store)
        return entry.shown
    }

    private func wait(for id: String, on clock: any KeelClock) -> Task<Void, Never> {
        Task { [weak self] in
            do { try await clock.sleep(for: Self.patience) } catch { return }
            guard !Task.isCancelled, let self, self.entries[id]?.wait != nil else { return }
            self.entries[id] = nil
            self.store?.notifyT16StateChanged()
        }
    }

    private func workOut(_ position: Position, history: TradeHistory, fills: [OrderExecution], isReplaying: Bool, store: KeelStore) -> DilutedCost {
        let content = history.content
        if content.isUnreadable { return .unreadable }
        guard let account = store.shownAccount, content.account == account else { return .reading }
        calculations += 1
        // IB gives the fills since midnight in New York. Those a statement has too count once, as fills.
        let midnight = store.newYorkDay.easternDate(minuteOfDay: 0)
        let today = fills.filter { $0.accountId == account && Self.isSame(position.contract, $0.contract) }
            .sorted { ($0.timestamp, $0.id) < ($1.timestamp, $1.id) }
        let recorded = trades(of: position.contract, in: history).filter { today.isEmpty || $0.time < midnight }
        let isShown: (RecordedTrade) -> Bool = { !isReplaying || $0.time <= store.replayEngine.moment.timestamp }
        switch TrueCost.outcome(of: recorded.filter(isShown).map(TrueCostTrade.init) + today.map(TrueCostTrade.init), held: position.quantity) {
        case .cost(let cost): return .number(cost)
        case .mismatch(let sum, let held): return content.statements.isEmpty ? .nothingImported : .mismatch(sum: sum, held: held)
        }
    }

    private static func isSame(_ held: Contract, _ traded: Contract) -> Bool {
        guard traded.kind != .option else { return false }
        if let one = held.conId, let other = traded.conId { return one == other }
        return held.symbol == traded.symbol
    }

    /// Earliest first. By the contract number where the statement has one, else by any of its names.
    private func trades(of contract: Contract, in history: TradeHistory) -> [RecordedTrade] {
        if index?.history != history.revision { index = Self.index(of: history) }
        guard let index else { return [] }
        let trades = history.content.trades
        let named = (index.byName[contract.symbol] ?? []).filter { place in
            guard let number = contract.conId, let other = trades[place].contract.conId else { return true }
            return number == other
        }
        let places = Set(named).union(contract.conId.flatMap { index.byNumber[$0] } ?? [])
        // The history has the newest first.
        return places.sorted(by: >).map { trades[$0] }
    }

    private static func index(of history: TradeHistory) -> Index {
        var index = Index(history: history.revision), names: [String: String] = [:]
        for (place, trade) in history.content.trades.enumerated() where trade.contract.option == nil {
            var own: Set<String> = []
            for name in trade.contract.names {
                let symbol = names[name] ?? (try? Contract.normalizeUSSymbol(name)) ?? name
                names[name] = symbol
                own.insert(symbol)
            }
            for name in own { index.byName[name, default: []].append(place) }
            if let number = trade.contract.conId { index.byNumber[number, default: []].append(place) }
        }
        return index
    }

    private func note(_ cost: DilutedCost, of position: Position, in store: KeelStore) {
        guard !store.log.isSilent, !store.replayEngine.isReplaying else { return }
        store.log.writeWhenChanged(.state, "diluted-cost", of: position.id, {
            switch cost {
            case .number(let cost): ["contract": position.contract.id, "result": "number", "closedRounds": cost.closedRounds.count]
            case .mismatch(let sum, let held): ["contract": position.contract.id, "result": "mismatch", "sum": sum, "held": held]
            case .nothingImported: ["contract": position.contract.id, "result": "nothing imported"]
            case .reading: ["contract": position.contract.id, "result": "reading"]
            case .unreadable: ["contract": position.contract.id, "result": "unreadable"]
            }
        }())
    }
}

extension KeelStore {
    /// `nil` for an option, which has none.
    public func dilutedCost(of position: Position) -> DilutedCost? { dilutedCostDesk.cost(of: position) }

    /// The number of the column with the reason of a dash, and the explanation in the preview, in the language on show.
    public func dilutedCostViewModel(of position: Position) -> DilutedCostViewModel? {
        dilutedCost(of: position).map {
            DilutedCostViewModel($0, position: position, history: tradeHistory.content, today: newYorkDay, localizer: localizer)
        }
    }
}
