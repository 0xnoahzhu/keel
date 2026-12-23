import Foundation

extension PersonData {
    /// This data after the change that leads from `old` to `new`. Everything else in it stays.
    public func changed(as old: PersonData, _ new: PersonData) -> PersonData {
        PersonData(
            lists: moved(lists, as: old.lists, new.lists, key: \.id) { now, before, after in now.changed(as: before, after) },
            alerts: moved(alerts, as: old.alerts, new.alerts, key: \.id) { _, _, after in after },
            lockStocks: moved(lockStocks, as: old.lockStocks, new.lockStocks, key: \.symbol) { _, _, after in after },
            settings: settings.merging(new.settings.filter { old.settings[$0.key] != $0.value }) { $1 },
            riskPerTrade: moved(riskPerTrade, as: old.riskPerTrade, new.riskPerTrade, key: \.key) { _, _, after in after }
        )
    }
}

private extension PersonList {
    func changed(as old: PersonList, _ new: PersonList) -> PersonList {
        PersonList(
            id: id,
            name: old.name == new.name ? name : new.name,
            symbols: moved(symbols, as: old.symbols, new.symbols, key: \.self) { _, _, after in after },
            isAutomatic: new.isAutomatic,
            scannerCode: new.scannerCode,
            isHidden: old.isHidden == new.isHidden ? isHidden : new.isHidden,
            sorting: old.sorting == new.sorting ? sorting : new.sorting
        )
    }
}

/// `things` after the change from `old` to `new`.
private func moved<Thing: Hashable>(
    _ things: [Thing], as old: [Thing], _ new: [Thing], key: (Thing) -> String, change: (Thing, Thing, Thing) -> Thing
) -> [Thing] {
    guard old != new else { return things }
    let before = Dictionary(old.map { (key($0), $0) }) { first, _ in first }
    let after = Dictionary(new.map { (key($0), $0) }) { first, _ in first }
    var result = things.compactMap { thing -> Thing? in
        let name = key(thing)
        switch (before[name], after[name]) {
        case (let was?, let will?): return was == will ? thing : change(thing, was, will)
        case (_?, nil): return nil
        // It was here without the stores knowing it, and now they have one with the same name.
        case (nil, let will?): return will
        case (nil, nil): return thing
        }
    }
    // What is added stands behind the one it follows in `new`.
    var names = result.map(key)
    var there = Set(names)
    var former: String?
    for thing in new {
        let name = key(thing)
        if before[name] == nil, there.insert(name).inserted {
            let place = former.map { former in names.firstIndex(of: former).map { $0 + 1 } ?? names.count } ?? 0
            result.insert(thing, at: place)
            names.insert(name, at: place)
        }
        former = name
    }
    guard old.map(key).filter({ after[$0] != nil }) != new.map(key).filter({ before[$0] != nil }) else { return result }

    // The person has put them into another order: the places of those that `new` knows are filled anew.
    let byName = Dictionary(result.map { (key($0), $0) }) { first, _ in first }
    var next = new.map(key).filter(there.contains).makeIterator()
    return result.map { thing in after[key(thing)] == nil ? thing : next.next().flatMap { byName[$0] } ?? thing }
}
