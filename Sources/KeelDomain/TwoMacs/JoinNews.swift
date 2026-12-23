import Foundation

/// A thing that is another one after joining.
public enum JoinChange<Thing: Sendable & Hashable>: Sendable, Hashable {
    case new(Thing)
    case changed(from: Thing, to: Thing)
    case deleted(Thing)

    /// As it is now, or as it was when it is deleted.
    public var thing: Thing {
        switch self {
        case .new(let thing), .deleted(let thing), .changed(_, let thing): thing
        }
    }
}

extension JoinChange where Thing == PersonList {
    /// Symbols that came to a list that was there, in the order of the list. For a new one: all it has.
    public var addedSymbols: [String] {
        switch self {
        case .new(let list): list.isAutomatic ? [] : list.symbols
        case .changed(let old, let new): new.isAutomatic ? [] : new.symbols.filter { !old.symbols.contains($0) }
        case .deleted: []
        }
    }

    public var removedSymbols: [String] {
        guard case .changed(let old, let new) = self, !new.isAutomatic else { return [] }
        return old.symbols.filter { !new.symbols.contains($0) }
    }

    /// The name it had, when it has another one now.
    public var formerName: String? {
        guard case .changed(let old, let new) = self, old.name != new.name else { return nil }
        return old.name
    }

    /// Whether the symbols that are in both stand in another order.
    public var isReordered: Bool {
        guard case .changed(let old, let new) = self else { return false }
        return old.symbols.filter(new.symbols.contains) != new.symbols.filter(old.symbols.contains)
    }
}

/// The trades that a file brings to one account. The store of the trade history counts them.
public struct TradeNews: Sendable, Hashable {
    public let account: AccountNumber
    public let new: Int
    public let alreadyThere: Int
    public let changed: Int
    public let takenOut: Int

    public init(account: AccountNumber, new: Int, alreadyThere: Int = 0, changed: Int = 0, takenOut: Int = 0) {
        self.account = account
        self.new = new
        self.alreadyThere = alreadyThere
        self.changed = changed
        self.takenOut = takenOut
    }

    public var isNothingNew: Bool { new == 0 && changed == 0 && takenOut == 0 }
}

/// Something of which the file has an older version, so that the one here stays.
public enum StayingThing: Sendable, Hashable {
    /// Changed here later than in the file.
    case list(PersonList)
    case alert(PersonAlert)
    case setting(PersonSetting)
    case riskPerTrade(RiskPerTrade)
    /// Deleted here later: the file still has it, and it does not come back.
    case deletedList(PersonList)
    case deletedSymbol(String, in: PersonList)
    case deletedAlert(PersonAlert)
    case deletedLockStock(LockStock)
}

/// What a file brings to this Mac, before anything is taken in: for the window to put into words.
public struct JoinNews: Sendable, Hashable {
    /// In the order the lists have afterwards, the deleted ones behind them.
    public let lists: [JoinChange<PersonList>]
    public let isListOrderNew: Bool
    public let alerts: [JoinChange<PersonAlert>]
    public let lockStocks: [JoinChange<LockStock>]
    public let isLockOrderNew: Bool
    /// In the order of `PersonSetting`.
    public let settings: [PersonSetting]
    public let layouts: [PersonSetting]
    public let riskPerTrade: [JoinChange<RiskPerTrade>]
    /// Counted by the store of the trade history and handed in.
    public var trades: [TradeNews]
    public let staying: [StayingThing]
    /// What this Mac holds after the import, without the trades.
    public let joined: PersonState

    public init(from other: PersonState, to own: PersonState, trades: [TradeNews] = []) {
        joined = own.joined(with: other)
        let (before, after) = (own.data, joined.data)
        lists = changes(from: before.lists, to: after.lists, key: \.id, isSame: ==)
        isListOrderNew = isReordered(before.lists.map(\.id), after.lists.map(\.id))
        alerts = changes(from: before.alerts, to: after.alerts, key: \.id) { $0.saysTheSame(as: $1) }
        lockStocks = changes(from: before.lockStocks, to: after.lockStocks, key: \.symbol) { $0.saysTheSame(as: $1) }
        isLockOrderNew = isReordered(before.lockStocks.map(\.symbol), after.lockStocks.map(\.symbol))
        let changed = PersonSetting.allCases.filter { before.settings[$0] != after.settings[$0] }
        settings = changed.filter { !$0.isLayout }
        layouts = changed.filter(\.isLayout)
        riskPerTrade = changes(from: before.riskPerTrade, to: after.riskPerTrade, key: \.key, isSame: ==)
        self.trades = trades
        staying = Self.staying(other, own, joined)
    }

    public var isNothingNew: Bool {
        lists.isEmpty && !isListOrderNew && alerts.isEmpty && lockStocks.isEmpty && !isLockOrderNew && settings.isEmpty
            && layouts.isEmpty && riskPerTrade.isEmpty && trades.allSatisfy(\.isNothingNew)
    }

    private static func staying(_ other: PersonState, _ own: PersonState, _ joined: PersonState) -> [StayingThing] {
        var staying: [StayingThing] = []
        let others = other.data
        for list in others.lists {
            guard let ownRecord = own.lists[list.id], let record = other.lists[list.id], let result = joined.lists[list.id] else { continue }
            guard result.isThere else {
                staying.append(.deletedList(list))
                continue
            }
            guard ownRecord.isThere else { continue }
            let now = result.list(id: list.id)
            if record.head.stamp != nil, record.head.value != ownRecord.head.value, result.head == ownRecord.head {
                staying.append(.list(now))
            }
            if result.head.value.hasOwnSymbols {
                staying += list.symbols.filter { result.symbols[$0]?.value == false }.map { .deletedSymbol($0, in: now) }
            }
        }
        for (key, entry) in other.alerts.entries.sorted(by: { $0.key < $1.key }) {
            guard let ownEntry = own.alerts.entries[key], joined.alerts.entries[key] == ownEntry else { continue }
            switch (ownEntry.value, entry.value) {
            case (let alert?, let old?): if entry.stamp != nil, !alert.saysTheSame(as: old) { staying.append(.alert(alert)) }
            case (let alert?, nil): staying.append(.alert(alert))
            case (nil, let old?): staying.append(.deletedAlert(old))
            case (nil, nil): break
            }
        }
        staying += others.lockStocks.filter { own.lockStocks.entries[$0.key] != nil && joined.lockStocks[$0.key] == nil }.map(StayingThing.deletedLockStock)
        staying += PersonSetting.allCases.filter {
            guard let old = other.settings[$0], old.stamp != nil, let here = own.settings[$0] else { return false }
            return here.value != old.value && joined.settings[$0] == here
        }.map(StayingThing.setting)
        for risk in others.riskPerTrade where other.riskPerTrade.entries[risk.key]?.stamp != nil {
            if let here = own.riskPerTrade[risk.key], here != risk, joined.riskPerTrade[risk.key] == here { staying.append(.riskPerTrade(here)) }
        }
        return staying
    }
}

private func changes<Thing: Sendable & Hashable>(
    from before: [Thing], to after: [Thing], key: (Thing) -> String, isSame: (Thing, Thing) -> Bool
) -> [JoinChange<Thing>] {
    let old = Dictionary(before.map { (key($0), $0) }) { first, _ in first }
    let kept = Set(after.map(key))
    return after.compactMap { thing in
        guard let former = old[key(thing)] else { return .new(thing) }
        return isSame(former, thing) ? nil : .changed(from: former, to: thing)
    } + before.filter { !kept.contains(key($0)) }.map(JoinChange.deleted)
}

private func isReordered(_ before: [String], _ after: [String]) -> Bool {
    before.filter(after.contains) != after.filter(before.contains)
}
