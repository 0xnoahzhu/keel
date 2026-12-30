import Foundation
import KeelDomain

// The stores of Keel and `PersonData`, in both directions (`docs/dev/reports/A56.md`).

// MARK: - Settings

extension KeelSettings {
    /// What goes along to another Mac. The lock, the connection, the data budget and the last page are not in it.
    public var personSettings: [PersonSetting: SettingValue] {
        var values: [PersonSetting: SettingValue] = [
            .theme: .text(theme.rawValue), .launchPage: .text(launchPage.rawValue), .language: .text(language.rawValue),
            .timeZone: .text(timeZone.rawValue), .timeFormat: .text(timeFormat.rawValue),
            .candleStyle: .text(candleStyle.rawValue), .riseAndFall: .text(riseAndFall.rawValue),
            .showsMarketStrip: .flag(showMarketStrip), .showsMarketStripCharts: .flag(showMarketStripMiniChart),
            .marketStripSymbols: .texts(marketStripSymbols),
            .tradingHours: .text(defaultTradingHours.rawValue), .quantityMode: .text(defaultQuantityMode.rawValue),
            .timeInForce: .text(defaultTimeInForce.rawValue), .orderWording: .text(orderWording.rawValue),
            .attachesBracket: .flag(attachBracketByDefault), .bracketStopDistance: .text(defaultBracketStopDistance),
            .bracketTargetDistance: .text(defaultBracketTargetDistance), .bracketStopType: .text(defaultBracketStopType.rawValue),
            .notifiesInMacOS: .flag(enableMacOSNotifications), .notificationDays: .number(Double(notificationRetentionDays)),
            .hidesBalancesInNotifications: .flag(hideBalancesInNotifications),
            .showsSidebar: .flag(showSidebar), .showsReplayBar: .flag(showReplayBar), .showsTradeDetails: .flag(showTradeDetails),
            .showsVolumeProfile: .flag(showVolumeProfile), .showsMovingAverages: .flag(showMovingAverages),
            .portfolioColumns: .texts(portfolioColumnLayout.visibleColumns.map(\.rawValue)),
            .portfolioColumnWidths: .table(Dictionary(uniqueKeysWithValues: portfolioColumnLayout.customWidths.map { ($0.key.rawValue, .number($0.value)) })),
            .portfolioColumnsLeaveRoom: .flag(portfolioColumnLayout.leavesRoom)
        ]
        for (setting, kind) in Self.channelSettings {
            let flags = channels(for: kind)
            values[setting] = .table(["inKeel": .flag(flags.inKeel), "macOS": .flag(flags.macOS), "sound": .flag(flags.sound)])
        }
        let alerts = alertConfiguration
        values[.alertRepeat] = .text(alerts.defaultRepeatRule.rawValue)
        values[.alertHours] = .texts(alerts.defaultHours.personTexts)
        values[.alertQuietMinutes] = .number(Double(alerts.defaultQuietMinutes))
        values[.alertsHideTextWhileLocked] = .flag(alerts.redactLockedNotifications)
        values[.alertsHideBalances] = .flag(alerts.redactBalancesInNotifications)
        values[.alertsOnIndexes] = .flag(alerts.allowIndexAlerts)
        values[.alertsPassFocus] = .flag(alerts.letAlertsThroughFocus)
        values[.alertsFindMissed] = .flag(alerts.scanMissedWhileClosed)
        values[.alertsPerMinute] = .number(Double(alerts.coalesceLimitPerMinute))
        return values
    }

    public var personData: PersonData { PersonData(settings: personSettings, riskPerTrade: personRisks) }

    var personRisks: [RiskPerTrade] {
        riskPerTradeByAccount.map { RiskPerTrade(account: $0.key, amount: $0.value) }.sorted { $0.account < $1.account }
    }

    /// Takes over what this Keel knows. A choice of a later one leaves the setting as it is.
    mutating func take(_ values: [PersonSetting: SettingValue], risks: [RiskPerTrade]) {
        func flag(_ setting: PersonSetting, _ path: WritableKeyPath<KeelSettings, Bool>) {
            if case .flag(let flag)? = values[setting] { self[keyPath: path] = flag }
        }
        func number(_ setting: PersonSetting, _ path: WritableKeyPath<KeelSettings, Int>, in range: ClosedRange<Int>) {
            if let number = values[setting]?.wholeNumber, range.contains(number) { self[keyPath: path] = number }
        }
        func choice<Choice: RawRepresentable<String>>(_ setting: PersonSetting, _ path: WritableKeyPath<KeelSettings, Choice>) {
            if case .text(let name)? = values[setting], let choice = Choice(rawValue: name) { self[keyPath: path] = choice }
        }
        func text(_ setting: PersonSetting, _ path: WritableKeyPath<KeelSettings, String>) {
            if case .text(let text)? = values[setting], !text.isEmpty { self[keyPath: path] = text }
        }
        choice(.theme, \.theme)
        choice(.launchPage, \.launchPage)
        choice(.language, \.language)
        choice(.timeZone, \.timeZone)
        choice(.timeFormat, \.timeFormat)
        choice(.candleStyle, \.candleStyle)
        choice(.riseAndFall, \.riseAndFall)
        flag(.showsMarketStrip, \.showMarketStrip)
        flag(.showsMarketStripCharts, \.showMarketStripMiniChart)
        if let symbols = values[.marketStripSymbols]?.texts { marketStripSymbols = Self.sanitizeMarketStripSymbols(symbols) }
        choice(.tradingHours, \.defaultTradingHours)
        choice(.quantityMode, \.defaultQuantityMode)
        choice(.timeInForce, \.defaultTimeInForce)
        choice(.orderWording, \.orderWording)
        flag(.attachesBracket, \.attachBracketByDefault)
        text(.bracketStopDistance, \.defaultBracketStopDistance)
        text(.bracketTargetDistance, \.defaultBracketTargetDistance)
        choice(.bracketStopType, \.defaultBracketStopType)
        flag(.notifiesInMacOS, \.enableMacOSNotifications)
        number(.notificationDays, \.notificationRetentionDays, in: 1...3_650)
        flag(.hidesBalancesInNotifications, \.hideBalancesInNotifications)
        flag(.showsSidebar, \.showSidebar)
        flag(.showsReplayBar, \.showReplayBar)
        flag(.showsTradeDetails, \.showTradeDetails)
        flag(.showsVolumeProfile, \.showVolumeProfile)
        flag(.showsMovingAverages, \.showMovingAverages)

        var channels = notificationChannels
        for (setting, kind) in Self.channelSettings {
            guard case .table(let table)? = values[setting], case .flag(let inKeel)? = table["inKeel"],
                  case .flag(let macOS)? = table["macOS"], case .flag(let sound)? = table["sound"] else { continue }
            channels[kind] = NotificationChannelFlags(inKeel: inKeel, macOS: macOS, sound: sound)
        }
        notificationChannels = Self.normalizedNotificationChannels(channels)

        let columns = values[.portfolioColumns]?.texts?.compactMap(PortfolioColumnId.init(rawValue:)) ?? portfolioColumnLayout.visibleColumns
        let widths = values[.portfolioColumnWidths]?.numbersByName.map { table in
            Dictionary(uniqueKeysWithValues: table.compactMap { name, width in PortfolioColumnId(rawValue: name).map { ($0, width) } })
        } ?? portfolioColumnLayout.customWidths
        let leavesRoom: Bool
        if case .flag(let flag)? = values[.portfolioColumnsLeaveRoom] {
            leavesRoom = flag
        } else if values[.portfolioColumnWidths] != nil {
            leavesRoom = false
        } else {
            leavesRoom = portfolioColumnLayout.leavesRoom
        }
        portfolioColumnLayout = PortfolioColumnLayout(visibleColumns: columns, customWidths: widths, leavesRoom: leavesRoom)

        if case .text(let name)? = values[.alertRepeat], let rule = AlertRepeatRule(rawValue: name) { alertConfiguration.defaultRepeatRule = rule }
        if let hours = values[.alertHours]?.texts.flatMap(AlertHoursChoice.init(personTexts:)) { alertConfiguration.defaultHours = hours }
        number(.alertQuietMinutes, \.alertConfiguration.defaultQuietMinutes, in: 0...1_440)
        flag(.alertsHideTextWhileLocked, \.alertConfiguration.redactLockedNotifications)
        flag(.alertsHideBalances, \.alertConfiguration.redactBalancesInNotifications)
        flag(.alertsOnIndexes, \.alertConfiguration.allowIndexAlerts)
        flag(.alertsPassFocus, \.alertConfiguration.letAlertsThroughFocus)
        flag(.alertsFindMissed, \.alertConfiguration.scanMissedWhileClosed)
        number(.alertsPerMinute, \.alertConfiguration.coalesceLimitPerMinute, in: 1...1_000)

        riskPerTradeByAccount = Dictionary(risks.map { ($0.account, $0.amount) }) { first, _ in first }
    }

    private static let channelSettings: [(PersonSetting, NotificationPreferenceKind)] = [
        (.notifyFills, .fill), (.notifyOrders, .order), (.notifyRejections, .reject), (.notifyPriceAlerts, .priceAlert),
        (.notifyOptionRisk, .optionRisk), (.notifyConnection, .connection), (.notifySystem, .systemNotice), (.notifyMargin, .marginWarning)
    ]
}

extension SettingValue {
    public var texts: [String]? {
        guard case .list(let values) = self else { return nil }
        return values.compactMap { if case .text(let text) = $0 { text } else { nil } }
    }

    public var wholeNumber: Int? {
        guard case .number(let number) = self, number.isFinite, abs(number) < 1e9 else { return nil }
        return Int(number.rounded())
    }

    public var numbersByName: [String: Double]? {
        guard case .table(let table) = self else { return nil }
        return table.compactMapValues { if case .number(let number) = $0, number.isFinite { number } else { nil } }
    }
}

private extension AlertHoursChoice {
    /// The choice first, then the sessions that the person has picked.
    var personTexts: [String] {
        guard case .custom(let sessions) = self else { return [id] }
        return [id] + sessions.map(\.rawValue).sorted()
    }

    init?(personTexts: [String]) {
        if let known = Self.standardChoices.first(where: { $0.id == personTexts.first }) {
            self = known
        } else {
            let sessions = Set(personTexts.dropFirst().compactMap(SessionKind.init(rawValue:)))
            guard personTexts.first == "custom", !sessions.isEmpty else { return nil }
            self = .custom(sessions)
        }
    }
}

// MARK: - Lists

extension WatchlistWorkspaceSnapshot {
    public var personData: PersonData { PersonData(lists: personLists, settings: personSettings) }

    var personLists: [PersonList] {
        lists.map { list in
            let sort = sortByListId[list.id]
            return PersonList(
                id: list.id, name: list.name, symbols: list.isAutomatic ? list.customSymbolOrder ?? [] : list.symbols,
                isAutomatic: list.isAutomatic, scannerCode: list.scannerCode, isHidden: list.isHidden,
                sorting: sort.flatMap { $0.field == .myOrder ? nil : ListSorting(field: $0.field.rawValue, isAscending: $0.ascending) }
            )
        }
    }

    public var personSettings: [PersonSetting: SettingValue] {
        [
            .listColumns: .texts(columnLayout.columns.map(\.rawValue)),
            .listColumnWidths: .table(Dictionary(uniqueKeysWithValues: columnLayout.customWidths.map { ($0.key.rawValue, .number(Double($0.value))) }))
        ]
    }

    /// The same workspace with these lists. What IB or Keel fills keeps the symbols that it has here.
    func taking(_ people: [PersonList], _ values: [PersonSetting: SettingValue]) -> WatchlistWorkspaceSnapshot {
        let old = Dictionary(uniqueKeysWithValues: lists.map { ($0.id, $0) })
        let next = people.map { list in
            WatchlistSet(
                id: list.id, name: list.name,
                symbols: list.isAutomatic || list.scannerCode != nil ? old[list.id]?.symbols ?? [] : list.symbols,
                isAutomatic: list.isAutomatic, isHidden: list.isHidden, scannerCode: list.scannerCode,
                customSymbolOrder: list.isAutomatic ? list.symbols : nil
            )
        }
        var sorting: [String: WatchlistSortState] = [:]
        for list in people {
            if let sort = list.sorting, let field = WatchlistSortField(rawValue: sort.field) {
                sorting[list.id] = WatchlistSortState(field: field, ascending: sort.isAscending)
            }
        }
        let columns = values[.listColumns]?.texts?.compactMap(WatchlistColumnId.init(rawValue:)) ?? columnLayout.columns
        let widths = values[.listColumnWidths]?.numbersByName.map { table in
            Dictionary(uniqueKeysWithValues: table.compactMap { name, width in
                WatchlistColumnId(rawValue: name).map { ($0, Int(min(max(width, 0), 9_999))) }
            })
        } ?? columnLayout.customWidths
        return WatchlistWorkspaceSnapshot(
            schemaVersion: schemaVersion, lists: next, selectedListId: selectedListId, sortByListId: sorting,
            columnLayout: WatchlistColumnLayout(columns: columns, customWidths: widths), nextListSequence: nextListSequence
        )
    }
}

// MARK: - Lock screen stocks

extension LockSymbolEntry {
    public var lockStock: LockStock {
        LockStock(symbol: symbol, name: name, primaryExchange: primaryExchange, isETF: kind == .etf, conId: conId)
    }

    init(_ stock: LockStock) throws(StorageError) {
        try self.init(
            symbol: stock.symbol, name: stock.name, primaryExchange: stock.primaryExchange, kind: stock.isETF ? .etf : .stock,
            conId: stock.conId, isBuiltIn: false
        )
    }
}
