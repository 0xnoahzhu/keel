import Foundation

/// The lists, alerts, lock screen stocks, settings and layouts of the person, each with the stamp of its last change: what two
/// Macs join (`PLAN.md` `A56`; `A50`, points 1 and 2).
///
/// Joining takes the newer one of two versions, everywhere. It gives the same in both directions and in any order, and joining
/// the same again changes nothing; so after one file in each direction both Macs hold the same.
public struct PersonState: Sendable, Hashable {
    var lists: [String: ListRecord] = [:]
    var listOrder = Stamped<[String]>([])
    var alerts = StampedTable<PersonAlert>()
    var lockStocks = StampedTable<LockStock>()
    var lockOrder = Stamped<[String]>([])
    var settings: [PersonSetting: Stamped<SettingValue>] = [:]
    var riskPerTrade = StampedTable<RiskPerTrade>()

    /// How long the mark of a deletion is kept: two years, and never less.
    static let daysOfMarks = 732

    /// What Keel holds at the first start. Nobody has touched it: it has no stamps and loses against everything that has one.
    public init(untouched data: PersonData = PersonData()) {
        for list in data.lists where lists[list.id] == nil { lists[list.id] = ListRecord(list, stamp: nil) }
        listOrder = Stamped(data.lists.map(\.id).withoutRepetition)
        alerts = StampedTable(untouched: data.alerts)
        lockStocks = StampedTable(untouched: data.lockStocks)
        lockOrder = Stamped(data.lockStocks.map(\.symbol).withoutRepetition)
        settings = data.settings.filter { $0.accepts($1) }.mapValues { Stamped($0) }
        riskPerTrade = StampedTable(untouched: data.riskPerTrade.filter(\.isWhole))
    }

    // MARK: - As it is now

    public var data: PersonData {
        let living = lists.filter(\.value.isThere)
        let stocks = lockStocks.entries.filter { $0.value.value != nil }
        return PersonData(
            lists: arranged(living.mapValues(\.head.stamp), by: listOrder.value).compactMap { id in living[id]?.list(id: id) },
            alerts: alerts.things,
            lockStocks: arranged(stocks.mapValues(\.stamp), by: lockOrder.value).compactMap { lockStocks[$0] },
            settings: settings.mapValues(\.value),
            riskPerTrade: riskPerTrade.things
        )
    }

    public var alertsOnPositions: [PersonAlert] { alerts.entries.values.compactMap(\.value).filter(\.needsPosition).sorted { $0.id < $1.id } }

    // MARK: - A change

    /// The state after the person has changed something here: `data` is everything as it is now.
    ///
    /// Only what differs gets a stamp. A list, an alert or a stock that is missing in `data` was deleted; a setting or a risk
    /// that is missing is left as it is. A setting that the state did not have is one of a new version of Keel, not a change.
    public func changed(to data: PersonData, at now: Date, on mac: MacNumber) -> PersonState {
        var next = self
        var given = Set<String>()
        for list in data.lists where given.insert(list.id).inserted {
            next.lists[list.id] = lists[list.id]?.changed(to: list, at: now, on: mac)
                ?? ListRecord(list, stamp: .next(after: nil, at: now, on: mac))
        }
        for (id, record) in lists where !given.contains(id) && record.isThere && !record.head.value.isAutomatic {
            next.lists[id]?.deletion = .next(after: newest([record.lastChange, record.deletion]), at: now, on: mac)
        }
        next.alerts.replace(with: data.alerts, at: now, on: mac)
        next.lockStocks.replace(with: data.lockStocks, at: now, on: mac)
        for (setting, value) in data.settings where setting.accepts(value) {
            guard let old = settings[setting] else {
                next.settings[setting] = Stamped(value)
                continue
            }
            if old.value != value { next.settings[setting] = old.changed(to: value, at: now, on: mac) }
        }
        for risk in data.riskPerTrade where risk.isWhole { next.riskPerTrade.put(risk, at: now, on: mac) }

        // What was added at the end stands there without a new order.
        let result = next.data
        let ids = data.lists.map(\.id).withoutRepetition
        if result.lists.map(\.id) != ids { next.listOrder = listOrder.changed(to: ids, at: now, on: mac) }
        let symbols = data.lockStocks.map(\.symbol).withoutRepetition
        if result.lockStocks.map(\.symbol) != symbols { next.lockOrder = lockOrder.changed(to: symbols, at: now, on: mac) }
        return next
    }

    /// As `changed(to:)` for what differs between `old` and `new`: what the stores of this Mac held before a change, and after it. What
    /// they could not take, as an alert on a position that is not here, or a choice of a later Keel, stays as it is.
    public func changed(from old: PersonData, to new: PersonData, at now: Date, on mac: MacNumber) -> PersonState {
        guard old != new else { return self }
        return changed(to: data.changed(as: old, new), at: now, on: mac)
    }

    /// After Reset Keel: its settings are those of the first start, which nobody has chosen, and lose against those of another Mac.
    public func withUntouchedSettings(_ first: [PersonSetting: SettingValue]) -> PersonState {
        var result = self
        result.settings = first.filter { $0.accepts($1) }.mapValues { Stamped($0) }
        result.riskPerTrade = StampedTable()
        return result
    }

    // MARK: - Joining

    public func joined(with other: PersonState) -> PersonState {
        var result = self
        result.lists.merge(other.lists) { $0.joined(with: $1) }
        result.listOrder = listOrder.joined(with: other.listOrder)
        result.alerts = alerts.joined(with: other.alerts)
        result.lockStocks = lockStocks.joined(with: other.lockStocks)
        result.lockOrder = lockOrder.joined(with: other.lockOrder)
        result.settings.merge(other.settings) { $0.joined(with: $1) }
        result.riskPerTrade = riskPerTrade.joined(with: other.riskPerTrade)
        return result
    }

    /// Without the marks of deletions that are older than two years.
    public func withoutOldMarks(at now: Date) -> PersonState {
        let limit = ChangeStamp.limitOfMarks(at: now)
        var result = self
        result.lists = lists.compactMapValues { $0.withoutMarks(before: limit) }
        result.alerts = alerts.withoutMarks(before: limit)
        result.lockStocks = lockStocks.withoutMarks(before: limit)
        return result
    }
}

extension ChangeStamp {
    static func limitOfMarks(at now: Date) -> ChangeStamp {
        ChangeStamp(time: milliseconds(now) - Int64(PersonState.daysOfMarks) * 86_400_000, mac: MacNumber(0))
    }
}

extension RiskPerTrade {
    var isWhole: Bool { amount.isFinite && amount > 0 }
}

extension [String] {
    var withoutRepetition: [String] {
        var seen = Set<String>()
        return filter { seen.insert($0).inserted }
    }
}

/// `members` as `order` has them. Those it does not know come behind, the ones that were added first in front.
private func arranged(_ members: [String: ChangeStamp?], by order: [String]) -> [String] {
    let known = order.withoutRepetition.filter { members[$0] != nil }
    let others = members.filter { !known.contains($0.key) }.sorted {
        $0.value == $1.value ? $0.key < $1.key : isOlder($0.value, $1.value)
    }
    return known + others.map(\.key)
}

// MARK: - A list

struct ListHead: Sendable, Hashable, Codable {
    let name: String
    let isAutomatic: Bool
    let scannerCode: String?
    let isHidden: Bool

    init(_ list: PersonList) {
        name = list.name
        isAutomatic = list.isAutomatic
        scannerCode = list.scannerCode
        isHidden = list.isHidden
    }

    var hasOwnSymbols: Bool { !isAutomatic && scannerCode == nil }
}

/// A list with its stamps: one for the name and whether it is hidden, one for the order, one for the sorting, one for each symbol.
///
/// The mark of a deleted list still holds what was in it. When the other Mac changed the list later, it is there again, and
/// whole, whichever files come first.
struct ListRecord: Sendable, Hashable {
    var head: Stamped<ListHead>
    var order: Stamped<[String]>
    var sorting: Stamped<ListSorting?>
    /// `false`: taken out of the list.
    var symbols: [String: Stamped<Bool>]
    var deletion: ChangeStamp?
    /// Only while a file is read.
    var unreadableSymbols = 0

    init(head: Stamped<ListHead>, order: Stamped<[String]>, sorting: Stamped<ListSorting?>, symbols: [String: Stamped<Bool>], deletion: ChangeStamp?) {
        self.head = head
        self.order = order
        self.sorting = sorting
        self.symbols = symbols
        self.deletion = deletion
    }

    init(_ list: PersonList, stamp: ChangeStamp?) {
        head = Stamped(ListHead(list), stamp)
        let given = list.symbols.withoutRepetition
        order = Stamped(given, stamp)
        sorting = Stamped(list.sorting, list.sorting == nil ? nil : stamp)
        symbols = head.value.hasOwnSymbols ? Dictionary(uniqueKeysWithValues: given.map { ($0, Stamped(true, stamp)) }) : [:]
    }

    /// The last change of the list and its symbols. How it is sorted is no change that brings a deleted list back.
    var lastChange: ChangeStamp? { newest([head.stamp, order.stamp] + symbols.values.map(\.stamp)) }

    var isThere: Bool { !isOlder(lastChange, deletion) }

    var members: [String] {
        head.value.hasOwnSymbols ? arranged(symbols.filter(\.value.value).mapValues(\.stamp), by: order.value) : order.value
    }

    func list(id: String) -> PersonList {
        PersonList(
            id: id, name: head.value.name, symbols: members, isAutomatic: head.value.isAutomatic, scannerCode: head.value.scannerCode,
            isHidden: head.value.isHidden, sorting: sorting.value
        )
    }

    func changed(to list: PersonList, at now: Date, on mac: MacNumber) -> ListRecord {
        var next = self
        let newHead = ListHead(list)
        if !isThere {
            // Made again after it was deleted, as by Undo.
            next.head = Stamped(newHead, .next(after: newest([head.stamp, deletion]), at: now, on: mac))
        } else if head.value != newHead {
            next.head = head.changed(to: newHead, at: now, on: mac)
        }
        if sorting.value != list.sorting { next.sorting = sorting.changed(to: list.sorting, at: now, on: mac) }
        let given = list.symbols.withoutRepetition
        if newHead.hasOwnSymbols {
            for symbol in given where symbols[symbol]?.value != true {
                next.symbols[symbol] = (symbols[symbol] ?? Stamped(false)).changed(to: true, at: now, on: mac)
            }
            let wanted = Set(given)
            for (symbol, isIn) in symbols where isIn.value && !wanted.contains(symbol) {
                next.symbols[symbol] = isIn.changed(to: false, at: now, on: mac)
            }
        }
        if next.members != given { next.order = order.changed(to: given, at: now, on: mac) }
        return next
    }

    func joined(with other: ListRecord) -> ListRecord {
        ListRecord(
            head: head.joined(with: other.head), order: order.joined(with: other.order), sorting: sorting.joined(with: other.sorting),
            symbols: symbols.merging(other.symbols) { $0.joined(with: $1) }, deletion: newest([deletion, other.deletion])
        )
    }

    /// `nil` when the list itself is one of the old marks.
    func withoutMarks(before limit: ChangeStamp) -> ListRecord? {
        var next = self
        if let deletion, deletion < limit {
            guard isThere else { return nil }
            next.deletion = nil
        }
        next.symbols = symbols.filter { $0.value.value || !isOlder($0.value.stamp, limit) }
        return next
    }
}
