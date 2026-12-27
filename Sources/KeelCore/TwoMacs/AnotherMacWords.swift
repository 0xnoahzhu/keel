import Foundation
import KeelDomain
import KeelStorage

/// The window `Import from Another Mac`: a row for each kind of thing, in words while it is little and in numbers when it is much.
public struct ImportFromMacViewModel: Sendable, Hashable {
    public struct Row: Sendable, Hashable, Identifiable {
        public let id: String
        public let title: String
        /// `1 change`, `7 new`, `Same as here`.
        public let status: String
        public let text: String
        public let isSame: Bool
    }

    public let title: String
    public let subtitle: String
    public let rows: [Row]
    /// Below the rows: that nothing is new, or that something was left out.
    public let remark: String?
    public let problem: String?
    public let canImport: Bool
    public let isWorking: Bool
}

public struct ExportForMacViewModel: Sendable, Hashable {
    public let fileName: String
    /// `6 lists · 3 alerts · 92 imported trades · settings and layouts`
    public let contents: String
    /// That the alerts of the simulated market stay here.
    public let remark: String?
    public let problem: String?
    public let isWorking: Bool
}

extension AnotherMac {
    public func exportViewModel(in store: KeelStore) -> ExportForMacViewModel {
        let words = AnotherMacWords(store: store)
        return ExportForMacViewModel(
            fileName: fileName,
            contents: contents.map(words.contents) ?? (problem == nil ? store.localizer.string("mac.export.counting") : ""),
            remark: store.hasAlertsOfItsOwn && !store.alertEngineState.rules.isEmpty ? store.localizer.string("markets.export.alerts") : nil,
            problem: problem.map(words.problem), isWorking: isWorking
        )
    }

    public func importViewModel(in store: KeelStore) -> ImportFromMacViewModel {
        AnotherMacWords(store: store).window(incoming, problem: problem, isWorking: isWorking)
    }
}

@MainActor
struct AnotherMacWords {
    /// More things than these are counted and not named.
    static let namedAtMost = 3

    private let localizer: Localizer
    private let engine: EngineText
    private let days: WorkspaceDayNames
    private let now: Date
    private let shownPositions: [Position]
    private let shownAccount: AccountNumber?
    /// The account of the simulated market, which is called DEMO, as everywhere.
    private let demoAccount: AccountNumber?
    /// The simulated market is open: the alerts of the file are for IB Gateway.
    private let bringsAlertsForLater: Bool

    init(store: KeelStore) {
        localizer = store.localizer
        engine = store.engineText
        days = WorkspaceDayNames(language: store.localizer.language)
        now = store.clock.now
        shownPositions = store.livePositions
        shownAccount = store.shownAccount
        demoAccount = store.isDemo ? store.shownAccount : nil
        bringsAlertsForLater = store.hasAlertsOfItsOwn
    }

    func name(of account: AccountNumber) -> String {
        account == demoAccount ? localizer.string("toolbar.demo") : PhraseBook(localizer: localizer).accountName(account)
    }

    private func count(_ number: Int, _ key: String) -> String {
        number == 1 && localizer.hasKey(key + ".one") ? localizer.string(key + ".one") : localizer.format(key, KeelFormat.integer(number))
    }

    private func sentences(_ parts: [String?]) -> String {
        parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: localizer.language == .english ? " " : "")
    }

    private func names(_ names: [String]) -> String { names.joined(separator: localizer.string("mac.comma")) }

    // MARK: Export

    func fileName(at date: Date) -> String {
        let day = EasternWallTime(date: date).calendarDate
        return localizer.format("mac.export.file", days.date(day), String(day.year)) + ".\(AnotherMac.fileExtension)"
    }

    func contents(_ contents: AnotherMac.Contents) -> String {
        [
            contents.lists == 0 ? nil : count(contents.lists, "mac.count.list"),
            contents.alerts == 0 ? nil : count(contents.alerts, "mac.count.alert"),
            contents.trades == 0 ? nil : count(contents.trades, "mac.count.imported"),
            localizer.string("mac.export.settings")
        ].compactMap(\.self).joined(separator: " \u{00B7} ")
    }

    func problem(_ problem: AnotherMacProblem) -> String {
        switch problem {
        case .refused(.notKeel): localizer.string("mac.problem.notKeel")
        case .refused(.damaged): localizer.string("mac.problem.damaged")
        case .refused(.newerForm): localizer.string("mac.problem.newer")
        case .unreadable: localizer.string("mac.problem.unreadable")
        case .ownFile(let name): localizer.format("mac.problem.ownFile", name)
        case .history: localizer.string("mac.problem.history")
        case .notWritten: localizer.string("mac.problem.notWritten")
        }
    }

    // MARK: The window of an import

    func window(_ incoming: AnotherMac.Incoming?, problem: AnotherMacProblem?, isWorking: Bool) -> ImportFromMacViewModel {
        guard let incoming else {
            return ImportFromMacViewModel(
                title: localizer.string("mac.import.title.any"), subtitle: problem == nil ? localizer.string("mac.import.reading") : "", rows: [],
                remark: nil, problem: problem.map(self.problem), canImport: false, isWorking: isWorking
            )
        }
        let news = incoming.news, wall = EasternWallTime(date: incoming.file.savedAt)
        let saved = days.weekdayAndDate(wall.calendarDate) + localizer.string("ticket.sentence.separator") + localizer.format("ticket.when.time", KeelFormat.timeOfDay(minute: wall.minuteOfDay))
        let leftOut = incoming.file.leftOut.values.reduce(0, +)
        let remarks = [
            news.isNothingNew ? localizer.string(news.staying.isEmpty ? "mac.import.none" : "mac.import.older") : nil,
            leftOut == 0 ? nil : count(leftOut, "mac.import.leftOut")
        ]
        let name = incoming.file.macName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ImportFromMacViewModel(
            title: name.isEmpty ? localizer.string("mac.import.title.any") : localizer.format("mac.import.title", String(name.prefix(60))),
            subtitle: sentences([
                localizer.format("mac.import.saved", saved) + (incoming.isFromThisMac ? localizer.string("mac.stop") : ""),
                incoming.isFromThisMac ? localizer.string("mac.import.thisMac") : nil
            ]),
            rows: [lists(news), alerts(news), trades(news), settings(news)],
            remark: remarks.contains { $0 != nil } ? sentences(remarks) : nil,
            problem: problem.map(self.problem), canImport: !news.isNothingNew && !isWorking, isWorking: isWorking
        )
    }

    private func row(_ id: String, _ status: String?, _ text: String) -> ImportFromMacViewModel.Row {
        ImportFromMacViewModel.Row(
            id: id, title: localizer.string("mac.import.\(id)"), status: status ?? localizer.string("mac.import.same"), text: text, isSame: status == nil
        )
    }

    /// `3 new`, or `4 changes` when not everything is new.
    private func status(new: Int, changes: Int) -> String? {
        guard new + changes > 0 else { return nil }
        return changes == 0 ? localizer.format("mac.count.new", KeelFormat.integer(new)) : count(new + changes, "mac.count.change")
    }

    private func lists(_ news: JoinNews) -> ImportFromMacViewModel.Row {
        var told: [String] = [], new = 0, changes = 0, added = 0, removed = 0
        for change in news.lists {
            let name = listName(change.thing)
            switch change {
            case .new:
                new += 1
                told.append(localizer.format("mac.list.new", name))
            case .deleted:
                changes += 1
                told.append(localizer.format("mac.list.deleted", name))
            case .changed:
                changes += 1
                let before = told.count
                if case .changed(let old, _) = change, change.formerName != nil { told.append(localizer.format("mac.list.renamed", listName(old), name)) }
                if !change.addedSymbols.isEmpty {
                    added += change.addedSymbols.count
                    told.append(localizer.format(change.addedSymbols.count == 1 ? "mac.list.added.one" : "mac.list.added", names(change.addedSymbols), name))
                }
                if !change.removedSymbols.isEmpty {
                    removed += change.removedSymbols.count
                    told.append(localizer.format(change.removedSymbols.count == 1 ? "mac.list.removed.one" : "mac.list.removed", names(change.removedSymbols), name))
                }
                if told.count == before { told.append(localizer.format("mac.list.changed", name)) }
            }
        }
        if news.isListOrderNew {
            changes += 1
            told.append(localizer.string("mac.list.order"))
        }
        let isLittle = told.count <= Self.namedAtMost && added + removed <= 8
        let staying = stays(news.staying.compactMap { thing -> (String, Bool)? in
            switch thing {
            case .list(let list): (listName(list), false)
            case .deletedList(let list): (listName(list), true)
            case .deletedSymbol(let symbol, let list): ("\(symbol) \u{00B7} \(listName(list))", true)
            default: nil
            }
        }, key: "mac.count.list", deletedKey: "mac.count.entry")
        let sum = added + removed == 0 ? nil : localizer.format("mac.list.sum", count(added, "mac.count.symbol"), count(removed, "mac.count.symbol"))
        return row("lists", status(new: new, changes: changes), sentences((isLittle ? told : [sum]) + [staying]))
    }

    /// As the sidebar says it: what Keel brings along or fills itself is in the language of the person.
    private func listName(_ list: PersonList) -> String {
        WatchlistSet(
            id: list.id, name: list.name, symbols: [], isAutomatic: list.isAutomatic, isHidden: list.isHidden, scannerCode: list.scannerCode,
            customSymbolOrder: nil
        ).localizedDisplayName(using: localizer)
    }

    /// What is newer here: named while it is little.
    private func stays(_ things: [(name: String, isDeleted: Bool)], key: String, deletedKey: String) -> String? {
        guard !things.isEmpty else { return nil }
        // Several settings can have one name, as `charts`.
        var names: [(name: String, isDeleted: Bool)] = []
        for thing in things where !names.contains(where: { $0 == thing }) { names.append(thing) }
        guard names.count > 2 else {
            return sentences(names.map { localizer.format($0.isDeleted ? "mac.stays.deleted" : "mac.stays", $0.name) })
        }
        let deleted = things.count(where: \.isDeleted), newer = things.count - deleted
        return sentences([
            newer == 0 ? nil : localizer.format(newer == 1 ? "mac.stays.many.one" : "mac.stays.many", count(newer, key)),
            deleted == 0 ? nil : localizer.format(deleted == 1 ? "mac.stays.deleted.many.one" : "mac.stays.deleted.many", count(deleted, deletedKey))
        ])
    }

    /// The name of a part of Settings, at the beginning of a sentence.
    private func areaAtStart(_ setting: PersonSetting) -> String {
        let name = localizer.string("mac.area.\(setting.areaKey)")
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    private func alerts(_ news: JoinNews) -> ImportFromMacViewModel.Row {
        var told: [String] = [], new = 0, changed = 0, deleted = 0
        for change in news.alerts {
            let name = sentence(change.thing)
            switch change {
            case .new(let alert):
                new += 1
                told.append(waits(alert) ? localizer.format("mac.alert.waits", name) : name + localizer.string("mac.stop"))
            case .changed(let old, let alert):
                changed += 1
                told.append(localizer.format(old.isOn == alert.isOn ? "mac.alert.changed" : alert.isOn ? "mac.alert.on" : "mac.alert.off", name))
            case .deleted:
                deleted += 1
                told.append(localizer.format("mac.alert.deleted", name))
            }
        }
        let staying = stays(news.staying.compactMap { thing -> (String, Bool)? in
            switch thing {
            case .alert(let alert): (sentence(alert), false)
            case .deletedAlert(let alert): (sentence(alert), true)
            default: nil
            }
        }, key: "mac.count.alert", deletedKey: "mac.count.alert")
        let numbers = [new, changed, deleted].map(KeelFormat.integer)
        let sum = changed + deleted == 0 ? nil : localizer.format("mac.alert.sum", numbers[0], numbers[1], numbers[2])
        return row("alerts", status(new: new, changes: changed + deleted), sentences(
            (told.count <= Self.namedAtMost ? told : [sum]) + [bringsAlertsForLater && new + changed > 0 ? localizer.string("markets.import.alerts") : nil, staying]
        ))
    }

    private func sentence(_ alert: PersonAlert) -> String {
        if let rule = alert.ruleToRead(now: now) { return engine.alertSentence(rule) }
        return alert.instrument.map { localizer.format("mac.alert.unknown", $0.symbol) } ?? localizer.string("mac.alert.account")
    }

    private func waits(_ alert: PersonAlert) -> Bool {
        guard alert.needsPosition, let instrument = alert.instrument else { return false }
        return bringsAlertsForLater || alert.account != shownAccount || !shownPositions.contains { PersonAlert.Instrument($0.contract).isSame(as: instrument) }
    }

    private func trades(_ news: JoinNews) -> ImportFromMacViewModel.Row {
        let accounts = news.trades.filter { !$0.isNothingNew }
        let new = accounts.map(\.new).reduce(0, +), other = accounts.map { $0.changed + $0.takenOut }.reduce(0, +)
        let told = accounts.map { trade -> String in
            let account = name(of: trade.account)
            return sentences([
                accounts.count > 1 && trade.new > 0
                    ? localizer.format("mac.trades.forNew", account, KeelFormat.integer(trade.new)) : localizer.format("mac.trades.for", account),
                trade.alreadyThere == 0 ? nil : count(trade.alreadyThere, "mac.trades.here"),
                trade.changed == 0 ? nil : count(trade.changed, "mac.trades.changed"),
                trade.takenOut == 0 ? nil : count(trade.takenOut, "mac.trades.gone")
            ])
        }
        return row("trades", new > 0 ? localizer.format("mac.count.new", KeelFormat.integer(new)) : status(new: 0, changes: other), sentences(told))
    }

    private func settings(_ news: JoinNews) -> ImportFromMacViewModel.Row {
        var told: [String?] = []
        let added = news.lockStocks.compactMap { if case .new(let stock) = $0 { stock.symbol } else { nil } }
        let removed = news.lockStocks.compactMap { if case .deleted(let stock) = $0 { stock.symbol } else { nil } }
        if !added.isEmpty { told.append(localizer.format(added.count == 1 ? "mac.set.stocks.added.one" : "mac.set.stocks.added", names(added))) }
        if !removed.isEmpty { told.append(localizer.format(removed.count == 1 ? "mac.set.stocks.removed.one" : "mac.set.stocks.removed", names(removed))) }
        if news.isLockOrderNew { told.append(localizer.string("mac.set.stocks.order")) }
        for change in news.riskPerTrade {
            told.append(localizer.format("mac.set.risk", name(of: change.thing.account), KeelFormat.decimal(change.thing.amount, decimals: 2)))
        }
        var areas: [String] = []
        for setting in news.settings + news.layouts where !areas.contains(setting.areaKey) { areas.append(setting.areaKey) }
        if !areas.isEmpty { told.append(localizer.format("mac.set.areas", names(areas.map { localizer.string("mac.area.\($0)") }))) }
        let changes = news.lockStocks.count + (news.isLockOrderNew ? 1 : 0) + news.riskPerTrade.count + news.settings.count + news.layouts.count
        let staying = stays(news.staying.compactMap { thing -> (String, Bool)? in
            switch thing {
            case .setting(let setting): (areaAtStart(setting), false)
            case .riskPerTrade(let risk): (name(of: risk.account), false)
            case .deletedLockStock(let stock): (stock.symbol, true)
            default: nil
            }
        }, key: "mac.count.setting", deletedKey: "mac.count.symbol")
        return row("settings", status(new: 0, changes: changes), sentences(told + [staying]))
    }

    // MARK: The line above the page

    func line(_ done: AnotherMac.Done) -> (title: String, text: String) {
        switch done.kind {
        case .saved(let file, let folder): return (localizer.string("mac.done.exported"), localizer.format("mac.done.saved", file, folder))
        case .shared: return (localizer.string("mac.done.exported"), localizer.string("mac.done.shared"))
        case .problem(let problem, let isUndo):
            return (localizer.string(isUndo ? "mac.done.undoFailed" : "mac.done.failed"), self.problem(problem))
        case .imported(let mac, let news):
            let newLists = news.lists.count { if case .new = $0 { true } else { false } }
            let symbols = news.lists.reduce(0) { if case .changed = $1 { $0 + $1.addedSymbols.count } else { $0 } }
            let newAlerts = news.alerts.count { if case .new = $0 { true } else { false } }
            let trades = news.trades.map(\.new).reduce(0, +)
            let new = [(newLists, "mac.count.list"), (symbols, "mac.count.symbol"), (newAlerts, "mac.count.alert"), (trades, "mac.count.trade")]
                .filter { $0.0 > 0 }.map { count($0.0, $0.1) }
            // Whatever is not simply new.
            let lists = news.lists.count {
                guard case .changed = $0 else { if case .deleted = $0 { return true } else { return false } }
                return $0.addedSymbols.isEmpty || !$0.removedSymbols.isEmpty || $0.formerName != nil
            }
            let others = lists + (news.isListOrderNew ? 1 : 0) + news.alerts.count - newAlerts + news.lockStocks.count + (news.isLockOrderNew ? 1 : 0)
                + news.settings.count + news.layouts.count + news.riskPerTrade.count + news.trades.map { $0.changed + $0.takenOut }.reduce(0, +)
            return (localizer.format("mac.done.imported", String(mac.prefix(60))), sentences([
                new.isEmpty ? nil : localizer.format("mac.done.new", names(new)),
                others == 0 ? nil : count(others, "mac.count.change") + localizer.string("mac.stop")
            ]))
        }
    }
}

private extension PersonSetting {
    /// The part of Settings or of the window it belongs to, as the import names it.
    var areaKey: String {
        switch self {
        case .theme, .candleStyle, .riseAndFall: "appearance"
        case .language: "language"
        case .showsMarketStrip, .showsMarketStripCharts, .marketStripSymbols: "strip"
        case .launchPage: "launch"
        case .tradingHours, .quantityMode, .timeInForce, .orderWording, .attachesBracket, .bracketStopDistance, .bracketTargetDistance, .bracketStopType:
            "trading"
        case .notifiesInMacOS, .notificationDays, .notifyFills, .notifyOrders, .notifyRejections, .notifyPriceAlerts, .notifyOptionRisk, .notifyConnection,
             .notifySystem, .notifyMargin, .hidesBalancesInNotifications:
            "notifications"
        case .alertRepeat, .alertHours, .alertQuietMinutes, .alertsHideTextWhileLocked, .alertsHideBalances, .alertsOnIndexes, .alertsPassFocus,
             .alertsFindMissed, .alertsPerMinute:
            "alerts"
        case .showsSidebar, .sidebarWidth, .portfolioView, .tradeView, .showsReplayBar, .showsTradeDetails, .tradeDetailHeight, .quickLookHintClosed: "window"
        case .listColumns, .listColumnWidths: "lists"
        case .portfolioColumns, .portfolioColumnWidths: "portfolio"
        case .chartMode, .pinnedIntervals, .showsExtendedHours, .showsVolume, .showsVolumeProfile, .showsMovingAverages, .movingAverages,
             .chartsInterval, .chartsRange, .chartsIntervalBySymbol, .chartsRangeBySymbol, .chartsSyncIntervals, .chartsSyncCrosshair,
             .chartsArrangement, .chartInterval, .chartRange, .orderChartInterval, .orderChartRange:
            "charts"
        case .chainColumns: "chain"
        }
    }
}
