import Foundation
import KeelDomain

/// The seven panes of the `Settings` auxiliary window (`⌘,`, `settings.js` `PANES`, `A192`).
public enum SettingsPane: String, Sendable, Hashable, Codable, CaseIterable {
    case general = "general"
    case trading = "trading"
    case notifications = "notifications"
    case privacyAndSecurity = "privacy"
    case connection = "connection"
    case dataBudget = "budget"
    case about = "about"

    /// Resolves canonical pane names as well as legacy `KG.SETTINGS` aliases (`"data"` -> `.dataBudget`, `"advanced"` -> `.connection`).
    public init?(resolving raw: String) {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "general": self = .general
        case "trading": self = .trading
        case "notifications": self = .notifications
        case "privacy", "privacyandsecurity": self = .privacyAndSecurity
        case "connection", "advanced": self = .connection
        case "budget", "data", "databudget": self = .dataBudget
        case "about": self = .about
        default: return nil
        }
    }

    public var title: String {
        switch self {
        case .general: return "General"
        case .trading: return "Trading"
        case .notifications: return "Notifications"
        case .privacyAndSecurity: return "Privacy and Security"
        case .connection: return "Connection"
        case .dataBudget: return "Data Budget"
        case .about: return "About"
        }
    }
}

/// Appearance theme choice (`Auto / Light / Dark`, `⇧⌘L`, `settings.js` line 87).
public enum AppearanceThemeChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case auto = "auto"
    case light = "light"
    case dark = "dark"

    public var label: String {
        switch self {
        case .auto: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// Startup page preference (`Portfolio` is the mandatory default, `FEATURE-SPEC.md` §2, §8).
public enum LaunchPageChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case portfolio = "portfolio"
    case trade = "trade"
    case lastPage = "last"

    public var label: String {
        switch self {
        case .portfolio: return "Portfolio"
        case .trade: return "Trade"
        case .lastPage: return "The last page"
        }
    }
}

/// Top-level workspace page remembered when `LaunchPageChoice.lastPage` is active.
public enum WorkspacePageId: String, Sendable, Hashable, Codable, CaseIterable {
    case portfolio
    case trade
    case charts
    case history
    case notifications
}

/// UI language choice: System, English, or Simplified Chinese (`RULES.md` Rule 16).
public enum AppLanguageChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case system = "system"
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    /// Supported explicit bundle `.lproj` localizations (Rule 16).
    public static let supportedBundleLanguages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    /// A code Keel does not have, such as one of the languages it once offered, follows macOS.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self).trimmingCharacters(in: .whitespacesAndNewlines)
        switch raw {
        case "en": self = .english
        case "zh", "zh-Hans", "zh_CN": self = .simplifiedChinese
        default: self = .system
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var nativeDisplayName: String {
        switch self {
        case .system: return "System"
        case .english: return "English"
        case .simplifiedChinese: return "\u{7B80}\u{4F53}\u{4E2D}\u{6587}"
        }
    }
}

/// Candlestick body style (`Hollow rising` vs `All filled`, `settings.js` line 91).
public enum CandleStyleChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case hollowRising = "hollow"
    case allFilled = "filled"

    public var label: String {
        switch self {
        case .hollowRising: return "Hollow rising"
        case .allFilled: return "All filled"
        }
    }
}

/// Gain / loss color polarity (`Green up` vs `Red up` / `ud-swap`, `settings.js` line 91).
public enum RiseAndFallColorChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case greenUp = "greenUp"
    case redUp = "redUp"

    public var label: String {
        switch self {
        case .greenUp: return "Green up"
        case .redUp: return "Red up"
        }
    }

    public var isSwapped: Bool { self == .redUp }
}

/// Order wording density in tables and summaries (`Long` vs `Short`, `settings.js` line 107).
public enum OrderWordingChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case long = "long"
    case short = "short"

    public var label: String {
        switch self {
        case .long: return "Long"
        case .short: return "Short"
        }
    }
}

/// Default attached bracket stop order type (`Stop` vs `Stop limit`, `settings.js` line 111).
public enum BracketStopTypeChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case stop = "STP"
    case stopLimit = "STP LMT"

    public var label: String {
        switch self {
        case .stop: return "Stop"
        case .stopLimit: return "Stop limit"
        }
    }
}

/// The 8 rows of `Settings › Notifications › Notify Me About` (`settings.js` `KINDS`).
public enum NotificationPreferenceKind: String, Sendable, Hashable, Codable, CaseIterable {
    case fill = "fill"
    case order = "order"
    case reject = "reject"
    case priceAlert = "price"
    case optionRisk = "opt"
    case connection = "conn"
    case systemNotice = "sys"
    case marginWarning = "margin"

    public var label: String {
        switch self {
        case .fill: return "Fills"
        case .order: return "Orders placed or changed"
        case .reject: return "Rejected orders"
        case .priceAlert: return "Price alerts"
        case .optionRisk: return "Option risk"
        case .connection: return "Connection"
        case .systemNotice: return "Keel and IB Gateway notices"
        case .marginWarning: return "IB margin warnings (IB\u{2019}s text shown as received)"
        }
    }

    public init(notificationKind: NotificationKind) {
        switch notificationKind {
        case .fill: self = .fill
        case .order: self = .order
        case .reject: self = .reject
        case .priceAlert: self = .priceAlert
        case .optionRisk: self = .optionRisk
        case .connection: self = .connection
        case .system: self = .systemNotice
        }
    }
}

/// Per-category delivery channels (`In Keel`, `macOS`, `Sound`) in `Settings › Notifications`.
/// Connection loss in-app notifications are permanently locked `true` (`"A lost connection is always shown in Keel."`).
public struct NotificationChannelFlags: Sendable, Hashable, Codable {
    public let inKeel: Bool
    public let macOS: Bool
    public let sound: Bool

    public init(inKeel: Bool, macOS: Bool, sound: Bool) {
        self.inKeel = inKeel
        self.macOS = macOS
        self.sound = sound
    }

    public static func defaults(for kind: NotificationPreferenceKind) -> NotificationChannelFlags {
        switch kind {
        case .fill, .reject, .priceAlert, .optionRisk, .connection, .marginWarning:
            return NotificationChannelFlags(inKeel: true, macOS: true, sound: true)
        // A bulletin of IBKR comes seldom and is about today: macOS tells it, without a sound (`A103`).
        case .systemNotice:
            return NotificationChannelFlags(inKeel: true, macOS: true, sound: false)
        case .order:
            return NotificationChannelFlags(inKeel: true, macOS: false, sound: false)
        }
    }
}

/// Authentication options for `Settings › Privacy and Security › Unlock with` (`LOCK-SPEC.md` §3).
public enum UnlockMethodChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case touchIDOrPIN = "touch"
    case pinOnly = "pin"

    public var label: String {
        switch self {
        case .touchIDOrPIN: return "Touch ID or PIN"
        case .pinOnly: return "PIN only"
        }
    }
}

/// Idle auto-lock timeout choice (`Settings › Privacy and Security › Lock automatically`, `settings.js` line 125).
public enum AutoLockTimeoutChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case minutes5 = "5"
    case minutes15 = "15"
    case minutes60 = "60"
    case never = "never"

    public var label: String {
        switch self {
        case .minutes5: return "After 5 minutes"
        case .minutes15: return "After 15 minutes"
        case .minutes60: return "After 60 minutes"
        case .never: return "Never"
        }
    }

    public var durationSeconds: TimeInterval? {
        switch self {
        case .minutes5: return 300
        case .minutes15: return 900
        case .minutes60: return 3_600
        case .never: return nil
        }
    }
}

/// Utilization threshold band for `Settings › Data Budget` meters (`settings.js` line 40).
public enum DataBudgetLevelBand: String, Sendable, Hashable, Codable, CaseIterable {
    case normal
    case warning
    case critical
}

/// IB Gateway shared line and pacing ceilings + active meter telemetry for `Settings › Data Budget` (`KD.BUDGET`).
public struct DataBudgetTelemetry: Sendable, Hashable, Codable {
    public static let defaultMarketDataLinesLimit = 100
    public static let defaultDepthLinesLimit = 3
    public static let defaultTickByTickStreamsLimit = 3
    public static let defaultScannersLimit = 10
    public static let defaultScannerRowsLimit = 50
    public static let defaultHistoryPer10MinLimit = 60
    public static let defaultAccountRefreshMinutes = 3

    public var marketDataLinesUsed: Int
    public var marketDataLinesLimit: Int
    public var depthLinesUsed: Int
    public var depthLinesLimit: Int
    public var tickByTickStreamsUsed: Int
    public var tickByTickStreamsLimit: Int
    public var scannersUsed: Int
    public var scannersLimit: Int
    public var historyRequestsLast10Min: Int
    public var historyRequestsPer10MinLimit: Int
    public var depthSubscribedSymbols: [String]

    public init(
        marketDataLinesUsed: Int = 0,
        marketDataLinesLimit: Int = Self.defaultMarketDataLinesLimit,
        depthLinesUsed: Int = 0,
        depthLinesLimit: Int = Self.defaultDepthLinesLimit,
        tickByTickStreamsUsed: Int = 0,
        tickByTickStreamsLimit: Int = Self.defaultTickByTickStreamsLimit,
        scannersUsed: Int = 0,
        scannersLimit: Int = Self.defaultScannersLimit,
        historyRequestsLast10Min: Int = 0,
        historyRequestsPer10MinLimit: Int = Self.defaultHistoryPer10MinLimit,
        depthSubscribedSymbols: [String] = []
    ) {
        self.marketDataLinesUsed = max(0, marketDataLinesUsed)
        self.marketDataLinesLimit = max(1, marketDataLinesLimit)
        self.depthLinesUsed = max(0, depthLinesUsed)
        self.depthLinesLimit = max(1, depthLinesLimit)
        self.tickByTickStreamsUsed = max(0, tickByTickStreamsUsed)
        self.tickByTickStreamsLimit = max(1, tickByTickStreamsLimit)
        self.scannersUsed = max(0, scannersUsed)
        self.scannersLimit = max(1, scannersLimit)
        self.historyRequestsLast10Min = max(0, historyRequestsLast10Min)
        self.historyRequestsPer10MinLimit = max(1, historyRequestsPer10MinLimit)
        var seenDepth = Set<String>()
        self.depthSubscribedSymbols = depthSubscribedSymbols.compactMap { raw in
            guard let sym = try? Contract.normalizeUSSymbol(raw), seenDepth.insert(sym).inserted else {
                return nil
            }
            return sym
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            marketDataLinesUsed: try container.decodeIfPresent(Int.self, forKey: .marketDataLinesUsed) ?? 0,
            marketDataLinesLimit: try container.decodeIfPresent(Int.self, forKey: .marketDataLinesLimit) ?? Self.defaultMarketDataLinesLimit,
            depthLinesUsed: try container.decodeIfPresent(Int.self, forKey: .depthLinesUsed) ?? 0,
            depthLinesLimit: try container.decodeIfPresent(Int.self, forKey: .depthLinesLimit) ?? Self.defaultDepthLinesLimit,
            tickByTickStreamsUsed: try container.decodeIfPresent(Int.self, forKey: .tickByTickStreamsUsed) ?? 0,
            tickByTickStreamsLimit: try container.decodeIfPresent(Int.self, forKey: .tickByTickStreamsLimit) ?? Self.defaultTickByTickStreamsLimit,
            scannersUsed: try container.decodeIfPresent(Int.self, forKey: .scannersUsed) ?? 0,
            scannersLimit: try container.decodeIfPresent(Int.self, forKey: .scannersLimit) ?? Self.defaultScannersLimit,
            historyRequestsLast10Min: try container.decodeIfPresent(Int.self, forKey: .historyRequestsLast10Min) ?? 0,
            historyRequestsPer10MinLimit: try container.decodeIfPresent(Int.self, forKey: .historyRequestsPer10MinLimit) ?? Self.defaultHistoryPer10MinLimit,
            depthSubscribedSymbols: try container.decodeIfPresent([String].self, forKey: .depthSubscribedSymbols) ?? []
        )
    }

    public static func band(used: Int, limit: Int) -> DataBudgetLevelBand {
        guard limit > 0 else { return .normal }
        let pct = min(100, Int((Double(max(0, used)) / Double(limit) * 100.0).rounded()))
        if pct >= 90 { return .critical }
        if pct >= 70 { return .warning }
        return .normal
    }
}

/// Complete 6-pane settings model persisted in `config/settings.json` (wiped to defaults on **Reset Keel** per `LOCK-SPEC.md` §5).
public struct KeelSettings: Sendable, Hashable, Codable {
    public static let defaultMarketStripSymbols: [String] = ["SPX", "NDX", "RUT", "VIX"]
    public static let maxMarketStripSymbols: Int = 8
    public static let mandatoryConfirmArmingDelaySeconds: Double = 0.6

    public var schemaVersion: Int

    // Pane 1: General
    public var theme: AppearanceThemeChoice
    public var launchPage: LaunchPageChoice
    public var lastVisitedPage: WorkspacePageId
    public var language: AppLanguageChoice
    public var timeZone: TimeZoneChoice
    public var timeFormat: TimeFormatChoice
    public var candleStyle: CandleStyleChoice
    public var riseAndFall: RiseAndFallColorChoice
    public var showMarketStrip: Bool
    public var showMarketStripMiniChart: Bool
    public var marketStripSymbols: [String]

    // Pane 2: Trading
    public var defaultTradingHours: TradingHoursChoice
    public var defaultQuantityMode: OrderSizeMode
    /// What the person risks on one trade, in US dollars, for each account (`FEATURE-SPEC.md` 9.8). Read it with `riskPerTrade(in:)`.
    public var riskPerTradeByAccount: [AccountNumber: Double]
    /// The one amount of before `A49`: it goes to the first account that connects.
    public var defaultRiskPerTradeUSD: Double?
    public var defaultTimeInForce: TimeInForce
    public var orderWording: OrderWordingChoice
    public var attachBracketByDefault: Bool
    public var defaultBracketStopDistance: String
    public var defaultBracketTargetDistance: String
    public var defaultBracketStopType: BracketStopTypeChoice

    // Pane 3: Notifications & Alert Engine Settings (`ANSWERS.md` Q2)
    public var enableMacOSNotifications: Bool
    public var notificationChannels: [NotificationPreferenceKind: NotificationChannelFlags]
    public var notificationRetentionDays: Int
    public var alertConfiguration: AlertEngineConfiguration

    // Pane 4: Privacy and Security
    public var unlockMethod: UnlockMethodChoice
    public var autoLockTimeout: AutoLockTimeoutChoice
    public var lockSoundEnabled: Bool
    /// Notifications of macOS name no balances and no positions.
    public var hideBalancesInNotifications: Bool

    // Pane 5: Connection (settings-only in simulated mode per `ANSWERS.md`)
    public var gatewayHost: String
    public var gatewayPort: Int
    public var gatewayClientId: Int
    public var autoReconnect: Bool

    // Pane 6 & Workspace UI State
    public var portfolioColumnLayout: PortfolioColumnLayout
    public var showSidebar: Bool
    public var showReplayBar: Bool
    public var showTradeDetails: Bool
    public var showVolumeProfile: Bool
    public var showMovingAverages: Bool
    public var pinnedChartIntervals: [BarInterval]
    /// The look of the last result card and what it showed (`A61`).
    public var cardChoices: CardChoices

    public init(
        schemaVersion: Int = 1,
        theme: AppearanceThemeChoice = .auto,
        launchPage: LaunchPageChoice = .portfolio,
        lastVisitedPage: WorkspacePageId = .portfolio,
        language: AppLanguageChoice = .system,
        timeZone: TimeZoneChoice = .newYork,
        timeFormat: TimeFormatChoice = .hour12,
        candleStyle: CandleStyleChoice = .hollowRising,
        riseAndFall: RiseAndFallColorChoice = .greenUp,
        showMarketStrip: Bool = true,
        showMarketStripMiniChart: Bool = false,
        marketStripSymbols: [String] = KeelSettings.defaultMarketStripSymbols,
        defaultTradingHours: TradingHoursChoice = .regular,
        defaultQuantityMode: OrderSizeMode = .shares,
        riskPerTradeByAccount: [AccountNumber: Double] = [:],
        defaultRiskPerTradeUSD: Double? = nil,
        defaultTimeInForce: TimeInForce = .day,
        orderWording: OrderWordingChoice = .long,
        attachBracketByDefault: Bool = false,
        defaultBracketStopDistance: String = "2%",
        defaultBracketTargetDistance: String = "2R",
        defaultBracketStopType: BracketStopTypeChoice = .stopLimit,
        enableMacOSNotifications: Bool = true,
        notificationChannels: [NotificationPreferenceKind: NotificationChannelFlags]? = nil,
        notificationRetentionDays: Int = 90,
        alertConfiguration: AlertEngineConfiguration = AlertEngineConfiguration(),
        unlockMethod: UnlockMethodChoice = .touchIDOrPIN,
        autoLockTimeout: AutoLockTimeoutChoice = .minutes15,
        lockSoundEnabled: Bool = true,
        hideBalancesInNotifications: Bool = true,
        gatewayHost: String = "127.0.0.1",
        gatewayPort: Int = 4_002,
        gatewayClientId: Int = 0,
        autoReconnect: Bool = true,
        portfolioColumnLayout: PortfolioColumnLayout = PortfolioColumnLayout(),
        showSidebar: Bool = true,
        showReplayBar: Bool = true,
        showTradeDetails: Bool = true,
        showVolumeProfile: Bool = false,
        showMovingAverages: Bool = true,
        pinnedChartIntervals: [BarInterval] = [.minute1, .minute5, .minute15, .hour1, .day1],
        cardChoices: CardChoices = CardChoices()
    ) {
        self.schemaVersion = schemaVersion
        self.theme = theme
        self.launchPage = launchPage
        self.lastVisitedPage = lastVisitedPage
        self.language = language
        self.timeZone = timeZone
        self.timeFormat = timeFormat
        self.candleStyle = candleStyle
        self.riseAndFall = riseAndFall
        self.showMarketStrip = showMarketStrip
        self.showMarketStripMiniChart = showMarketStripMiniChart
        self.marketStripSymbols = Self.sanitizeMarketStripSymbols(marketStripSymbols)

        // 24/7 is chosen on each order and is never a default (`HOURS-SPEC.md` §2).
        self.defaultTradingHours = TradingHoursChoice.allowedDefaultChoices.contains(defaultTradingHours)
            ? defaultTradingHours
            : .regular
        self.defaultQuantityMode = defaultQuantityMode
        self.riskPerTradeByAccount = riskPerTradeByAccount.filter { $0.value.isFinite && $0.value > 0 }
        self.defaultRiskPerTradeUSD = defaultRiskPerTradeUSD.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.defaultTimeInForce = (defaultTimeInForce == .gtc) ? .gtc : .day
        self.orderWording = orderWording
        self.attachBracketByDefault = attachBracketByDefault
        let trimmedStop = defaultBracketStopDistance.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTarget = defaultBracketTargetDistance.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultBracketStopDistance = trimmedStop.isEmpty ? "2%" : trimmedStop
        self.defaultBracketTargetDistance = trimmedTarget.isEmpty ? "2R" : trimmedTarget
        self.defaultBracketStopType = defaultBracketStopType

        self.enableMacOSNotifications = enableMacOSNotifications
        self.notificationChannels = Self.normalizedNotificationChannels(notificationChannels)
        self.notificationRetentionDays = max(1, notificationRetentionDays)
        self.alertConfiguration = alertConfiguration

        self.unlockMethod = unlockMethod
        self.autoLockTimeout = autoLockTimeout
        self.lockSoundEnabled = lockSoundEnabled
        self.hideBalancesInNotifications = hideBalancesInNotifications

        let cleanedHost = gatewayHost.trimmingCharacters(in: .whitespacesAndNewlines)
        self.gatewayHost = cleanedHost.isEmpty ? "127.0.0.1" : cleanedHost
        self.gatewayPort = (1...65_535).contains(gatewayPort) ? gatewayPort : 4_002
        self.gatewayClientId = max(0, gatewayClientId)
        self.autoReconnect = autoReconnect

        self.portfolioColumnLayout = portfolioColumnLayout
        self.showSidebar = showSidebar
        self.showReplayBar = showReplayBar
        self.showTradeDetails = showTradeDetails
        self.showVolumeProfile = showVolumeProfile
        self.showMovingAverages = showMovingAverages
        var seenIntervals = Set<BarInterval>()
        self.pinnedChartIntervals = pinnedChartIntervals.filter { seenIntervals.insert($0).inserted }
        self.cardChoices = cardChoices
    }

    /// Names that earlier versions of the file had.
    private enum FormerKeys: String, CodingKey {
        case hideBalancesWhileSharing
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1,
            theme: try container.decodeIfPresent(AppearanceThemeChoice.self, forKey: .theme) ?? .auto,
            launchPage: try container.decodeIfPresent(LaunchPageChoice.self, forKey: .launchPage) ?? .portfolio,
            lastVisitedPage: try container.decodeIfPresent(WorkspacePageId.self, forKey: .lastVisitedPage) ?? .portfolio,
            language: try container.decodeIfPresent(AppLanguageChoice.self, forKey: .language) ?? .system,
            timeZone: (try? container.decodeIfPresent(String.self, forKey: .timeZone)).flatMap(TimeZoneChoice.init(rawValue:)) ?? .newYork,
            timeFormat: (try? container.decodeIfPresent(String.self, forKey: .timeFormat)).flatMap(TimeFormatChoice.init(rawValue:)) ?? .hour12,
            candleStyle: try container.decodeIfPresent(CandleStyleChoice.self, forKey: .candleStyle) ?? .hollowRising,
            riseAndFall: try container.decodeIfPresent(RiseAndFallColorChoice.self, forKey: .riseAndFall) ?? .greenUp,
            showMarketStrip: try container.decodeIfPresent(Bool.self, forKey: .showMarketStrip) ?? true,
            showMarketStripMiniChart: try container.decodeIfPresent(Bool.self, forKey: .showMarketStripMiniChart) ?? false,
            marketStripSymbols: try container.decodeIfPresent([String].self, forKey: .marketStripSymbols) ?? Self.defaultMarketStripSymbols,
            defaultTradingHours: try container.decodeIfPresent(String.self, forKey: .defaultTradingHours).flatMap(TradingHoursChoice.init(rawValue:)) ?? .regular,
            defaultQuantityMode: try container.decodeIfPresent(OrderSizeMode.self, forKey: .defaultQuantityMode) ?? .shares,
            riskPerTradeByAccount: try container.decodeIfPresent([AccountNumber: Double].self, forKey: .riskPerTradeByAccount) ?? [:],
            defaultRiskPerTradeUSD: try container.decodeIfPresent(Double.self, forKey: .defaultRiskPerTradeUSD),
            defaultTimeInForce: try container.decodeIfPresent(TimeInForce.self, forKey: .defaultTimeInForce) ?? .day,
            orderWording: try container.decodeIfPresent(OrderWordingChoice.self, forKey: .orderWording) ?? .long,
            attachBracketByDefault: try container.decodeIfPresent(Bool.self, forKey: .attachBracketByDefault) ?? false,
            defaultBracketStopDistance: try container.decodeIfPresent(String.self, forKey: .defaultBracketStopDistance) ?? "2%",
            defaultBracketTargetDistance: try container.decodeIfPresent(String.self, forKey: .defaultBracketTargetDistance) ?? "2R",
            defaultBracketStopType: try container.decodeIfPresent(BracketStopTypeChoice.self, forKey: .defaultBracketStopType) ?? .stopLimit,
            enableMacOSNotifications: try container.decodeIfPresent(Bool.self, forKey: .enableMacOSNotifications) ?? true,
            notificationChannels: try container.decodeIfPresent(
                [NotificationPreferenceKind: NotificationChannelFlags].self,
                forKey: .notificationChannels
            ),
            notificationRetentionDays: try container.decodeIfPresent(Int.self, forKey: .notificationRetentionDays) ?? 90,
            alertConfiguration: try container.decodeIfPresent(AlertEngineConfiguration.self, forKey: .alertConfiguration) ?? AlertEngineConfiguration(),
            unlockMethod: try container.decodeIfPresent(UnlockMethodChoice.self, forKey: .unlockMethod) ?? .touchIDOrPIN,
            autoLockTimeout: try container.decodeIfPresent(AutoLockTimeoutChoice.self, forKey: .autoLockTimeout) ?? .minutes15,
            lockSoundEnabled: try container.decodeIfPresent(Bool.self, forKey: .lockSoundEnabled) ?? true,
            hideBalancesInNotifications: try container.decodeIfPresent(Bool.self, forKey: .hideBalancesInNotifications)
                ?? decoder.container(keyedBy: FormerKeys.self).decodeIfPresent(Bool.self, forKey: .hideBalancesWhileSharing) ?? true,
            gatewayHost: try container.decodeIfPresent(String.self, forKey: .gatewayHost) ?? "127.0.0.1",
            gatewayPort: try container.decodeIfPresent(Int.self, forKey: .gatewayPort) ?? 4_002,
            gatewayClientId: try container.decodeIfPresent(Int.self, forKey: .gatewayClientId) ?? 0,
            autoReconnect: try container.decodeIfPresent(Bool.self, forKey: .autoReconnect) ?? true,
            portfolioColumnLayout: try container.decodeIfPresent(PortfolioColumnLayout.self, forKey: .portfolioColumnLayout) ?? PortfolioColumnLayout(),
            showSidebar: try container.decodeIfPresent(Bool.self, forKey: .showSidebar) ?? true,
            showReplayBar: try container.decodeIfPresent(Bool.self, forKey: .showReplayBar) ?? true,
            showTradeDetails: try container.decodeIfPresent(Bool.self, forKey: .showTradeDetails) ?? true,
            showVolumeProfile: try container.decodeIfPresent(Bool.self, forKey: .showVolumeProfile) ?? false,
            showMovingAverages: try container.decodeIfPresent(Bool.self, forKey: .showMovingAverages) ?? true,
            pinnedChartIntervals: try container.decodeIfPresent([BarInterval].self, forKey: .pinnedChartIntervals)
                ?? [.minute1, .minute5, .minute15, .hour1, .day1],
            cardChoices: (try? container.decodeIfPresent(CardChoices.self, forKey: .cardChoices)) ?? CardChoices()
        )
    }

    /// A distance of the default stop or target with its unit: `2%`, `2R`, and dollars, which are stored as a bare number, as `$3`.
    public static func distanceLabel(_ stored: String) -> String {
        stored.last?.isNumber == true && !stored.hasPrefix("$") ? "$" + stored : stored
    }

    /// Universal order-review invariant (`FEATURE-SPEC.md` §8, `settings.js` line 108).
    public var reviewBeforeSendingAlwaysOn: Bool { true }
    public var confirmArmingDelaySeconds: Double { Self.mandatoryConfirmArmingDelaySeconds }

    /// Resolves which workspace page Keel opens on launch (`Portfolio` by default, `FEATURE-SPEC.md` §2, §8).
    public var resolvedLaunchPage: WorkspacePageId {
        switch launchPage {
        case .portfolio: return .portfolio
        case .trade: return .trade
        case .lastPage: return lastVisitedPage
        }
    }

    /// 500 until the person changes it in that account.
    public func riskPerTrade(in account: AccountNumber?) -> Double {
        account.flatMap { riskPerTradeByAccount[$0] } ?? defaultRiskPerTradeUSD ?? 500
    }

    public func channels(for kind: NotificationPreferenceKind) -> NotificationChannelFlags {
        let base = notificationChannels[kind] ?? NotificationChannelFlags.defaults(for: kind)
        if kind == .connection {
            return NotificationChannelFlags(inKeel: true, macOS: base.macOS, sound: base.sound)
        }
        return base
    }

    internal static func sanitizeMarketStripSymbols(_ rawSymbols: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in rawSymbols {
            guard result.count < maxMarketStripSymbols else { break }
            guard let normalized = try? Contract.normalizeUSSymbol(raw) else { continue }
            if seen.insert(normalized).inserted {
                result.append(normalized)
            }
        }
        return result
    }

    internal static func normalizedNotificationChannels(
        _ input: [NotificationPreferenceKind: NotificationChannelFlags]?
    ) -> [NotificationPreferenceKind: NotificationChannelFlags] {
        var output: [NotificationPreferenceKind: NotificationChannelFlags] = [:]
        for kind in NotificationPreferenceKind.allCases {
            let candidate = input?[kind] ?? NotificationChannelFlags.defaults(for: kind)
            if kind == .connection {
                output[kind] = NotificationChannelFlags(inKeel: true, macOS: candidate.macOS, sound: candidate.sound)
            } else {
                output[kind] = candidate
            }
        }
        return output
    }
}

/// Persistent 6-pane settings store writing atomically to `config/settings.json` and recording `.settings` Undo notes (`settings.js`).
public actor SettingsStore {
    private let diskStore: DiskStore
    private let undoStack: UndoStack?
    private var settings: KeelSettings
    private var hasLoadedFromDisk: Bool = false

    public init(diskStore: DiskStore, undoStack: UndoStack? = nil) {
        self.diskStore = diskStore
        self.undoStack = undoStack
        self.settings = KeelSettings()
    }

    /// Loads `config/settings.json` if present (or resets to default `KeelSettings` if absent/wiped by `Reset Keel`).
    @discardableResult
    public func load() async throws(StorageError) -> KeelSettings {
        if let loaded = try await diskStore.readKept(
            KeelSettings.self, at: diskStore.settingsFileURL, defaults: KeelSettings(), newestVersion: KeelSettings().schemaVersion
        ) {
            settings = loaded
        } else {
            settings = KeelSettings()
        }
        hasLoadedFromDisk = true
        return settings
    }

    /// Returns the active `KeelSettings` snapshot, loading from disk on first access.
    public func current() async throws(StorageError) -> KeelSettings {
        try await ensureLoaded()
        return settings
    }

    // MARK: - Pane 1: General & Market Strip

    @discardableResult
    public func setTheme(_ theme: AppearanceThemeChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.theme,
            newValue: theme,
            noteText: "Appearance: \(theme.label)."
        )
    }

    @discardableResult
    public func setLaunchPage(_ page: LaunchPageChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.launchPage,
            newValue: page,
            noteText: "Open at launch: \(page.label)."
        )
    }

    /// Records the last visited workspace page without pushing onto `UndoStack`.
    public func recordVisitedPage(_ page: WorkspacePageId) async throws(StorageError) {
        try await ensureLoaded()
        guard settings.lastVisitedPage != page else { return }
        settings.lastVisitedPage = page
        try await persist()
    }

    @discardableResult
    public func setLanguage(_ language: AppLanguageChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.language,
            newValue: language,
            noteText: "Language: \(language.nativeDisplayName)."
        )
    }

    @discardableResult
    public func setTimeZone(_ timeZone: TimeZoneChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.timeZone,
            newValue: timeZone,
            noteText: "Time zone: \(timeZone.englishLabel)."
        )
    }

    @discardableResult
    public func setTimeFormat(_ timeFormat: TimeFormatChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.timeFormat,
            newValue: timeFormat,
            noteText: "Time format: \(timeFormat.label)."
        )
    }

    @discardableResult
    public func setCandleStyle(_ style: CandleStyleChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.candleStyle,
            newValue: style,
            noteText: "Candles: \(style.label)."
        )
    }

    @discardableResult
    public func setRiseAndFall(_ polarity: RiseAndFallColorChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.riseAndFall,
            newValue: polarity,
            noteText: "Rise and fall: \(polarity.label)."
        )
    }

    @discardableResult
    public func setShowMarketStrip(_ show: Bool) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.showMarketStrip,
            newValue: show,
            noteText: "Show the market strip: \(show ? "on" : "off")."
        )
    }

    @discardableResult
    public func setShowMarketStripMiniChart(_ show: Bool) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.showMarketStripMiniChart,
            newValue: show,
            noteText: "Mini chart: \(show ? "on" : "off")."
        )
    }

    /// Adds a validated US stock, ETF, or index symbol to the Market Strip (`settings.js` lines 97–100, cap 8).
    @discardableResult
    public func addMarketStripSymbol(_ rawSymbol: String) async throws(StorageError) -> KeelSettings {
        try await ensureLoaded()
        guard settings.marketStripSymbols.count < KeelSettings.maxMarketStripSymbols else {
            throw .validationFailed("The strip holds up to \(KeelSettings.maxMarketStripSymbols) symbols.")
        }
        let trimmed = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw .validationFailed("Type a symbol first.")
        }
        let normalized: String
        do {
            normalized = try Contract.normalizeUSSymbol(trimmed)
        } catch {
            throw .validationFailed(error.description)
        }
        guard !settings.marketStripSymbols.contains(normalized) else {
            throw .validationFailed("It is on the strip already.")
        }
        return try await setMarketStripSymbols(settings.marketStripSymbols + [normalized])
    }

    /// Removes `rawSymbol` from the Market Strip with Undo (`settings.js` line 77).
    @discardableResult
    public func removeMarketStripSymbol(_ rawSymbol: String) async throws(StorageError) -> KeelSettings {
        try await ensureLoaded()
        let normalized = (try? Contract.normalizeUSSymbol(rawSymbol))
            ?? rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let filtered = settings.marketStripSymbols.filter { $0 != normalized }
        guard filtered != settings.marketStripSymbols else {
            return settings
        }
        return try await setMarketStripSymbols(filtered)
    }

    /// Moves a Market Strip symbol left (`offset = -1`, `⌘←`) or right (`offset = +1`, `⌘→`) (`ANSWERS.md`, `settings.js` line 62).
    @discardableResult
    public func moveMarketStripSymbol(_ rawSymbol: String, by offset: Int) async throws(StorageError) -> KeelSettings {
        try await ensureLoaded()
        let normalized = (try? Contract.normalizeUSSymbol(rawSymbol))
            ?? rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard offset != 0, let fromIndex = settings.marketStripSymbols.firstIndex(of: normalized) else {
            return settings
        }
        let toIndex = fromIndex + offset
        guard (0..<settings.marketStripSymbols.count).contains(toIndex) else {
            return settings
        }
        return try await reorderMarketStripSymbol(fromIndex: fromIndex, toIndex: toIndex)
    }

    /// Drag-reorders a Market Strip chip from `fromIndex` to `toIndex` (`ANSWERS.md`, `settings.js` `chipPress`).
    @discardableResult
    public func reorderMarketStripSymbol(fromIndex: Int, toIndex: Int) async throws(StorageError) -> KeelSettings {
        try await ensureLoaded()
        let count = settings.marketStripSymbols.count
        guard (0..<count).contains(fromIndex), (0..<count).contains(toIndex), fromIndex != toIndex else {
            return settings
        }
        var next = settings.marketStripSymbols
        let symbol = next.remove(at: fromIndex)
        next.insert(symbol, at: toIndex)
        return try await setMarketStripSymbols(next)
    }

    /// Replaces the Market Strip symbol list (up to 8 unique US stock/ETF/index symbols) with Undo (`settings.js` line 86).
    @discardableResult
    public func setMarketStripSymbols(_ symbols: [String]) async throws(StorageError) -> KeelSettings {
        try await ensureLoaded()
        guard symbols.count <= KeelSettings.maxMarketStripSymbols else {
            throw .validationFailed("The strip holds up to \(KeelSettings.maxMarketStripSymbols) symbols.")
        }
        var normalizedList: [String] = []
        var seen = Set<String>()
        for raw in symbols {
            do {
                let normalized = try Contract.normalizeUSSymbol(raw)
                if seen.insert(normalized).inserted {
                    normalizedList.append(normalized)
                }
            } catch {
                throw .validationFailed(error.description)
            }
        }
        let noteValue = normalizedList.isEmpty ? "none" : normalizedList.joined(separator: " ")
        return try await mutateField(
            keyPath: \.marketStripSymbols,
            newValue: normalizedList,
            noteText: "Market strip symbols: \(noteValue)."
        )
    }

    // MARK: - Pane 2: Trading

    @discardableResult
    public func setDefaultTradingHours(_ choice: TradingHoursChoice) async throws(StorageError) -> KeelSettings {
        guard TradingHoursChoice.allowedDefaultChoices.contains(choice) else {
            throw .validationFailed("24/7 is chosen on each order and is never a default.")
        }
        return try await mutateField(
            keyPath: \.defaultTradingHours,
            newValue: choice,
            noteText: "Default trading hours: \(choice.label)."
        )
    }

    @discardableResult
    public func setDefaultQuantityMode(_ mode: OrderSizeMode) async throws(StorageError) -> KeelSettings {
        let modeWords: String
        switch mode {
        case .shares: modeWords = "Shares"
        case .dollars: modeWords = "Dollars"
        case .riskDollars: modeWords = "Risk"
        }
        return try await mutateField(
            keyPath: \.defaultQuantityMode,
            newValue: mode,
            noteText: "Quantity in: \(modeWords)."
        )
    }

    @discardableResult
    public func setRiskPerTrade(_ amount: Double, in account: AccountNumber) async throws(StorageError) -> KeelSettings {
        guard amount.isFinite, amount > 0 else {
            throw .validationFailed("Risk per trade (USD) must be greater than zero.")
        }
        try await claimRiskPerTrade(for: account)
        var amounts = try await current().riskPerTradeByAccount
        amounts[account] = amount
        return try await mutateField(
            keyPath: \.riskPerTradeByAccount,
            newValue: amounts,
            noteText: "Risk per trade (USD): \(KeelFormat.decimal(amount, decimals: 2))."
        )
    }

    /// The amount of before `A49` had no number: it goes to the first account that connects.
    public func claimRiskPerTrade(for account: AccountNumber) async throws(StorageError) {
        try await ensureLoaded()
        guard let amount = settings.defaultRiskPerTradeUSD else { return }
        if settings.riskPerTradeByAccount[account] == nil { settings.riskPerTradeByAccount[account] = amount }
        settings.defaultRiskPerTradeUSD = nil
        try await persist()
    }

    @discardableResult
    public func setDefaultTimeInForce(_ tif: TimeInForce) async throws(StorageError) -> KeelSettings {
        guard tif == .day || tif == .gtc else {
            throw .validationFailed("Default time in force must be Day or Good till cancelled.")
        }
        return try await mutateField(
            keyPath: \.defaultTimeInForce,
            newValue: tif,
            noteText: "Time in force: \(tif.label)."
        )
    }

    @discardableResult
    public func setOrderWording(_ wording: OrderWordingChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.orderWording,
            newValue: wording,
            noteText: "Order wording: \(wording.label)."
        )
    }

    @discardableResult
    public func setAttachBracketByDefault(_ attach: Bool) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.attachBracketByDefault,
            newValue: attach,
            noteText: "Attach a stop and a target to new orders: \(attach ? "on" : "off")."
        )
    }

    @discardableResult
    public func setDefaultBracketStopDistance(_ distance: String) async throws(StorageError) -> KeelSettings {
        let trimmed = distance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw .validationFailed("Stop distance must not be empty.")
        }
        return try await mutateField(
            keyPath: \.defaultBracketStopDistance,
            newValue: trimmed,
            noteText: "Stop distance: \(KeelSettings.distanceLabel(trimmed))."
        )
    }

    @discardableResult
    public func setDefaultBracketTargetDistance(_ distance: String) async throws(StorageError) -> KeelSettings {
        let trimmed = distance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw .validationFailed("Target distance must not be empty.")
        }
        return try await mutateField(
            keyPath: \.defaultBracketTargetDistance,
            newValue: trimmed,
            noteText: "Target: \(KeelSettings.distanceLabel(trimmed))."
        )
    }

    @discardableResult
    public func setDefaultBracketStopType(_ stopType: BracketStopTypeChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.defaultBracketStopType,
            newValue: stopType,
            noteText: "Stop type: \(stopType.label)."
        )
    }

    // MARK: - Pane 3: Notifications & Alert Configuration

    @discardableResult
    public func setEnableMacOSNotifications(_ enabled: Bool) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.enableMacOSNotifications,
            newValue: enabled,
            noteText: "Send system notifications while Keel is in the background: \(enabled ? "on" : "off")."
        )
    }

    @discardableResult
    public func setNotificationChannels(
        _ flags: NotificationChannelFlags,
        for kind: NotificationPreferenceKind
    ) async throws(StorageError) -> KeelSettings {
        try await ensureLoaded()
        if kind == .connection && !flags.inKeel {
            throw .validationFailed("A lost connection is always shown in Keel.")
        }
        let previous = settings.channels(for: kind)
        let resolved = (kind == .connection)
            ? NotificationChannelFlags(inKeel: true, macOS: flags.macOS, sound: flags.sound)
            : flags
        guard resolved != previous else { return settings }

        let noteLabel: String
        if resolved.inKeel != previous.inKeel {
            noteLabel = "\(kind.label) in Keel: \(resolved.inKeel ? "on" : "off")."
        } else if resolved.macOS != previous.macOS {
            noteLabel = "\(kind.label) as system notifications: \(resolved.macOS ? "on" : "off")."
        } else {
            noteLabel = "\(kind.label) sound: \(resolved.sound ? "on" : "off")."
        }

        var nextMap = settings.notificationChannels
        nextMap[kind] = resolved
        settings.notificationChannels = KeelSettings.normalizedNotificationChannels(nextMap)
        try await persist()

        await undoStack?.record(
            label: "Setting Change",
            area: .settings,
            noteText: noteLabel,
            undo: { [weak self] in
                try await self?.applyNotificationChannelDirect(kind: kind, flags: previous)
            },
            redo: { [weak self] in
                try await self?.applyNotificationChannelDirect(kind: kind, flags: resolved)
            }
        )
        return settings
    }

    @discardableResult
    public func setAlertConfiguration(_ config: AlertEngineConfiguration) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.alertConfiguration,
            newValue: config,
            noteText: "Alert defaults updated."
        )
    }

    // MARK: - Pane 4: Privacy and Security

    @discardableResult
    public func setUnlockMethod(_ method: UnlockMethodChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.unlockMethod,
            newValue: method,
            noteText: "Unlock with: \(method.label)."
        )
    }

    @discardableResult
    public func setAutoLockTimeout(_ timeout: AutoLockTimeoutChoice) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.autoLockTimeout,
            newValue: timeout,
            noteText: "Lock automatically: \(timeout.label)."
        )
    }

    @discardableResult
    public func setAutoReconnect(_ isOn: Bool) async throws(StorageError) -> KeelSettings {
        try await mutateField(keyPath: \.autoReconnect, newValue: isOn, noteText: "Reconnect automatically: \(isOn ? "on" : "off").")
    }

    @discardableResult
    public func setLockSoundEnabled(_ enabled: Bool) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.lockSoundEnabled,
            newValue: enabled,
            noteText: "Lock sound: \(enabled ? "on" : "off")."
        )
    }

    @discardableResult
    public func setHideBalancesInNotifications(_ hide: Bool) async throws(StorageError) -> KeelSettings {
        try await mutateField(
            keyPath: \.hideBalancesInNotifications,
            newValue: hide,
            noteText: "Leave balances and positions out of system notifications: \(hide ? "on" : "off")."
        )
    }

    // MARK: - Pane 5 & 6: Connection, Data Budget & Portfolio Columns

    /// Updates Portfolio table column order/widths and records an Undo note in `.columns` (`portfolio.js` `setCols`).
    @discardableResult
    public func setPortfolioColumnLayout(
        _ layout: PortfolioColumnLayout,
        noteText: String? = nil
    ) async throws(StorageError) -> KeelSettings {
        try await ensureLoaded()
        let oldLayout = settings.portfolioColumnLayout
        guard layout != oldLayout else { return settings }
        settings.portfolioColumnLayout = layout
        try await persist()

        await undoStack?.record(
            label: "Column Change",
            area: .columns,
            noteText: noteText,
            undo: { [weak self] in
                try await self?.applyFieldDirect(keyPath: \.portfolioColumnLayout, value: oldLayout)
            },
            redo: { [weak self] in
                try await self?.applyFieldDirect(keyPath: \.portfolioColumnLayout, value: layout)
            }
        )
        return settings
    }

    // MARK: - Internal Helpers

    private func ensureLoaded() async throws(StorageError) {
        guard !hasLoadedFromDisk else { return }
        _ = try await load()
    }

    /// Shows or hides a part of the window and gives back all settings as they are now. A disk that takes nothing does not
    /// keep the part where it was.
    public func showing(_ part: WritableKeyPath<KeelSettings, Bool> & Sendable, _ isShown: Bool) async -> KeelSettings {
        try? await ensureLoaded()
        settings[keyPath: part] = isShown
        try? await persist()
        return settings
    }

    public func setCardChoices(_ choices: CardChoices) async -> KeelSettings {
        try? await ensureLoaded()
        settings.cardChoices = choices
        try? await persist()
        return settings
    }

    /// For a reset: the settings of the first day, before their file goes, so that nothing writes the old ones again.
    func beginAgain() {
        settings = KeelSettings()
        hasLoadedFromDisk = true
    }

    /// Takes over what another Mac or an undo brings (`PLAN.md` `A50`), and gives back what stands in the file then.
    public func take(_ values: [PersonSetting: SettingValue], risks: [RiskPerTrade]) async throws(StorageError) -> PersonData {
        try await ensureLoaded()
        settings.take(values, risks: risks)
        let taken = settings.personData
        try await persist()
        return taken
    }

    /// What changes while the disk is busy is written too: the last word is never an older one.
    private func persist() async throws(StorageError) {
        var written: KeelSettings
        repeat {
            written = settings
            try await diskStore.writeJSON(written, to: diskStore.settingsFileURL)
            await diskStore.note(.settings, written.personData)
        } while written != settings
    }

    private func mutateField<Value: Equatable & Sendable>(
        keyPath: WritableKeyPath<KeelSettings, Value> & Sendable,
        newValue: Value,
        noteText: String,
        undoLabel: String = "Setting Change",
        area: UndoArea = .settings
    ) async throws(StorageError) -> KeelSettings {
        try await ensureLoaded()
        let oldValue = settings[keyPath: keyPath]
        guard oldValue != newValue else { return settings }
        settings[keyPath: keyPath] = newValue
        try await persist()

        await undoStack?.record(
            label: undoLabel,
            area: area,
            noteText: noteText,
            undo: { [weak self] in
                try await self?.applyFieldDirect(keyPath: keyPath, value: oldValue)
            },
            redo: { [weak self] in
                try await self?.applyFieldDirect(keyPath: keyPath, value: newValue)
            }
        )
        return settings
    }

    private func applyFieldDirect<Value: Sendable>(
        keyPath: WritableKeyPath<KeelSettings, Value>,
        value: Value
    ) async throws(StorageError) {
        try await ensureLoaded()
        settings[keyPath: keyPath] = value
        try await persist()
    }

    private func applyNotificationChannelDirect(
        kind: NotificationPreferenceKind,
        flags: NotificationChannelFlags
    ) async throws(StorageError) {
        try await ensureLoaded()
        var nextMap = settings.notificationChannels
        nextMap[kind] = (kind == .connection)
            ? NotificationChannelFlags(inKeel: true, macOS: flags.macOS, sound: flags.sound)
            : flags
        settings.notificationChannels = KeelSettings.normalizedNotificationChannels(nextMap)
        try await persist()
    }
}
