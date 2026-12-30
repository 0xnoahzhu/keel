import Foundation

/// What belongs to the person and goes along to another Mac, as it is now (`FEATURE-SPEC.md` 9.9).
///
/// The types are of their own, so that what must stay on one Mac has no place in them: the lock and its PIN, the address of
/// IB Gateway, notices, orders, positions, places of windows, candles. Imported trades have their place in `MacFile`.
public struct PersonData: Sendable, Hashable {
    /// In the order of the person.
    public var lists: [PersonList]
    public var alerts: [PersonAlert]
    /// The ones the person added, in the order of the person.
    public var lockStocks: [LockStock]
    public var settings: [PersonSetting: SettingValue]
    public var riskPerTrade: [RiskPerTrade]

    public init(
        lists: [PersonList] = [],
        alerts: [PersonAlert] = [],
        lockStocks: [LockStock] = [],
        settings: [PersonSetting: SettingValue] = [:],
        riskPerTrade: [RiskPerTrade] = []
    ) {
        self.lists = lists
        self.alerts = alerts
        self.lockStocks = lockStocks
        self.settings = settings
        self.riskPerTrade = riskPerTrade
    }
}

/// How a list is sorted, by the name of the field; without one it stands in the order of the person.
public struct ListSorting: Sendable, Hashable, Codable {
    public let field: String
    public let isAscending: Bool

    public init(field: String, isAscending: Bool) {
        self.field = field
        self.isAscending = isAscending
    }
}

/// A list of symbols, which is a set of charts too.
public struct PersonList: Sendable, Hashable, Identifiable {
    /// Random, except for the lists that Keel brings along: those have the same one everywhere.
    public let id: String
    public var name: String
    /// Keel fills it (All, Held, With alerts).
    public var isAutomatic: Bool
    /// IB fills it.
    public var scannerCode: String?
    public var isHidden: Bool
    public var sorting: ListSorting?
    /// The symbols in the order of the person. An automatic list has only that order here, its members are not the person's.
    /// A list of a scanner has none.
    public var symbols: [String]

    public init(
        id: String,
        name: String,
        symbols: [String] = [],
        isAutomatic: Bool = false,
        scannerCode: String? = nil,
        isHidden: Bool = false,
        sorting: ListSorting? = nil
    ) {
        self.id = id
        self.name = name
        self.isAutomatic = isAutomatic
        self.scannerCode = isAutomatic ? nil : scannerCode
        self.isHidden = isHidden
        self.sorting = sorting
        self.symbols = self.scannerCode == nil ? symbols : []
    }
}

/// A stock that the person added to those of the lock screen.
public struct LockStock: PersonThing {
    public let symbol: String
    public let name: String
    public let primaryExchange: String
    public let isETF: Bool
    public let conId: Int?

    public init(symbol: String, name: String, primaryExchange: String, isETF: Bool = false, conId: Int? = nil) {
        self.symbol = symbol
        self.name = name
        self.primaryExchange = primaryExchange
        self.isETF = isETF
        self.conId = conId
    }

    public var key: String { symbol }
    public func saysTheSame(as other: LockStock) -> Bool { symbol == other.symbol }
}

/// The risk per trade that the person has set for an account, in dollars.
public struct RiskPerTrade: PersonThing {
    public let account: AccountNumber
    public let amount: Double

    public init(account: AccountNumber, amount: Double) {
        self.account = account
        self.amount = amount
    }

    public var key: String { account.text }
}

/// The value of a setting. A choice is its name in the settings of Keel, as a text.
public enum SettingValue: Sendable, Hashable, Codable {
    case flag(Bool)
    case number(Double)
    case text(String)
    indirect case list([SettingValue])
    indirect case table([String: SettingValue])

    public static func texts(_ texts: [String]) -> SettingValue { .list(texts.map(SettingValue.text)) }
    public static func numbers(_ numbers: [Double]) -> SettingValue { .list(numbers.map(SettingValue.number)) }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) {
            self = .flag(flag)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let text = try? container.decode(String.self) {
            self = .text(text)
        } else if let list = try? container.decode([SettingValue].self) {
            self = .list(list)
        } else {
            self = .table(try container.decode([String: SettingValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .flag(let flag): try container.encode(flag)
        case .number(let number): try container.encode(number)
        case .text(let text): try container.encode(text)
        case .list(let list): try container.encode(list)
        case .table(let table): try container.encode(table)
        }
    }

    indirect enum Form {
        case flag, number, text
        case list(Form)
        case table(Form)
    }

    func has(_ form: Form) -> Bool {
        switch (self, form) {
        case (.flag, .flag), (.text, .text): true
        case (.number(let number), .number): number.isFinite
        case (.list(let values), .list(let form)): values.allSatisfy { $0.has(form) }
        case (.table(let values), .table(let form)): values.values.allSatisfy { $0.has(form) }
        default: false
        }
    }
}

/// The settings and layouts that go along. A setting that is not named here stays on its Mac: those of the lock, of the
/// connection and of the data budget, the last page, the chosen list, the places of windows.
public enum PersonSetting: String, Sendable, Hashable, Codable, CaseIterable {
    // General
    case theme, launchPage, language, timeZone, timeFormat, candleStyle, riseAndFall
    case showsMarketStrip, showsMarketStripCharts, marketStripSymbols
    // Trading; the risk per trade has its place beside the settings, because each account has its own
    case tradingHours, quantityMode, timeInForce, orderWording
    case attachesBracket, bracketStopDistance, bracketTargetDistance, bracketStopType
    // Notifications: a table with the flags `inKeel`, `macOS` and `sound` for each kind
    case notifiesInMacOS, notificationDays
    case notifyFills, notifyOrders, notifyRejections, notifyPriceAlerts, notifyOptionRisk, notifyConnection, notifySystem, notifyMargin
    // Alerts
    case alertRepeat, alertHours, alertQuietMinutes, alertsHideTextWhileLocked, alertsHideBalances, alertsOnIndexes
    case alertsPassFocus, alertsFindMissed, alertsPerMinute
    case hidesBalancesInNotifications
    // Layouts
    case showsSidebar, sidebarWidth, listColumns, listColumnWidths
    case portfolioView, portfolioColumns, portfolioColumnWidths, portfolioColumnsLeaveRoom
    case tradeView, showsReplayBar, showsTradeDetails, tradeDetailHeight
    case chartMode, pinnedIntervals, showsVolume, showsVolumeProfile, showsMovingAverages, movingAverages
    case chartsInterval, chartsRange, chartsIntervalBySymbol, chartsRangeBySymbol, chartsSyncIntervals, chartsSyncCrosshair, chartsArrangement
    case quickLookHintClosed
    case chartInterval, chartRange, orderChartInterval, orderChartRange, chainColumns

    var form: SettingValue.Form {
        switch self {
        case .showsMarketStrip, .showsMarketStripCharts, .attachesBracket, .notifiesInMacOS, .alertsHideTextWhileLocked,
             .alertsHideBalances, .alertsOnIndexes, .alertsPassFocus, .alertsFindMissed, .hidesBalancesInNotifications, .showsSidebar,
             .showsReplayBar, .showsTradeDetails, .showsVolume, .showsVolumeProfile, .showsMovingAverages,
             .chartsSyncIntervals, .chartsSyncCrosshair, .quickLookHintClosed, .portfolioColumnsLeaveRoom:
            .flag
        case .notificationDays, .alertQuietMinutes, .alertsPerMinute, .sidebarWidth, .tradeDetailHeight:
            .number
        case .theme, .launchPage, .language, .timeZone, .timeFormat, .candleStyle, .riseAndFall, .tradingHours, .quantityMode, .timeInForce,
             .orderWording, .bracketStopDistance, .bracketTargetDistance, .bracketStopType, .alertRepeat, .portfolioView, .tradeView,
             .chartMode, .chartsInterval, .chartsRange, .chartsArrangement, .chartInterval, .chartRange, .orderChartInterval, .orderChartRange:
            .text
        // The choice first; with sessions that the person picked, their names behind it.
        case .alertHours, .marketStripSymbols, .listColumns, .portfolioColumns, .pinnedIntervals, .chainColumns:
            .list(.text)
        case .movingAverages:
            .list(.number)
        case .notifyFills, .notifyOrders, .notifyRejections, .notifyPriceAlerts, .notifyOptionRisk, .notifyConnection, .notifySystem,
             .notifyMargin:
            .table(.flag)
        case .listColumnWidths, .portfolioColumnWidths:
            .table(.number)
        case .chartsIntervalBySymbol, .chartsRangeBySymbol:
            .table(.text)
        }
    }

    /// Setting names written by earlier versions of Keel that no longer exist: ignored silently on read and omitted on write.
    static let retiredNames: Set<String> = ["textSize", "showsExtendedHours"]

    /// Whether `value` can be one of this setting. Whether Keel knows the choice that a text names, only its settings can say.
    public func accepts(_ value: SettingValue) -> Bool { value.has(form) }

    public var isLayout: Bool {
        switch self {
        case .showsSidebar, .sidebarWidth, .listColumns, .listColumnWidths, .portfolioView, .portfolioColumns, .portfolioColumnWidths,
             .portfolioColumnsLeaveRoom,
             .tradeView, .showsReplayBar, .showsTradeDetails, .tradeDetailHeight, .chartMode, .pinnedIntervals, .showsVolume,
             .showsVolumeProfile, .showsMovingAverages, .movingAverages, .chartsInterval, .chartsRange, .chartsIntervalBySymbol, .chartsRangeBySymbol,
             .chartsSyncIntervals, .chartsSyncCrosshair, .chartsArrangement, .quickLookHintClosed, .chartInterval, .chartRange,
             .orderChartInterval, .orderChartRange, .chainColumns:
            true
        default: false
        }
    }
}
