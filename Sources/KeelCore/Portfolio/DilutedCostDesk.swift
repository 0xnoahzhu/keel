import Foundation
import KeelDomain

/// What Keel can say about the diluted cost of a stock position (`design/r13/DILUTED-COST.md`).
public enum DilutedCost: Sendable, Hashable {
    case number(TrueCost, TrueCostExtras)
    /// The trades known add up to `sum`, not to the shares held.
    case mismatch(sum: Decimal, held: Decimal)
    /// Without a statement, and the fills of today are not all.
    case nothingImported
    /// The history is being read, or belongs to another account still.
    case reading
    case unreadable

    public var cost: TrueCost? {
        if case .number(let cost, _) = self { cost } else { nil }
    }

    public var extras: TrueCostExtras? {
        if case .number(_, let extras) = self { extras } else { nil }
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

    private struct HeldOptionKey: Equatable {
        let contractId: String
        let quantity: Decimal
    }

    private struct Key: Equatable {
        let account: AccountNumber?
        let history: Int
        let fills: Int
        let fillCount: Int
        let held: Decimal
        let heldOptions: [HeldOptionKey]
        let isReplaying: Bool
    }

    private struct Entry {
        var key: Key
        var shown: DilutedCost
        /// Runs while `shown` is the last number and not what the trades say now.
        var wait: Task<Void, Never>?
    }

    /// The imported trades and kept fills of stocks, options and dividends by name and by contract number: places in the history.
    private struct Index {
        let history: Int
        var byName: [String: [Int]] = [:]
        var byNumber: [Int: [Int]] = [:]
        var optionsByName: [String: [Int]] = [:]
        var keptByName: [String: [Int]] = [:]
        var keptByNumber: [Int: [Int]] = [:]
        var keptOptionsByName: [String: [Int]] = [:]
        var dividendsByName: [String: [Int]] = [:]
        var dividendsByNumber: [Int: [Int]] = [:]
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
        let history = store.tradeHistory
        let fills = isOfNow ? store.historyFills : (store.isPortfolioKnown ? store.fillsOfRunningDay : [])
        let positions = isOfNow ? store.livePositions : store.effectivePositions
        let heldOptions = positions.compactMap { option -> HeldOptionKey? in
            guard option.accountId == store.shownAccount, option.contract.kind == .option, option.quantity != 0 else { return nil }
            return HeldOptionKey(contractId: option.contract.id, quantity: option.quantity)
        }.sorted { $0.contractId < $1.contractId }
        // In a replay the page and the panels beside it each keep their own.
        let place = isOfNow && store.replayEngine.isReplaying ? "\(position.id)|now" : position.id
        let key = Key(
            account: store.shownAccount, history: history.revision, fills: fillsRevision, fillCount: fills.count,
            held: position.quantity, heldOptions: heldOptions, isReplaying: isReplaying
        )
        let last = entries[place]
        if let last, last.key == key { return last.shown }

        let found = workOut(position, positions: positions, history: history, fills: fills, isReplaying: isReplaying, store: store)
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

    private func workOut(
        _ position: Position, positions: [Position], history: TradeHistory, fills: [OrderExecution], isReplaying: Bool, store: KeelStore
    ) -> DilutedCost {
        let content = history.content
        if content.isUnreadable { return .unreadable }
        guard let account = store.shownAccount, content.account == account else { return .reading }
        calculations += 1
        // IB gives the fills since midnight in New York. Those a statement has too count once, as fills;
        // uncovered kept fills from earlier days (or while disconnected) are joined with statements by `TradeSums.joined`,
        // with live fills winning over kept fills of the same execution.
        let midnight = store.newYorkDay.easternDate(minuteOfDay: 0)
        let schedule = store.marketSchedule.hasEarlySession ? store.marketSchedule : .usEquities
        let today = fills.filter { $0.accountId == account && Self.isSame(position.contract, $0.contract) }
            .sorted { ($0.timestamp, $0.id) < ($1.timestamp, $1.id) }
        let liveFillIds = Set(today.map(\.fillId))
        let matchedStockTrades = trades(of: position.contract, in: history)
        let matchedKeptFills = keptFills(of: position.contract, in: history)
        let recorded = matchedStockTrades.filter { today.isEmpty || $0.time < midnight }
        let isShown: (Date) -> Bool = { !isReplaying || $0 <= store.replayEngine.moment.timestamp }
        let visibleRecorded = recorded.filter { isShown($0.time) }
        let visibleKept = matchedKeptFills.filter { isShown($0.time) && !liveFillIds.contains($0.fillId) }
        let allTrades = Self.together(recorded: visibleRecorded, kept: visibleKept, live: today, schedule: schedule)
        switch TrueCost.outcome(of: allTrades, held: position.quantity) {
        case .cost(let cost):
            let extras = extras(
                of: position.contract, stockTrades: matchedStockTrades, stockKeptFills: matchedKeptFills, positions: positions,
                history: history, fills: fills, account: account, midnight: midnight, schedule: schedule, isReplaying: isReplaying,
                isShown: isShown, store: store
            )
            return .number(cost, extras)
        case .mismatch(let sum, let held): return content.statements.isEmpty ? .nothingImported : .mismatch(sum: sum, held: held)
        }
    }

    /// Earliest first. A fill of the evening before stays among the live ones after midnight, and a statement can have it already: then
    /// the line of the statement counts, and the live fill does not count beside it.
    private static func together(
        recorded: [RecordedTrade], kept: [KeptFill], live: [OrderExecution], schedule: SessionSchedule
    ) -> [TrueCostTrade] {
        let joined = TradeSums.joined(statements: recorded, keptFills: kept, fills: live, schedule: schedule)
        let unrecorded = Set(joined.fills.values)
        return (
            joined.trades.filter { joined.fills[$0.id] == nil }.map { (time: $0.time, key: "\($0.number)", trade: TrueCostTrade($0)) }
                + live.filter { unrecorded.contains($0.id) }.map { (time: $0.timestamp, key: $0.id, trade: TrueCostTrade($0)) }
        ).sorted { ($0.time, $0.key) < ($1.time, $1.key) }.map(\.trade)
    }

    private func extras(
        of contract: Contract,
        stockTrades: [RecordedTrade],
        stockKeptFills: [KeptFill],
        positions: [Position],
        history: TradeHistory,
        fills: [OrderExecution],
        account: AccountNumber,
        midnight: Date,
        schedule: SessionSchedule,
        isReplaying: Bool,
        isShown: (Date) -> Bool,
        store: KeelStore
    ) -> TrueCostExtras {
        var aliases: Set<String> = [Self.normalizedSymbol(contract.symbol)]
        for trade in stockTrades {
            for name in trade.contract.names { aliases.insert(Self.normalizedSymbol(name)) }
        }
        for fill in stockKeptFills {
            for name in fill.contract.names { aliases.insert(Self.normalizedSymbol(name)) }
        }
        let directDividends = dividends(of: contract, aliases: aliases, in: history)
        for dividend in directDividends {
            for name in dividend.contract.names { aliases.insert(Self.normalizedSymbol(name)) }
        }
        let allDividends = dividends(of: contract, aliases: aliases, in: history)
        let replayDay = isReplaying ? EasternWallTime(date: store.replayEngine.moment.timestamp).calendarDate : nil
        let shownDividends = allDividends.filter { !isReplaying || $0.day <= (replayDay ?? store.newYorkDay) }

        let series = optionSeries(
            for: aliases, positions: positions, history: history, fills: fills,
            account: account, midnight: midnight, schedule: schedule, isShown: isShown
        )
        return TrueCostExtras.evaluate(options: series, dividends: shownDividends.map(\.amount))
    }

    private func optionSeries(
        for aliases: Set<String>,
        positions: [Position],
        history: TradeHistory,
        fills: [OrderExecution],
        account: AccountNumber,
        midnight: Date,
        schedule: SessionSchedule,
        isShown: (Date) -> Bool
    ) -> [TrueCostExtras.OptionSeries] {
        struct Bucket {
            var conIds: Set<Int>
            var spec: RecordedContract.Option
            var recorded: [RecordedTrade] = []
            var kept: [KeptFill] = []
            var today: [OrderExecution] = []
            var held: Decimal = 0
        }

        var buckets: [Bucket] = []

        func place(conId: Int?, spec: RecordedContract.Option) -> Int {
            let matching = buckets.indices.filter { index in
                if let conId, !buckets[index].conIds.isEmpty {
                    return buckets[index].conIds.contains(conId)
                }
                return buckets[index].spec == spec
            }
            guard let first = matching.first else {
                buckets.append(Bucket(conIds: conId.map { [$0] } ?? [], spec: spec))
                return buckets.count - 1
            }
            for other in matching.dropFirst().reversed() {
                let removed = buckets.remove(at: other)
                buckets[first].conIds.formUnion(removed.conIds)
                buckets[first].recorded += removed.recorded
                buckets[first].kept += removed.kept
                buckets[first].today += removed.today
                buckets[first].held += removed.held
            }
            if let conId { buckets[first].conIds.insert(conId) }
            return first
        }

        for trade in optionTrades(for: aliases, in: history) where isShown(trade.time) {
            guard let option = trade.contract.option else { continue }
            buckets[place(conId: trade.contract.conId, spec: option)].recorded.append(trade)
        }
        for kept in keptOptionFills(for: aliases, in: history) where isShown(kept.time) {
            guard let option = kept.contract.option else { continue }
            buckets[place(conId: kept.contract.conId, spec: option)].kept.append(kept)
        }
        let todayOptionFills = fills.filter {
            $0.accountId == account && $0.contract.kind == .option && aliases.contains(Self.normalizedSymbol($0.contract.symbol))
        }.sorted { ($0.timestamp, $0.id) < ($1.timestamp, $1.id) }
        for fill in todayOptionFills {
            guard let spec = Self.optionSpec(of: fill.contract) else { continue }
            buckets[place(conId: fill.contract.conId, spec: spec)].today.append(fill)
        }
        for heldOption in positions where heldOption.accountId == account && heldOption.contract.kind == .option && heldOption.quantity != 0 {
            guard aliases.contains(Self.normalizedSymbol(heldOption.contract.symbol)),
                  let spec = Self.optionSpec(of: heldOption.contract) else { continue }
            buckets[place(conId: heldOption.contract.conId, spec: spec)].held += heldOption.quantity
        }

        return buckets.map { bucket in
            let liveIds = Set(bucket.today.map(\.fillId))
            let recorded = bucket.recorded.filter { bucket.today.isEmpty || $0.time < midnight }
            let kept = bucket.kept.filter { !liveIds.contains($0.fillId) }
            let trades = Self.together(recorded: recorded, kept: kept, live: bucket.today, schedule: schedule)
            return TrueCostExtras.OptionSeries(trades: trades, held: bucket.held)
        }
    }

    private static func optionSpec(of contract: Contract) -> RecordedContract.Option? {
        guard let option = contract.option, let expiry = TradeDate(yyyymmdd: option.expiry),
              let strike = Decimal(string: "\(option.strike)") else { return nil }
        return RecordedContract.Option(expiry: expiry, strike: strike, right: option.right, multiplier: option.multiplier)
    }

    private static func normalizedSymbol(_ raw: String) -> String {
        (try? Contract.normalizeUSSymbol(raw)) ?? raw.uppercased()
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
        let trades = history.content.effectiveStatementTrades
        let named = (index.byName[Self.normalizedSymbol(contract.symbol)] ?? []).filter { place in
            guard let number = contract.conId, let other = trades[place].contract.conId else { return true }
            return number == other
        }
        let places = Set(named).union(contract.conId.flatMap { index.byNumber[$0] } ?? [])
        // The history has the newest first.
        return places.sorted(by: >).map { trades[$0] }
    }

    /// Earliest first. Uncovered kept fills matching this stock by contract number or symbol.
    private func keptFills(of contract: Contract, in history: TradeHistory) -> [KeptFill] {
        if index?.history != history.revision { index = Self.index(of: history) }
        guard let index else { return [] }
        let fills = history.content.keptFills
        let named = (index.keptByName[Self.normalizedSymbol(contract.symbol)] ?? []).filter { place in
            guard let number = contract.conId, let other = fills[place].contract.conId else { return true }
            return number == other
        }
        let places = Set(named).union(contract.conId.flatMap { index.keptByNumber[$0] } ?? [])
        return places.sorted(by: >).map { fills[$0] }
    }

    /// Earliest first. Matches only statement option trades whose underlying symbol is one of the stock's aliases.
    private func optionTrades(for aliases: Set<String>, in history: TradeHistory) -> [RecordedTrade] {
        if index?.history != history.revision { index = Self.index(of: history) }
        guard let index else { return [] }
        let trades = history.content.effectiveStatementTrades
        var places: Set<Int> = []
        for alias in aliases {
            if let found = index.optionsByName[alias] { places.formUnion(found) }
        }
        return places.sorted(by: >).map { trades[$0] }
    }

    /// Earliest first. Matches uncovered kept option fills whose underlying symbol is one of the stock's aliases.
    private func keptOptionFills(for aliases: Set<String>, in history: TradeHistory) -> [KeptFill] {
        if index?.history != history.revision { index = Self.index(of: history) }
        guard let index else { return [] }
        let fills = history.content.keptFills
        var places: Set<Int> = []
        for alias in aliases {
            if let found = index.keptOptionsByName[alias] { places.formUnion(found) }
        }
        return places.sorted(by: >).map { fills[$0] }
    }

    private func dividends(of contract: Contract, aliases: Set<String>, in history: TradeHistory) -> [RecordedDividend] {
        if index?.history != history.revision { index = Self.index(of: history) }
        guard let index else { return [] }
        let all = history.content.dividends
        var places: Set<Int> = []
        for alias in aliases {
            for place in index.dividendsByName[alias] ?? [] {
                if let number = contract.conId, let other = all[place].contract.conId, number != other { continue }
                places.insert(place)
            }
        }
        if let number = contract.conId, let byNumber = index.dividendsByNumber[number] {
            places.formUnion(byNumber)
        }
        return places.sorted(by: >).map { all[$0] }
    }

    private static func index(of history: TradeHistory) -> Index {
        var index = Index(history: history.revision), names: [String: String] = [:]
        func normalize(_ name: String) -> String {
            if let cached = names[name] { return cached }
            let symbol = (try? Contract.normalizeUSSymbol(name)) ?? name.uppercased()
            names[name] = symbol
            return symbol
        }
        for (place, trade) in history.content.effectiveStatementTrades.enumerated() {
            if trade.contract.option == nil {
                var own: Set<String> = []
                for name in trade.contract.names { own.insert(normalize(name)) }
                for name in own { index.byName[name, default: []].append(place) }
                if let number = trade.contract.conId { index.byNumber[number, default: []].append(place) }
            } else {
                // Option trades are indexed by their underlying symbol (never by prefix).
                index.optionsByName[normalize(trade.contract.symbol), default: []].append(place)
            }
        }
        for (place, fill) in history.content.keptFills.enumerated() {
            if fill.contract.option == nil {
                var own: Set<String> = []
                for name in fill.contract.names { own.insert(normalize(name)) }
                for name in own { index.keptByName[name, default: []].append(place) }
                if let number = fill.contract.conId { index.keptByNumber[number, default: []].append(place) }
            } else {
                index.keptOptionsByName[normalize(fill.contract.symbol), default: []].append(place)
            }
        }
        for (place, dividend) in history.content.dividends.enumerated() {
            var own: Set<String> = []
            for name in dividend.contract.names { own.insert(normalize(name)) }
            for name in own { index.dividendsByName[name, default: []].append(place) }
            if let number = dividend.contract.conId { index.dividendsByNumber[number, default: []].append(place) }
        }
        return index
    }

    private func note(_ cost: DilutedCost, of position: Position, in store: KeelStore) {
        guard !store.log.isSilent, !store.replayEngine.isReplaying else { return }
        store.log.writeWhenChanged(.state, "diluted-cost", of: position.id, {
            switch cost {
            case .number(let cost, let extras):
                let optionsValue: (any LogWritable)? = switch extras.options {
                case .mismatch: "mismatch"
                case .settled(let net, let settled) where settled: net
                case .settled: nil
                }
                return [
                    "contract": position.contract.id, "result": "number", "closedRounds": cost.closedRounds.count,
                    "options": optionsValue,
                    "dividends": extras.hasDividends ? extras.dividends : nil,
                    "openOptions": extras.hasOpenOptions ? true : nil
                ]
            case .mismatch(let sum, let held): return ["contract": position.contract.id, "result": "mismatch", "sum": sum, "held": held]
            case .nothingImported: return ["contract": position.contract.id, "result": "nothing imported"]
            case .reading: return ["contract": position.contract.id, "result": "reading"]
            case .unreadable: return ["contract": position.contract.id, "result": "unreadable"]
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
