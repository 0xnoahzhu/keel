import Foundation
import KeelDomain
import KeelStorage

// MARK: - Store Navigation, Selection & Overlay Value Types

/// Primary sub-surface inside the `Trade` page (`Chart` vs `Option Chain`).
public enum TradeSubView: String, Sendable, Hashable, Codable, CaseIterable {
    case chart
    case optionChain = "options"
}

/// Entry on `KeelStore`'s back/forward navigation history stacks (`core.js` `hist`).
public struct NavigationHistoryEntry: Sendable, Hashable, Codable {
    public let page: WorkspacePageId
    public let activeSymbol: String
    public let tradeSubView: TradeSubView

    public init(page: WorkspacePageId, activeSymbol: String, tradeSubView: TradeSubView) {
        self.page = page
        self.activeSymbol = activeSymbol
        self.tradeSubView = tradeSubView
    }
}

/// Active navigation state of the primary window (`FEATURE-SPEC.md` §1–3, §8; `Portfolio` default launch page).
public struct NavigationState: Sendable, Hashable, Codable {
    public static let maxHistoryDepth = 50

    public var page: WorkspacePageId
    public var activeSymbol: String
    public var tradeSubView: TradeSubView
    public var portfolioDisplayMode: WorkspaceDisplayMode
    public var tradeDisplayMode: WorkspaceDisplayMode
    public var backStack: [NavigationHistoryEntry]
    public var forwardStack: [NavigationHistoryEntry]

    public init(
        page: WorkspacePageId = .portfolio,
        activeSymbol: String = "",
        tradeSubView: TradeSubView = .chart,
        portfolioDisplayMode: WorkspaceDisplayMode = .list,
        tradeDisplayMode: WorkspaceDisplayMode = .list,
        backStack: [NavigationHistoryEntry] = [],
        forwardStack: [NavigationHistoryEntry] = []
    ) {
        self.page = page
        self.activeSymbol = activeSymbol
        self.tradeSubView = tradeSubView
        self.portfolioDisplayMode = portfolioDisplayMode
        self.tradeDisplayMode = tradeDisplayMode
        self.backStack = backStack
        self.forwardStack = forwardStack
    }

    /// Active `List | Gallery` mode when on `Portfolio` or `Trade` chart view; `nil` on `Charts`, `Notifications`, or `Option Chain` (`Q-Peek.src.html` line 521).
    public var activeDisplayMode: WorkspaceDisplayMode? {
        switch page {
        case .portfolio:
            return portfolioDisplayMode
        case .trade:
            return tradeSubView == .chart ? tradeDisplayMode : nil
        case .charts, .history, .notifications:
            return nil
        }
    }
}

/// Selected workspace entity driving Quick Look (`Peek`), Trade menu symbol context, and `Escape` deselection (`core.js` `sel`).
public enum WorkspaceSelection: Sendable, Hashable, Codable {
    case position(id: String)
    case order(id: String)
    case fill(id: String)
    case cancelledOrder(id: String)
    case alert(id: String)
    case notification(id: String)
    case symbol(String)
    case index(String)
    case tradeDay(id: String)
    /// A trade of an imported statement.
    case trade(RecordedTrade.ID)
    case timelineEvent(id: String)

    /// True when this selection is a row in a Portfolio or History table (`A225`).
    public var isRowSelection: Bool {
        switch self {
        case .position, .order, .fill, .cancelledOrder, .trade, .tradeDay:
            return true
        case .alert, .notification, .symbol, .index, .timelineEvent:
            return false
        }
    }
}

/// Anchor rectangle in window coordinates for popovers and tooltips.
public struct OverlayAnchorRect: Sendable, Hashable, Codable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Active popover descriptor (`palette`, `notifications.bell`, `timeline.calendar`, `watchlist.add`, etc.).
public struct PopoverOverlay: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let anchor: OverlayAnchorRect?
    public let argument: String?

    public init(id: String, anchor: OverlayAnchorRect? = nil, argument: String? = nil) {
        self.id = id
        self.anchor = anchor
        self.argument = argument
    }
}

/// Active modal sheet descriptor (`orderWindow`, `review`, `alertwin`, `watchlist.lists`).
public struct SheetOverlay: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let argument: String?

    public init(id: String, argument: String? = nil) {
        self.id = id
        self.argument = argument
    }
}

/// Active auxiliary window descriptor (`settings`, `settings.shortcuts`, `settings.about`).
public struct AuxiliaryWindowOverlay: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let settingsPane: SettingsPane?
    public let focusTarget: String?

    public init(id: String, settingsPane: SettingsPane? = nil, focusTarget: String? = nil) {
        self.id = id
        self.settingsPane = settingsPane
        self.focusTarget = focusTarget
    }
}

/// Request to scroll a Settings row into view and briefly light it up in grey (`SEARCH.md` §4, `A163`).
public struct SettingsRowHighlight: Sendable, Hashable {
    public let pane: SettingsPane
    public let targetId: String
    public let token: UUID

    public init(pane: SettingsPane, targetId: String, token: UUID = UUID()) {
        self.pane = pane
        self.targetId = targetId
        self.token = token
    }
}

/// Semantic role for a modal confirmation alert button (`GLASS-KIT.md` R5, `LIQUID-GLASS-RULES.md` §9).
public enum AlertButtonRole: String, Sendable, Hashable, Codable {
    case cancel
    case `default`
    case destructive
}

/// Button inside a modal `ConfirmationAlertOverlay`.
public struct AlertButtonSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let role: AlertButtonRole?

    public init(id: String, title: String, role: AlertButtonRole? = nil) {
        self.id = id
        self.title = title
        self.role = role
    }
}

/// Purpose tag for a modal `ConfirmationAlertOverlay`.
public enum ConfirmationAlertKind: Sendable, Hashable, Codable {
    case cancelSingleOrder(orderId: String)
    case cancelAllOrders
    case tradeGateDenied
    case informational
    case quitWithOrderOnItsWay
}

/// Modal confirmation alert (`Cancel Order`, `Cancel All`, or trade-gate refusal; `GLASS-KIT.md` R5).
///
/// Irreversible order-cancel alerts deliberately omit a `.default` button so a reflex `Return` cancels nothing.
public struct ConfirmationAlertOverlay: Sendable, Hashable, Codable {
    public let id: UUID
    public let kind: ConfirmationAlertKind
    public let title: String
    public let message: String
    public let buttons: [AlertButtonSpec]
    public let suppressionLabel: String?
    public var isSuppressionChecked: Bool

    public init(
        id: UUID = UUID(),
        kind: ConfirmationAlertKind,
        title: String,
        message: String,
        buttons: [AlertButtonSpec],
        suppressionLabel: String? = nil,
        isSuppressionChecked: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.message = message
        self.buttons = buttons
        self.suppressionLabel = suppressionLabel
        self.isSuppressionChecked = isSuppressionChecked
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.kind = try container.decode(ConfirmationAlertKind.self, forKey: .kind)
        self.title = try container.decode(String.self, forKey: .title)
        self.message = try container.decode(String.self, forKey: .message)
        self.buttons = try container.decode([AlertButtonSpec].self, forKey: .buttons)
        self.suppressionLabel = try container.decodeIfPresent(String.self, forKey: .suppressionLabel)
        self.isSuppressionChecked = try container.decodeIfPresent(Bool.self, forKey: .isSuppressionChecked) ?? false
    }

    /// True when two alerts ask the exact same question regardless of instance `id`.
    public func hasSameContent(as other: ConfirmationAlertOverlay) -> Bool {
        kind == other.kind && title == other.title && message == other.message
            && buttons == other.buttons && suppressionLabel == other.suppressionLabel
            && isSuppressionChecked == other.isSuppressionChecked
    }
}

/// Active context-menu item descriptor (no icons, no keyboard shortcuts per `LIQUID-GLASS-RULES.md` §8).
public struct ContextMenuItemSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let commandId: CommandId?
    public let isEnabled: Bool
    public let isDestructive: Bool
    public let disabledReason: String?
    /// What opens beside the line; nil for one that does something itself (A122).
    public var submenu: [ContextMenuItemSpec]?

    public init(
        id: String,
        title: String,
        commandId: CommandId? = nil,
        isEnabled: Bool = true,
        isDestructive: Bool = false,
        disabledReason: String? = nil
    ) {
        self.id = id
        self.title = title
        self.commandId = commandId
        self.isEnabled = isEnabled
        self.isDestructive = isDestructive
        self.disabledReason = disabledReason
    }
}

/// Open right-click context menu state.
public struct ContextMenuOverlay: Sendable, Hashable, Codable {
    public let x: Double
    public let y: Double
    public let items: [ContextMenuItemSpec]

    public init(x: Double, y: Double, items: [ContextMenuItemSpec]) {
        self.x = x
        self.y = y
        self.items = items
    }
}

/// Open hover help tag (`data-tip` after 600 ms).
public struct TooltipOverlay: Sendable, Hashable, Codable {
    public let text: String
    public let anchor: OverlayAnchorRect

    public init(text: String, anchor: OverlayAnchorRect) {
        self.text = text
        self.anchor = anchor
    }
}

/// Transient surface state evaluated by `CommandRouter.evaluateEscape(_:)` (`core.js` `ui`).
public struct WorkspaceOverlayState: Sendable, Hashable, Codable {
    public var tooltip: TooltipOverlay?
    public var openMenuId: MenuSectionId?
    public var contextMenu: ContextMenuOverlay?
    public var popover: PopoverOverlay?
    public var confirmationAlert: ConfirmationAlertOverlay?
    public var sheet: SheetOverlay?
    public var auxiliaryWindow: AuxiliaryWindowOverlay?
    public var activeTransientToolId: String?
    public var isPeekOpen: Bool
    public var isPeekFloating: Bool
    public var isPeekMoreMenuOpen: Bool
    public var isTextInputFocused: Bool

    public init(
        tooltip: TooltipOverlay? = nil,
        openMenuId: MenuSectionId? = nil,
        contextMenu: ContextMenuOverlay? = nil,
        popover: PopoverOverlay? = nil,
        confirmationAlert: ConfirmationAlertOverlay? = nil,
        sheet: SheetOverlay? = nil,
        auxiliaryWindow: AuxiliaryWindowOverlay? = nil,
        activeTransientToolId: String? = nil,
        isPeekOpen: Bool = false,
        isPeekFloating: Bool = false,
        isPeekMoreMenuOpen: Bool = false,
        isTextInputFocused: Bool = false
    ) {
        self.tooltip = tooltip
        self.openMenuId = openMenuId
        self.contextMenu = contextMenu
        self.popover = popover
        self.confirmationAlert = confirmationAlert
        self.sheet = sheet
        self.auxiliaryWindow = auxiliaryWindow
        self.activeTransientToolId = activeTransientToolId
        self.isPeekOpen = isPeekOpen
        self.isPeekFloating = isPeekFloating
        self.isPeekMoreMenuOpen = isPeekMoreMenuOpen
        self.isTextInputFocused = isTextInputFocused
    }
}

/// Bare status & chrome summary for the 52 pt macOS 27 `NSToolbar` (`FEATURE-SPEC.md` §1, §8, §9.5, `TOOLBAR-FIX.md`).
///
/// Always displays the account ID (`DU0000000`), `PAPER`/`LIVE` tag, and session text, with **no** green connection dot
/// and **no** Settings gear button.
public struct ToolbarStatusSnapshot: Sendable, Hashable, Codable {
    public let pageTitle: String
    /// `nil` before the first connection.
    public let account: AccountNumber?
    /// Those one can choose among: empty unless the login has several.
    public let accountsOfLogin: [AccountNumber]
    /// Keel's own market: the tag stands without a number.
    public let isDemo: Bool
    public let accountModeBadgeText: String
    public let isConnected: Bool
    public let sessionStatusText: String
    public let replayStatusText: String?
    public let subtitleText: String
    public let showBackToTodayButton: Bool
    public let backToTodayButtonTitle: String
    public let displayMode: WorkspaceDisplayMode?
    public let isQuickLookOpen: Bool
    public let isQuickLookPossible: Bool
    public let notificationBadge: NotificationBadgeSummary
    public var hasAlwaysOnConnectionIndicator: Bool { false }
    public var hasToolbarSettingsButton: Bool { false }
}

/// Error raised when an order mutation is rejected by `KeelStore`'s trade gate (`lock`, `replay`, `disconnected`, `readOnlyAPI`, or `index`).
public enum KeelStoreOrderGateError: Error, Sendable, Hashable, CustomStringConvertible {
    case blocked(TradeActionGate)

    public var description: String {
        switch self {
        case .blocked(let gate):
            return gate.reason
        }
    }
}

// MARK: - KeelStore (`@MainActor` Central Workspace Coordinator)

/// Central `@MainActor` application store coordinating `KeelBroker`, `KeelStorage`, `ReplayEngine`, `AlertEvaluator`,
/// `MarketStripViewModel`, `CommandRouter`, two-language `Localizer`, and silent-in-test `SystemEffects` (`PLAN.md` §1.3, §1.5, T15).
///
/// Contains zero `AppKit`, `SwiftUI`, `KeelWire`, `KeelIB`, or `Network` imports (`RULES.md` Rules 2, 12, 13).
@MainActor
public final class KeelStore {
    // MARK: - Injected Dependencies

    public let broker: any KeelBroker
    /// The knobs of a broker that plays a market; `nil` for a real one, which then has no menu Simulate either.
    public let simulationControl: (any BrokerSimulationControl)?
    public let clock: any KeelClock
    /// Help › Note a Problem… was chosen (`KeelStore+Problem.swift`).
    public var willNoteProblem: (() -> Void)?
    public let diskStore: DiskStore
    /// Where what belongs to this market alone is kept (`KeelStore+Markets.swift`).
    let marketDisk: MarketDisk
    /// Test hook invoked right before writing `alerts.json` to simulate a disk that refuses or answers late (`A178`).
    internal var beforeWritingAlerts: (@Sendable ([AlertRule], AccountNumber?) async -> StorageError?)?
    /// Changes that have begun and cannot be undone yet, and an Undo or Redo that is not done.
    let changesOnTheWay = ChangesOnTheWay()
    var marketsProblem: StorageError?
    public let settingsStore: SettingsStore
    public let watchlistStore: WatchlistStore
    public let notificationStore: NotificationStore
    /// The trades of imported statements.
    public let tradeHistory: TradeHistory
    /// The window Make Card (`A61`).
    public private(set) lazy var cards = CardDesk(store: self)
    /// What the stocks held really cost (`PLAN.md` A58).
    let dilutedCostDesk = DilutedCostDesk()
    /// The file for another Mac (`PLAN.md` A50).
    public let anotherMac = AnotherMac()
    public let lockManager: LockManager
    public let lockSymbolList: LockSymbolList
    public let undoStack: UndoStack
    /// Whatever answers a key in the background goes through here, so that quick presses act in their order.
    public let keyAnswers = KeyAnswers()
    /// Shared post-PIN key guard in front of every window (`A176`).
    public let postPinKeyGuard: PostPinKeyGuard
    public let effects: SystemEffects
    /// Starts sounds and notifications without waiting for them (A27).
    let effectsDesk: SystemEffectsDesk
    public let releaseUpdate: ReleaseUpdateDesk
    public let replayEngine: ReplayEngine
    let marketConfiguration: MarketHubConfiguration
    public private(set) var market: MarketHub

    // What the log remembers between two lines (`Log/KeelStore+Log.swift`).
    let orderThreads: OrderThreads
    var shownInLog: LogFields?
    /// While a person moves or zooms the main chart: every other change of its range is one of Keel.
    var isRangeSetByPerson = false
    /// The chart has asked for older candles and still moves: its place gets its line in the log when it rests.
    var isChartUnderGesture = false
    var alertsInLog: [String: AlertMeasurement] = [:]
    var positionsInLog: (since: Date, quantities: [String: Decimal])?

    // MARK: - Published Workspace State

    public private(set) var stateVersion: UInt64 = 0
    public private(set) var isStarted: Bool = false

    public private(set) var settings: KeelSettings = KeelSettings()
    public private(set) var systemTimeZone: TimeZone = .current
    public private(set) var localizer: Localizer = .english
    public var phraseBook: PhraseBook { PhraseBook(localizer: localizer) }
    public var accessibilityLabels: AccessibilityLabels { AccessibilityLabels(localizer: localizer) }

    public private(set) var navigation: NavigationState = NavigationState(page: .portfolio)
    public private(set) var selection: WorkspaceSelection? {
        didSet {
            selectionPlace = placeInFront
            if !isKeepingBellPreview {
                bellPreviewContext = nil
                notificationsSelectedRiskId = nil
            }
        }
    }
    /// True only while `applyBellPreviewSelection` updates `selection` without leaving the bell's preview list (`A170`).
    private var isKeepingBellPreview = false
    /// Where the selection was made (`PeekSelection.swift`).
    private(set) var selectionPlace: SelectionPlace?
    public private(set) var multiSelectedPositionIds: [String] = []
    public private(set) var overlays: WorkspaceOverlayState = WorkspaceOverlayState()
    /// Last Settings pane shown so `Settings` (`⌘,` or toolbar search) reopens where the person left it (`A163`).
    public private(set) var lastSettingsPane: SettingsPane = .general
    /// Pending highlight target when a single setting is opened from the toolbar search (`A163`).
    public private(set) var settingsHighlightRequest: SettingsRowHighlight?
    /// What `Quit Anyway` does.
    public var quitsAnyway: (@MainActor () -> Void)?
    /// What the open menu does with a line of its own (`presentContextMenu`).
    public typealias ContextMenuHandler = @MainActor (ContextMenuItemSpec) -> Bool
    public private(set) var contextMenuHandler: ContextMenuHandler?
    /// Counts the menus that were opened, so that two menus with the same lines are told apart.
    public private(set) var openedMenuCount = 0

    public private(set) var undoSnapshot: UndoSnapshot = UndoSnapshot(undoEntries: [], redoEntries: [], notesByArea: [:])
    public private(set) var lockState: LockState? {
        didSet {
            guard let before = oldValue, let now = lockState, now.failedAttempts > before.failedAttempts else { return }
            log.write(.app, "wrong-pin", ["inARow": now.failedAttempts, "waitSeconds": now.remainingLockoutSeconds])
        }
    }

    // Order draft & in-window review lifecycle (`core.js` `draft`, `parked`, `review`)
    public private(set) var activeOrderDraft: OrderDraft? {
        didSet {
            orderThreads.draftChanged(activeOrderDraft)
            if activeOrderDraft?.contract.id != trading.contractFocusingPriceInTicket {
                trading.contractFocusingPriceInTicket = nil
            }
            // The next draft in the window is another one.
            if activeOrderDraft == nil { trading.clears = [:] }
        }
    }
    public private(set) var isActiveOrderDraftTouched: Bool = false
    public private(set) var parkedOrderDraftsByKey: [String: OrderDraft] = [:]
    public private(set) var isOrderReviewOpen: Bool = false

    // What-If stress panel toggle (`core.js` `whatIf`)
    public private(set) var isWhatIfOpen: Bool = false

    // Appearance & Simulate visual flags (`GLASS-KIT.md` §3 & §6)
    public var systemIsLightAppearance: Bool = false {
        didSet {
            if systemIsLightAppearance != oldValue { bumpVersion() }
        }
    }
    public private(set) var glassLevel: LiquidGlassLevel = .default
    public private(set) var reduceTransparency: Bool = false
    public private(set) var increaseContrast: Bool = false
    public private(set) var showBorders: Bool = false
    public private(set) var reduceMotion: Bool = false
    public private(set) var isWindowInactive: Bool = false
    public private(set) var isToolbarVisible: Bool = true
    /// Beside the docked preview the window has no room for the sidebar. The window says so; it is no wish of the person and is never stored.
    public private(set) var isSidebarCrowdedOut = false
    /// The person called the sidebar back meanwhile: it lies over the page.
    private var isSidebarCalledBack = false
    public var isSidebarVisible: Bool { isSidebarCrowdedOut ? isSidebarCalledBack : settings.showSidebar }
    public private(set) var isFullScreen: Bool = false
    // A21: windows of their own beside the main window. The one in front is `overlays.auxiliaryWindow`.
    public private(set) var auxiliaryWindowsBehind: [AuxiliaryWindowOverlay] = []
    /// The opened app has real windows for Settings, Keyboard Shortcuts and About; pictures and tests draw cards.
    public var hasSeparateAuxiliaryWindows: Bool = false
    /// The set of charts whose own window is the key window.
    public private(set) var frontPopOutSetId: String?
    /// Puts the main window in front of the others, in the opened app.
    public var bringMainWindowForward: (@MainActor () -> Void)?
    /// A closed main window opens again: Keel goes on without it, and what a command of the menu bar shows stands in it.
    public var openMainWindowIfClosed: (@MainActor () -> Void)?
    /// `Find...` where the page has a search field of its own. `false` when the field is not there, and the toolbar's opens.
    public var findOnPage: (@MainActor () -> Bool)?
    /// False while the main window is minimized or fully covered: its surfaces rest until it is seen again.
    public private(set) var isMainWindowSeen: Bool = true
    public private(set) var isAppHidden = false
    /// The sets whose windows of charts are minimized or fully covered: their rankings are not asked for again meanwhile.
    var chartsWindowsOutOfSight: Set<String> = []
    public private(set) var holdPrices: Bool = false
    public var isAppInForeground: Bool = true
    /// In front and not locked: then the page itself shows what came. The lock screen shows nothing of it, so macOS tells (A111).
    var isSomebodyLooking: Bool { isAppInForeground && !isLocked }

    // Live Broker & Market State (keyed strictly by `Contract.id` per `ANSWERS.md` & `T21`)
    public private(set) var connectionState: BrokerConnectionState = .disconnected
    public private(set) var lastDisconnectedAt: Date?
    /// After Reset Keel nothing of the account is shown until the person connects again (`KeelStore.resetKeelFromLock`).
    public private(set) var isAwaitingConnectionAfterReset: Bool = false
    /// The first connection of this run (`KeelStore+Start.swift`).
    var firstConnectionDesk = FirstConnectionDesk()
    public internal(set) var activeOutageNotificationId: String?
    public internal(set) var lastOutageRecovery: BrokerOutageRecoverySummary?
    /// What the line about a lost connection says beside the time (`A99`).
    var outageDesk = OutageDesk()
    /// What the line above the pages says after a problem was noted (`KeelStore+Problem.swift`).
    var problemNote: ProblemNote? { didSet { if problemNote != oldValue { bumpVersion() } } }
    public internal(set) var gatewayInfo: GatewayInfoSnapshot?
    public private(set) var dataBudget: BrokerDataBudget = BrokerDataBudget()

    public private(set) var liveAccount: AccountFigures?
    public private(set) var liveAccountPnL: LiveAccountPnLUpdate?
    /// The account with IB's running profit and loss in it: the numbers of the header, for everything that names them.
    var accountOfThisMoment: AccountFigures? {
        liveAccount.map { AccountProjection.mergingLivePnL(snapshot: $0, livePnL: liveAccountPnL) }
    }
    /// The result of the running day as the header shows it, `nil` while nobody has said one. In the figures themselves a missing one is a zero.
    var knownDayPnL: Double? {
        guard var account = accountOfThisMoment else { return liveAccountPnL?.dayPnL }
        if account.missing.contains(.dayPnL), !replayEngine.isReplaying {
            account = currentEffectiveAccountFigures(positionRows: currentPortfolioPositionRows())
        }
        return account.missing.contains(.dayPnL) ? nil : account.dayPnL
    }
    public private(set) var livePositions: [Position] = [] { didSet { followSelection(gone: oldValue) } }
    public private(set) var liveOpenOrders: [Order] = [] { didSet { followSelection(gone: oldValue) } }
    /// Open orders reported by IB Gateway that Keel does not show in Orders, separated by account (`A230`).
    public private(set) var liveUnshownOpenOrders: [UnshownOrder] = []
    public private(set) var liveCompletedOrders: [CompletedOrder] = [] { didSet { followSelection() } }
    public private(set) var liveExecutions: [OrderExecution] = [] { didSet { dilutedCostDesk.fillsChanged(); followSelection() } }
    /// The selected order or position that has left the account's lists (`KeelStore+Selection.swift`).
    var departedSelection: DepartedSelection?
    /// What the selection was led on to when its order or position left the lists.
    var followedSelection: WorkspaceSelection?

    public private(set) var contractsById: [String: Contract] = [:]
    public private(set) var equityAndIndexContractIdsBySymbol: [String: String] = [:]
    /// Unmet suggested symbols asked of the broker layer once (`PLAN.md` A130).
    internal var suggestedSymbolCache = SuggestedSymbolCache()
    public private(set) var liveQuotesByContractId: [String: Quote] = [:]
    /// Quotes received while disconnected (e.g. during 1102 recovery) held until the connection is live again (`A237`).
    private var pendingQuotesWhileDisconnected: [String: Quote] = [:]
    public private(set) var liveBarsBySeries: [AlertBarSeriesKey: [Bar]] = [:]
    public private(set) var liveHeadlines: [NewsHeadline] = []
    public private(set) var liveBulletins: [ExchangeBulletin] = []

    // Cache caps & hysteresis thresholds (`A138`)
    private static let liveQuotesCacheCap = 2_000
    private static let contractsCacheCap = 4_000
    private static let liveBarsCacheCap = 80
    private static let fastMoveWindowsCacheCap = 2_000

    private var nextQuotesPruneAt = liveQuotesCacheCap
    private var nextContractsPruneAt = contractsCacheCap
    private var nextBarsPruneAt = liveBarsCacheCap
    private var nextFastMovePruneAt = fastMoveWindowsCacheCap
    internal private(set) var pinnedSetBuildCount = 0

    private var mainWindowSeenObservers: [UUID: @MainActor (Bool) -> Void] = [:]
    private var mainWindowSeenObserverOrder: [UUID] = []
    private var chartsWindowSeenObservers: [UUID: @MainActor (String, Bool) -> Void] = [:]
    private var chartsWindowSeenObserverOrder: [UUID] = []

    // Watchlists, Alerts & Notifications
    public private(set) var watchlists: [WatchlistSet] = []
    public private(set) var selectedWatchlistId: String = WatchlistSet.defaultSelectedId
    /// How the lists are sorted and which columns they show, with their widths.
    public private(set) var watchlistArrangement = WatchlistArrangement()
    public private(set) var alertEngineState: AlertEngineState = AlertEngineState()
    /// Transient candle-length override chosen from the small menu for an alert with a natural length (`A164`).
    /// Holds for that alert only, cleared when the preview closes or moves to another alert.
    internal var alertPreviewIntervalOverride: (ruleId: String, intervalId: String)?
    /// Shared bounded cache and in-flight load guards for news article texts across Trade and Peek (`A239`).
    internal var newsArticleCache = BoundedNewsArticleCache()
    internal var newsArticleTimeoutSeconds: TimeInterval = KeelStore.defaultNewsArticleTimeoutSeconds
    internal var peekArticleLoadTask: Task<Void, Never>?
    internal var peekArticleLoadToken: UInt64 = 0
    internal var tradeArticleLoadToken: UInt64 = 0
    /// Which numbers alerts may be measured on, and since when nothing was watched (`KeelStore+AlertWatch.swift`).
    internal var alertWatch = AlertWatching()
    /// Which risks of held options were told (`KeelStore+OptionRisk.swift`).
    internal let optionRiskWatch = OptionRiskWatch()
    /// What comes out of the bell and goes by itself (`KeelStore+Notices.swift`).
    var noticeDesk = NoticeDesk()
    public private(set) var notificationEntries: [StoredNotificationEntry] = []
    /// The category that the Notifications page lists.
    public internal(set) var notificationsCategory: NotificationPageCategory = .needsAction
    /// The symbol filter active in the Alerts tab (`nil` = all alerts), kept in the store so Peek arrows follow the list (`A164`).
    public internal(set) var notificationsAlertSymbol: String?
    /// Selected risk row under From Your Positions in the bell's Alerts tab (`A170`).
    public internal(set) var notificationsSelectedRiskId: String?
    /// Active bell preview list and row (`A170`).
    public internal(set) var bellPreviewContext: BellPreviewContext?
    public private(set) var notificationBadge: NotificationBadgeSummary = NotificationBadgeSummary(
        unreadCount: 0,
        needsActionCount: 0,
        isUrgent: false
    )
    public private(set) var notificationPermissionState: NotificationPermissionState = .authorized
    /// macOS lets Keel send Time Sensitive notices, which a Focus can let through.
    public private(set) var canAlertsPassFocus = false
    public private(set) var suppressCancelOrderAlertToday: Bool = false
    public let sampleDayDiskStore: DiskStore?

    /// Minimum interval between observer notifications for number-only broker messages (`.zero` = notify at once).
    public let refreshInterval: Duration

    /// Diagnostic counters measuring view-model builds and alert-rule evaluations.
    public package(set) var viewModelBuildCount: Int = 0
    public private(set) var evaluatedAlertRuleCount: Int = 0

    // Internal tasks & observers
    private struct ObserverEntry {
        let isVisible: @MainActor () -> Bool
        let restsWithMainWindow: Bool
        let callback: @MainActor () -> Void
        var lastDeliveredVersion: UInt64
        /// Whether the surface could be seen when it was last asked.
        var wasVisible: Bool
    }

    let firstStart: FirstStartContent
    /// What `MarketNeedPlan` could not ask a quote for yet, because IB has not named the contract.
    internal var symbolsWithoutContract: Set<String> = []
    /// What the list on screen shows without scrolling (`setListRowsInSight`).
    internal var listRowsInSight: [String] = []
    internal var isUpdatingMarketNeeds: Bool = false
    /// The symbol in Add Symbol of the Charts page to which the arrow keys or the pointer have moved the highlight.
    internal var chartsAddPointedSymbol: String?
    /// The row of the add field of a list that an arrow key or the pointer has chosen.
    internal var addFieldPointedRow: ReturnInField.PointedRow?
    internal var pastQuotes: [String: (version: UInt64, moment: ReplayMoment, quote: Quote?)] = [:]
    /// What the cells of the positions said last, by position: a figure that has not changed is not written again (`A123`).
    internal var writtenCells: [String: WrittenCells] = [:]
    /// Tests and snapshots with an answering broker read what `start()` asked for as soon as it returns.
    internal var waitsForFirstAnswers: Bool = false
    /// Test hook run in `takeOverConnection()` right before calling `broker.eventFeed()`.
    internal var beforeListeningHook: (@MainActor () async -> Void)?
    private let useIsolatedSampleDayFolder: Bool
    private var eventStreamTask: Task<Void, Never>?
    private var replayPlaybackTask: Task<Void, Never>?
    private var collectedFlushTask: Task<Void, Never>?
    /// Waits for midnight in New York (`beginNewDayAtMidnight`).
    var midnightTask: Task<Void, Never>?
    var quietPrices = QuietPricesDesk()
    private var hasPendingCollectedChanges: Bool = false
    private var isProcessingBrokerEvent: Bool = false
    /// Something was told while a message of the broker was being read; the end of that message shows both at once.
    private var owesShowing = false
    private var processedBrokerEventCount: UInt64 = 0
    /// Whether the reader below is done with everything the broker has sent.
    private var hasReadBrokerEvents: @Sendable () -> Bool = { true }
    private var markBrokerEvents: @Sendable () -> @Sendable () -> Bool = { { true } }
    private var simulationTickCount: Int = 0
    private var questionTask: Task<Void, Never>?
    private var nextNotificationSequence: Int = 1
    private var heldConfirmationAlertWhileLocked: ConfirmationAlertOverlay?
    /// The lock screen stays until a reset has cleared everything behind it.
    private var isResettingKeel: Bool = false
    private var isConnectingAfterReset: Bool = false
    private var observerOrder: [UUID] = []
    private var observers: [UUID: ObserverEntry] = [:]
    internal var cachedPositionRowsEntry: (version: UInt64, now: Date, isReplaying: Bool, moment: ReplayMoment, rows: [PositionRow])?
    internal var cachedPeekPanelEntry: (version: UInt64, now: Date, width: Double, height: Double, isReplaying: Bool, moment: ReplayMoment, isOpen: Bool, isFloating: Bool, vm: PeekPanelViewModel)?
    private var cachedMarketStripEntry: (version: UInt64, now: Date, isReplaying: Bool, moment: ReplayMoment, vm: MarketStripViewModel)?
    private var cachedToolbarStatusEntry: (version: UInt64, now: Date, isReplaying: Bool, moment: ReplayMoment, status: ToolbarStatusSnapshot)?

    // MARK: - The Account on Show (`KeelStore+Account.swift`)

    /// Where the person's IB Gateway is, and Keel's own switch to view only (`KeelStore+Gateway.swift`).
    var gatewayDesk: GatewayDesk

    /// The account whose data stand in Keel: the one IB Gateway named, or the person picked. `nil` until the first connection.
    public private(set) var shownAccount: AccountNumber?
    /// What the store knows of the others, and a change on its way.
    public internal(set) var accountDesk = AccountDesk()
    /// Counts the messages about the shown account, so that a reading that one of them overtook is done again.
    private var accountMessageCount: UInt64 = 0

    // MARK: - Initialization & Test Factory

    public init(
        broker: any KeelBroker,
        simulationControl: (any BrokerSimulationControl)? = nil,
        clock: any KeelClock,
        diskStore: DiskStore,
        settingsStore: SettingsStore? = nil,
        watchlistStore: WatchlistStore? = nil,
        notificationStore: NotificationStore? = nil,
        lockManager: LockManager? = nil,
        lockSymbolList: LockSymbolList? = nil,
        undoStack givenUndoStack: UndoStack? = nil,
        effects: SystemEffects = .silent(),
        replayEngine: ReplayEngine? = nil,
        firstStart: FirstStartContent = .empty,
        useIsolatedSampleDayFolder: Bool = false,
        refreshInterval: Duration = .zero,
        gateway: GatewayRun = GatewayRun(),
        marketConfiguration: MarketHubConfiguration = MarketHubConfiguration(),
        releaseTransport: (any ReleaseTransportProtocol)? = nil,
        releaseInstaller: (any ReleaseInstalling)? = nil,
        currentAppVersion: String = AppVersion.initial.displayString
    ) throws(StorageError) {
        self.broker = broker
        self.marketConfiguration = marketConfiguration
        gatewayDesk = GatewayDesk(gateway)
        self.simulationControl = simulationControl
        self.clock = clock
        self.diskStore = diskStore
        self.postPinKeyGuard = PostPinKeyGuard(clock: clock, log: diskStore.log)
        let undoStack = givenUndoStack ?? UndoStack(log: diskStore.log)
        self.undoStack = undoStack
        self.effects = effects
        self.effectsDesk = SystemEffectsDesk(effects: effects)
        self.releaseUpdate = ReleaseUpdateDesk(
            currentVersion: AppVersion(parsing: currentAppVersion) ?? .initial,
            transport: releaseTransport,
            cacheStore: ReleaseCacheStore(diskStore: diskStore),
            clock: clock,
            log: diskStore.log,
            installer: releaseInstaller
        )
        self.orderThreads = OrderThreads(log: diskStore.log, clock: clock)
        self.useIsolatedSampleDayFolder = useIsolatedSampleDayFolder
        let isolatedSampleDisk: DiskStore? = useIsolatedSampleDayFolder
            ? try DiskStore(rootDirectory: diskStore.sampleDayDirectory, clock: clock, log: diskStore.log)
            : nil
        self.sampleDayDiskStore = isolatedSampleDisk
        let transientAccountDisk = isolatedSampleDisk ?? diskStore
        self.marketDisk = MarketDisk(
            alerts: useIsolatedSampleDayFolder
                ? try DiskStore(rootDirectory: diskStore.simulatedDirectory, clock: clock, log: diskStore.log) : diskStore,
            passing: transientAccountDisk
        )
        self.refreshInterval = refreshInterval
        let resolvedSettingsStore = settingsStore ?? SettingsStore(diskStore: diskStore, undoStack: undoStack)
        let resolvedWatchlistStore = watchlistStore ?? WatchlistStore(
            diskStore: diskStore,
            undoStack: undoStack,
            firstLists: WatchlistSet.firstStart(with: firstStart.lists)
        )
        let resolvedNotificationStore = notificationStore ?? NotificationStore(diskStore: transientAccountDisk, undoStack: undoStack)
        let resolvedLockSymbols = lockSymbolList ?? LockSymbolList(
            diskStore: diskStore, undoStack: undoStack,
            defaultUserSymbols: simulationControl == nil ? [] : LockSymbolList.canonicalDefaultUserSymbols, hasInventedNumbers: simulationControl != nil
        )
        let resolvedLockManager = lockManager ?? LockManager(
            diskStore: diskStore,
            secretStore: effects.secretStore,
            biometricAuth: effects.biometricAuth,
            clock: clock,
            settingsStore: resolvedSettingsStore,
            lockSymbolList: resolvedLockSymbols,
            undoStack: undoStack
        )
        self.settingsStore = resolvedSettingsStore
        self.watchlistStore = resolvedWatchlistStore
        self.notificationStore = resolvedNotificationStore
        self.tradeHistory = TradeHistory(diskStore: diskStore, clock: clock, broker: broker)
        self.lockSymbolList = resolvedLockSymbols
        self.lockManager = resolvedLockManager
        self.replayEngine = replayEngine ?? ReplayEngine(now: clock.now)
        self.market = MarketHub(
            broker: broker, clock: clock, diskStore: transientAccountDisk, configuration: marketConfiguration,
            candles: Self.candleStore(on: transientAccountDisk, clock: clock, isSimulated: simulationControl != nil)
        )
        self.firstStart = firstStart
        self.replayEngine.updateLiveClock(date: clock.now)
        self.configureT27MarketHubCallbacks()
        self.connectReplaySource()
        tradeHistory.connect(to: self)
        dilutedCostDesk.store = self
        anotherMac.connect(to: self)
        releaseUpdate.connect(to: self)
    }

    deinit {
        eventStreamTask?.cancel()
        replayPlaybackTask?.cancel()
        collectedFlushTask?.cancel()
        midnightTask?.cancel()
        quietPrices.watch?.cancel()
    }

    // MARK: - Lifecycle (`start`, `shutdown`, `addObserver`)

    /// Loads persisted state, resolves the startup page (`Portfolio` by default per `FEATURE-SPEC.md` §2 & §8), connects to `broker`, and starts consuming `broker.events()`.
    public func start() async throws {
        guard !isStarted else { return }
        await logged("kept-files") { await loadKept() }
        lockState = await readLockState()
        // The app does not wait for a long history, and shows it without a connection too.
        market.track { [weak self] in await self?.tradeHistory.load() }
        if let problem = await whatKeepsFromGateway() { throw problem }
        try await logged("broker") {
            try await broker.connect()
            await takeOverConnection()
        }
        logState(why: "start")
    }

    /// A part of the start, with its duration or its error.
    func logged(_ part: String, _ work: () async throws -> Void) async rethrows {
        let start = ContinuousClock.now
        do {
            try await work()
            log.write(.app, "started", ["part": part, "took": start.duration(to: .now)])
        } catch {
            log.write(.app, "not-started", ["part": part, "took": start.duration(to: .now), "error": LogFields(error: error)])
            throw error
        }
    }

    /// Everything a start does before, and without, a connection (`KeelStore+Start.swift`).
    func beginWithoutConnection() async {
        lockState = await readLockState()
        connectionState = .disconnected
        await market.start(attachEventStream: false)
        market.handle(.connectionChanged(.disconnected))
        chooseFirstSymbol()
        firstConnectionDesk.place = (navigation.activeSymbol, selection)
        returnAfterUpdate()
        isStarted = true
        releaseUpdate.start()
        beginNewDayAtMidnight()
        tellOfPreviewSoon()
        watchForQuietPrices()
        market.track { [weak self] in await self?.tradeHistory.load() }
        updateMarketNeeds()
        await refreshNotificationsAndUndoState()
        bumpVersion()
    }

    /// Reads what Keel keeps on the disk. A file that cannot be read costs what stands in it, and never the start: the notification about
    /// kept files names it.
    func loadKept() async {
        var missing: [KeptFileNotice] = []
        func reading<Value>(_ url: URL, _ read: () async throws -> Value) async -> Value? {
            do { return try await read() } catch {
                log.failed("read a kept file", error, ["file": url.lastPathComponent])
                missing.append(KeptFileNotice(fileName: url.lastPathComponent, finding: .unreadable))
                return nil
            }
        }
        replayEngine.updateLiveClock(date: clock.now)

        await keepMarketsApart()
        await log.attempt("cleanup interrupted writes") { try await diskStore.cleanupInterruptedWrites() }
        await takeBackNoticesOfTheDemo()
        if useIsolatedSampleDayFolder {
            _ = await reading(diskStore.sampleDayDirectory) { try await diskStore.resetSampleDayDirectory() }
        }

        // Passively read macOS notification authorization state at launch without ever prompting (`PLAN.md` A16).
        notificationPermissionState = await effects.notifier.permissionState()
        canAlertsPassFocus = await effects.notifier.canBeTimeSensitive()

        let loadedSettings = await reading(diskStore.settingsFileURL) { try await settingsStore.load() } ?? KeelSettings()
        applyLoadedSettings(loadedSettings)
        await loadPersistedWorkspaceLayout()
        await giveRandomIds()
        navigation.page = loadedSettings.resolvedLaunchPage

        let wlSnapshot = await reading(diskStore.watchlistsFileURL) { try await watchlistStore.load() }
            ?? WatchlistWorkspaceSnapshot(lists: WatchlistSet.firstStart(with: firstStart.lists))
        watchlists = wlSnapshot.lists
        selectedWatchlistId = wlSnapshot.selectedListId
        watchlistArrangement = WatchlistArrangement(wlSnapshot)
        chartsGridState.keepWindows(of: wlSnapshot.lists)

        // A disk that takes nothing does not keep Keel from starting: what is not saved still counts while Keel runs.
        _ = await reading(diskStore.notificationsFileURL) { try await notificationStore.load(for: nil) }
        await log.attempt("set retention days") { try await notificationStore.setRetentionDays(loadedSettings.notificationRetentionDays, asOf: clock.now) }
        // What belongs to the account that Keel showed last is there before the connection stands; whose the rest is, IB Gateway says.
        accountDesk = AccountDesk(seen: await seenAccounts())
        for account in accountDesk.seen { log.learn(.account(account.number.text)) }
        shownAccount = accountDesk.seen.first?.number
        let previousRules = alertRulesBeforePossibleDeletion()
        alertEngineState = AlertEngineState(
            rules: await reading(marketDisk.alerts.alertsFileURL) { try await keptAlerts(of: shownAccount) } ?? [],
            configuration: loadedSettings.alertConfiguration
        )
        if let previousRules { followDeletedAlertSelection(previousRules: previousRules) }
        await refreshNotificationsAndUndoState()
        await endOutagesOfEarlierRuns()

        _ = await reading(diskStore.lockSymbolsFileURL) { try await lockSymbolList.load() }
        await releaseUpdate.loadCache()
        await beginChangeBook()
        // Asked about when the connection stands; whether the file is whole is said now.
        _ = try? await accountsDisk.allOrderQuestions()
        await tellAboutKeptFiles(also: missing)
    }

    /// The broker is connected: takes over the account, and listens to the broker from then on.
    func takeOverConnection() async {
        let attempt = firstConnectionDesk.number
        firstConnectionDesk.isTakingOver = true
        // After a reset, or a start without a connection, the person may have gone to a stock before.
        let place = firstConnectionDesk.place
        let isAtItsPlace = isAwaitingFirstConnection && !(place.map { $0.symbol == navigation.activeSymbol && $0.selection == selection } ?? false)
        // Listened to from here on: what the broker said before it was connected is not a lost connection.
        if let beforeListeningHook { await beforeListeningHook() }
        let feed = broker.eventFeed()
        let stream = feed.events
        hasReadBrokerEvents = feed.isRead
        markBrokerEvents = feed.mark

        // Prime initial broker state synchronously before returning so callers never race the async event task.
        let state = await broker.connectionState()
        if isAwaitingFirstConnection, !state.isConnected {
            firstConnectionDesk.isTakingOver = false
            return
        }
        connectionState = state
        gatewayInfo = await broker.gatewayInfo()
        if let gw = gatewayInfo {
            dataBudget = gw.budget
        }
        await beginWithConnectedAccount()
        beginNewDayAtMidnight()
        watchForQuietPrices()
        liveBulletins = await broker.bulletins()
        await log.attempt("set gateway connected") { try await lockSymbolList.setGatewayConnected(connectionState.isConnected) }
        await startT27MarketHub()
        // The app does not wait for the news: a Gateway that is slow with them would hold up the window.
        market.track { [weak self, broker] in
            guard let found = try? await broker.headlines(symbol: nil, limit: 16), let self else { return }
            let known = Set(self.liveHeadlines.map(\.id))
            self.liveHeadlines += found.filter { !known.contains($0.id) }
            self.recordCollectedNumberChange()
        }
        await resumeAlertWatch()
        // Keel was quit or reset while it read all this.
        guard attempt == firstConnectionDesk.number else { return }
        isStarted = true
        releaseUpdate.start()
        tellOfPreviewSoon()
        isAwaitingConnectionAfterReset = false
        firstConnectionDesk = FirstConnectionDesk(number: firstConnectionDesk.number)
        eventStreamTask?.cancel()
        eventStreamTask = Task { @MainActor [weak self] in
            for await event in stream {
                guard !Task.isCancelled, let self else { break }
                self.isProcessingBrokerEvent = true
                await self.processBrokerEvent(event)
                self.isProcessingBrokerEvent = false
                if self.owesShowing { self.bumpVersion() }
                self.processedBrokerEventCount &+= 1
            }
        }

        if !isAtItsPlace {
            if place != nil { selection = nil }
            chooseFirstSymbol()
        }
        updateMarketNeeds()
        await findKeptOrders()
        await flushBrokerEvents()
        if waitsForFirstAnswers { await market.settled() }
        await refreshNotificationsAndUndoState()
        bumpVersion()
    }

    /// One notification names every file that could not be read as it was.
    func tellAboutKeptFiles(also others: [KeptFileNotice] = []) async {
        var notices = others + (await diskStore.takeKeptFileNotices())
        if let sampleDayDiskStore { notices += await sampleDayDiskStore.takeKeptFileNotices() }
        if hasAlertsOfItsOwn { notices += await marketDisk.alerts.takeKeptFileNotices() }
        guard !notices.isEmpty else { return }
        var damaged: [String] = [], history: [String] = [], newer: [String] = [], unreadable: [String] = [], copies: [String] = []
        for notice in notices {
            switch notice.finding {
            case .damaged(let copyPath):
                // The imported trades begin empty again: nothing of them is in use.
                if notice.fileName == diskStore.historyDatabaseURL.lastPathComponent {
                    if !history.contains(notice.fileName) { history.append(notice.fileName) }
                } else {
                    damaged.append(notice.fileName)
                }
                copies.append(copyPath)
            case .newerVersion: newer.append(notice.fileName)
            case .unreadable: unreadable.append(notice.fileName)
            }
        }
        let sentences = [("filesDamaged", damaged), ("historyDamaged", history), ("filesNewer", newer), ("filesUnreadable", unreadable)].compactMap { key, names in
            names.isEmpty ? nil : Localizer.english.slotted("notifications.text.\(key)", ["files": names.joined(separator: ", ")])
        }
        let item = NotificationItem(
            // Files that are left alone are found again at every start: that is one entry, not one more each time.
            id: copies.isEmpty ? "kept-files" : nextGeneratedNotificationId(prefix: "kept-files"),
            timestamp: clock.now,
            kind: .system,
            title: Localizer.english.string("notifications.text.files"),
            body: sentences.joined(separator: "\n"),
            facts: copies.map { NotificationFact(label: "Kept as", value: $0) },
            isUnread: true
        )
        await log.attempt("keep a notification") { try await notificationStore.append(item, of: .everyone, asOf: clock.now) }
        tellOfEntry(item, orderId: nil, isKept: true)
    }

    /// Cleanly cancels background event & replay tasks and disconnects the broker so zero tasks outlive tests.
    public func shutdown() async {
        if isStarted {
            await persistWorkspaceLayoutIfModified()
            await stopAlertWatch()
        }
        firstConnectionDesk.endAttempt()
        gatewayDesk.endRetry()
        outageDesk.endTasks()
        releaseUpdate.stop()
        cancelAndClearPeekNewsArticle()
        abortActiveReviewForShutdown()
        collectedFlushTask?.cancel()
        collectedFlushTask = nil
        questionTask?.cancel()
        questionTask = nil
        hasPendingCollectedChanges = false
        replayPlaybackTask?.cancel()
        replayPlaybackTask = nil
        _ = replayEngine.pause()

        midnightTask?.cancel()
        quietPrices.watch?.cancel()
        trading.stopWatch?.cancel()
        trading.stopWatch = nil
        trading.watchedStopsTask?.cancel()
        trading.watchedStopsTask = nil
        midnightTask = nil
        eventStreamTask?.cancel()
        eventStreamTask = nil
        isProcessingBrokerEvent = false
        postPinKeyGuard.disarm()
        if isStarted { log.write(.app, "store-closed") }
        isStarted = false
        await stopT27MarketHub()
        await broker.disconnect()
        // An order that was on its way has its question on the disk before Keel is gone.
        await questionsAreKept()
        await tradeHistory.finishPendingWrites()
        await tradeHistory.close()
        bumpVersion()
    }

    /// Everything of the account and of the market leaves the store, and Keel is as on its first day: not connected, on the
    /// first page, with what the reset keeps.
    private func beginAgainAfterReset() async {
        await layoutWrite?.value
        let priorLines = market.captureActiveSubscriptions()
        let lastEvent = eventStreamTask
        isStarted = false
        await shutdown()
        // An event that was being read when the broker was disconnected must not come back in.
        await lastEvent?.value
        // Release the old MarketHub's refcounts while disconnected so the broker opens no stale lines after reset (`A177`).
        await market.releaseCapturedSubscriptions(priorLines)

        connectionState = .disconnected
        lastDisconnectedAt = clock.now
        // Reset Keel took the address of IB Gateway along: with the next one Keel connects by itself (`A112`).
        isAwaitingConnectionAfterReset = !isOnGateway
        firstConnectionDesk.state = isOnGateway ? .withoutAddress : .afterReset
        firstConnectionDesk.place = nil
        accountDesk = AccountDesk()
        shownAccount = nil
        activeOutageNotificationId = nil
        lastOutageRecovery = nil
        outageDesk.forget()
        gatewayInfo = nil
        dataBudget = BrokerDataBudget()
        liveAccount = nil
        liveAccountPnL = nil
        livePositions = []
        liveOpenOrders = []
        liveUnshownOpenOrders = []
        ordersCameAt = [:]
        liveCompletedOrders = []
        liveExecutions = []
        await tradeHistory.forgetEverything()
        departedSelection = nil
        contractsById = [:]
        equityAndIndexContractIdsBySymbol = [:]
        liveQuotesByContractId = [:]
        pendingQuotesWhileDisconnected = [:]
        liveBarsBySeries = [:]
        liveHeadlines = []
        liveBulletins = []
        nextQuotesPruneAt = Self.liveQuotesCacheCap
        nextContractsPruneAt = Self.contractsCacheCap
        nextBarsPruneAt = Self.liveBarsCacheCap
        nextFastMovePruneAt = Self.fastMoveWindowsCacheCap

        _ = replayEngine.returnToLive()
        replayEngine.source = nil
        connectReplaySource()
        market.onChange = nil
        let candleDisk = sampleDayDiskStore ?? diskStore
        await log.attempt("clear the candles") { try await market.candles?.clear() }
        market = MarketHub(
            broker: broker, clock: clock, diskStore: candleDisk, configuration: marketConfiguration,
            candles: Self.candleStore(on: candleDisk, clock: clock, isSimulated: simulationControl != nil)
        )
        configureT27MarketHubCallbacks()

        navigation = NavigationState(page: .portfolio)
        selection = nil
        multiSelectedPositionIds = []
        overlays = WorkspaceOverlayState()
        contextMenuHandler = nil
        heldConfirmationAlertWhileLocked = nil
        auxiliaryWindowsBehind = []
        frontPopOutSetId = nil
        activeOrderDraft = nil
        isActiveOrderDraftTouched = false
        parkedOrderDraftsByKey = [:]
        isOrderReviewOpen = false
        isWhatIfOpen = false
        holdPrices = false
        simulationTickCount = 0
        suppressCancelOrderAlertToday = false
        notificationsCategory = .needsAction
        let tradingObserver = trading.observer
        trading.factQuestions.values.forEach { $0.cancel() }
        trading.aroundTheClockQuestions.values.forEach { $0.cancel() }
        trading = TradingWorkspace()
        trading.observer = tradingObserver
        accountState = AccountWorkspaceState()
        portfolioState = PortfolioWorkspaceState()
        watchlistUIState = WatchlistUIState()
        tradeChartState = TradeChartWorkspaceState()
        tradeDetailState = TradeDetailWorkspaceState()
        chartsGridState = ChartsGridWorkspaceState()
        peekState = PeekWorkspaceState()
        alertBarFeeds = [:]
        usualSlotVolumes = [:]
        nextAlertBarRequests = [:]
        await restartAlertWatch()
        symbolsWithoutContract = []
        postPinKeyGuard.disarm()
        heldReturn.end()
        waitingAdds.end()
        chartsAddPointedSymbol = nil
        pastQuotes = [:]
        cachedPositionRowsEntry = nil
        cachedMarketStripEntry = nil
        cachedToolbarStatusEntry = nil

        await loadKept()
        applyWorkspaceLayout(Self.defaultWorkspaceLayoutRecord)
        savedLayoutRecord = currentWorkspaceLayoutRecord()
        lockSymbols = nil
        await refreshLockSymbols()
        chooseFirstSymbol()
        isStarted = true
        await refreshNotificationsAndUndoState()
    }

    /// The connection that a person makes after a reset. The simulated market begins its day again.
    private func connectAfterReset() async {
        if firstConnectionDesk.state == .afterReset {
            guard !isConnectingAfterReset else { return }
            isConnectingAfterReset = true
            defer { isConnectingAfterReset = false }
            firstConnectionDesk.whyInLog = "connected after a reset"
            await simulationControl?.resetToCanonicalMoment()
        }
        await connect()
    }

    @concurrent private nonisolated static func turnOnSharedThreads() async {}

    /// Drains all pending `broker.events()` emissions and any in-flight actor persistence triggered by them deterministically.
    public func flushBrokerEvents(cycles: Int = 12) async {
        // How many turns a message needs on its way to the reader is not known: on a busy Mac more than a few.
        let isCaughtUp = markBrokerEvents()
        await Self.wait(until: isCaughtUp)
        let requiredIdleTurns = max(2, cycles)
        let maxTotalTurns = max(requiredIdleTurns * 4, 48)
        var idleTurns = 0
        var totalTurns = 0
        while idleTurns < requiredIdleTurns, !Task.isCancelled {
            let countBefore = processedBrokerEventCount
            await Task.yield()
            // An event of the stream comes by way of the shared threads. On a busy Mac that takes longer than many turns of this one.
            await Self.turnOnSharedThreads()
            totalTurns += 1
            if isProcessingBrokerEvent || processedBrokerEventCount != countBefore || !hasReadBrokerEvents() {
                idleTurns = 0
                if totalTurns >= maxTotalTurns, !isProcessingBrokerEvent, isCaughtUp() {
                    break
                }
            } else {
                idleTurns += 1
            }
        }
    }

    /// Gives way until the condition holds. A wait that takes longer rests between two looks.
    static func wait(until isDone: @Sendable () -> Bool) async {
        var looks = 0
        while !isDone(), !Task.isCancelled {
            looks += 1
            if looks < 200 { await Task.yield() } else { try? await Task.sleep(for: .milliseconds(1)) }
        }
    }

    public func resetPerformanceCounters() {
        viewModelBuildCount = 0
        evaluatedAlertRuleCount = 0
    }

    /// Registers a surface that shows something of this store.
    ///
    /// The store asks `isVisible` before every call and leaves out a surface that cannot be seen; one that comes into sight
    /// is called before it is drawn. A surface that has just gone out of sight is told once, so that it can put away what it
    /// laid over the window (a popover, a menu), and not again until it is back.
    @discardableResult
    public func addObserver(
        isVisible: (@MainActor () -> Bool)? = nil,
        restsWithMainWindow: Bool? = nil,
        _ observer: @escaping @MainActor () -> Void
    ) -> UUID {
        // Who says when it can be seen is a surface of the main window, unless it says otherwise (A21).
        let rests = restsWithMainWindow ?? (isVisible != nil)
        let isVisible = isVisible ?? { true }
        let id = UUID()
        observerOrder.append(id)
        observers[id] = ObserverEntry(
            isVisible: isVisible,
            restsWithMainWindow: rests,
            callback: observer,
            lastDeliveredVersion: stateVersion,
            wasVisible: isVisible() && (isMainWindowSeen || !rests)
        )
        return id
    }

    public func removeObserver(_ id: UUID) {
        if observers.removeValue(forKey: id) != nil {
            observerOrder.removeAll { $0 == id }
        }
    }

    /// Registers a synchronous callback notified whenever `isMainWindowSeen` transitions (`A138`).
    @discardableResult
    public func addMainWindowSeenObserver(_ observer: @escaping @MainActor (Bool) -> Void) -> UUID {
        let id = UUID()
        mainWindowSeenObserverOrder.append(id)
        mainWindowSeenObservers[id] = observer
        return id
    }

    public func removeMainWindowSeenObserver(_ id: UUID) {
        if mainWindowSeenObservers.removeValue(forKey: id) != nil {
            mainWindowSeenObserverOrder.removeAll { $0 == id }
        }
    }

    /// Registers a synchronous callback notified whenever a popped-out chart window changes visibility (`A138`).
    @discardableResult
    public func addChartsWindowSeenObserver(_ observer: @escaping @MainActor (String, Bool) -> Void) -> UUID {
        let id = UUID()
        chartsWindowSeenObserverOrder.append(id)
        chartsWindowSeenObservers[id] = observer
        return id
    }

    public func removeChartsWindowSeenObserver(_ id: UUID) {
        if chartsWindowSeenObservers.removeValue(forKey: id) != nil {
            chartsWindowSeenObserverOrder.removeAll { $0 == id }
        }
    }

    /// Whether the popped-out chart window of `setId` is currently visible (not covered, minimized, or app-hidden) (`A138`).
    public func isChartsWindowSeen(setId: String) -> Bool {
        !isAppHidden && !chartsWindowsOutOfSight.contains(setId)
    }

    /// Whether at least one popped-out chart window is currently visible (`A138`).
    public var hasAnySeenPopOutChartsWindow: Bool {
        !isAppHidden && chartsGridState.poppedOutWindows.contains { !chartsWindowsOutOfSight.contains($0.setId) }
    }

    /// Immediately refreshes any observer whose surface became visible after missing one or more store updates.
    public func refreshNewlyVisibleObservers() {
        let currentVersion = stateVersion
        let snapshotOrder = observerOrder
        for id in snapshotOrder {
            guard let entry = observers[id],
                  entry.lastDeliveredVersion < currentVersion,
                  canBeSeen(entry) else {
                continue
            }
            deliver(currentVersion, to: id, isVisible: true)
        }
    }

    /// Refreshes visible surfaces of the main window once while it remains minimized (for example right after
    /// unlocking, so its backing store and Dock snapshot reflect current state without opening it or waking quotes).
    public func refreshVisibleMainWindowObserversOnce() {
        let currentVersion = stateVersion
        let snapshotOrder = observerOrder
        for id in snapshotOrder {
            guard let entry = observers[id],
                  entry.lastDeliveredVersion < currentVersion,
                  entry.restsWithMainWindow,
                  entry.isVisible() else {
                continue
            }
            deliver(currentVersion, to: id, isVisible: false)
        }
    }

    // MARK: - Computed Selectors (Appearance, Effective Live vs Replay, Strip, Toolbar, Gate)

    public var isLocked: Bool {
        lockState?.isLocked ?? false
    }

    public var isResolvedLightAppearance: Bool {
        switch settings.theme {
        case .light: return true
        case .dark: return false
        case .auto: return systemIsLightAppearance
        }
    }

    public var activePage: WorkspacePageId {
        navigation.page
    }

    public var activeSymbol: String {
        navigation.activeSymbol
    }

    /// The symbol of `Trade › Buy` / `Sell` and of their keys: that of what the page in front marks, an index too (it cannot be traded, and
    /// then neither command acts on another stock); without a mark the symbol of the page (`PeekSelection.swift`, A122).
    public var effectiveTradeSymbol: String {
        markedSelection.flatMap(symbolOfKeys) ?? navigation.activeSymbol
    }

    /// Active global trade gate (`isAllowed == false` when locked, replaying, disconnected, or Read-Only API).
    public var tradeGate: TradeActionGate {
        currentTradeGate(forSymbol: nil)
    }

    /// Evaluates the trade gate, optionally checking whether `symbol` is a read-only index.
    public func currentTradeGate(forSymbol rawSymbol: String?) -> TradeActionGate {
        let assetKind = rawSymbol.flatMap { knownContract(forSymbol: $0)?.kind }
        let m = replayEngine.moment
        let dayLabel = m.calendarDate.label
        return phraseBook.tradeGate(
            isLocked: isLocked,
            isReplaying: replayEngine.isReplaying,
            replayDayOffset: m.calendarDayOffset,
            replayDayLabel: dayLabel,
            replayCalendarMinuteET: m.calendarMinuteET,
            // While Keel goes to another account nothing can be sent in either.
            isConnected: connectionState.isConnected && connectionState.accountId == shownAccount,
            areServersAway: isOnlyIBKRAway,
            isReadOnly: isReadOnlyAPI,
            readOnlyReasons: readOnlyReasons,
            targetAssetKind: assetKind,
            targetSymbol: rawSymbol
        )
    }

    /// Whatever the cause (`readOnlyReasons`): Keel sends no orders.
    public var isReadOnlyAPI: Bool { !readOnlyReasons.isEmpty }

    /// Persistent connection banner (`nil` when connected & writable with no unacknowledged outage recovery).
    public var connectionBanner: ConnectionBannerState? {
        connectionBanners.first
    }

    /// The positions at the moment on show: none on an earlier day, which IB does not know.
    public var effectivePositions: [Position] {
        if replayEngine.isReplaying {
            return replayEngine.replayedPositions()
        }
        return livePositions
    }

    /// The working orders of today; none on an earlier day.
    public var effectiveOpenOrders: [Order] {
        guard isPortfolioKnown else { return [] }
        return replayEngine.isReplaying ? liveOpenOrders.filter(hadBeenPlaced) : liveOpenOrders
    }

    /// When an order came that was not there before: IBKR names no such time (`KeelStore+PastMoment.swift`).
    var ordersCameAt: [String: Date] = [:]

    /// The orders of today that have ended at the moment on show; none on an earlier day.
    public var effectiveCompletedOrders: [CompletedOrder] {
        // Those of the calendar day, as Filled has them (`A103`).
        let day = newYorkDay, ended = liveCompletedOrders.filter { $0.hasEnded(onOrAfter: day) }
        guard replayEngine.isReplaying else { return ended }
        return isPortfolioKnown ? ended.filter { isKnownYet($0.completedAt ?? .distantPast) } : []
    }

    /// Look up a quote strictly by `Contract.id` (`ANSWERS.md` & `T21`), marking it `.frozen` during an outage or returning the replayed historical quote while replaying.
    public func quote(for contract: Contract) -> Quote? {
        if replayEngine.isReplaying {
            return pastQuote(for: contract)
        }
        guard let q = liveQuotesByContractId[contract.id] else { return nil }
        return market.marked(connectionState.isConnected ? q : Self.frozenCopy(of: q), contractId: contract.id)
    }

    /// Convenience lookup resolving a US stock, ETF, or index symbol to its canonical non-option `Contract.id` first.
    public func equityOrIndexQuote(forSymbol rawSymbol: String) -> Quote? {
        if let cid = equityAndIndexContractIdsBySymbol[rawSymbol], let contract = contractsById[cid] {
            return quote(for: contract)
        }
        let norm = (try? Contract.normalizeUSSymbol(rawSymbol))
            ?? rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let cid = equityAndIndexContractIdsBySymbol[norm], let contract = contractsById[cid] {
            return quote(for: contract)
        }
        return knownContract(forSymbol: norm).flatMap(quote(for:))
    }

    /// Current Market Strip presentation model (`SPX/NDX/RUT/VIX`, night `SPY/QQQ/IWM` ETF stand-ins, `Closed` & inverse `VIX`, optional mini-charts, frozen state).
    public var marketStrip: MarketStripViewModel {
        let m = replayEngine.moment
        let now = clock.now
        if let cached = cachedMarketStripEntry,
           isCurrent(version: cached.version, builtAt: cached.now, now: now),
           cached.isReplaying == replayEngine.isReplaying,
           cached.moment == m {
            return cached.vm
        }
        viewModelBuildCount &+= 1
        let ts = m.isLive ? now : m.timestamp
        let lostText = currentLostConnectionTimeText()
        let peekIdx: String?
        if case .index(let sym) = selection {
            peekIdx = sym
        } else {
            peekIdx = nil
        }
        let built = MarketStripViewModel.build(
            settings: settings,
            timestamp: ts,
            replayMoment: m.isLive ? nil : m,
            instruments: marketStripInstruments(),
            isConnected: connectionState.isConnected,
            areServersAway: isOnlyIBKRAway,
            lostConnectionTimeText: lostText,
            isPeekOpen: overlays.isPeekOpen,
            peekSelectedIndexSymbol: peekIdx,
            noPricesSince: m.isLive ? quietPrices.toldSince : nil,
            schedule: marketSchedule,
            localizer: localizer
        )
        cachedMarketStripEntry = (stateVersion, now, replayEngine.isReplaying, m, built)
        return built
    }

    /// Bare toolbar status snapshot (`DU0000000`, `PAPER`/`LIVE`, session status, replay indicator, Bell badge; zero green dot or gear button).
    public var toolbarStatus: ToolbarStatusSnapshot {
        let m = replayEngine.moment
        let now = clock.now
        if let cached = cachedToolbarStatusEntry,
           isCurrent(version: cached.version, builtAt: cached.now, now: now),
           cached.isReplaying == replayEngine.isReplaying,
           cached.moment == m {
            return cached.status
        }
        viewModelBuildCount &+= 1
        let refDate = m.isLive ? now : m.timestamp
        let sessionText = phraseBook.toolbarSessionStatus(schedule: marketSchedule, at: refDate)
        let replayText: String?
        if replayEngine.isReplaying {
            let phrases = TradingPhrases(localizer: localizer, now: now)
            replayText = localizer.format("replay.replayingDate", phrases.day(m.calendarDate))
        } else {
            replayText = nil
        }
        // The dot stands between the account and the hours.
        let dot = titledAccount == nil ? "" : "\u{00B7} "
        let sub = replayText.map { "\(dot)\($0) \u{00B7} \(sessionText)" } ?? dot + sessionText
        let built = ToolbarStatusSnapshot(
            pageTitle: phraseBook.pageTitle(navigation.page),
            account: titledAccount,
            accountsOfLogin: accountsOfLogin,
            isDemo: isDemo && titledAccount != nil,
            // Without an account there is nothing to call live or paper.
            accountModeBadgeText: titledAccount.map(modeText) ?? "",
            isConnected: connectionState.isConnected,
            sessionStatusText: sessionText,
            replayStatusText: replayText,
            subtitleText: sub,
            showBackToTodayButton: replayEngine.isReplaying,
            backToTodayButtonTitle: localizer.string("toolbar.backToToday"),
            displayMode: navigation.activeDisplayMode,
            isQuickLookOpen: overlays.isPeekOpen,
            isQuickLookPossible: isPreviewPossible,
            notificationBadge: shownNotificationBadge
        )
        cachedToolbarStatusEntry = (stateVersion, now, replayEngine.isReplaying, m, built)
        return built
    }

    /// Replay timeline presentation model for the active trade date.
    public func replayTimelineViewModel(trackWidth: Double = 876.0, trackHeight: Double = 50.0) -> ReplayTimelineViewModel {
        viewModelBuildCount &+= 1
        return replayEngine.timelineViewModel(
            trackWidth: trackWidth,
            trackHeight: trackHeight,
            liveDayPnL: knownDayPnL,
            areTradeDetailsVisible: settings.showTradeDetails,
            localizer: localizer
        )
    }

    // MARK: - Menus, Shortcuts, & Escape Routing (`CommandRouter`)

    /// A new order is being written: no review, no question and no change of a working order.
    var isOrderFormOpen: Bool {
        overlays.sheet?.id == Self.orderWindowSheetId && overlays.confirmationAlert == nil && !isOrderReviewOpen
            && orderInChange == nil && activeOrderDraft != nil
    }

    /// `B` and `S`: the side of the order that is being written, or a new order.
    private func openOrChangeTicket(to side: OrderSide) async -> Bool {
        guard isOrderFormOpen else {
            if let option = optionForTradeMenu { return await openOrderTicket(for: option, side: side) }
            return openOrderTicket(symbol: effectiveTradeSymbol, side: side)
        }
        guard var ticket = orderTicket() else { return false }
        ticket.chooseSide(side)
        updateOrderDraft(ticket.draft)
        return true
    }

    public func commandMenuState() -> CommandMenuState {
        let sym = effectiveTradeSymbol
        let isTradable = !sym.isEmpty && knownContract(forSymbol: sym)?.kind != .index
        let canAlert = isTradable || (!sym.isEmpty && settings.alertConfiguration.allowIndexAlerts)
        let hasPos = positionForTradeMenu != nil
        let hasWorking = !ordersOfCancelAll.isEmpty
        let modalBusy = (overlays.sheet != nil) || (overlays.confirmationAlert != nil) || isOrderReviewOpen

        var state = CommandMenuState(
            page: navigation.page,
            tradeSymbol: sym,
            tradeOptionName: optionForTradeMenu.map { TradingPhrases(localizer: localizer, now: clock.now).contractName($0) },
            isTradeSymbolTradable: isTradable,
            canTradeSymbolCarryAlert: canAlert,
            displayMode: navigation.activeDisplayMode,
            isTradeChartListActive: navigation.page == .trade && navigation.tradeSubView == .chart && navigation.tradeDisplayMode == .list,
            isQuickLookOpen: overlays.isPeekOpen,
            isQuickLookPossible: isPreviewPossible,
            isReplaying: replayEngine.isReplaying,
            isConnected: connectionState.isConnected,
            whyNoReconnect: lacksGatewayAddress ? gatewayAddressAsked : nil,
            isReadOnlyAPI: isReadOnlyAPI,
            holdPrices: holdPrices,
            isSidebarVisible: isSidebarVisible,
            isMarketStripVisible: settings.showMarketStrip,
            areTradeDetailsVisible: settings.showTradeDetails,
            isReplayTimelineCollapsed: replayEngine.isCollapsed,
            isToolbarVisible: isToolbarVisible,
            isFullScreen: isFullScreen,
            isPopOutWindow: chartsGridState.poppedOutWindows.contains { $0.setId == frontPopOutSetId },
            keepOnTop: chartsGridState.poppedOutWindows.first { $0.setId == frontPopOutSetId }?.keepOnTop ?? false,
            hasAuxiliaryWindowOpen: overlays.auxiliaryWindow != nil,
            isModalSheetOrAlertOpen: modalBusy,
            isOrderFormOpen: isOrderFormOpen,
            theme: settings.theme,
            isResolvedLightAppearance: isResolvedLightAppearance,
            glassLevel: glassLevel,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast,
            showBorders: showBorders,
            reduceMotion: reduceMotion,
            isWindowInactive: isWindowInactive,
            riseAndFallSwapped: settings.riseAndFall.isSwapped,
            hollowRisingCandles: settings.candleStyle == .hollowRising,
            showVolumeProfile: settings.showVolumeProfile,
            showMovingAverages: settings.showMovingAverages,
            // What is on its way will be there in a moment: ⌘Z waits for it.
            undoLabel: changesOnTheWay.isEmpty ? undoSnapshot.undoLabel.map(explained) : "",
            redoLabel: changesOnTheWay.isEmpty ? undoSnapshot.redoLabel.map(explained) : "",
            hasPositionForSymbol: hasPos,
            hasWorkingOrders: hasWorking,
            hasStopForPosition: stopForTradeMenu != nil,
            isLocked: isLocked,
            tradeGate: currentTradeGate(forSymbol: sym),
            canCopySelection: !modalBusy && copyableSelectionText() != nil,
            hasSimulation: simulationControl != nil
        )
        state.areServersAway = areServersAway
        return state
    }

    /// Current localized 8-section menu bar model (`Keel`, `File`, `Edit`, `View`, `Trade`, `Window`, `Help`, `Simulate`).
    public func menus() -> [MenuSection] {
        CommandRouter.menus(for: commandMenuState(), localizer: localizer)
    }

    /// Dispatches a menu or toolbar command by `CommandId`, returning `false` when dimmed or blocked.
    @discardableResult
    public func dispatchCommand(_ id: CommandId) async -> Bool {
        let act = LoggedAct(log, "command", ["command": id.rawValue]); defer { act.end() }
        let currentMenus = menus()
        if let item = CommandRouter.find(id, in: currentMenus), !item.isEnabled {
            return act.no("it is dimmed")
        }
        if isLocked && id != .lock && !id.isSystemCommand {
            return act.no("Keel is locked")
        }
        let isDone = await carryOut(id)
        if isDone, id.showsInMainWindow { openMainWindowIfClosed?() }
        return act.said(isDone)
    }

    private func carryOut(_ id: CommandId) async -> Bool {

        heldReturn.end()
        // Close transient menus on command invocation.
        let closedMenu = overlays.openMenuId != nil || overlays.contextMenu != nil
        overlays.openMenuId = nil
        overlays.contextMenu = nil

        if id.isSystemCommand {
            bumpVersion()
            return true
        }

        // A04: on the Charts page these two commands act on the set shown there.
        if navigation.page == .charts, id == .addSymbol || id == .popOut {
            return id == .addSymbol ? await openChartsAddSymbolPopover() : await popOutChartsSet()
        }
        // A21: the calendar belongs to the replay bar under the chart; the window commands act on real windows.
        if id == .replayDay {
            await selectSymbol(navigation.activeSymbol, page: .trade, tradeSubView: .chart)
            setDisplayMode(.list, for: .trade)
        }
        if await runWindowCommand(id) { return true }

        switch id {
        // Keel
        case .about:
            openSettings(pane: .about)
            return true
        case .checkForUpdates:
            openSettings(pane: .about)
            releaseUpdate.startManualCheck()
            return true
        case .settings:
            openSettings(pane: auxiliaryWindow("settings")?.settingsPane ?? lastSettingsPane)
            return true
        case .lock:
            return await lockWorkspace()

        // File
        case .search:
            togglePopover("palette")
            return true
        case .addSymbol:
            togglePopover("watchlist.add")
            return true
        case .newList:
            openSheet("watchlist.lists", argument: "new")
            if !isReviewBeingSent { return true }
        case .manageLists:
            openSheet("watchlist.lists")
            if !isReviewBeingSent { return true }
        case .popOut:
            return await popOutChartsSet()

        // Edit
        case .undo:
            return await performUndo()
        case .redo:
            return await performRedo()
        case .copy:
            if let text = copyableSelectionText() {
                await effects.pasteboard.copyText(text)
            }
        case .find:
            if findOnPage?() != true {
                togglePopover("palette")
                return true
            }

        // View
        case .portfolio:
            let willChange = navigation.page != .portfolio
            await navigate(to: .portfolio)
            if willChange { return true }
        case .trade:
            let hasSymbol = !navigation.activeSymbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            await selectSymbol(navigation.activeSymbol, page: .trade, tradeSubView: .chart)
            if hasSymbol { return true }
        case .charts:
            let willChange = navigation.page != .charts
            await navigate(to: .charts)
            if willChange { return true }
        case .history:
            let willChange = navigation.page != .history
            await navigate(to: .history)
            if willChange { return true }
        case .notifications:
            let willChange = navigation.page != .notifications
            await navigate(to: .notifications)
            if willChange { return true }
        case .asList:
            setDisplayMode(.list)
            if !closedMenu { return true }
        case .asGallery:
            setDisplayMode(.gallery)
            if !closedMenu { return true }
        case .quickLook:
            toggleQuickLook()
        case .sidebar:
            await setSidebarVisible(!isSidebarVisible)
            return true
        case .strip:
            if (await log.attempt("set show market strip") { try await setShowMarketStrip(!settings.showMarketStrip) }) != nil {
                return true
            }
        case .themeAuto:
            if (await log.attempt("set theme") { try await setTheme(.auto) }) != nil { return true }
        case .themeLight:
            if (await log.attempt("set theme") { try await setTheme(.light) }) != nil { return true }
        case .themeDark:
            if (await log.attempt("set theme") { try await setTheme(.dark) }) != nil { return true }
        case .switchTheme:
            if (await log.attempt("set theme") { try await setTheme(isResolvedLightAppearance ? .dark : .light) }) != nil {
                return true
            }
        case .vap:
            await setVolumeProfileVisible(!settings.showVolumeProfile)
            return true
        case .ma:
            await setMovingAveragesVisible(!settings.showMovingAverages)
            return true
        case .hollow:
            let nextStyle: CandleStyleChoice = (settings.candleStyle == .hollowRising) ? .allFilled : .hollowRising
            changesOnTheWay.begin(); defer { changesOnTheWay.end() }
            if let updated = (await log.attempt("set candle style") { try await settingsStore.setCandleStyle(nextStyle) }) {
                applyLoadedSettings(updated)
                await refreshUndoSnapshot()
            }
        case .details:
            await setTradeDetailsVisible(!settings.showTradeDetails)
            return true
        case .timeline:
            await setReplayTimelineCollapsed(!replayEngine.isCollapsed)
            return true
        case .toolbar:
            isToolbarVisible.toggle()

        // Trade
        case .buy:
            return await openOrChangeTicket(to: .buy)
        case .sell:
            return await openOrChangeTicket(to: .sell)
        case .stopTarget:
            return await openProtectiveStopTicket()
        case .closePos:
            guard let position = positionForTradeMenu else { return false }
            return await openClosingReview(contractId: position.contract.id)
        case .cancelAll:
            return askCancelAllOrders()
        case .chain:
            let hasSymbol = !effectiveTradeSymbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            await selectSymbol(effectiveTradeSymbol, page: .trade, tradeSubView: .optionChain)
            if hasSymbol { return true }
        case .book:
            await selectSymbol(effectiveTradeSymbol, page: .trade, tradeSubView: .chart)
            setDisplayMode(.list, for: .trade)
            if !settings.showTradeDetails {
                await setTradeDetailsVisible(true)
            }
            selectTradeDetailTab(.book)
        case .whatIf:
            // Where it can be seen the command closes it again; from anywhere else it opens it.
            let isShown = isWhatIfOpen && navigation.page == .portfolio && navigation.portfolioDisplayMode == .list
            await navigate(to: .portfolio)
            setDisplayMode(.list, for: .portfolio)
            isWhatIfOpen = !isShown
        case .alert:
            openSheet("alertwin", argument: effectiveTradeSymbol)
            if !isReviewBeingSent { return true }
        case .replayDay:
            togglePopover("timeline.calendar")
            return true
        case .prevDay:
            _ = stepReplayDay(-1)
            return true
        case .nextDay:
            _ = stepReplayDay(1)
            return true
        case .today:
            _ = returnToLive()
            return true
        case .reconnect:
            await reconnectNow()

        // Window & Help
        case .mainWin, .keelWin:
            overlays.auxiliaryWindow = nil
        case .shortcuts:
            openAuxiliaryWindow("settings.shortcuts")
            return true
        case .noteProblem:
            openProblemSheet()
        case .makeCard:
            cards.open()

        // Simulate
        case .gClear:
            glassLevel = .clear
        case .gDefault:
            glassLevel = .default
        case .gTinted:
            glassLevel = .tinted
        case .reduced:
            reduceTransparency.toggle()
        case .contrast:
            increaseContrast.toggle()
        case .borders:
            showBorders.toggle()
        case .motion:
            reduceMotion.toggle()
        case .inactive:
            isWindowInactive.toggle()
        case .udSwap:
            let nextPolarity: RiseAndFallColorChoice = settings.riseAndFall.isSwapped ? .greenUp : .redUp
            changesOnTheWay.begin(); defer { changesOnTheWay.end() }
            if let updated = (await log.attempt("set rise and fall") { try await settingsStore.setRiseAndFall(nextPolarity) }) {
                applyLoadedSettings(updated)
                await refreshUndoSnapshot()
            }
        case .connection:
            await setSimulatedConnection(up: !connectionState.isConnected)
        case .viewOnly:
            await setSimulatedReadOnly(!isReadOnlyAPI)
        case .hold:
            await setHoldPrices(!holdPrices)
            return true
        case .tick:
            await stepSimulatedTick()
        case .reset:
            await resetSimulationToCanonicalMoment()
            return true

        // AppKit's own commands, the text commands (the field that is edited has them), a submenu, and what has no design.
        case .hide, .hideOthers, .showAll, .quit, .closeWindow, .fullScreen, .minimize, .zoom,
             .cut, .paste, .selectAll, .appearance, .customize, .onTop:
            return false

        case .export:
            anotherMac.openExport()
        case .importFromMac:
            anotherMac.chooseFile()
        }

        bumpVersion()
        return true
    }

    /// Routes an incoming `KeyInputEvent` across lock screen, open menus/alerts, menu shortcuts, `Escape` ladder, and timeline/Quick Look keys (`chrome.js` `KA.key`).
    public func handleKeyEvent(_ event: KeyInputEvent, drawnAlertId: UUID? = nil) async -> KeyDispatchOutcome {
        overlays.tooltip = nil
        let currentMenus = menus()

        // 1. `⌘L` locks immediately from anywhere (`chrome.js` line 73).
        if let matched = CommandRouter.match(event, in: currentMenus), matched == .lock {
            let ran = await dispatchCommand(.lock)
            return ran ? .executedCommand(.lock) : .ignored
        }

        // 2. Open menu-bar menu or context menu takes `Escape`.
        if overlays.openMenuId != nil || overlays.contextMenu != nil {
            if event.key == .escape {
                let esc = await handleEscape()
                return .handledEscape(esc)
            }
        }

        // 3. Open modal confirmation alert swallows all shortcuts and handles `Escape` / `Return` (only when a safe `.default` button exists).
        if let alert = overlays.confirmationAlert {
            if event.key == .escape {
                let esc = await handleEscape()
                return .handledEscape(esc)
            }
            if event.key == .return {
                if !event.isRepeat, let defaultIndex = alert.buttons.firstIndex(where: { $0.role == .default }) {
                    await answerConfirmationAlert(id: drawnAlertId, buttonIndex: defaultIndex)
                }
                return .handledByAlertDefault
            }
            return .ignored
        }

        // 4. While locked, every key routes exclusively to `LockManager` and nowhere else (`LOCK-SPEC.md` §6, `chrome.js` line 76).
        if isLocked {
            let lockKey = Self.mapToLockKey(event.key)
            let lockEvent = LockKeyEvent(
                key: lockKey,
                isShift: event.modifiers.contains(.shift),
                isCommand: event.modifiers.contains(.command),
                isControl: event.modifiers.contains(.control),
                isOption: event.modifiers.contains(.option),
                isCapsLockOn: event.isCapsLockOn
            )
            let isPINCharacter: Bool
            if case .character = event.key, event.modifiers.isDisjoint(with: [.command, .control, .option]) {
                isPINCharacter = true
            } else {
                isPINCharacter = false
            }
            if let outcome = (await log.attempt("handle key") { try await lockManager.handleKey(lockEvent) }) {
                let updatedLock = await readLockState()
                let wasLocked = isLocked
                lockState = updatedLock
                if wasLocked && !isLocked {
                    await completeWorkspaceUnlock(byPIN: isPINCharacter)
                }
                bumpVersion()
                return .handledByLock(outcome)
            }
            return .handledByLock(.swallowed)
        }

        // `B`, `S` and `A` are keys of the page; under an open popover it hears nothing.
        if overlays.popover != nil, case .character = event.key, event.modifiers.isDisjoint(with: [.command, .control, .option]) {
            return .ignored
        }

        // 5. Menu shortcuts (`KG.match`), yielding native edit shortcuts (`⌘Z`, `⌘C`, `⌘V`, `⌘X`, `⌘A`) to focused text inputs (`chrome.js` line 77).
        if let matchedId = CommandRouter.match(event, in: currentMenus) {
            if event.isEditingText && matchedId.yieldsToFocusedTextInput {
                return .yieldedToTextInput
            }
            let executed = await dispatchCommand(matchedId)
            return executed ? .executedCommand(matchedId) : .ignored
        }

        // 6. `Escape` priority ladder.
        if event.key == .escape {
            let wasMarked = overlays.isTextInputFocused
            if event.isEditingText {
                overlays.isTextInputFocused = true
            }
            let esc = await handleEscape()
            // The mark was for this key only: what closed first may have taken the field with it.
            if !wasMarked { overlays.isTextInputFocused = false }
            return .handledEscape(esc)
        }

        // 7. `Return` on an open Order Review attempts confirmation (`chrome.js` line 79).
        if isOrderReviewOpen && event.key == .return {
            return .handledByOrderReviewConfirm
        }

        // 8. Timeline keyboard controls when focused (`Space` plays/pauses, `←/→` step 5m, `⇧←/⇧→` step 60m; `timeline.js` line 169).
        // While a day is replayed on the chart, arrows that nothing else has used move the playhead too.
        let isArrowOfReplay = replayEngine.isReplaying && navigation.page == .trade && navigation.tradeSubView == .chart
            && navigation.tradeDisplayMode == .list && overlays.popover == nil && overlays.sheet == nil
            && (event.key == .arrowLeft || event.key == .arrowRight)
        if (event.isTimelineFocused || isArrowOfReplay) && !event.isEditingText {
            if event.key == .space && event.modifiers.isEmpty {
                toggleReplayPlayback()
                return .handledByTimeline
            }
            if (event.key == .arrowLeft || event.key == .arrowRight)
                && !event.modifiers.contains(.command)
                && !event.modifiers.contains(.option)
                && !event.modifiers.contains(.control) {
                let dir = (event.key == .arrowLeft) ? -1 : 1
                let step = event.modifiers.contains(.shift) ? 60 : 5
                stepReplayMinutes(dir * step)
                return .handledByTimeline
            }
        }

        // 9. Space toggles Quick Look (`Peek`) when no modal/popover/text field is active (`Q-Peek.src.html` line 799).
        if event.key == .space
            && event.modifiers.isEmpty
            && !event.isEditingText
            && overlays.popover == nil
            && overlays.sheet == nil
            && overlays.auxiliaryWindow == nil {
            if !event.isRepeat {
                toggleQuickLook()
            }
            return .handledByPeek
        }

        return .ignored
    }

    /// Backs out exactly one level along the innermost-first `Escape` priority stack (`CommandRouter.evaluateEscape`).
    @discardableResult
    public func handleEscape() async -> EscapeOutcome {
        let stack = EscapeStackSnapshot(
            hasTooltip: overlays.tooltip != nil,
            hasOpenMenuOrContextMenu: overlays.openMenuId != nil || overlays.contextMenu != nil,
            openPopoverId: overlays.popover?.id,
            hasConfirmationAlert: overlays.confirmationAlert != nil,
            isLocked: isLocked,
            hasOpenOrderReview: isOrderReviewOpen,
            openSheetId: overlays.sheet?.id,
            openAuxiliaryWindowId: overlays.auxiliaryWindow?.id,
            isTextInputFocused: overlays.isTextInputFocused,
            activeTransientToolId: overlays.activeTransientToolId,
            isReplayPlaying: replayEngine.isPlaying,
            isPeekMoreMenuOpen: overlays.isPeekMoreMenuOpen,
            isPeekNewsArticleOpen: isPeekNewsArticleOpen,
            isPeekOpen: overlays.isPeekOpen,
            hasSelection: selection?.isRowSelection == true || !multiSelectedPositionIds.isEmpty
        )

        let outcome = CommandRouter.evaluateEscape(stack)
        log.write(.do, "escape", ["result": outcome == .none || outcome == .blockedByLock ? "refused" : "done", "what": String(describing: outcome)])
        switch outcome {
        case .dismissedTooltip:
            overlays.tooltip = nil
        case .closedMenu:
            overlays.openMenuId = nil
            overlays.contextMenu = nil
        case .closedPopover:
            overlays.popover = nil
        case .cancelledAlert:
            overlays.confirmationAlert = nil
        case .blockedByLock, .none:
            return outcome
        case .cancelledOrderReview:
            // The order is on its way: the review stays until IBKR has answered, as Cancel does.
            guard !isReviewBeingSent else { return outcome }
            if trading.review != nil {
                cancelReview()
                return outcome
            }
            isOrderReviewOpen = false
            if activeOrderDraft != nil {
                overlays.sheet = SheetOverlay(id: "orderWindow")
            } else if overlays.sheet?.id == "review" {
                overlays.sheet = nil
            }
        case .closedSheet(let sheetId):
            if watchlistUIState.manageRenamingListId != nil {
                // A name that is being edited in Manage Lists goes first; the sheet stays.
                let wasFocused = overlays.isTextInputFocused
                cancelManageListsRename()
                if wasFocused { return outcome }
            } else if sheetId == "orderWindow" {
                closeOrderWindowParkingDraft()
                return outcome
            } else {
                overlays.sheet = nil
            }
        case .closedAuxiliaryWindow:
            overlays.auxiliaryWindow = nil
        case .blurredTextField:
            overlays.isTextInputFocused = false
        case .clearedTransientTool:
            // The chart of Trade forgets its tool, its drag or its pinned candle, and with it the mark.
            if overlays.activeTransientToolId == "trade.chart" && handleTradeChartEscape() {
                return outcome
            }
            overlays.activeTransientToolId = nil
        case .stoppedReplayPlayback:
            pauseReplayPlayback()
            return outcome
        case .closedPeekMoreMenu:
            overlays.isPeekMoreMenuOpen = false
        case .closedPeekNewsArticle:
            _ = closePeekNewsArticle()
            return outcome
        case .closedPeekPanel:
            closeQuickLook()
            return outcome
        case .clearedSelection:
            if selection?.isRowSelection == true {
                selection = nil
                departedSelection = nil
                followedSelection = nil
            }
            multiSelectedPositionIds.removeAll()
        }
        bumpVersion()
        return outcome
    }

    // MARK: - Navigation, Selection, Overlays, & Quick Look Actions

    /// Clears any active table row selection (`A225`), preserving page symbols (`.symbol`, `navigation.activeSymbol`)
    /// and keeping an open Space preview pinned to its current symbol without selecting a row on the destination page/tab.
    func clearRowSelectionIfNeeded() {
        if overlays.isPeekOpen, peekState.pinnedPreviewSelection == nil, let shown = previewSelection {
            peekState.pinnedPreviewSelection = shown
        }
        if let current = selection, current.isRowSelection {
            selection = nil
            departedSelection = nil
            followedSelection = nil
        }
        if !multiSelectedPositionIds.isEmpty {
            multiSelectedPositionIds.removeAll()
        }
    }

    public func navigate(to page: WorkspacePageId) async {
        let act = LoggedAct(log, "navigate", ["page": String(describing: page)]); defer { act.end() }
        guard navigation.page != page else { act.no("navigation.page != page"); return }
        let entry = NavigationHistoryEntry(
            page: navigation.page,
            activeSymbol: navigation.activeSymbol,
            tradeSubView: navigation.tradeSubView
        )
        navigation.backStack.append(entry)
        if navigation.backStack.count > NavigationState.maxHistoryDepth {
            navigation.backStack.removeFirst(navigation.backStack.count - NavigationState.maxHistoryDepth)
        }
        navigation.forwardStack.removeAll()
        clearRowSelectionIfNeeded()
        navigation.page = page
        bellPreviewContext = nil
        settlePreviewSelection()
        clearPeekNewsArticleIfTargetChanged()
        await act.attempt("record visited page") { try await settingsStore.recordVisitedPage(page) }
        bumpVersion()
    }

    public func selectSymbol(
        _ rawSymbol: String,
        page: WorkspacePageId? = nil,
        tradeSubView: TradeSubView? = nil
    ) async {
        let act = LoggedAct(log, "select-symbol",
            ["symbol": rawSymbol, "page": page.map { String(describing: $0) }, "tradeSubView": tradeSubView.map { String(describing: $0) }]
        ); defer { act.end() }
        guard let norm = try? Contract.normalizeUSSymbol(rawSymbol) else { act.no("let norm = try? Contract.normalizeUSSymbol(rawSymbol)"); return }
        let targetPage = page ?? navigation.page
        let targetView = tradeSubView ?? navigation.tradeSubView

        if let draft = activeOrderDraft, draft.contract.symbol != norm {
            closeOrderWindowParkingDraft()
        }
        multiSelectedPositionIds.removeAll()
        departedSelection = nil
        followedSelection = nil
        peekState.pinnedPreviewSelection = nil
        if knownContract(forSymbol: norm)?.kind == .index {
            selection = .index(norm)
        } else {
            selection = .symbol(norm)
        }

        if navigation.page != targetPage || navigation.activeSymbol != norm || navigation.tradeSubView != targetView {
            let entry = NavigationHistoryEntry(
                page: navigation.page,
                activeSymbol: navigation.activeSymbol,
                tradeSubView: navigation.tradeSubView
            )
            navigation.backStack.append(entry)
            if navigation.backStack.count > NavigationState.maxHistoryDepth {
                navigation.backStack.removeFirst(navigation.backStack.count - NavigationState.maxHistoryDepth)
            }
            navigation.forwardStack.removeAll()
            navigation.page = targetPage
            navigation.activeSymbol = norm
            navigation.tradeSubView = targetView
            // It was selected for the page that is in front now.
            selectionPlace = placeInFront
            await act.attempt("record visited page") { try await settingsStore.recordVisitedPage(targetPage) }
        }
        clearPeekNewsArticleIfTargetChanged()
        bumpVersion()
    }

    @discardableResult
    public func navigateBack() async -> Bool {
        let act = LoggedAct(log, "navigate-back"); defer { act.end() }
        guard let previous = navigation.backStack.popLast() else { return act.no("let previous = navigation.backStack.popLast()") }
        let current = NavigationHistoryEntry(
            page: navigation.page,
            activeSymbol: navigation.activeSymbol,
            tradeSubView: navigation.tradeSubView
        )
        navigation.forwardStack.append(current)
        if previous.page != navigation.page { clearRowSelectionIfNeeded() }
        navigation.page = previous.page
        navigation.activeSymbol = previous.activeSymbol
        navigation.tradeSubView = previous.tradeSubView
        bellPreviewContext = nil
        settlePreviewSelection()
        await act.attempt("record visited page") { try await settingsStore.recordVisitedPage(previous.page) }
        bumpVersion()
        return true
    }

    @discardableResult
    public func navigateForward() async -> Bool {
        let act = LoggedAct(log, "navigate-forward"); defer { act.end() }
        guard let next = navigation.forwardStack.popLast() else { return act.no("let next = navigation.forwardStack.popLast()") }
        let current = NavigationHistoryEntry(
            page: navigation.page,
            activeSymbol: navigation.activeSymbol,
            tradeSubView: navigation.tradeSubView
        )
        navigation.backStack.append(current)
        if next.page != navigation.page { clearRowSelectionIfNeeded() }
        navigation.page = next.page
        navigation.activeSymbol = next.activeSymbol
        navigation.tradeSubView = next.tradeSubView
        bellPreviewContext = nil
        settlePreviewSelection()
        await act.attempt("record visited page") { try await settingsStore.recordVisitedPage(next.page) }
        bumpVersion()
        return true
    }

    public func setDisplayMode(_ mode: WorkspaceDisplayMode, for page: WorkspacePageId? = nil) {
        let act = LoggedAct(log, "set-display-mode",
            ["mode": String(describing: mode), "page": page.map { String(describing: $0) }]
        ); defer { act.end() }
        let target = page ?? navigation.page
        switch target {
        case .portfolio:
            navigation.portfolioDisplayMode = mode
        case .trade:
            navigation.tradeDisplayMode = mode
        case .charts, .history, .notifications:
            break
        }
        // The button of an open popover, Columns for one, may be gone with the view it stands in (A111).
        if overlays.popover != nil { closePopover() }
        bellPreviewContext = nil
        settlePreviewSelection()
        scheduleWorkspaceLayoutSave()
        bumpVersion()
    }

    public func setSelection(_ newSelection: WorkspaceSelection?) {
        clearAlertPreviewIntervalOverrideIfSelectionChanged(to: newSelection)
        peekState.pinnedPreviewSelection = nil
        selection = newSelection
        if newSelection == nil {
            multiSelectedPositionIds.removeAll()
        }
        clearPeekNewsArticleIfTargetChanged()
        bumpVersion()
    }

    /// The selection goes on to what became of the selected thing; the caller tells the observers.
    func replaceSelection(with next: WorkspaceSelection) {
        clearAlertPreviewIntervalOverrideIfSelectionChanged(to: next)
        let place = selectionPlace
        followedSelection = next
        selection = next
        selectionPlace = place
        clearPeekNewsArticleIfTargetChanged()
    }

    /// The selection is a row of the place in front, wherever it was made.
    func rememberSelectionPlace() { selectionPlace = placeInFront }

    /// Updates `selection` while keeping the active bell preview context (`A170`).
    func applyBellPreviewSelection(
        _ newSelection: WorkspaceSelection,
        context: BellPreviewContext,
        selectedRiskId: String?,
        clearMulti: Bool
    ) {
        isKeepingBellPreview = true
        defer { isKeepingBellPreview = false }
        bellPreviewContext = context
        notificationsSelectedRiskId = selectedRiskId
        if clearMulti {
            multiSelectedPositionIds.removeAll()
        }
        selection = newSelection
        clearPeekNewsArticleIfTargetChanged()
    }

    /// Atomically closes the open popover and opens Peek in one state update (`A170`).
    func closePopoverAndOpenPeek(isFloating: Bool) {
        cancelAndClearPeekNewsArticle()
        overlays.popover = nil
        overlays.isPeekOpen = true
        overlays.isPeekFloating = isFloating
        overlays.isPeekMoreMenuOpen = false
        bumpVersion()
    }

    public func toggleQuickLook() {
        let act = LoggedAct(log, "toggle-quick-look"); defer { act.end() }
        togglePeek()
    }

    public func closeQuickLook() {
        let act = LoggedAct(log, "close-quick-look"); defer { act.end() }
        alertPreviewIntervalOverride = nil
        cancelAndClearPeekNewsArticle()
        peekState.pinnedPreviewSelection = nil
        overlays.isPeekOpen = false
        overlays.isPeekFloating = false
        overlays.isPeekMoreMenuOpen = false
        if navigation.page == .trade && navigation.tradeDisplayMode == .list {
            if case .symbol(let sym) = selection, sym != navigation.activeSymbol {
                selection = .symbol(navigation.activeSymbol)
            }
        }
        bumpVersion()
    }

    public func setPeekMoreMenuOpen(_ open: Bool) {
        guard overlays.isPeekOpen else { return }
        overlays.isPeekMoreMenuOpen = open
        bumpVersion()
    }

    internal func clearPeekMoreMenuFlag() {
        overlays.isPeekMoreMenuOpen = false
    }

    // MARK: - Overlay Presentation Helpers (`menu`, `ctx`, `pop`, `sheet`, `aux`, `tip`, `alert`)

    public func setOpenMenu(_ sectionId: MenuSectionId?) {
        overlays.openMenuId = sectionId
        if sectionId != nil {
            overlays.contextMenu = nil
            overlays.popover = nil
            overlays.tooltip = nil
        }
        bumpVersion()
    }

    /// Opens a right-click or pull-down menu, or closes it. `onSelect` belongs to this menu until it closes and answers whether
    /// the line was its own; what it leaves goes to the command of the line and to the lines that every page shares.
    public func presentContextMenu(_ menu: ContextMenuOverlay?, onSelect: ContextMenuHandler? = nil) {
        guard !isLocked || menu == nil else { return }
        contextMenuHandler = menu == nil ? nil : onSelect
        if menu != nil { openedMenuCount &+= 1 }
        overlays.openMenuId = nil
        overlays.tooltip = nil
        overlays.contextMenu = menu
        bumpVersion()
    }

    public func togglePopover(_ id: String, anchor: OverlayAnchorRect? = nil, argument: String? = nil) {
        let act = LoggedAct(log, "toggle-popover", ["id": id, "argument": argument]); defer { act.end() }
        guard !isLocked else { act.no("!isLocked"); return }
        if overlays.popover?.id == id && overlays.popover?.anchor == anchor {
            overlays.popover = nil
        } else {
            overlays.openMenuId = nil
            overlays.contextMenu = nil
            overlays.tooltip = nil
            overlays.popover = PopoverOverlay(id: id, anchor: anchor, argument: argument)
        }
        bumpVersion()
    }

    public func openSheet(_ id: String, argument: String? = nil) {
        let act = LoggedAct(log, "open-sheet", ["id": id, "argument": argument]); defer { act.end() }
        guard !isLocked else { act.no("!isLocked"); return }
        guard !isReviewBeingSent else { act.no("!isReviewBeingSent"); return }
        overlays.openMenuId = nil
        overlays.contextMenu = nil
        overlays.popover = nil
        overlays.tooltip = nil
        overlays.sheet = SheetOverlay(id: id, argument: argument)
        bumpVersion()
    }

    public func openAuxiliaryWindow(_ id: String, settingsPane: SettingsPane? = nil, focusTarget: String? = nil) {
        let act = LoggedAct(log, "open-auxiliary-window",
            ["id": id, "settingsPane": settingsPane.map { String(describing: $0) }, "focusTarget": focusTarget]
        ); defer { act.end() }
        guard !isLocked else { act.no("!isLocked"); return }
        overlays.openMenuId = nil
        overlays.contextMenu = nil
        overlays.popover = nil
        overlays.tooltip = nil
        if hasSeparateAuxiliaryWindows, let front = overlays.auxiliaryWindow, front.id != id {
            auxiliaryWindowsBehind.append(front)
        }
        auxiliaryWindowsBehind.removeAll { $0.id == id }
        if id == "settings", let settingsPane {
            lastSettingsPane = settingsPane
            if settingsHighlightRequest?.pane != settingsPane { settingsHighlightRequest = nil }
        }
        overlays.auxiliaryWindow = AuxiliaryWindowOverlay(id: id, settingsPane: settingsPane, focusTarget: focusTarget)
        bumpVersion()
    }

    // MARK: Windows of Their Own (A21)

    /// Settings, Keyboard Shortcuts or About, whether it is in front or behind the main window.
    public func auxiliaryWindow(_ id: String) -> AuxiliaryWindowOverlay? {
        if let front = overlays.auxiliaryWindow, front.id == id { return front }
        return auxiliaryWindowsBehind.first { $0.id == id }
    }

    /// Another window became the key window: Settings and the others stay open, but no longer take the keys.
    public func auxiliaryWindowLeftFront() {
        guard let front = overlays.auxiliaryWindow else { return }
        overlays.auxiliaryWindow = nil
        auxiliaryWindowsBehind.removeAll { $0.id == front.id }
        auxiliaryWindowsBehind.append(front)
        bumpVersion()
    }

    public func auxiliaryWindowCameToFront(_ id: String) {
        guard overlays.auxiliaryWindow?.id != id, let window = auxiliaryWindow(id) else { return }
        openAuxiliaryWindow(id, settingsPane: window.settingsPane, focusTarget: window.focusTarget)
    }

    public func closeAuxiliaryWindow(_ id: String) {
        let act = LoggedAct(log, "close-auxiliary-window", ["id": id]); defer { act.end() }
        guard auxiliaryWindow(id) != nil else { act.no("auxiliaryWindow(id) != nil"); return }
        if overlays.auxiliaryWindow?.id == id { overlays.auxiliaryWindow = nil }
        auxiliaryWindowsBehind.removeAll { $0.id == id }
        if id == "settings" {
            settingsHighlightRequest = nil
            releaseUpdate.settingsDidClose()
        }
        bumpVersion()
    }

    /// The charts window that is the key window now, or none.
    public func setFrontPopOut(setId: String?) {
        guard frontPopOutSetId != setId else { return }
        frontPopOutSetId = setId
        bumpVersion()
    }

    public func setFullScreen(_ isOn: Bool) {
        guard isFullScreen != isOn else { return }
        isFullScreen = isOn
        bumpVersion()
    }

    /// `Keep on Top`, `Back to Main Window` and `Keel` in the Window menu, for the window that is in front.
    private func runWindowCommand(_ id: CommandId) async -> Bool {
        switch id {
        case .onTop:
            guard let setId = frontPopOutSetId else { return false }
            toggleChartsPopOutKeepOnTop(setId: setId)
        case .mainWin where frontPopOutSetId != nil:
            guard let setId = frontPopOutSetId else { return false }
            frontPopOutSetId = nil
            await returnChartsPopOutToMainWindow(setId: setId)
            bringMainWindowForward?()
        case .mainWin, .keelWin:
            guard hasSeparateAuxiliaryWindows else { return false }
            auxiliaryWindowLeftFront()
            bringMainWindowForward?()
        default:
            return false
        }
        return true
    }

    public func openSettings(pane: SettingsPane = .general, focusTarget: String? = nil, highlightTarget: String? = nil) {
        let act = LoggedAct(log, "open-settings", ["pane": String(describing: pane), "focusTarget": focusTarget, "highlightTarget": highlightTarget]); defer { act.end() }
        settingsHighlightRequest = highlightTarget.map { SettingsRowHighlight(pane: pane, targetId: $0) }
        openAuxiliaryWindow("settings", settingsPane: pane, focusTarget: focusTarget)
        if pane == .about {
            markUpdateNoticeSeen()
        }
    }

    /// Number of unsent order drafts (parked plus open touched draft) that closing Keel would lose (`A192`).
    public var unsentOrderDraftCount: Int {
        parkedOrderDraftsByKey.count + (draftThatStays == nil ? 0 : 1)
    }

    /// True while an order ticket or review sheet is actively open (`A192`: bell update notices wait until it closes).
    public var isWritingOrderForUpdateNotice: Bool {
        activeOrderDraft != nil
            || isOrderReviewOpen
            || isReviewBeingSent
            || overlays.sheet?.id == Self.orderWindowSheetId
            || overlays.sheet?.id == "review"
    }

    private func markUpdateNoticeSeen() {
        if let active = noticeDesk.queue.shown, active.key == ReleaseUpdateDesk.noticeKey {
            endNotice(active.id)
        }
        if let unread = notificationEntries.first(where: { $0.item.destination == NotificationDestination.about.rawValue && $0.item.isUnread }) {
            Task { @MainActor [weak self] in
                await self?.setNotificationRead(id: unread.id, true)
            }
        }
    }

    public func presentTooltip(_ tooltip: TooltipOverlay?) {
        guard !isLocked || tooltip == nil else { return }
        overlays.tooltip = tooltip
        bumpVersion()
    }

    public func setTextInputFocused(_ focused: Bool) {
        overlays.isTextInputFocused = focused
        bumpVersion()
    }

    public func setActiveTransientTool(_ toolId: String?) {
        overlays.activeTransientToolId = toolId
        bumpVersion()
    }

    public func dismissConnectionBanner() {
        if let first = connectionBanners.first(where: \.canBeDismissed) { dismiss(first) }
    }

    // MARK: - Market Strip Interactions (`strip.js`, `Q-Peek.src.html`, `settings.js`)

    /// Handles a click or double-click on a Market Strip cell (`Q-Peek.src.html` line 1143).
    public func activateMarketStripCell(baseSymbol: String, doubleClick: Bool = false) async {
        let act = LoggedAct(log, "activate-market-strip-cell", ["baseSymbol": baseSymbol, "doubleClick": doubleClick]); defer { act.end() }
        guard let item = marketStrip.items.first(where: { $0.baseSymbol == baseSymbol }) else {
            act.no("let item = marketStrip.items.first(where: { $0.baseSymbol == baseSymbol })")
            return
        }
        if !doubleClick && overlays.isPeekOpen && item.isReadOnlyIndex {
            selection = .index(item.displaySymbol)
            bumpVersion()
            return
        }
        let targetSymbol: String
        if doubleClick, item.isReadOnlyIndex, let proxy = knownContract(forSymbol: item.displaySymbol)?.proxyETFSymbol {
            targetSymbol = proxy
        } else {
            targetSymbol = item.displaySymbol
        }
        setDisplayMode(.list, for: .trade)
        await selectSymbol(targetSymbol, page: .trade, tradeSubView: .chart)
    }

    public func setShowMarketStrip(_ show: Bool) async throws(StorageError) {
        let act = LoggedAct(log, "set-show-market-strip", ["show": show], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let updated = try await settingsStore.setShowMarketStrip(show)
        applyLoadedSettings(updated)
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    public func setShowMarketStripMiniChart(_ show: Bool) async throws(StorageError) {
        let act = LoggedAct(log, "set-show-market-strip-mini-chart", ["show": show], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let updated = try await settingsStore.setShowMarketStripMiniChart(show)
        applyLoadedSettings(updated)
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    public func addMarketStripSymbol(_ symbol: String) async throws(StorageError) {
        let act = LoggedAct(log, "add-market-strip-symbol", ["symbol": symbol], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let updated = try await settingsStore.addMarketStripSymbol(symbol)
        applyLoadedSettings(updated)
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    public func removeMarketStripSymbol(_ symbol: String) async throws(StorageError) {
        let act = LoggedAct(log, "remove-market-strip-symbol", ["symbol": symbol], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let updated = try await settingsStore.removeMarketStripSymbol(symbol)
        applyLoadedSettings(updated)
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    public func reorderMarketStripSymbol(fromIndex: Int, toIndex: Int) async throws(StorageError) {
        let act = LoggedAct(log, "reorder-market-strip-symbol", ["fromIndex": fromIndex, "toIndex": toIndex], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let updated = try await settingsStore.reorderMarketStripSymbol(fromIndex: fromIndex, toIndex: toIndex)
        applyLoadedSettings(updated)
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    public func moveMarketStripSymbol(_ symbol: String, by offset: Int) async throws(StorageError) {
        let act = LoggedAct(log, "move-market-strip-symbol", ["symbol": symbol, "offset": offset], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let updated = try await settingsStore.moveMarketStripSymbol(symbol, by: offset)
        applyLoadedSettings(updated)
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    // MARK: - Settings, Theme, Language & Undo/Redo

    public func setTheme(_ theme: AppearanceThemeChoice) async throws(StorageError) {
        let act = LoggedAct(log, "set-theme", ["theme": String(describing: theme)], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let updated = try await settingsStore.setTheme(theme)
        applyLoadedSettings(updated)
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    public func setLanguage(_ language: AppLanguageChoice) async throws(StorageError) {
        let act = LoggedAct(log, "set-language", ["language": String(describing: language)], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let updated = try await settingsStore.setLanguage(language)
        applyLoadedSettings(updated)
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    public func setLaunchPage(_ choice: LaunchPageChoice) async throws(StorageError) {
        let act = LoggedAct(log, "set-launch-page", ["choice": String(describing: choice)], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let updated = try await settingsStore.setLaunchPage(choice)
        applyLoadedSettings(updated)
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    public func setSidebarVisible(_ visible: Bool) async {
        let act = LoggedAct(log, "set-sidebar-visible", ["visible": visible]); defer { act.end() }
        guard isSidebarVisible != visible else { act.no("isSidebarVisible != visible"); return }
        if isSidebarCrowdedOut {
            isSidebarCalledBack = visible
        } else {
            applyLoadedSettings(await settingsStore.showing(\.showSidebar, visible))
        }
        bumpVersion()
    }

    public func setSidebarCrowdedOut(_ isCrowdedOut: Bool) {
        guard isSidebarCrowdedOut != isCrowdedOut else { return }
        isSidebarCrowdedOut = isCrowdedOut
        isSidebarCalledBack = false
        bumpVersion()
    }

    public func setTradeDetailsVisible(_ visible: Bool) async {
        let act = LoggedAct(log, "set-trade-details-visible", ["visible": visible]); defer { act.end() }
        guard settings.showTradeDetails != visible else { act.no("settings.showTradeDetails != visible"); return }
        applyLoadedSettings(await settingsStore.showing(\.showTradeDetails, visible))
        bumpVersion()
    }

    public func setReplayTimelineCollapsed(_ collapsed: Bool) async {
        let act = LoggedAct(log, "set-replay-timeline-collapsed", ["collapsed": collapsed]); defer { act.end() }
        replayEngine.setCollapsed(collapsed)
        applyLoadedSettings(await settingsStore.showing(\.showReplayBar, !collapsed))
        bumpVersion()
    }

    public func setVolumeProfileVisible(_ visible: Bool) async {
        let act = LoggedAct(log, "set-volume-profile-visible", ["visible": visible]); defer { act.end() }
        guard settings.showVolumeProfile != visible else { act.no("settings.showVolumeProfile != visible"); return }
        applyLoadedSettings(await settingsStore.showing(\.showVolumeProfile, visible))
        bumpVersion()
    }

    /// What the window Make Card remembers (`A61`).
    func setCardChoices(_ choices: CardChoices) async {
        let act = LoggedAct(log, "set-card-choices", ["style": choices.style.number, "amount": choices.showsAmount, "quantity": choices.showsQuantity])
        defer { act.end() }
        applyLoadedSettings(await settingsStore.setCardChoices(choices))
        bumpVersion()
    }

    func bumpForCards() { bumpVersion() }

    public func setMovingAveragesVisible(_ visible: Bool) async {
        let act = LoggedAct(log, "set-moving-averages-visible", ["visible": visible]); defer { act.end() }
        guard settings.showMovingAverages != visible else { act.no("settings.showMovingAverages != visible"); return }
        applyLoadedSettings(await settingsStore.showing(\.showMovingAverages, visible))
        bumpVersion()
    }

    @discardableResult
    public func performUndo(entryId: Int? = nil) async -> Bool {
        let act = LoggedAct(log, "perform-undo", ["entryId": entryId]); defer { act.end() }
        // The change that the person takes back can still be on its way to the disk. When it was not kept, the one before it stays.
        let wasKept = await changesOnTheWay.beginAfterAll()
        defer { changesOnTheWay.end() }
        guard wasKept || entryId != nil else { return act.no("the change on its way was not kept") }
        guard (await act.attempt("undo") { try await undoStack.undo(entryId: entryId) }) != nil else {
            return act.no("(await act.attempt('undo') { try await undoStack.undo(entryId: entryId) }) != nil")
        }
        await reloadStoresAfterUndoRedo()
        return true
    }

    @discardableResult
    public func performRedo() async -> Bool {
        let act = LoggedAct(log, "perform-redo"); defer { act.end() }
        _ = await changesOnTheWay.beginAfterAll()
        defer { changesOnTheWay.end() }
        guard (await act.attempt("redo") { try await undoStack.redo() }) != nil else {
            return act.no("(await act.attempt('redo') { try await undoStack.redo() }) != nil")
        }
        await reloadStoresAfterUndoRedo()
        return true
    }

    public func dismissInlineNote(in area: UndoArea) async {
        let act = LoggedAct(log, "dismiss-inline-note", ["area": area.rawValue]); defer { act.end() }
        await undoStack.dismissNote(in: area)
        await refreshUndoSnapshot()
        bumpVersion()
    }

    // MARK: - Day Replay Actions (`1× / 10× / 60×` on `KeelClock`, Gating Orders While Live Alerts Keep Running)

    @discardableResult
    public func enterReplay(dayOffset: Int? = nil, relativeMinuteET: Int? = nil) -> Bool {
        let act = LoggedAct(log, "enter-replay", ["dayOffset": dayOffset, "relativeMinuteET": relativeMinuteET]); defer { act.end() }
        guard !isReviewBeingSent else { return act.no("!isReviewBeingSent") }
        pauseReplayPlayback()
        let changed = replayEngine.enterReplay(dayOffset: dayOffset, relativeMinuteET: relativeMinuteET)
        if replayEngine.isReplaying && isOrderReviewOpen {
            isOrderReviewOpen = false
            if overlays.sheet?.id == "review" {
                overlays.sheet = nil
            }
        }
        if !isPreviewPossible { settlePreviewSelection() }
        bumpVersion()
        return changed
    }

    /// Where the bar of the day stands: now, or where the last price came in while there is no connection.
    var liveMoment: Date { connectionState.isConnected ? clock.now : lastDisconnectedAt ?? clock.now }

    @discardableResult
    public func returnToLive() -> Bool {
        let act = LoggedAct(log, "return-to-live"); defer { act.end() }
        pauseReplayPlayback()
        replayEngine.updateLiveClock(date: liveMoment)
        let changed = replayEngine.returnToLive()
        bumpVersion()
        return changed
    }

    @discardableResult
    public func stepReplayDay(_ direction: Int) -> Bool {
        let act = LoggedAct(log, "step-replay-day", ["direction": direction]); defer { act.end() }
        pauseReplayPlayback()
        let changed = replayEngine.stepTradingDay(direction)
        if replayEngine.isReplaying && isOrderReviewOpen {
            isOrderReviewOpen = false
        }
        bumpVersion()
        return changed
    }

    @discardableResult
    public func stepReplayMinutes(_ deltaMinutes: Int) -> Bool {
        let act = LoggedAct(log, "step-replay-minutes", ["deltaMinutes": deltaMinutes]); defer { act.end() }
        pauseReplayPlayback()
        let changed = replayEngine.stepMinutes(deltaMinutes)
        bumpVersion()
        return changed
    }

    public func setReplaySpeed(_ speed: ReplaySpeed) {
        let act = LoggedAct(log, "set-replay-speed", ["speed": String(describing: speed)]); defer { act.end() }
        replayEngine.setSpeed(speed)
        if replayEngine.isPlaying {
            restartReplayTimerLoop()
        }
        bumpVersion()
    }

    public func toggleReplayPlayback() {
        let act = LoggedAct(log, "toggle-replay-playback"); defer { act.end() }
        if replayEngine.isPlaying {
            pauseReplayPlayback()
        } else {
            startReplayPlayback()
        }
    }

    public func startReplayPlayback() {
        let act = LoggedAct(log, "start-replay-playback"); defer { act.end() }
        guard !isReviewBeingSent else { act.no("!isReviewBeingSent"); return }
        replayEngine.updateLiveClock(date: liveMoment)
        guard replayEngine.startPlaying() else { act.no("replayEngine.startPlaying()"); return }
        if isOrderReviewOpen {
            isOrderReviewOpen = false
            if overlays.sheet?.id == "review" {
                overlays.sheet = nil
            }
        }
        restartReplayTimerLoop()
        bumpVersion()
    }

    public func pauseReplayPlayback() {
        let act = LoggedAct(log, "pause-replay-playback"); defer { act.end() }
        let wasPlaying = replayPlaybackTask != nil || replayEngine.isPlaying
        replayPlaybackTask?.cancel()
        replayPlaybackTask = nil
        let paused = replayEngine.pause()
        if wasPlaying || paused {
            bumpVersion()
        }
    }

    private func restartReplayTimerLoop() {
        replayPlaybackTask?.cancel()
        replayPlaybackTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.replayEngine.isPlaying else { break }
                let interval = self.replayEngine.speed.tickInterval
                do {
                    try await self.clock.sleep(for: interval)
                } catch {
                    break
                }
                guard !Task.isCancelled, self.replayEngine.isPlaying else { break }
                let keepGoing = self.replayEngine.stepPlaybackTick()
                self.bumpVersion()
                if !keepGoing {
                    break
                }
            }
        }
    }

    // MARK: - Order Draft, Review & Gated Broker Order Actions (`FEATURE-SPEC.md` §3, §4, §8)

    /// How opening the order window treats an existing draft of the same contract and how a fresh order is sized (`A174`).
    public enum OrderTicketDraftHandling: Sendable, Equatable {
        /// Keep an existing open or parked draft (turning only the side); without one, open an untouched fresh order with Settings defaults.
        case keepDraft
        /// Keep an existing open or parked draft (turning only the side); without one, open an untouched fresh order with this suggested quantity in shares or contracts.
        case keepDraftOrSuggest(quantity: Int)
        /// Replace any existing open or parked draft with an order carrying this command's own type and quantity (Undo brings the replaced draft back).
        case replaceWithOrder
    }

    @discardableResult
    public func openOrderTicket(
        symbol rawSymbol: String,
        side: OrderSide,
        draftHandling: OrderTicketDraftHandling = .keepDraft
    ) -> Bool {
        openOrderTicket(
            symbol: rawSymbol,
            side: side,
            menuOrderType: .limit,
            quantity: 100,
            draftHandling: draftHandling
        )
    }

    @discardableResult
    public func openOrderTicket(
        symbol rawSymbol: String,
        side: OrderSide,
        menuOrderType: OrderMenuEntryId,
        quantity: Int,
        draftHandling: OrderTicketDraftHandling = .replaceWithOrder
    ) -> Bool {
        let act = LoggedAct(log, "open-order-ticket",
            ["symbol": rawSymbol, "side": side, "menuOrderType": String(describing: menuOrderType), "quantity": quantity]
        ); defer { act.end() }
        guard !isReviewBeingSent else { return act.no("!isReviewBeingSent") }
        guard let contract = knownContract(forSymbol: rawSymbol) ?? (try? Contract.stock(rawSymbol)) else {
            return act.no("let contract = knownContract(forSymbol: rawSymbol) ?? (try? Contract.stock(rawSymbol))")
        }
        guard passesGate(for: contract) else {
            return act.no("passesGate(for: contract)")
        }
        guard contract.kind != .index else {
            return act.no("contract.kind != .index")
        }
        registerContract(contract)

        let isSameContractOpen = activeOrderDraft?.contract.id == contract.id
        let openDraft = (isSameContractOpen && isActiveOrderDraftTouched) ? activeOrderDraft : nil
        let keptDraft = openDraft ?? parkedOrderDraftsByKey[contract.id]
        let environment = orderTicketEnvironment(for: contract)

        switch draftHandling {
        case .keepDraft, .keepDraftOrSuggest:
            if let kept = keptDraft {
                if !isSameContractOpen, activeOrderDraft != nil {
                    closeOrderWindowParkingDraft()
                }
                parkedOrderDraftsByKey.removeValue(forKey: contract.id)
                let shown = turned(kept, to: side)
                activeOrderDraft = shown
                isActiveOrderDraftTouched = shown.isTouched
                trading.openedOrder = openDraft == nil ? OpenedOrder(shown: shown, kept: kept) : nil
            } else {
                // The defaults of Settings and of the order type (hours, size mode, stop and target) come from the ticket (T18).
                guard let environment else { return act.no() }
                if !isSameContractOpen, activeOrderDraft != nil {
                    closeOrderWindowParkingDraft()
                }
                parkedOrderDraftsByKey.removeValue(forKey: contract.id)
                var draft = OrderTicketViewModel.freshDraft(side: side, menuType: menuOrderType, environment: environment)
                if case .keepDraftOrSuggest(let suggested) = draftHandling {
                    draft.sizeMode = .shares
                    draft.quantity = max(1, suggested)
                    draft.dollarAmount = nil
                }
                draft.isTouched = false
                activeOrderDraft = draft
                isActiveOrderDraftTouched = false
                trading.openedOrder = nil
            }

        case .replaceWithOrder:
            guard let environment else { return act.no() }
            if !isSameContractOpen, activeOrderDraft != nil {
                closeOrderWindowParkingDraft()
            }
            parkedOrderDraftsByKey.removeValue(forKey: contract.id)
            var draft = OrderTicketViewModel.freshDraft(side: side, menuType: menuOrderType, environment: environment)
            draft.sizeMode = .shares
            draft.quantity = max(1, quantity)
            draft.dollarAmount = nil
            draft.isTouched = true
            // Keel's own prices, so they follow the market until the user sets one.
            draft.proposedPrices = Set(ProposedPrice.allCases)
            activeOrderDraft = draft
            isActiveOrderDraftTouched = true
            trading.openedOrder = OpenedOrder(shown: draft)
            if let replaced = keptDraft, replaced.isTouched, replaced != draft {
                Task { @MainActor [weak self] in await self?.recordDiscard(of: replaced, redo: draft) }
            }
        }

        trading.contractFocusingPriceInTicket = nil
        isOrderReviewOpen = false
        overlays.sheet = SheetOverlay(id: "orderWindow")
        bumpVersion()
        Task { [weak self] in await self?.loadFacts(for: contract) }
        return true
    }

    /// The draft that is kept when the order window closes now: the order as the person wrote it. A window that closes as it was opened
    /// leaves everything as it stood before: what Keel filled in is no draft, and a kept draft is the one it was.
    var draftThatStays: OrderDraft? {
        guard let draft = activeOrderDraft, isActiveOrderDraftTouched, !isUnanswered(draft) else { return nil }
        guard let opened = trading.openedOrder, opened.shown.isSameOrder(as: draft) else { return draft }
        return opened.kept
    }

    /// A kept draft with the side of what was clicked: a button, a key or a rung of the book decides it, never the draft. Prices that make
    /// no sense for the new side are marked in the window and hold the review back.
    func turned(_ draft: OrderDraft, to side: OrderSide) -> OrderDraft {
        guard draft.side != side else { return draft }
        guard let environment = orderTicketEnvironment(for: draft.contract) else {
            var turned = draft
            turned.side = side
            turned.isClosingPosition = false
            return turned
        }
        var ticket = OrderTicketViewModel(draft: draft, environment: environment)
        ticket.chooseSide(side)
        return ticket.draft
    }

    private func parkAndClearOrderWindowState() {
        if let draft = draftThatStays {
            parkedOrderDraftsByKey[draft.contract.id] = draft
        } else if let draft = activeOrderDraft {
            orderThreads.draftDiscarded(contractId: draft.contract.id)
        }
        // What the window said about its draft goes with it.
        trading.draftNoteOwner = nil
        trading.contractFocusingPriceInTicket = nil
        trading.openedOrder = nil
        activeOrderDraft = nil
        isActiveOrderDraftTouched = false
        isOrderReviewOpen = false
        if overlays.sheet?.id == "orderWindow" || overlays.sheet?.id == "review" {
            overlays.sheet = nil
        }
    }

    public func closeOrderWindowParkingDraft() {
        guard !isReviewBeingSent else { return }
        parkAndClearOrderWindowState()
        bumpVersion()
    }

    @discardableResult
    public func openOrderReview() -> Bool {
        let act = LoggedAct(log, "open-order-review"); defer { act.end() }
        guard !isLocked, !isReviewBeingSent else { return act.no("!isLocked, !isReviewBeingSent") }
        let sym = activeOrderDraft?.contract.symbol
        let gate = currentTradeGate(forSymbol: sym)
        guard gate.isAllowed else {
            raiseTradeGateDeniedAlert(gate)
            return act.no()
        }
        guard activeOrderDraft != nil else { return act.no("activeOrderDraft != nil") }
        isOrderReviewOpen = true
        overlays.sheet = SheetOverlay(id: "orderWindow")
        trading.isPresentingReview = true
        startReviewOfOpenTicket()
        if !trading.skipsOpeningReviewNotifyForTests {
            bumpVersion()
        }
        trading.isPresentingReview = false
        return true
    }

    /// `mayRest`: whether `Do not ask again today` counts here. Only for a way on which one press has been proven to mean one order,
    /// the one pointed at (A171); every other way asks each time. An order of which the question has something to say is always asked about.
    @discardableResult
    public func askCancelOrder(id: String, mayRest: Bool = false) -> Bool {
        let act = LoggedAct(log, "ask-cancel-order", ["id": id]); defer { act.end() }
        let gate = tradeGate
        guard gate.isAllowed else {
            raiseTradeGateDeniedAlert(gate)
            return act.no("the trade gate")
        }
        guard let order = liveOpenOrders.first(where: { $0.id == id && $0.status.isWorking }) else {
            return act.no("it does not work any more")
        }
        if !order.isPlacedByKeel(clientId: gatewayInfo?.clientId ?? 0) {
            raiseTradeGateDeniedAlert(reason: phraseBook.outsideKeel)
            return act.no("it was not sent by Keel")
        }
        let warning = warningBeforeCancel(of: order)
        if mayRest, isCancelAlertResting, warning == CancelWarning.none {
            Task { @MainActor [weak self] in
                // Pressed twice: the first cancel is on its way.
                guard let self, !awaitsCancel(of: id) else { return }
                // Another cancel may have left since the press, and this order be the only stop now.
                if let now = liveOpenOrders.first(where: { $0.id == id && $0.status.isWorking }), warningBeforeCancel(of: now) != .none {
                    askCancelOrder(id: id)
                    return
                }
                await cancelAndTell(id: id)
            }
            return true
        }
        overlays.confirmationAlert = CancelOrderAlerts.single(
            order,
            quote: quote(for: order.contract),
            schedule: order.contract.sessionSchedule(),
            now: clock.now,
            localizer: localizer,
            wording: settings.orderWording,
            more: warning.words,
            mayRest: warning == .none
        )
        bumpVersion()
        return true
    }

    @discardableResult
    public func askCancelAllOrders() -> Bool { askCancelAllOrders(added: [], addedUnshown: [], unshownChanged: false) }

    /// `added` / `addedUnshown`: orders that have come since the question was on show. `unshownChanged`: whether unshown open orders changed while open.
    private func askCancelAllOrders(added: [Order], addedUnshown: [UnshownOrder], unshownChanged: Bool) -> Bool {
        let act = LoggedAct(log, "ask-cancel-all-orders"); defer { act.end() }
        let gate = tradeGate
        guard gate.isAllowed else {
            raiseTradeGateDeniedAlert(gate)
            return act.no("the trade gate")
        }
        let workingCount = workingOrderCount
        guard workingCount > 0 else { return act.no("no order works") }
        let staying = workingCount - ordersOfCancelAll.count
        guard staying < workingCount else {
            raiseTradeGateDeniedAlert(reason: localizer.string("review.cancelAlert.noneOfKeel"))
            return act.no("none was sent by Keel, and the login has several accounts")
        }
        let unshown = unshownOrdersOfCancelAll
        trading.ordersInCancelAll = Set(ordersOfCancelAll.map(\.id))
        trading.unshownOrdersInCancelAll = unshown
        overlays.confirmationAlert = CancelOrderAlerts.all(
            count: workingCount - staying,
            staying: staying,
            orders: namesOfOrders(ordersOfCancelAll),
            added: namesOfOrders(added) + namesOfUnshownOrders(addedUnshown),
            unshown: namesOfUnshownOrders(unshown),
            unshownCount: unshown.count,
            unshownChanged: unshownChanged,
            localizer: localizer
        )
        bumpVersion()
        return true
    }

    private static func sameUnshownOrders(_ lhs: [UnshownOrder], _ rhs: [UnshownOrder]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        let left = lhs.sorted { $0.permId < $1.permId }
        let right = rhs.sorted { $0.permId < $1.permId }
        return zip(left, right).allSatisfy { $0.hasSameDescription(as: $1) }
    }

    public func answerConfirmationAlert(id: UUID?, buttonIndex: Int) async {
        let act = LoggedAct(log, "answer-confirmation-alert", ["buttonIndex": buttonIndex]); defer { act.end() }
        guard let alert = overlays.confirmationAlert,
              alert.buttons.indices.contains(buttonIndex) else {
            act.no("let alert = overlays.confirmationAlert, alert.buttons.indices.contains(buttonIndex)")
            return
        }
        guard let id, id == alert.id else {
            act.no("shown confirmation alert differs")
            bumpVersion()
            return
        }
        let pressed = alert.buttons[buttonIndex]
        let suppressed = alert.isSuppressionChecked
        overlays.confirmationAlert = nil

        if pressed.role == .cancel {
            watchlistUIState.pendingDeleteListId = nil
            chartsGridState.pendingDeleteSetId = nil
            bumpVersion()
            return
        }
        // A14: `Delete List` in Watchlist / Manage Lists.
        if pressed.id == "deleteList" {
            _ = await confirmPendingWatchlistDeletion()
            return
        }
        // A04: `Delete Set` on the Charts page.
        if pressed.id == "deleteSet" {
            _ = await confirmPendingChartsSetDeletion()
            return
        }
        switch alert.kind {
        case .cancelSingleOrder(let orderId):
            if suppressed {
                suppressCancelOrderAlertToday = true
                trading.cancelAlertRestsOn = currentTradeDate
            }
            await cancelAndTell(id: orderId)
        case .cancelAllOrders:
            // An order that has come since (or an unshown order that appeared, disappeared, or changed) is not among what was confirmed:
            // nothing is cancelled, and the question asks again (A106, A230).
            let currentShown = ordersOfCancelAll
            let currentUnshown = unshownOrdersOfCancelAll
            let shownAdded = currentShown.filter { !trading.ordersInCancelAll.contains($0.id) }
            let unshownDiffers = !Self.sameUnshownOrders(trading.unshownOrdersInCancelAll, currentUnshown)
            guard shownAdded.isEmpty, !unshownDiffers else {
                act.no(shownAdded.isEmpty ? "unshown orders changed since the question" : "an order has come since the question")
                let knownUnshownPermIds = Set(trading.unshownOrdersInCancelAll.map(\.permId))
                let unshownAdded = currentUnshown.filter { !knownUnshownPermIds.contains($0.permId) }
                _ = askCancelAllOrders(added: shownAdded, addedUnshown: unshownAdded, unshownChanged: unshownDiffers)
                return
            }
            await cancelAllAndTell()
        case .tradeGateDenied, .informational:
            break
        case .quitWithOrderOnItsWay:
            quitsAnyway?()
        }
        bumpVersion()
    }

    /// Previews an order through `KeelBroker`, enforcing the active `TradeActionGate` (blocks during Replay, Lock, Outage, Read-Only, or Index).
    public func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview {
        let gate = currentTradeGate(forSymbol: request.contract.symbol)
        guard gate.isAllowed else {
            orderThreads.previewFailed(KeelStoreOrderGateError.blocked(gate), contract: request.contract)
            throw KeelStoreOrderGateError.blocked(gate)
        }
        do {
            guard request.accountId == shownAccount else { throw BrokerError.anotherAccount(request.accountId) }
            let preview = try await broker.previewOrder(request)
            orderThreads.previewAnswered(preview, contract: request.contract)
            return preview
        } catch {
            orderThreads.previewFailed(error, contract: request.contract)
            throw error
        }
    }

    /// Submits an order through `KeelBroker`, enforcing the active `TradeActionGate` (never sends while replaying).
    public func placeOrder(_ request: BrokerOrderRequest) async throws -> Order { try await placeOrder(request, draft: nil, told: nil) }

    /// `draft` and `told`: what is kept of the order when its answer is lost (`OrderQuestion`).
    func placeOrder(_ request: BrokerOrderRequest, draft: OrderDraft?, told: OrderDraft?) async throws -> Order {
        let gate = currentTradeGate(forSymbol: request.contract.symbol)
        guard gate.isAllowed else {
            orderThreads.refused("place", number: (orderThreads.reviewed?.number ?? 0), by: "the trade gate", ["why": gate.reason])
            throw KeelStoreOrderGateError.blocked(gate)
        }
        registerContract(request.contract)
        let sentAt = clock.now
        let clientId = gatewayInfo?.clientId
        let replaced = liveOpenOrders.filter { request.cancelsWorkingOrderIds.contains($0.id) }
        let slip = DepartureSlip(account: request.accountId) { id in OrderQuestion(
            id: id, account: request.accountId, sentAt: sentAt, message: .order(request), draft: draft, told: told,
            cancelled: replaced.isEmpty ? nil : replaced, clientId: clientId
        ) }
        trading.cancelsSent.formUnion(request.cancelsWorkingOrderIds)
        let (number, start) = (orderThreads.placing(request), ContinuousClock.now)
        defer { orderThreads.answered(number) }
        let placed: Order
        do {
            placed = try await logged(number, "place") {
                try await sending(in: request.accountId) {
                    do {
                        return try await writingDown(slip) { try await broker.placeOrder(request) }
                    } catch BrokerError.answerUnknown(let id, let isChange, let cancelled) {
                        await keepQuestion(OrderQuestion(
                            id: id, account: request.accountId, sentAt: sentAt, message: .order(request), draft: draft, told: told,
                            cancelled: cancelled.isEmpty ? nil : cancelled, clientId: clientId
                        ))
                        throw BrokerError.answerUnknown(id: id, isChange: isChange, cancelled: cancelled)
                    }
                }
            }
        } catch {
            if case .answerUnknown? = error as? BrokerError {
                // Keep cancelsSent: the closing order may have cancelled them.
            } else if case .closeStopped(_, let reason, let cancelled)? = error as? BrokerError {
                if reason != nil {
                    trading.cancelsSent.subtract(Set(request.cancelsWorkingOrderIds).subtracting(cancelled.map(\.id)))
                }
            } else {
                trading.cancelsSent.subtract(request.cancelsWorkingOrderIds)
            }
            throw error
        }
        orderThreads.sent(placed, number: number, tookSince: start)
        if placed.accountId == shownAccount { upsertOpenOrder(placed) }
        await orderWasAnswered(placed, slip)
        await syncWatchedStops()
        bumpVersion()
        return placed
    }

    /// Modifies a working order through `KeelBroker`, enforcing the active `TradeActionGate`.
    public func modifyOrder(id: String, patch: BrokerOrderPatch, in account: AccountNumber) async throws -> Order {
        try await modifyOrder(id: id, patch: patch, in: account, told: nil)
    }

    func modifyOrder(id: String, patch: BrokerOrderPatch, in account: AccountNumber, told: OrderDraft?) async throws -> Order {
        let gate = tradeGate
        guard gate.isAllowed else {
            orderThreads.refused("change", number: orderThreads.number(of: .order(id: id)), by: "the trade gate", ["why": gate.reason])
            throw KeelStoreOrderGateError.blocked(gate)
        }
        let sentAt = clock.now
        let before = liveOpenOrders.first { $0.id == id }
        let clientId = gatewayInfo?.clientId
        // Stop and target of an entry are looked at whatever becomes of the answer (A106).
        if patch.quantity != nil { watchParts(of: id, in: account) }
        let slip = before.map { before in DepartureSlip(account: account) { id in OrderQuestion(
            id: id, account: account, sentAt: sentAt, message: .change(before: before, patch), draft: nil, told: told, clientId: clientId
        ) } }
        let number = orderThreads.sending("changing", contract: before?.contract, id: id, LogFields(patch: patch))
        let start = ContinuousClock.now
        let modified = try await logged(number, "change") {
            try await sending(in: account) {
                do {
                    guard let slip else { return try await broker.modifyOrder(id: id, patch: patch, in: account) }
                    return try await writingDown(slip) { try await broker.modifyOrder(id: id, patch: patch, in: account) }
                } catch BrokerError.answerUnknown(let name, let isChange, _) {
                    if let before {
                        await keepQuestion(OrderQuestion(
                            id: name, account: account, sentAt: sentAt, message: .change(before: before, patch), draft: nil, told: told, clientId: clientId
                        ))
                    } else {
                        await tellOfLostAnswer(told, in: account, detail: "start.question.notKept", cancelled: [])
                    }
                    throw BrokerError.answerUnknown(id: name, isChange: isChange)
                }
            }
        }
        orderThreads.sent(modified, number: number, tookSince: start)
        if modified.accountId == shownAccount { upsertOpenOrder(modified) }
        if let slip { await strikeOut(slip) }
        if patch.quantity != nil { watchParts(of: id, in: account) }
        await keepClosing(modified)
        await syncWatchedStops()
        bumpVersion()
        return modified
    }

    /// Cancels a single working order through `KeelBroker`, enforcing the active `TradeActionGate`.
    public func cancelOrder(id: String, in account: AccountNumber) async throws {
        let gate = tradeGate
        guard gate.isAllowed else {
            orderThreads.refused("cancel", number: orderThreads.number(of: .order(id: id)), by: "the trade gate", ["why": gate.reason])
            throw KeelStoreOrderGateError.blocked(gate)
        }
        let order = liveOpenOrders.first { $0.id == id }
        let number = orderThreads.sending("cancelling", contract: order?.contract, id: id, [
            "status": order?.status, "filled": order?.filledQuantity
        ])
        trading.cancelsSent.insert(id)
        if let order, order.status.isWorking { await noteHandCancelAsked(for: [order]) }
        do {
            try await logged(number, "cancel") { try await sending(in: account) { try await broker.cancelOrder(id: id, in: account) } }
        } catch {
            let mayHaveLeft = switch error as? BrokerError {
            case .notConnected?, .anotherAccount?: true
            default: !connectionState.isConnected
            }
            if !mayHaveLeft {
                trading.cancelsSent.remove(id)
                await unmarkHandCancelAsked(for: [id])
            }
            throw error
        }
        bumpVersion()
    }

    /// Cancels all working orders through `KeelBroker`, enforcing the active `TradeActionGate`.
    public func cancelAllOrders(in account: AccountNumber) async throws {
        let gate = tradeGate
        guard gate.isAllowed else {
            orderThreads.refused("cancel all", number: (orderThreads.reviewed?.number ?? 0), by: "the trade gate", ["why": gate.reason])
            throw KeelStoreOrderGateError.blocked(gate)
        }
        let targets = ordersOfCancelAll
        for order in targets {
            trading.cancelsSent.insert(order.id)
            _ = orderThreads.sending("cancelling", contract: order.contract, id: order.id, ["all": true, "status": order.status])
        }
        await noteHandCancelAsked(for: targets)
        do {
            try await logged(0, "cancel all") { try await sending(in: account) { try await broker.cancelAllOrders(in: account) } }
        } catch {
            let mayHaveLeft = switch error as? BrokerError {
            case .notConnected?, .anotherAccount?: true
            default: !connectionState.isConnected
            }
            if !mayHaveLeft {
                let ids = Set(targets.map(\.id))
                trading.cancelsSent.subtract(ids)
                await unmarkHandCancelAsked(for: ids)
            }
            throw error
        }
        bumpVersion()
    }

    /// Exercises or lets lapse a held long option through `KeelBroker`, enforcing the active `TradeActionGate`.
    public func exerciseOption(_ request: OptionExerciseRequest) async throws {
        let gate = currentTradeGate(forSymbol: request.contract.symbol)
        guard gate.isAllowed else {
            orderThreads.refused("exercise", number: (orderThreads.reviewed?.number ?? 0), by: "the trade gate", ["why": gate.reason])
            throw KeelStoreOrderGateError.blocked(gate)
        }
        let number = orderThreads.sending("exercising", contract: request.contract, [
            "action": String(describing: request.action), "quantity": request.quantity
        ])
        // What it changes is seen by this: the simulated market does it at once.
        let held = livePositions.first { $0.contract.id == request.contract.id && $0.accountId == request.accountId }?.quantity
        // On the disk before it leaves (A95): when Keel ends in between, the next review still says that it may have arrived.
        let sent = await noteSentExercise(request, held: held)
        do {
            try await logged(number, "exercise") { try await sending(in: request.accountId) { try await broker.exerciseOption(request) } }
        } catch BrokerError.exerciseNotAllowed(let reason) where reason == BrokerError.exerciseUnanswered {
            // It may have arrived: the next review has to say so, and the bell for whoever does not see the sheet.
            await tellOfExercise(request, isLost: true)
            await noteToldAsLost(sent)
            throw BrokerError.exerciseNotAllowed(reason: reason)
        } catch {
            await forgetSentExercise(sent)
            throw error
        }
        await tellOfExercise(request, isLost: false)
        bumpVersion()
    }

    /// What goes to the broker about an order: a refusal stands in the thread of the order.
    private func logged<T>(_ number: Int, _ what: String, _ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch {
            // An order of the account that has left the screen does not reach the broker, and what the lock keeps back never leaves (`H01`).
            let isStopped = switch error as? BrokerError {
            case .anotherAccount, .readOnlyAPI(code: 0, _): true
            default: false
            }
            orderThreads.refused(what, number: number, by: isStopped ? "Keel" : "the broker", ["error": LogFields(error: error)])
            throw error
        }
    }

    // MARK: - T18: Order Window, Review, Palette & Option Chain (`Trading/KeelStoreTrading.swift` holds the rest)

    /// Facts IBKR sent for the trading views, the open review, and what the palette remembers.
    public internal(set) var trading = TradingWorkspace()

    /// Shows the order window on `draft`, or its review. The draft of another contract is parked first. `opened`: what the window was
    /// opened with when that is not yet an order the person wrote.
    func showOrderWindow(_ draft: OrderDraft, isUnderReview: Bool, focusesPrice: Bool = false, opened: OpenedOrder? = nil) {
        if let open = activeOrderDraft, open.contract.id != draft.contract.id { closeOrderWindowParkingDraft() }
        trading.openedOrder = opened
        registerContract(draft.contract)
        parkedOrderDraftsByKey[draft.contract.id] = nil
        activeOrderDraft = draft
        isActiveOrderDraftTouched = draft.isTouched
        isOrderReviewOpen = isUnderReview
        trading.contractFocusingPriceInTicket = focusesPrice ? draft.contract.id : nil
        openSheet(Self.orderWindowSheetId)
    }

    /// Shows a review that has no order window behind it: closing, a combination, an exercise.
    /// Installs the review session before telling the windows, and tells them once (`A188`).
    func showReview(argument: String?, installing: (SheetOverlay) -> Void) {
        guard !isLocked, !isReviewBeingSent else { return }
        parkAndClearOrderWindowState()
        overlays.openMenuId = nil
        overlays.contextMenu = nil
        overlays.popover = nil
        overlays.tooltip = nil
        let sheet = SheetOverlay(id: Self.reviewSheetId, argument: argument)
        overlays.sheet = sheet
        isOrderReviewOpen = true
        installing(sheet)
        if !trading.skipsOpeningReviewNotifyForTests {
            bumpVersion()
        }
    }

    func setOrderDraft(_ draft: OrderDraft?, isReviewOpen: Bool, installing: ((SheetOverlay?) -> Void)? = nil) {
        guard isReviewOpen || !isReviewBeingSent else { return }
        if isReviewOpen, isLocked || isReviewBeingSent { return }
        activeOrderDraft = draft
        isActiveOrderDraftTouched = draft?.isTouched ?? false
        isOrderReviewOpen = isReviewOpen
        installing?(overlays.sheet)
        if !(isReviewOpen && trading.skipsOpeningReviewNotifyForTests) {
            bumpVersion()
        }
    }

    func takeOrder(_ order: Order) {
        registerContract(order.contract)
        upsertOpenOrder(order)
        bumpVersion()
    }

    func parkOrderDraft(_ draft: OrderDraft?, key: String) {
        parkedOrderDraftsByKey[key] = draft
        bumpVersion()
    }

    /// Makes a contract known that came from a search or from an option chain.
    func addKnownContract(_ contract: Contract) {
        registerContract(contract)
    }

    func showTradeGateAlert(_ gate: TradeActionGate) {
        raiseTradeGateDeniedAlert(gate)
    }

    func showTradeGateAlert(reason: String, symbol: String? = nil) {
        raiseTradeGateDeniedAlert(reason: reason, symbol: symbol)
    }

    /// The box `Do not ask again today` in the open alert.
    public func setConfirmationAlertSuppression(_ isOn: Bool) {
        let act = LoggedAct(log, "set-confirmation-alert-suppression", ["isOn": isOn]); defer { act.end() }
        overlays.confirmationAlert?.isSuppressionChecked = isOn
        bumpVersion()
    }

    func showList(id: String) async -> Bool {
        let act = LoggedAct(log, "show-list", ["id": id]); defer { act.end() }
        guard watchlists.contains(where: { $0.id == id }) else { return act.no("watchlists.contains(where: { $0.id == id })") }
        await act.attempt("select list") { try await watchlistStore.selectList(id: id) }
        selectedWatchlistId = id
        bumpVersion()
        return true
    }

    func refreshTradingNotes() async {
        await refreshUndoSnapshot()
        bumpVersion()
    }

    func tradingDidChange() {
        bumpVersion()
    }

    // MARK: - Alert Rules & Live Evaluation (`AlertEvaluator` keeps running during Day Replay)

    public func addOrReplaceAlertRule(_ rule: AlertRule) async throws(StorageError) {
        _ = try await addOrReplaceAlertRule(rule, tellOnFailure: true)
    }

    @discardableResult
    internal func addOrReplaceAlertRule(_ rule: AlertRule, tellOnFailure: Bool) async throws(StorageError) -> AlertRule? {
        let account = shownAccount
        let act = LoggedAct(log, "keep-alert", LogFields(alert: rule).with(["isOn": rule.isEnabled, "level": rule.chartLevelPrice, "values": rule.condition.valuesInLog, "repeats": rule.repeatRule.rawValue]), canThrow: true); defer { act.end() }
        if let contract = rule.subject.contract {
            registerContract(contract)
            await askForQuote(of: contract, inAlert: true)
        } else if let sym = rule.subject.underlyingSymbol, let contract = knownContract(forSymbol: sym) {
            registerContract(contract)
            await askForQuote(of: contract, inAlert: true)
        }
        // An alert on a position of an account that Keel has left meanwhile.
        if rule.belongsToAccount, account != shownAccount { return nil }

        // A new alert takes its side from the price that the person saw, also where IBKR has kept the line and not said it again.
        let snapshot = makeCurrentAlertMarketSnapshot(alsoSeen: alertWatch.keptLinesCountFrom == nil ? [] : alertWatch.contractsBeforeOutage)
        let committed = try await commitAlertChange(id: rule.id, tellOnFailure: tellOnFailure) { engine in
            if let idx = engine.rules.firstIndex(where: { $0.id == rule.id }) {
                let old = engine.rules[idx]
                engine.rules[idx] = rule
                // What is measured has changed, or the alert is on again: it never sounds at once.
                if rule.condition != old.condition || rule.hours != old.hours || rule.subject.contract?.id != old.subject.contract?.id
                    || (rule.isEnabled && !old.isEnabled) {
                    engine = engine.takingSide(id: rule.id, snapshot: snapshot)
                }
                return AlertChangePlan(
                    old: old,
                    proposed: engine.rules[idx],
                    index: idx,
                    needsDayExtremes: true,
                    needsEvaluation: true
                )
            }
            if let updated = (log.attempt("adding rule") { try engine.addingRule(rule, snapshot: snapshot) }) {
                engine = updated
            } else {
                engine.rules.append(rule)
            }
            guard let idx = engine.rules.firstIndex(where: { $0.id == rule.id }) else { return nil }
            return AlertChangePlan(
                old: nil,
                proposed: engine.rules[idx],
                index: idx,
                needsDayExtremes: true,
                needsEvaluation: true
            )
        }
        act.done()
        return committed
    }

    internal struct AlertChangePlan {
        let old: AlertRule?
        let proposed: AlertRule?
        let index: Int?
        var needsDayExtremes: Bool = false
        var needsEvaluation: Bool = false
    }

    /// One path for every user change, Undo, and Redo of an alert (`A178`): prepares the change on a candidate copy, writes
    /// `alerts.json`, leaves the live state untouched (and tells once in `alertwin.notSaved`) if the disk refuses, and merges
    /// only this change onto live state if writing succeeds after concurrent ticks or edits.
    @discardableResult
    internal func commitAlertChange(
        id: String,
        tellOnFailure: Bool = true,
        mutate: @MainActor (inout AlertEngineState) -> AlertChangePlan?
    ) async throws(StorageError) -> AlertRule? {
        let rulesBeforeWrite = alertEngineState.rules
        var candidate = alertEngineState
        guard let plan = mutate(&candidate) else { return nil }
        let rulesToWrite = candidate.rules

        do {
            try await saveAlertRules(rulesToWrite)
        } catch {
            log.failed("write the alerts", error)
            if tellOnFailure {
                await tellAlertNotSaved()
            } else {
                bumpVersion()
            }
            throw error
        }

        let previousRules = alertRulesBeforePossibleDeletion()
        let divergedDuringWrite = (alertEngineState.rules != rulesBeforeWrite)
        if !divergedDuringWrite {
            alertEngineState = candidate
        } else {
            applySurgicalAlertChange(plan, id: id)
        }
        if let previousRules { followDeletedAlertSelection(previousRules: previousRules) }
        if plan.needsDayExtremes, let committed = alertEngineState.rules.first(where: { $0.id == id }) {
            learnDayExtremes(for: committed)
        }
        if plan.needsEvaluation {
            await runLiveAlertEvaluation()
        }
        if divergedDuringWrite, alertEngineState.rules != rulesToWrite {
            alertWatch.hasUnsavedValues = true
            await log.attempt("save alerts") { try await saveAlertRules(alertEngineState.rules) }
        }
        if undoSnapshot.note(for: .alerts)?.kind == .error {
            await undoStack.dismissNote(in: .alerts)
            await refreshUndoSnapshot()
        }
        if let active = notice, active.key == UndoArea.alerts.rawValue, active.tone == .error {
            endNotice(active.id)
        }
        bumpVersion()
        return alertEngineState.rules.first { $0.id == id }
    }

    private func applySurgicalAlertChange(_ plan: AlertChangePlan, id: String) {
        let snapshot = makeCurrentAlertMarketSnapshot()
        guard let proposed = plan.proposed else {
            alertEngineState.rules.removeAll { $0.id == id }
            return
        }
        if let place = alertEngineState.rules.firstIndex(where: { $0.id == id }) {
            if let old = plan.old {
                let merged = alertEngineState.rules[place].mergingUserChange(from: old, to: proposed)
                alertEngineState.rules[place] = merged
                if !merged.watch.knowsSide {
                    alertEngineState = alertEngineState.takingSide(id: id, snapshot: snapshot)
                }
            } else {
                alertEngineState.rules[place] = proposed
            }
        } else if plan.old == nil {
            let insertAt = min(plan.index ?? alertEngineState.rules.count, alertEngineState.rules.count)
            alertEngineState.rules.insert(proposed, at: insertAt)
            if proposed.isEnabled {
                alertEngineState = alertEngineState.takingSide(id: id, snapshot: snapshot)
            }
        }
    }

    private func tellAlertNotSaved() async {
        let origin: InlineNoteOrigin = overlays.popover?.id == NotificationsViewModel.popoverId ? .bell : .page
        await undoStack.postNote(
            in: .alerts,
            text: localizer.string("alertwin.notSaved"),
            kind: .error,
            origin: origin
        )
        await refreshUndoSnapshot()
        bumpVersion()
    }

    // MARK: - Lock & Unlock Lifecycle (`LOCK-SPEC.md` §6, `core.js` `ACT.lock`)

    @discardableResult
    public func lockWorkspace() async -> Bool {
        let act = LoggedAct(log, "lock-workspace"); defer { act.end() }
        guard !isLocked else { return act.no("!isLocked") }
        // A lock that fails to close counts as closed; only without a PIN there is nothing to close.
        guard (await act.attempt("lock") { try await lockManager.lock(reason: .manual) }) ?? true else {
            await undoStack.postNote(
                in: .settings,
                text: localizer.string("settings.pin.needed"),
                kind: .info
            )
            await refreshUndoSnapshot()
            // The note stands in this pane, next to the button that sets a PIN (A21).
            openSettings(pane: .privacyAndSecurity)
            return act.no("no PIN is set")
        }
        postPinKeyGuard.disarm()
        heldReturn.end()
        waitingAdds.end()
        // The clock of the idle time may have seen the closed lock already, while this waited: the screen is put away once.
        await adoptLockState(await readLockState())
        return true
    }

    public func unlockWithTouchID() async -> Bool {
        let act = LoggedAct(log, "unlock-with-touch-id"); defer { act.end() }
        guard isLocked else { return act.no("isLocked") }
        let unlocked = (await act.attempt("request touch idunlock") { try await lockManager.requestTouchIDUnlock(localizedReason: localizer.string("lock.touchID.reason")) }) ?? false
        lockState = await readLockState()
        if unlocked {
            await completeWorkspaceUnlock()
        }
        bumpVersion()
        return unlocked
    }

    public func enterLockPINText(_ pinText: String, capsLock: Bool? = nil) async -> LockState? {
        let wasLocked = isLocked
        let updated = (await log.attempt("enter text") { try await lockManager.enterText(pinText, capsLock: capsLock) }) ?? closedLockState()
        lockState = updated
        if wasLocked && !updated.isLocked {
            await completeWorkspaceUnlock(byPIN: true)
        }
        bumpVersion()
        return updated
    }

    private func completeWorkspaceUnlock(byPIN: Bool = false) async {
        if byPIN {
            postPinKeyGuard.arm()
        }
        if let held = heldConfirmationAlertWhileLocked {
            if !held.kind.isAboutOrders { overlays.confirmationAlert = held }
            heldConfirmationAlertWhileLocked = nil
        }
        if settings.lockSoundEnabled {
            effectsDesk.play(.unlock)
        }
        await refreshNotificationsAndUndoState()
    }

    // MARK: - Simulation Controls (`Simulate` Menu)

    public func setSimulatedConnection(up: Bool) async {
        let act = LoggedAct(log, "set-simulated-connection", ["up": up]); defer { act.end() }
        if isAwaitingConnectionAfterReset {
            if up { await connectAfterReset() }
            return
        }
        if isAwaitingFirstConnection {
            // Somebody has opened the IB Gateway of the simulated market.
            guard up else { return }
            await simulationControl?.setConnectionUp(true)
            return await connect()
        }
        await simulationControl?.setConnectionUp(up)
        await flushBrokerEvents()
    }

    public func setSimulatedReadOnly(_ readOnly: Bool) async {
        let act = LoggedAct(log, "set-simulated-read-only", ["readOnly": readOnly]); defer { act.end() }
        await simulationControl?.setReadOnly(readOnly)
        await flushBrokerEvents()
    }

    public func setHoldPrices(_ hold: Bool) async {
        let act = LoggedAct(log, "set-hold-prices", ["hold": hold]); defer { act.end() }
        holdPrices = hold
        await simulationControl?.setHoldPrices(hold)
        bumpVersion()
    }

    public func stepSimulatedTick(count: Int = 1) async {
        guard count > 0 else { return }
        simulationTickCount += count
        await simulationControl?.stepTicks(count)
        await flushBrokerEvents()
    }

    public func resetSimulationToCanonicalMoment() async {
        let act = LoggedAct(log, "reset-simulation-to-canonical-moment"); defer { act.end() }
        guard !isAwaitingConnectionAfterReset else { return await connectAfterReset() }
        pauseReplayPlayback()
        _ = replayEngine.returnToLive()
        simulationTickCount = 0
        holdPrices = false
        lastOutageRecovery = nil
        activeOrderDraft = nil
        isActiveOrderDraftTouched = false
        parkedOrderDraftsByKey.removeAll()
        isOrderReviewOpen = false
        overlays = WorkspaceOverlayState()
        trading.answers.forget()
        await simulationControl?.resetToCanonicalMoment()
        await flushBrokerEvents()
        bumpVersion()
    }

    // MARK: - Internal Broker Event Stream Processing

    // MARK: - Another Account (`PLAN.md` A49; the order of the steps is in `KeelStore+Account.swift`)

    /// THE PLACE that says what goes with the account: everything of the shown one leaves the store in this one step, and `next` is on
    /// show, with nothing but its own stored alerts. What belongs to the market or to the person is not mentioned here and stays.
    func leaveAccount(for next: AccountNumber, with alerts: [AlertRule]) {
        // What the log follows of the account: its drafts, its review, and what is to be compared after an outage.
        orderThreads.reviewClosed(why: "another account is on show")
        orderThreads.forgetDrafts()
        positionsInLog = nil

        // The replay is one of the account's day.
        replayPlaybackTask?.cancel()
        replayPlaybackTask = nil
        _ = replayEngine.pause()
        _ = replayEngine.returnToLive()

        // Told by IB Gateway.
        let former = shownAccount
        liveAccount = nil
        liveAccountPnL = nil
        livePositions = []
        liveOpenOrders = []
        liveUnshownOpenOrders = []
        ordersCameAt = [:]
        liveCompletedOrders = []
        liveExecutions = []
        gatewayInfo = nil
        lastOutageRecovery = nil
        outageDesk.last = nil
        let isNewLogin = former.map { !accountDesk.login.contains($0) } ?? false
        if isNewLogin, !isDemo {
            liveQuotesByContractId = [:]
            pendingQuotesWhileDisconnected = [:]
            liveHeadlines = []
            liveBulletins = []
            alertWatch.contractsWithLiveQuote.removeAll()
            alertWatch.contractsBeforeOutage.removeAll()
            market.leaveLogin()
        }

        // Chosen or opened by the person. Settings, Keyboard Shortcuts, About and the chart windows stay.
        selection = nil
        departedSelection = nil
        followedSelection = nil
        multiSelectedPositionIds = []
        contextMenuHandler = nil
        heldConfirmationAlertWhileLocked = nil
        overlays = WorkspaceOverlayState(auxiliaryWindow: overlays.auxiliaryWindow)
        isWhatIfOpen = false
        accountState = AccountWorkspaceState()
        portfolioState = PortfolioWorkspaceState(
            columnLayout: portfolioState.columnLayout, sort: portfolioState.sort, usesSentenceSubrows: portfolioState.usesSentenceSubrows
        )
        tradeChartState.hover = nil
        tradeChartState.tagDrag = nil
        peekState.leaveAccount()

        // Orders that were not sent, the open review, and the notes about sent ones.
        let written = keepOrders(for: next)
        activeOrderDraft = nil
        isActiveOrderDraftTouched = false
        parkedOrderDraftsByKey = written
        isOrderReviewOpen = false
        suppressCancelOrderAlertToday = false
        trading.leaveAccount()

        // Alerts: those on a symbol go on, those of the account make room for those of the next one.
        let common = alertEngineState.rules.filter { !$0.belongsToAccount }
        let commonById = Dictionary(common.map { ($0.id, $0) }) { first, _ in first }
        let own = alerts.filter(\.belongsToAccount)
        let returning = AlertEngineState(rules: own).forgettingSides().rules
        let ownById = Dictionary(returning.map { ($0.id, $0) }) { first, _ in first }
        let inFileOrder = alerts.compactMap { commonById[$0.id] ?? ownById[$0.id] }
        let listed = Set(inFileOrder.map(\.id))
        let previousRules = alertRulesBeforePossibleDeletion()
        alertEngineState.rules = inFileOrder + common.filter { !listed.contains($0.id) }
        if let previousRules { followDeletedAlertSelection(previousRules: previousRules) }
        noteAccountLeft(for: next)
        alertWatch.leaveAccount()

        // The bell and its page. What macOS still shows of the account goes too.
        let gone = notificationEntries.filter { $0.owner?.isVisible(in: next) != true }
        notificationEntries.removeAll { $0.owner?.isVisible(in: next) != true }
        notificationBadge = NotificationStore.badgeSummary(of: notificationEntries, isConnectionUp: true)
        if !gone.isEmpty {
            takeBackNotifications(ids: gone.map(\.id).flatMap(SystemNotificationIds.deliveredIdentifiers(forInAppId:)))
        }
        undoSnapshot = UndoSnapshot(undoEntries: [], redoEntries: [], notesByArea: [:])

        cachedPositionRowsEntry = nil
        cachedPeekPanelEntry = nil
        cachedMarketStripEntry = nil
        cachedToolbarStatusEntry = nil

        shownAccount = next
        tradeHistory.leaveAccount()
        bumpVersion()
    }

    /// The account that connected first in this run: nothing of another one has been on show.
    func beginAccount(_ first: AccountNumber, with alerts: [AlertRule]) {
        log.learn(.account(first.text))
        if shownAccount != first { tradeHistory.leaveAccount() }
        shownAccount = first
        let previousRules = alertRulesBeforePossibleDeletion()
        alertEngineState.rules = alerts
        if let previousRules { followDeletedAlertSelection(previousRules: previousRules) }
    }

    /// Reads what IB Gateway has of the shown account. A message that comes meanwhile is newer than the answers: then once more.
    func readAccount() async {
        guard let account = shownAccount else { return }
        let state = await broker.connectionState()
        let info = await broker.gatewayInfo()
        guard account == shownAccount else { return }
        connectionState = state
        guard state.accountId == account else {
            alertWatch.leaveAccount()
            if !isAwaitingFirstConnection { lastDisconnectedAt = clock.now }
            return
        }
        gatewayInfo = info
        dataBudget = info.budget
        for _ in 0..<8 {
            let messages = accountMessageCount
            let figures = await broker.accountFigures(of: account)
            let positions = await broker.positions(of: account)
            let open = await broker.openOrders(of: account)
            let unshown = await broker.unshownOpenOrders(of: account)
            let completed = await broker.completedOrders(of: account)
            let executions = await broker.executions(of: account)
            guard account == shownAccount else { return logLateAnswer("readAccount", account: account) }
            guard messages == accountMessageCount else { continue }
            liveAccount = figures
            livePositions = positions
            liveOpenOrders = open
            liveUnshownOpenOrders = unshown
            liveCompletedOrders = completed
            liveExecutions = executions
            tradeHistory.recordFills(executions)
            break
        }
        for contract in livePositions.map(\.contract) + liveOpenOrders.map(\.contract) + liveCompletedOrders.map(\.order.contract) {
            registerContract(contract)
        }
        alertWatch.hasLiveAccount = liveAccount != nil
        (alertWatch.havePositionsCome, alertWatch.haveOrdersCome) = (true, true)
        ordersCame()
        positionsCame()
        rememberWorkingStops()
    }

    /// The lists of orders as they are now, for an answer that is faster than its events. `false` when Keel has gone to another account
    /// meanwhile.
    func readOrders(of account: AccountNumber) async -> Bool {
        let completed = await broker.completedOrders(of: account)
        let open = await broker.openOrders(of: account)
        let unshown = await broker.unshownOpenOrders(of: account)
        guard account == shownAccount else {
            logLateAnswer("readOrders", account: account)
            return false
        }
        let previousOpenIds = Set(liveOpenOrders.map(\.id))
        liveCompletedOrders = completed
        liveOpenOrders = open
        liveUnshownOpenOrders = unshown
        if areOrdersKnown {
            for ord in open where !previousOpenIds.contains(ord.id) && ordersCameAt[ord.id] == nil {
                ordersCameAt[ord.id] = clock.now
            }
        }
        return true
    }

    /// What the broker is told in an account, and nowhere else. A person's choice among the accounts of the login waits for the answer.
    private func sending<Answer: Sendable>(
        in account: AccountNumber, _ message: () async throws -> Answer
    ) async throws -> Answer {
        guard account == shownAccount else { throw BrokerError.anotherAccount(account) }
        accountDesk.ordersOnTheirWay += 1
        defer {
            accountDesk.ordersOnTheirWay -= 1
            if accountDesk.ordersOnTheirWay == 0 { ordersAreAnswered() }
        }
        return try await message()
    }

    /// At the end of Keel: the answers that the end of the connection has cut off are written down. Two seconds are enough, or never.
    private func questionsAreKept() async {
        guard accountDesk.ordersOnTheirWay > 0 else { return }
        let end = ContinuousClock.now + .seconds(2)
        while accountDesk.ordersOnTheirWay > 0, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// What belongs to an account is written with the number of the account.
    func saveAlertRules(_ rules: [AlertRule]? = nil) async throws(StorageError) {
        let toWrite = rules ?? alertEngineState.rules
        let account = shownAccount
        if let refusal = await beforeWritingAlerts?(toWrite, account) {
            throw refusal
        }
        try await marketDisk.alerts.saveAlerts(toWrite, for: account)
    }

    func adoptSettings(_ loaded: KeelSettings) {
        settings = loaded
    }


    /// The day in New York has changed (`beginNewDayAtMidnight`).
    func readTodaysLists() async {
        let now = clock.now
        liveExecutions.removeAll { !$0.isOfRunningDay(at: now) }
        bumpVersion()
        guard let account = shownAccount else { return }
        // A fill can arrive while the broker answers.
        let executions = await broker.executions(of: account)
        let completed = await broker.completedOrders(of: account)
        guard account == shownAccount else { return logLateAnswer("readTodaysLists", account: account) }
        let known = Set(executions.map(\.fillId))
        liveExecutions = (liveExecutions.filter { !known.contains($0.fillId) } + executions).sorted { $0.timestamp > $1.timestamp }
        tradeHistory.recordFills(executions)
        liveCompletedOrders = completed
        settlePreviewSelection()
        bumpVersion()
    }

    private func processBrokerEvent(_ event: BrokerEvent) async {
        replayEngine.updateLiveClock(date: liveMoment)
        if let owner = event.accountId {
            // A late answer of an account that is not on show any more, or not yet: its lists are read when it is.
            guard owner == shownAccount else {
                // An exercise can be refused hours later: the account it was sent in is told, whichever one is on show.
                if case .exerciseAnswered(_, let exercise, let code, let message, let isRefused) = event {
                    return await exerciseWasAnswered(exercise, code: code, message: message, isRefused: isRefused, in: owner)
                }
                return logLateAnswer(LogFields.naming(event).name, account: owner)
            }
            accountMessageCount &+= 1
        }
        // Another account is settled before MarketHub hears of the connection: it would ask again with what the login
        // before was refused (A232). `readAccount` sets the state of the connection already.
        let wasConnected = connectionState.isConnected
        var isSettled = false
        if case .connectionChanged(let newState) = event, let named = newState.accountId, named != shownAccount {
            await settleAccount()
            // A message of before the change: the next one says how it is.
            guard named == shownAccount else { return }
            isSettled = true
        }
        forwardT27BrokerEvent(event)
        askPreviewAgain(after: event)

        switch event {
        case .connectionChanged(let newState):
            if !isSettled, newState.isConnected {
                await readLogin()
            }
            if !newState.isConnected { ordersAreAnswered() }
            connectionState = newState
            ownTryIsOver()
            if !newState.isConnected { heldReturn.end(); waitingAdds.end() }
            await log.attempt("set gateway connected") { try await lockSymbolList.setGatewayConnected(newState.isConnected) }
            if !wasConnected && !newState.isConnected { outageGoesOn() }
            if wasConnected && !newState.isConnected {
                let lostDate: Date
                if case .reconnecting(let at, _) = newState {
                    lostDate = at
                } else {
                    lostDate = clock.now
                }
                lastDisconnectedAt = lostDate
                lastOutageRecovery = nil
                rememberPositionsInLog(since: lostDate)
                alertWatchWasInterrupted(at: lostDate)
                await tellOfOutage(at: lostDate)
                await runLiveAlertEvaluation()
            } else if !wasConnected && newState.isConnected {
                if !pendingQuotesWhileDisconnected.isEmpty {
                    let held = pendingQuotesWhileDisconnected
                    pendingQuotesWhileDisconnected = [:]
                    for (contractId, quote) in held where !quote.leavesPrice(of: liveQuotesByContractId[contractId]) {
                        liveQuotesByContractId[contractId] = quote
                        if quote.hasPrice { priceCame() }
                        alertWatch.contractsWithLiveQuote.insert(contractId)
                        alertWatch.contractsBeforeOutage.remove(contractId)
                    }
                    if liveQuotesByContractId.count > nextQuotesPruneAt { pruneStaleMarketCaches() }
                }
                alertWatchCameBack()
                waitForWordOfRecovery()
                await findKeptOrders()
            }
            await refreshNotificationsAndUndoState()

        case .outageRecovered(let summary):
            lastOutageRecovery = summary
            tradeHistory.recordFills(liveExecutions)
            alertLinesAreOpen(kept: summary.subscriptionsPreservedByGateway)
            await tellOfRecovery(summary)
            await refreshNotificationsAndUndoState()
            comparePositionsInLog()
            logState(why: "after an outage")

        case .nightlyRestart(let restartedAt, let reconnectedAt):
            let downSecs = max(0, Int(reconnectedAt.timeIntervalSince(restartedAt).rounded()))
            let notice = NotificationItem(
                id: nextGeneratedNotificationId(prefix: "restart"),
                timestamp: reconnectedAt,
                kind: .system,
                title: "Daily restart completed",
                body: "Reconnected after \(downSecs)s.",
                isUnread: false
            )
            if settings.channels(for: .systemNotice).inKeel {
                await log.attempt("keep a notification") { try await notificationStore.append(notice, of: .everyone, asOf: clock.now) }
                await refreshNotificationsAndUndoState()
            }

        case .gatewayInfoUpdated(let info):
            if let named = info.accountId, named != shownAccount { return logLateAnswer("gatewayInfoUpdated", account: named) }
            let previous = gatewayInfo
            gatewayInfo = info
            dataBudget = info.budget
            let listsChanged = listsMayBeWhole()
            if listsChanged {
                await followStopsThatMayGo()
                await runLiveAlertEvaluation()
                // The list itself comes right after the word that it is whole: until then no notice is over (`JN4-S-X1`).
                if previous?.knowsPositions != false || !info.knowsPositions { _ = await optionRisksMayHaveChanged() }
            }
            if listsChanged || previous?.knowsFinishedOrders != info.knowsFinishedOrders {
                await followWatchedStops()
            }
            let onlyBudgetChanged: Bool
            if let previous {
                let normalizedInfo = GatewayInfoSnapshot(
                    host: info.host,
                    port: info.port,
                    clientId: info.clientId,
                    accountId: info.accountId,
                    serverVersion: info.serverVersion,
                    gatewayVersionLabel: info.gatewayVersionLabel,
                    isReadOnlyAPI: info.isReadOnlyAPI,
                    nightlyRestartMinuteET: info.nightlyRestartMinuteET,
                    nightlyRestartLabel: info.nightlyRestartLabel,
                    autoReconnect: info.autoReconnect,
                    usEquitiesPermission: info.usEquitiesPermission,
                    usEquitiesPermissionLabel: info.usEquitiesPermissionLabel,
                    usOptionsPermission: info.usOptionsPermission,
                    usOptionsPermissionLabel: info.usOptionsPermissionLabel,
                    delayedSymbols: info.delayedSymbols,
                    farms: info.farms,
                    budget: previous.budget,
                    unreadMessages: info.unreadMessages,
                    readOnlyReasons: info.readOnlyReasons,
                    problem: info.problem,
                    showsOrders: info.showsOrders,
                    knowsPositions: info.knowsPositions,
                    knowsOrders: info.knowsOrders,
                    knowsFinishedOrders: info.knowsFinishedOrders,
                    dataSeen: info.dataSeen
                )
                onlyBudgetChanged = (normalizedInfo == previous)
            } else {
                onlyBudgetChanged = false
            }
            if onlyBudgetChanged {
                recordCollectedNumberChange()
                return
            }

        case .accountUpdated(let acct):
            liveAccount = acct
            alertWatch.hasLiveAccount = true
            let toldMargin = await marginMayHaveChanged()
            let sounded = await runLiveAlertEvaluation(onlyAccount: true)
            if !sounded, !toldMargin {
                recordCollectedNumberChange()
                return
            }

        case .accountPnLUpdated(_, let pnl):
            liveAccountPnL = pnl
            alertWatch.hasLiveDayPnL = pnl.dayPnL != nil
            let sounded = await runLiveAlertEvaluation(onlyAccount: true)
            if !sounded {
                recordCollectedNumberChange()
                return
            }

        case .positionsUpdated(_, let positions):
            livePositions = positions
            alertWatch.havePositionsCome = true
            positionsCame()
            await followStopsGone()
            await followStopsThatMayGo()
            await forgetSettledClosings()
            await followWatchedStops()
            if !trading.watchedEntries.isEmpty { await followPartsOfAnotherSize() }
            for pos in positions {
                registerContract(pos.contract)
            }
            updateMarketNeeds()
            let sounded = await runLiveAlertEvaluation()
            let toldRisk = await optionRisksMayHaveChanged()
            if !sounded, !toldRisk {
                recordCollectedNumberChange()
                return
            }

        case .positionPnLUpdated(_, let positionId, let marketPrice, let dayPnL, let unrealizedPnL, let realizedPnL):
            var targetSymbol: String?
            if let idx = livePositions.firstIndex(where: { $0.id == positionId }) {
                let old = livePositions[idx]
                targetSymbol = old.contract.symbol
                if let updated = (log.attempt("build position") { try Position(
                    id: old.id,
                    accountId: old.accountId,
                    contract: old.contract,
                    quantity: old.quantity,
                    averagePrice: old.averagePrice,
                    marketPrice: marketPrice ?? old.marketPrice,
                    previousClose: old.previousClose,
                    dayPnL: dayPnL ?? old.dayPnL,
                    unrealizedPnL: unrealizedPnL ?? old.unrealizedPnL,
                    realizedPnL: realizedPnL ?? old.realizedPnL,
                    greeks: old.greeks
                ) }) {
                    livePositions[idx] = updated
                }
            }
            let sounded = await runLiveAlertEvaluation(onlySymbol: targetSymbol)
            if !sounded {
                recordCollectedNumberChange()
                return
            }

        case .orderUpdated(let order):
            registerContract(order.contract)
            upsertOpenOrder(order)
            if order.status.isWorking, order.isProtectiveStopOrder { rememberWorkingStops(among: [order]) }
            orderThreads.statusCame(order)
            await followSentOrder(update: order)
            await followWatchedStops()

        case .ordersSnapshot(_, let open, let completed):
            for ord in open { registerContract(ord.contract) }
            for comp in completed { registerContract(comp.order.contract) }
            let previousOpen = liveOpenOrders
            let previousOpenIds = Set(previousOpen.map(\.id))
            let wereOrdersKnown = areOrdersKnown
            liveOpenOrders = open
            if wereOrdersKnown {
                for ord in open where !previousOpenIds.contains(ord.id) && ordersCameAt[ord.id] == nil {
                    ordersCameAt[ord.id] = clock.now
                }
            }
            liveCompletedOrders = completed
            pruneOrdersCameAt()
            alertWatch.haveOrdersCome = true
            ordersCame()
            for order in open + completed.map(\.order) { orderThreads.statusCame(order) }
            await followSentOrder()
            // A working protective stop that disappeared across an outage or snapshot into completed cancelled orders (A220).
            func sameOrder(_ a: Order, _ b: Order) -> Bool {
                if let p = a.permId, let q = b.permId { return p == q }
                return a.id == b.id
            }
            for prev in previousOpen where prev.status.isWorking && prev.isProtectiveStopOrder
                && !open.contains(where: { sameOrder(prev, $0) && $0.status.isWorking }) {
                if let ended = completed.first(where: { sameOrder(prev, $0.order) && $0.outcome == .cancelled }) {
                    let stopsBefore = workingStopIds(for: prev.contract, side: prev.side, besides: [prev.id, ended.order.id], among: previousOpen)
                    await notifyEndOfOrder(id: ended.order.id, stopsBefore: stopsBefore)
                }
            }
            rememberWorkingStops(among: open)
            await followWatchedStops()

        case .unshownOrdersUpdated(_, let orders):
            liveUnshownOpenOrders = orders

        case .orderRejected(let account, let orderId, let code, let reason):
            orderThreads.told("refused", orderId: orderId, ["by": "IBKR", "code": code, "why": reason])
            await followSentOrder(rejection: (orderId, reason))
            // Like a cancelled order it stands in a row of its own from now on (N41).
            guard await readOrders(of: account) else { return }
            let rejected = liveOpenOrders.first(where: { $0.id == orderId })
                ?? liveCompletedOrders.first(where: { $0.order.id == orderId })?.order
            let matchedSym = rejected?.contract.symbol
            // The protection that a closing order took the place of is gone, although the order itself was refused.
            let gone = await takeReplaced(by: orderId)
            let phrases = TradingPhrases(localizer: .english, now: clock.now)
            let entry = rejected.flatMap(entry(behind:))
            var notice = rejected.map { order in
                OrderNotice(
                    .rejected, OrderTicketViewModel.draft(for: order), quote: quote(for: order.contract), tellsOrder: false,
                    detail: reason == BrokerError.partNeverArrived ? "\(reason)." : "", cancelledBefore: gone.map(OrderTicketViewModel.draft(for:)),
                    orderQuantity: order.totalQuantity, brokerWords: reason == BrokerError.partNeverArrived ? nil : "\(reason)."
                )
            }
            notice?.entry = entry.map(OrderTicketViewModel.draft(for:))
            await deliverCategoryNotification(
                preferenceKind: .reject,
                soundCue: .reject,
                owner: .account(account),
                item: NotificationItem(
                    id: nextGeneratedNotificationId(prefix: "rej"),
                    timestamp: clock.now,
                    kind: .reject,
                    symbol: matchedSym,
                    title: notice.map { phrases.title(of: $0) } ?? "Order rejected",
                    body: notice.map { phrases.body(of: $0, at: clock.now) }
                        ?? "IBKR: \(reason)." + (gone.isEmpty ? "" : " " + OrderReviewViewModel.cancelledBefore(gone, phrases: phrases)),
                    actionGuidance: Self.adviceAfterRejection(reason),
                    destination: "orders",
                    actionLabel: "Show in Orders",
                    // While the entry works, it is the order to look at: it can still be cancelled.
                    facts: Self.orderIdFacts(entry.flatMap { $0.status.isWorking ? $0 : nil } ?? rejected),
                    needsAction: true,
                    isUnread: true,
                    order: notice,
                    brokerWrote: notice == nil && gone.isEmpty ? .body : nil
                ),
                orderId: orderId
            )

        case .executionRecorded(let execution):
            orderThreads.fillCame(execution, isAgain: false)
            registerContract(execution.contract)
            if let place = liveExecutions.firstIndex(where: { $0.fillId == execution.fillId }) {
                liveExecutions[place] = execution
            } else {
                liveExecutions.insert(execution, at: 0)
            }
            tradeHistory.recordFills([execution])
            let verb = (execution.side == .buy) ? "Bought" : "Sold"
            await deliverCategoryNotification(
                preferenceKind: .fill,
                soundCue: .fill,
                owner: .account(execution.accountId),
                item: NotificationItem(
                    id: NotificationsViewModel.noteId(of: execution),
                    timestamp: execution.timestamp,
                    kind: .fill,
                    symbol: execution.contract.symbol,
                    title: "\(verb) \(KeelFormat.quantity(execution.quantity)) \(execution.contract.displayLabel) @ \(KeelFormat.price(execution.price, isOption: execution.contract.kind == .option))",
                    body: "Filled on \(execution.venue).",
                    destination: "filled",
                    actionLabel: "Show in Filled",
                    needsAction: false,
                    isUnread: true,
                    alertedLevel: AlertedLevel(
                        price: execution.price,
                        optionContract: [.stock, .etf].contains(execution.contract.kind) ? nil : execution.contract
                    )
                )
            )
            if execution.accountId == shownAccount {
                tellOfFill(execution, entry: NotificationsViewModel.noteId(of: execution))
            }

        case .executionUpdated(let execution):
            // The same fill with its commission or its corrected price. It was told already: no second note and no sound.
            orderThreads.fillCame(execution, isAgain: true)
            registerContract(execution.contract)
            if let place = liveExecutions.firstIndex(where: { $0.fillId == execution.fillId }) {
                liveExecutions[place] = execution
            } else {
                liveExecutions.insert(execution, at: 0)
            }
            tradeHistory.recordFills([execution])

        case .orderChangeRefused(_, let orderId, let code, let reason):
            orderThreads.told("change-refused", orderId: orderId, ["by": "IBKR", "code": code, "why": reason])
            await notifyChangeRefused(orderId: orderId, reason: reason)

        case .orderCancelRefused(let account, let orderId, let code, let reason):
            orderThreads.told("cancel-refused", orderId: orderId, ["by": "IBKR", "code": code, "why": reason])
            await cancelWasRefused(orderId: orderId, reason: reason, in: account)

        case .orderNotice(let account, let orderId, let code, let message, _):
            await orderNoticeCame(orderId: orderId, code: code, message: message, in: account)

        case .exerciseAnswered(let account, let exercise, let code, let message, let isRefused):
            await exerciseWasAnswered(exercise, code: code, message: message, isRefused: isRefused, in: account)

        case .marginWarning(let account, let message, let timestamp):
            await marginWarningCame(message, of: account, at: timestamp)

        case .sentOrderResolved(_, let orderId, let isChange, let hasArrived, let order):
            orderThreads.told("answer-came", orderId: orderId, ["isChange": isChange, "hasArrived": hasArrived])
            await resolveUnansweredOrder(id: orderId, isChange: isChange, hasArrived: hasArrived, order: order)

        case .orderCancelled(let account, let orderId, let reason, let at):
            let logReason = reason == CompletedOrder.endedUnseenText ? "ended unseen" : reason
            orderThreads.told("cancelled", orderId: orderId, ["why": logReason, "at": at])
            guard await readOrders(of: account) else { return }
            await followSentOrder()
            await notifyEndOfOrder(id: orderId)

        case .quoteUpdated(let contractId, let quote):
            if !connectionState.isConnected {
                if !quote.leavesPrice(of: pendingQuotesWhileDisconnected[contractId] ?? liveQuotesByContractId[contractId]) {
                    pendingQuotesWhileDisconnected[contractId] = quote
                }
                return
            }
            if quote.leavesPrice(of: liveQuotesByContractId[contractId]) {
                // The line has only just been opened: the price of before stays, and says so.
                recordCollectedNumberChange()
                return
            }
            liveQuotesByContractId[contractId] = quote
            if liveQuotesByContractId.count > nextQuotesPruneAt { pruneStaleMarketCaches() }
            if quote.hasPrice { priceCame() }
            alertWatch.contractsWithLiveQuote.insert(contractId)
            alertWatch.contractsBeforeOutage.remove(contractId)
            if activeOrderDraft?.contract.id == contractId, !isOrderReviewOpen {
                orderThreads.isFollowingMarket = true
                activeOrderDraft = openDraftAtTheMarket()
                orderThreads.isFollowingMarket = false
            }
            // Live AlertEvaluator keeps running even while Day Replay is active (`PLAN.md` T15, `FEATURE-SPEC.md` §3, §8).
            let sounded = await runLiveAlertEvaluation(
                onlySymbol: quote.symbol,
                changedContractId: contractId,
                changedQuote: quote
            )
            let toldRisk = await optionRisksMayHaveChanged(byQuoteOf: contractId)
            if !sounded, !toldRisk {
                recordCollectedNumberChange()
                return
            }

        case .depthUpdated, .tradePrint:
            // Depth books and tape prints live in `MarketHub`; `KeelStore` only coalesces the tick notification (`A138`).
            recordCollectedNumberChange()
            return

        case .liveBarUpdated(let contract, let interval, let extendedHours, let bar):
            registerContract(contract)
            // Alerts are fed with all hours of the day; a chart of the regular session has other bars of the same length.
            guard extendedHours == (interval != .day1) else {
                recordCollectedNumberChange()
                return
            }
            let seriesId = contract.kind == .option ? contract.id : contract.symbol
            let key = AlertBarSeriesKey(symbol: seriesId, interval: interval)
            var bars = liveBarsBySeries[key] ?? []
            if let lastIdx = bars.indices.last, bars[lastIdx].timestamp == bar.timestamp {
                bars[lastIdx] = bar
            } else {
                bars.append(bar)
                if bars.count > 4_000 {
                    bars.removeFirst(bars.count - 4_000)
                }
            }
            liveBarsBySeries[key] = bars
            if liveBarsBySeries.count > nextBarsPruneAt { pruneStaleMarketCaches() }
            let sounded = await runLiveAlertEvaluation(onlySymbol: contract.symbol)
            if !sounded {
                recordCollectedNumberChange()
                return
            }

        case .optionGreeksUpdated(let contract, let greeks):
            registerContract(contract)
            if let idx = livePositions.firstIndex(where: { $0.contract.id == contract.id }) {
                let old = livePositions[idx]
                if let updated = (log.attempt("build position") { try Position(
                    id: old.id,
                    accountId: old.accountId,
                    contract: old.contract,
                    quantity: old.quantity,
                    averagePrice: old.averagePrice,
                    marketPrice: old.marketPrice,
                    previousClose: old.previousClose,
                    dayPnL: old.dayPnL,
                    unrealizedPnL: old.unrealizedPnL,
                    realizedPnL: old.realizedPnL,
                    greeks: greeks
                ) }) {
                    livePositions[idx] = updated
                }
            }
            let sounded = await runLiveAlertEvaluation(onlySymbol: contract.symbol)
            if !sounded {
                recordCollectedNumberChange()
                return
            }

        case .headlineReceived(let headline):
            liveHeadlines.insert(headline, at: 0)
            // The newest 500 are enough: a day at a busy provider would fill the memory (`JN4-L8`).
            if liveHeadlines.count > 500 { liveHeadlines.removeLast() }
            for symbol in Set(headline.relatedSymbols).sorted() {
                _ = await runLiveAlertEvaluation(onlySymbol: symbol, incomingHeadlines: [AlertHeadlineEvent(
                    id: headline.id, symbol: symbol, provider: headline.providerCode, headline: headline.headline, timestamp: headline.timestamp
                )])
            }

        case .bulletinReceived(let bulletin):
            liveBulletins.insert(bulletin, at: 0)
            // Each of the three channels decides for itself.
            await deliverCategoryNotification(
                preferenceKind: .systemNotice,
                soundCue: .systemNotice,
                owner: .everyone,
                item: BulletinNotice.item(for: bulletin)
            )

        case .dataBudgetUpdated(let budget):
            // A meter, not a setting: it is shown from here and written nowhere (`A74`).
            dataBudget = budget
            recordCollectedNumberChange()
            return

        case .marketLineChanged(let contractId, .quote, let hasLine):
            // An alert whose quote has lost its line is not watched, and says so. Nothing is measured on the price that is left.
            if !hasLine { quoteWasReleased(contractId) }
            checkAlertsWithoutLine()

        case .marketLineChanged, .marketLineRefused:
            break

        case .brokerNotice:
            // `MarketHub` keeps the notices on depth beside the book.
            recordCollectedNumberChange()
            return
        }

        await followOrderAnswers(after: event)
        bumpVersion()
    }

    // MARK: - Live Alert Evaluation & Silent Effect Delivery (`Rule 15`)

    /// What alerts are measured on: only numbers that came on the line that is open now.
    internal func makeCurrentAlertMarketSnapshot(
        onlySymbol: String? = nil,
        onlyAccount: Bool = false,
        incomingHeadlines: [AlertHeadlineEvent] = [],
        bars: [AlertBarSeriesKey: [Bar]]? = nil,
        alsoSeen: Set<String> = []
    ) -> AlertMarketSnapshot {
        var liveQuotes: [String: Quote] = [:]
        var quotesBySym: [String: Quote] = [:]
        if !onlyAccount {
            if let onlySymbol {
                for (cid, q) in liveQuotesByContractId where q.symbol == onlySymbol
                    && (alertWatch.contractsWithLiveQuote.contains(cid) || alsoSeen.contains(cid)) {
                    liveQuotes[cid] = q
                }
                if let cid = equityAndIndexContractIdsBySymbol[onlySymbol],
                   let q = liveQuotes[cid] {
                    quotesBySym[onlySymbol] = q
                }
            } else {
                liveQuotes.reserveCapacity(liveQuotesByContractId.count)
                for (cid, q) in liveQuotesByContractId where alertWatch.contractsWithLiveQuote.contains(cid) || alsoSeen.contains(cid) {
                    liveQuotes[cid] = q
                }
                for (sym, cid) in equityAndIndexContractIdsBySymbol {
                    if let q = liveQuotes[cid] {
                        quotesBySym[sym] = q
                    }
                }
            }
        }
        var positionsById: [String: Position] = [:]
        if !onlyAccount, arePositionsKnown {
            for pos in livePositions where onlySymbol == nil || pos.contract.symbol == onlySymbol {
                positionsById[pos.id] = pos
            }
        }

        // Until IB has sent them, the account and its P&L of the day are not known.
        // Nor while IB resets its values: they can be anything then.
        let accountForAlerts = alertWatch.hasLiveAccount && liveAccount?.isAccountReady != false
            ? liveAccount.map { AccountProjection.mergingLivePnL(snapshot: $0, livePnL: alertWatch.hasLiveDayPnL ? liveAccountPnL : nil) }
            : nil

        return AlertMarketSnapshot(
            timestamp: clock.now,
            isConnected: connectionState.isConnected,
            isLocked: isLocked,
            isAppInForeground: isAppInForeground,
            quotesBySymbol: quotesBySym,
            quotesByContractId: onlyAccount ? [:] : liveQuotes,
            positionsById: positionsById,
            workingOrders: onlyAccount ? [] : liveOpenOrders,
            account: accountForAlerts,
            barsBySeries: onlyAccount ? [:] : bars ?? liveBarsBySeries.filter { alertBarFeeds[$0.key] != nil },
            usualSlotVolumeBySymbolAndMinute: onlyAccount ? [:] : usualSlotVolumes,
            headlines: incomingHeadlines,
            unwatchedAlertIdsNoLine: alertIdsWithoutLine,
            // Before IB has answered nothing is claimed.
            hasNewsProviders: market.newsProviders().value?.isEmpty != true,
            expiredContractLabelsById: onlyAccount ? [:] : expiredAlertContractLabels,
            closedPositionIds: onlyAccount ? [] : closedAlertPositionIds,
            // As `knownDayPnL`, but only of what came on this line, and not from the rows. An account that says a bare zero before the first
            // live figure is not believed either: a loss that ends in it would sound again.
            isDayPnLKnown: alertWatch.hasLiveDayPnL || accountForAlerts.map { !$0.missing.contains(.dayPnL) && $0.dayPnL != 0 } ?? false,
            arePositionsKnown: !onlyAccount && arePositionsKnown,
            areOrdersKnown: !onlyAccount && areOrdersKnown
        )
    }

    private var alertIdsWithoutLine: Set<String> {
        guard !unwatchedContractIds.isEmpty else { return [] }
        return Set(alertEngineState.rules.filter { rule in
            guard rule.isEnabled else { return false }
            let shares = rule.subject.underlyingSymbol.flatMap { equityAndIndexContractIdsBySymbol[$0] }
            return [rule.subject.contract?.id, shares].contains { $0.map(unwatchedContractIds.contains) ?? false }
        }.map(\.id))
    }

    /// Looks which alerts are not watched once every line that is on its way has its answer: the bell names them in one entry.
    private func checkAlertsWithoutLine() {
        guard !isCheckingAlertLines else { return }
        isCheckingAlertLines = true
        market.track { [weak self] in
            await self?.market.linesAnswered()
            guard let self else { return }
            isCheckingAlertLines = false
            unwatchedContractIds = market.contractIdsWithoutLine[.quote] ?? []
            _ = await runLiveAlertEvaluation()
            bumpVersion()
        }
    }

    /// Captures current alert rules only when an alert is selected, avoiding any retain/copy work on normal quotes (`A164`).
    internal func alertRulesBeforePossibleDeletion() -> [AlertRule]? {
        guard case .alert = selection else { return nil }
        return alertEngineState.rules
    }

    internal func clearAlertPreviewIntervalOverrideIfSelectionChanged(to nextSelection: WorkspaceSelection?) {
        guard let override = alertPreviewIntervalOverride else { return }
        if case .alert(let id) = nextSelection, id == override.ruleId {
            return
        }
        alertPreviewIntervalOverride = nil
    }

    internal func changeAlertEngine(_ change: (inout AlertEngineState) -> Void) {
        let previousRules = alertRulesBeforePossibleDeletion()
        change(&alertEngineState)
        if let previousRules { followDeletedAlertSelection(previousRules: previousRules) }
    }

    @discardableResult
    internal func runLiveAlertEvaluation(
        onlySymbol: String? = nil,
        onlyAccount: Bool = false,
        changedContractId: String? = nil,
        changedQuote: Quote? = nil,
        incomingHeadlines: [AlertHeadlineEvent] = []
    ) async -> Bool {
        if connectionState.isConnected,
           let changedContractId,
           let changedQuote {
            if !Contract.isOptionId(changedContractId) {
                var win = alertEngineState.fastMoveWindows[changedQuote.symbol] ?? FastMoveWindow()
                win.record(price: changedQuote.last ?? changedQuote.midpoint, timestamp: clock.now, feedKind: changedQuote.feedKind)
                alertEngineState.fastMoveWindows[changedQuote.symbol] = win
            }
            var cidWin = alertEngineState.fastMoveWindows[changedContractId] ?? FastMoveWindow()
            let price = Contract.isOptionId(changedContractId)
                ? (changedQuote.midpoint ?? changedQuote.last)
                : (changedQuote.last ?? changedQuote.midpoint)
            cidWin.record(price: price, timestamp: clock.now, feedKind: changedQuote.feedKind)
            alertEngineState.fastMoveWindows[changedContractId] = cidWin
            if alertEngineState.fastMoveWindows.count > nextFastMovePruneAt {
                pruneFastMoveWindows()
            }
        }

        guard !alertEngineState.rules.isEmpty else { return false }

        if onlyAccount {
            let hasAccountRule = alertEngineState.rules.contains {
                $0.offReason?.isPermanentlyEnded != true && $0.subject.category == .account
            }
            guard hasAccountRule else { return false }
        } else if let onlySymbol {
            let hasSymbolRule = alertEngineState.rules.contains {
                $0.offReason?.isPermanentlyEnded != true && $0.subject.underlyingSymbol == onlySymbol
            }
            guard hasSymbolRule else { return false }
        }

        var engineState = alertEngineState
        engineState.configuration = settings.alertConfiguration
        engineState.configuration.redactBalancesInNotifications = settings.hideBalancesInNotifications

        let snapshot = makeCurrentAlertMarketSnapshot(
            onlySymbol: onlySymbol,
            onlyAccount: onlyAccount,
            incomingHeadlines: incomingHeadlines
        )

        let stepResult = AlertEvaluator.evaluate(
            state: engineState,
            snapshot: snapshot,
            onlySymbol: onlySymbol,
            onlyAccount: onlyAccount
        )
        evaluatedAlertRuleCount &+= stepResult.evaluatedRuleCount
        let previousRules = alertEngineState.rules
        let account = shownAccount
        alertEngineState = stepResult.state
        if case .alert(let selectedId) = selection,
           !stepResult.state.rules.contains(where: { $0.id == selectedId }) {
            followDeletedAlertSelection(previousRules: previousRules)
        }
        alertWatch.forgetUnwatched(measuredIn: stepResult.measurements)
        logAlerts(stepResult, before: previousRules, snapshot: snapshot)
        await saveAlertRules(changedFrom: previousRules)
        let toldMissed = await settleAwaitedCrossings()

        guard !stepResult.deliveries.isEmpty else { return toldMissed }
        let channels = settings.channels(for: .priceAlert)

        for delivery in stepResult.deliveries {
            let owner = owner(of: delivery, among: stepResult.state.rules, in: account)
            if channels.inKeel {
                await log.attempt("keep a notification") { try await notificationStore.append(delivery.inAppNotification, of: owner, asOf: clock.now) }
            }
            tellOfEntry(delivery.inAppNotification, orderId: nil, isKept: channels.inKeel)
            if delivery.shouldPlaySound && channels.sound {
                effectsDesk.play(.priceAlert)
            }
            logDelivery(
                .alert, id: delivery.alertId, item: delivery.inAppNotification, inKeel: channels.inKeel,
                sound: delivery.shouldPlaySound && channels.sound, wantsSound: delivery.shouldPlaySound,
                macOS: !isSomebodyLooking && settings.enableMacOSNotifications && channels.macOS && delivery.systemNotification != nil,
                wantsMacOS: delivery.systemNotification != nil
            )
            if !isSomebodyLooking,
               settings.enableMacOSNotifications,
               channels.macOS,
               let sysNotif = delivery.systemNotification {
                postToMacOS(
                    SystemNotificationRequest(
                        id: delivery.replacementKey,
                        inAppNotificationId: delivery.inAppNotification.id,
                        title: engineText.title(of: sysNotif),
                        body: engineText.body(of: sysNotif),
                        kind: sysNotif.kind,
                        account: owner.account,
                        isTimeSensitive: delivery.isTimeSensitive,
                        actions: noticeActions(after: delivery),
                        timestamp: sysNotif.timestamp
                    )
                )
            }
        }
        await refreshNotificationsAndUndoState()
        return true
    }

    /// The one word about a log that cannot be written; Keel goes on without it.
    public func tellThatLogCannotBeWritten(isDiskFull: Bool) async {
        await deliverCategoryNotification(
            preferenceKind: .systemNotice,
            soundCue: .systemNotice,
            owner: .everyone,
            item: NotificationItem(
                id: nextGeneratedNotificationId(prefix: "log"),
                timestamp: clock.now,
                kind: .system,
                title: localizer.string("log.stopped"),
                body: localizer.string(isDiskFull ? "log.stopped.full" : "log.stopped.other"),
                isUnread: true
            )
        )
    }

    func deliverCategoryNotification(
        preferenceKind: NotificationPreferenceKind,
        soundCue: KeelSoundCue,
        owner: DataOwner,
        item: NotificationItem,
        isKept: Bool = false,
        orderId: String? = nil
    ) async {
        // What needs action, and an order that failed, is always kept, and is as loud as a rejection (`A107`).
        let isFailure = item.isFailureOfOrder
        // A position without its stop is heard of whatever the switches for orders say: none of them is about it (`A216`).
        let channels = item.order?.tellsOfNoStop == true && item.needsAction
            ? NotificationChannelFlags(inKeel: true, macOS: true, sound: true) : settings.channels(for: isFailure ? .reject : preferenceKind)
        let soundCue = isFailure ? .reject : soundCue
        let isInKeel = channels.inKeel || item.needsAction || isFailure
        if isInKeel, !isKept {
            await log.attempt("keep a notification") { try await notificationStore.append(item, of: owner, asOf: clock.now) }
        }
        // Of another account only its own list tells, for the time when it is on show again.
        guard owner.isVisible(in: shownAccount) else {
            return logDelivery(
                .do, id: nil, item: item, inKeel: isInKeel, sound: false, wantsSound: false, macOS: false, wantsMacOS: false
            )
        }
        if channels.sound {
            effectsDesk.play(soundCue)
        }
        logDelivery(
            .do, id: nil, item: item, inKeel: isInKeel, sound: channels.sound, wantsSound: true,
            macOS: !isSomebodyLooking && settings.enableMacOSNotifications && channels.macOS, wantsMacOS: true
        )
        if !isSomebodyLooking && settings.enableMacOSNotifications && channels.macOS {
            let outbound = isLocked ? item.redactedForLockedScreen() : withoutPosition(item)
            let words = isLocked ? nil : BulletinNotice.macOSWords(of: item, localizer: localizer)
            postToMacOS(
                SystemNotificationRequest(
                    id: outbound.id,
                    inAppNotificationId: item.id,
                    title: words?.title ?? engineText.title(of: outbound),
                    body: words?.body ?? engineText.body(of: outbound),
                    kind: outbound.kind,
                    account: owner.account,
                    isTimeSensitive: item.needsAction || item.kind == .connection,
                    actions: [],
                    timestamp: outbound.timestamp
                )
            )
        }
        if isInKeel {
            await refreshNotificationsAndUndoState()
        }
        tellOfEntry(item, orderId: orderId, isKept: isInKeel)
    }

    // MARK: - Private Helpers

    /// Asks for the quote of one contract and returns when the broker has taken the question; an answer that comes at once is
    /// read by then. The needs of the surfaces keep the subscription.
    internal func askForQuote(of contract: Contract, inAlert: Bool = false) async {
        guard isStarted, !market.isQuoteNeeded(contract) else { return }
        market.setNeeds([inAlert ? .alertQuote(contract) : .quote(contract)], for: .question)
        await market.quotesAsked(for: contract)
        await flushBrokerEvents()
        questionTask?.cancel()
        let clock = clock
        questionTask = Task { @MainActor [weak self] in
            try? await clock.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.market.release(.question) }
        }
    }

    /// Keeps a contract that the hub has learned; nobody is told, since nothing of it is on screen yet.
    internal func takeOver(_ contract: Contract) {
        guard contractsById[contract.id] != contract else { return }
        registerContract(contract)
    }

    /// Keel closed to put a new version in place (`A193`): it opens where the person was, whatever page the settings name for a start.
    private func returnAfterUpdate() {
        guard let place = releaseUpdate.takePlaceToReturnTo() else { return }
        firstConnectionDesk.place = nil
        navigation.page = WorkspacePageId(rawValue: place.page) ?? navigation.page
        navigation.tradeSubView = TradeSubView(rawValue: place.tradeSubView) ?? navigation.tradeSubView
        if selection?.isRowSelection == true { selection = nil }
        guard let symbol = try? Contract.normalizeUSSymbol(place.symbol) else { return }
        let isAnotherSymbol = symbol != navigation.activeSymbol
        navigation.activeSymbol = symbol
        // The start chose no selection when it was not yet on this page (`A225`): Trade and Charts select their symbol.
        if navigation.page == .trade || navigation.page == .charts, isAnotherSymbol || selection == nil {
            selection = knownContract(forSymbol: symbol)?.kind == .index ? .index(symbol) : .symbol(symbol)
        }
    }

    /// What the workspace opens on when nothing was saved: the symbol of the demo content, a held one, the first of the
    /// lists, or the first of the market strip. At start no table row is selected (`A225`).
    private func chooseFirstSymbol() {
        let symbol = firstStart.activeSymbol
            ?? livePositions.first?.contract.symbol
            ?? watchlists.lazy.compactMap(\.symbols.first).first
            ?? settings.marketStripSymbols.first
            ?? "SPX"
        navigation.activeSymbol = symbol
        guard selection == nil else { return }
        if navigation.page == .trade || navigation.page == .charts {
            if knownContract(forSymbol: symbol)?.kind == .index {
                selection = .index(symbol)
            } else {
                selection = .symbol(symbol)
            }
        }
    }

    internal func applyLoadedSettings(_ newSettings: KeelSettings) {
        let reconnected = settings.autoReconnect
        settings = newSettings
        if newSettings.autoReconnect != reconnected { followAutoReconnect() }
        let shownClock = ShownClock(
            zone: newSettings.timeZone,
            format: newSettings.timeFormat,
            systemTimeZone: systemTimeZone
        )
        localizer = Localizer(choice: newSettings.language, clock: shownClock)
        offerNoticeButtons()
        replayEngine.setCollapsed(!newSettings.showReplayBar)
        alertEngineState.configuration = newSettings.alertConfiguration
        portfolioState.columnLayout = newSettings.portfolioColumnLayout
    }

    /// Follows macOS time zone changes (`NSSystemTimeZoneDidChange` and wake from sleep, `TIME.md` §1, step A161).
    public func refreshSystemTimeZone(_ override: TimeZone? = nil) {
        let next: TimeZone
        if let override {
            next = override
        } else {
            NSTimeZone.resetSystemTimeZone()
            next = .current
        }
        let prevClock = localizer.clock
        let prevOffset = systemTimeZone.secondsFromGMT(for: clock.now)
        let nextOffset = next.secondsFromGMT(for: clock.now)
        guard next.identifier != systemTimeZone.identifier || nextOffset != prevOffset else { return }
        systemTimeZone = next
        let updatedClock = ShownClock(
            zone: settings.timeZone,
            format: settings.timeFormat,
            systemTimeZone: next
        )
        if updatedClock != prevClock {
            localizer = Localizer(choice: settings.language, clock: updatedClock)
            offerNoticeButtons()
        }
        bumpVersion()
    }

    func reloadStoresAfterUndoRedo() async {
        if let updatedSettings = (await log.attempt("read the settings") { try await settingsStore.current() }) {
            applyLoadedSettings(updatedSettings)
        }
        if let wl = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }) {
            watchlists = wl.lists
            selectedWatchlistId = wl.selectedListId
            watchlistArrangement = WatchlistArrangement(wl)
            chartsGridState.keepWindows(of: wl.lists)
        }
        await refreshLockSymbols()
        await refreshNotificationsAndUndoState()
        bumpVersion()
    }

    internal func refreshNotificationsAndUndoState() async {
        await readNotificationEntries()
        await refreshUndoSnapshot()
    }

    func readNotificationEntries() async {
        let account = shownAccount
        let entries = await log.attempt("read the notifications") { try await notificationStore.allEntries(for: account, isLocked: isLocked) }
        let badge = await log.attempt("count the notifications") {
            try await notificationStore.badgeSummary(for: account, isConnectionUp: connectionState.isConnected)
        }
        guard account == shownAccount else { return }
        if let entries { notificationEntries = entries }
        if let badge {
            notificationBadge = badge
            effectsDesk.setBadgeCount(badge.unreadCount)
        }
    }

    func refreshUndoSnapshot() async {
        let news = await undoStack.takeNews()
        undoSnapshot = await undoStack.snapshot()
        changesOnTheWay.newest = undoSnapshot.topUndo?.id
        await tellNews(of: news)
    }

    private func registerContract(_ contract: Contract) {
        contractsById[contract.id] = contract
        if contract.kind != .option {
            equityAndIndexContractIdsBySymbol[contract.symbol] = contract.id
        }
        if contractsById.count > nextContractsPruneAt {
            pruneStaleMarketCaches()
        }
    }

    /// Contract IDs and symbols currently pinned by positions, working orders, watchlists, market strip,
    /// active surfaces in `MarketHub` (Peek, option chain, scanner, Charts tiles/pop-outs, lock screen),
    /// alerts, or drafts (`A138`).
    private func pinnedContractIdsAndSymbols() -> (contractIds: Set<String>, symbols: Set<String>) {
        pinnedSetBuildCount += 1
        let hubPinned = market.activePinnedContractIdsAndSymbols()
        var cids = hubPinned.contractIds
        var syms = hubPinned.symbols
        syms.insert(navigation.activeSymbol)

        for pos in livePositions {
            cids.insert(pos.contract.id)
            syms.insert(pos.contract.symbol)
        }
        for ord in liveOpenOrders {
            cids.insert(ord.contract.id)
            syms.insert(ord.contract.symbol)
        }
        for list in watchlists {
            syms.formUnion(list.symbols)
        }
        syms.formUnion(settings.marketStripSymbols)

        // Open Peek selection/target, Charts sets (main + pop-outs), lock screen symbols, and active drafts/orders.
        if overlays.isPeekOpen {
            switch selection {
            case .symbol(let sym), .index(let sym):
                syms.insert(sym)
            case .position(let id):
                if let pos = livePositions.first(where: { $0.id == id }) {
                    cids.insert(pos.contract.id)
                    syms.insert(pos.contract.symbol)
                }
            case .order(let id):
                if let ord = liveOpenOrders.first(where: { $0.id == id }) {
                    cids.insert(ord.contract.id)
                    syms.insert(ord.contract.symbol)
                }
            default:
                break
            }
        }
        if let selectedTileSym = chartsGridState.selectedTileSymbol {
            syms.insert(selectedTileSym)
        }
        let activeChartSetIds = Set([chartsGridState.activeSetId] + chartsGridState.poppedOutWindows.map(\.setId))
        for list in watchlists where activeChartSetIds.contains(list.id) {
            syms.formUnion(list.symbols)
        }
        if let lockSym = lockState?.activeSymbol {
            syms.insert(lockSym)
        }
        if let lockSnap = lockSymbols {
            syms.insert(lockSnap.activeSymbol)
            for entry in lockSnap.builtInSymbols { syms.insert(entry.symbol) }
            for entry in lockSnap.userSymbols { syms.insert(entry.symbol) }
        }
        if let draft = activeOrderDraft {
            cids.insert(draft.contract.id)
            syms.insert(draft.contract.symbol)
        }
        if let changing = orderInChange {
            cids.insert(changing.contract.id)
            syms.insert(changing.contract.symbol)
        }
        for parked in parkedOrderDraftsByKey.values {
            cids.insert(parked.contract.id)
            syms.insert(parked.contract.symbol)
        }
        for rule in alertEngineState.rules where rule.isEnabled {
            if let cid = rule.subject.contract?.id { cids.insert(cid) }
            if let sym = rule.subject.underlyingSymbol { syms.insert(sym) }
        }
        for sym in syms {
            if let cid = equityAndIndexContractIdsBySymbol[sym] { cids.insert(cid) }
        }
        return (cids, syms)
    }

    private func pruneOrdersCameAt() {
        guard ordersCameAt.count > 100 else { return }
        let openIds = Set(liveOpenOrders.map(\.id))
        for id in Array(ordersCameAt.keys) where !openIds.contains(id) {
            ordersCameAt.removeValue(forKey: id)
        }
    }

    private func pruneFastMoveWindows() {
        let cap = Self.fastMoveWindowsCacheCap
        guard alertEngineState.fastMoveWindows.count > cap else {
            nextFastMovePruneAt = cap
            return
        }
        let pinned = pinnedContractIdsAndSymbols()
        let evictable = alertEngineState.fastMoveWindows
            .filter { !pinned.contractIds.contains($0.key) && !pinned.symbols.contains($0.key) }
            .sorted { ($0.value.samples.last?.timestamp ?? .distantPast) < ($1.value.samples.last?.timestamp ?? .distantPast) }
        let excess = alertEngineState.fastMoveWindows.count - (cap * 3 / 4)
        for (key, _) in evictable.prefix(max(0, excess)) {
            alertEngineState.fastMoveWindows.removeValue(forKey: key)
        }
        nextFastMovePruneAt = max(cap, alertEngineState.fastMoveWindows.count + max(1, cap / 4))
    }

    /// Keeps in-memory market caches bounded over long sessions while never dropping pinned active/held/watched/alerted contracts
    /// and advancing each map's prune threshold by a quarter of its cap so pinned bursts stay off the hot path (`A138`).
    private func pruneStaleMarketCaches() {
        let pinned = pinnedContractIdsAndSymbols()

        func trim<V>(_ map: inout [String: V], cap: Int, isPinned: (String, V) -> Bool, timestamp: (V) -> Date?) -> Int {
            guard map.count > cap else { return cap }
            let target = cap * 3 / 4
            let evictable = map.keys
                .filter { key in
                    guard let value = map[key] else { return false }
                    return !isPinned(key, value)
                }
                .sorted { (map[$0].flatMap(timestamp) ?? .distantPast) < (map[$1].flatMap(timestamp) ?? .distantPast) }
            let removeCount = map.count - target
            for key in evictable.prefix(max(0, removeCount)) {
                map.removeValue(forKey: key)
            }
            return max(cap, map.count + max(1, cap / 4))
        }

        nextQuotesPruneAt = trim(
            &liveQuotesByContractId,
            cap: Self.liveQuotesCacheCap,
            isPinned: { cid, quote in pinned.contractIds.contains(cid) || pinned.symbols.contains(quote.symbol) },
            timestamp: { $0.lastTradeTimestamp }
        )

        if liveBarsBySeries.count > Self.liveBarsCacheCap {
            let target = Self.liveBarsCacheCap * 3 / 4
            for key in Array(liveBarsBySeries.keys) where alertBarFeeds[key] == nil {
                liveBarsBySeries.removeValue(forKey: key)
                if liveBarsBySeries.count <= target { break }
            }
            nextBarsPruneAt = max(Self.liveBarsCacheCap, liveBarsBySeries.count + max(1, Self.liveBarsCacheCap / 4))
        } else {
            nextBarsPruneAt = Self.liveBarsCacheCap
        }

        if contractsById.count > Self.contractsCacheCap {
            let target = Self.contractsCacheCap * 3 / 4
            let keepCids = pinned.contractIds.union(liveQuotesByContractId.keys)
            for cid in Array(contractsById.keys) {
                if keepCids.contains(cid) { continue }
                if let c = contractsById[cid], pinned.symbols.contains(c.symbol) { continue }
                if let removed = contractsById.removeValue(forKey: cid),
                   equityAndIndexContractIdsBySymbol[removed.symbol] == cid,
                   !pinned.symbols.contains(removed.symbol) {
                    equityAndIndexContractIdsBySymbol.removeValue(forKey: removed.symbol)
                }
                if contractsById.count <= target { break }
            }
            nextContractsPruneAt = max(Self.contractsCacheCap, contractsById.count + max(1, Self.contractsCacheCap / 4))
        } else {
            nextContractsPruneAt = Self.contractsCacheCap
        }
    }

    private func upsertOpenOrder(_ order: Order) {
        if order.status.isTerminal {
            noticeDesk.ended = noticeDesk.ended.suffix(19) + [order]
            ordersCameAt.removeValue(forKey: order.id)
        }
        if ordersCameAt.count > 100 { pruneOrdersCameAt() }
        if let idx = liveOpenOrders.firstIndex(where: { $0.id == order.id }) {
            if order.status.isTerminal {
                liveOpenOrders.remove(at: idx)
            } else {
                liveOpenOrders[idx] = order
            }
        } else if !order.status.isTerminal {
            liveOpenOrders.append(order)
            if areOrdersKnown { ordersCameAt[order.id] = clock.now }
        }
    }

    func raiseTradeGateDeniedAlert(_ gate: TradeActionGate) {
        let title: String
        if case .indexNotTradable(let rawSymbol) = gate.blockReason {
            let sym = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            title = sym.isEmpty
                ? localizer.string("review.blocked.indexTitleGeneric")
                : localizer.format("review.blocked.indexTitle", sym)
        } else {
            title = tradeGateAlertTitle(forReason: gate.reason, symbol: nil)
        }
        log.write(.do, "trade-gate", ["result": "refused", "why": gate.reason])
        raiseAlert(.tradeGateDenied, title: title, message: gate.reason)
    }

    func raiseTradeGateDeniedAlert(reason: String, symbol: String? = nil) {
        log.write(.do, "trade-gate", ["result": "refused", "why": reason])
        raiseAlert(.tradeGateDenied, title: tradeGateAlertTitle(forReason: reason, symbol: symbol), message: reason)
    }

    private func tradeGateAlertTitle(forReason reason: String, symbol: String?) -> String {
        if reason == phraseBook.indexNoAlerts || reason == localizer.string("trade.indexNoAlerts") {
            return localizer.string("review.blocked.indexAlertsTitle")
        }
        let fundPrefix = localizer.string("phrase.indexNotTradable.fundHasChain")
            .components(separatedBy: "%@").first ?? ""
        if reason == phraseBook.indexNotTradable || (!fundPrefix.isEmpty && reason.hasPrefix(fundPrefix)) {
            let sym = symbol?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
            return sym.isEmpty
                ? localizer.string("review.blocked.indexTitleGeneric")
                : localizer.format("review.blocked.indexTitle", sym)
        }
        return localizer.string("review.blocked.title")
    }

    /// The question before Keel is quit with an order on its way; `nil` takes it away (A95).
    func showQuitQuestion(_ question: ConfirmationAlertOverlay?) {
        if question != nil {
            overlays.openMenuId = nil
            overlays.contextMenu = nil
            overlays.popover = nil
            overlays.tooltip = nil
        }
        overlays.confirmationAlert = question
        bumpVersion()
    }

    /// Something to read, with one button.
    func raiseAlert(_ kind: ConfirmationAlertKind, title: String, message: String) {
        guard !isLocked else { return }
        overlays.openMenuId = nil
        overlays.contextMenu = nil
        overlays.popover = nil
        overlays.tooltip = nil
        overlays.confirmationAlert = ConfirmationAlertOverlay(
            kind: kind,
            title: title,
            message: message,
            buttons: [
                AlertButtonSpec(id: "ok", title: localizer.string("review.blocked.ok"), role: .default)
            ]
        )
        bumpVersion()
    }

    func nextGeneratedNotificationId(prefix: String) -> String {
        // The count starts again at every launch, and an entry with a used id would replace the older one.
        let id = "\(prefix)-\(Int(clock.now.timeIntervalSince1970))-\(nextNotificationSequence)"
        nextNotificationSequence += 1
        return id
    }

    /// Takes over the display options of macOS (System Settings › Accessibility › Display).
    public func setDisplayOptions(reduceTransparency: Bool, increaseContrast: Bool, showBorders: Bool, reduceMotion: Bool) {
        let isSame = self.reduceTransparency == reduceTransparency && self.increaseContrast == increaseContrast
            && self.showBorders == showBorders && self.reduceMotion == reduceMotion
        guard !isSame else { return }
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.showBorders = showBorders
        self.reduceMotion = reduceMotion
        bumpVersion()
    }

    /// For what Keel tells: a message of the broker that brings a word with it calls the surfaces once, not twice.
    func bumpVersionOncePerMessage() {
        guard isProcessingBrokerEvent else { return bumpVersion() }
        owesShowing = true
    }

    func bumpVersion() {
        owesShowing = false
        followConnectionNotice()
        releaseUpdate.deliverPendingNoticeIfReady()
        logView()
        collectedFlushTask?.cancel()
        collectedFlushTask = nil
        hasPendingCollectedChanges = false
        stateVersion &+= 1
        updateMarketNeeds()
        if isStarted {
            if navigation.page == .trade || navigation.page == .charts { noteLookedAt(navigation.activeSymbol) }
            scheduleWorkspaceLayoutSave()
        }
        deliverToVisibleObservers()
    }

    private func recordCollectedNumberChange() {
        stateVersion &+= 1
        guard refreshInterval > .zero else {
            deliverToVisibleObservers()
            return
        }
        hasPendingCollectedChanges = true
        guard collectedFlushTask == nil else { return }
        let interval = refreshInterval
        let clock = clock
        collectedFlushTask = Task { @MainActor [weak self] in
            do {
                try await clock.sleep(for: interval)
            } catch {
                return
            }
            // The messages of one moment come one after the other: positions and account are shown when all have been read.
            var turns = 0
            while let self, self.isProcessingBrokerEvent, turns < 64, !Task.isCancelled {
                turns += 1
                await Task.yield()
            }
            guard !Task.isCancelled, let self else { return }
            self.collectedFlushTask = nil
            guard self.hasPendingCollectedChanges else { return }
            self.hasPendingCollectedChanges = false
            self.deliverToVisibleObservers()
        }
    }

    /// Whether something built at `builtAt` from the state `version` can be shown again: nothing has changed since then,
    /// and its clock times are not older than one refresh.
    internal func isCurrent(version: UInt64, builtAt: Date, now: Date) -> Bool {
        guard version == stateVersion else { return false }
        return now == builtAt || (now > builtAt && now < builtAt.addingTimeInterval(refreshInterval / .seconds(1)))
    }

    /// Calls every observer that can be seen and does not know this state yet. One that was called on the way, because an
    /// observer before it changed the store or made it visible, is not called a second time.
    private func deliverToVisibleObservers() {
        let currentVersion = stateVersion
        let snapshotOrder = observerOrder
        for id in snapshotOrder {
            guard let entry = observers[id], entry.lastDeliveredVersion < currentVersion else { continue }
            let isVisible = canBeSeen(entry)
            guard isVisible || entry.wasVisible else { continue }
            deliver(currentVersion, to: id, isVisible: isVisible)
        }
    }

    private func canBeSeen(_ entry: ObserverEntry) -> Bool {
        (isMainWindowSeen || !entry.restsWithMainWindow) && entry.isVisible()
    }

    /// The main window was minimized or covered, or can be seen again: then its surfaces hear at once of what they missed.
    public func setMainWindowSeen(_ isSeen: Bool) {
        guard isSeen != isMainWindowSeen else { return }
        isMainWindowSeen = isSeen
        market.repeatScans()
        for id in mainWindowSeenObserverOrder {
            mainWindowSeenObservers[id]?(isSeen)
        }
        if isSeen { refreshNewlyVisibleObservers() }
    }

    /// The window of the set `setId` was minimized or covered, or can be seen again.
    public func setChartsWindowSeen(_ isSeen: Bool, setId: String) {
        guard isSeen == chartsWindowsOutOfSight.contains(setId) else { return }
        if isSeen { chartsWindowsOutOfSight.remove(setId) } else { chartsWindowsOutOfSight.insert(setId) }
        market.repeatScans()
        for id in chartsWindowSeenObserverOrder {
            chartsWindowSeenObservers[id]?(setId, isSeen)
        }
        if isSeen { refreshNewlyVisibleObservers() }
    }

    /// Keel was hidden with all its windows, or shown again.
    public func setAppHidden(_ isHidden: Bool) {
        guard isHidden != isAppHidden else { return }
        isAppHidden = isHidden
        market.repeatScans()
        if !isHidden {
            for win in chartsGridState.poppedOutWindows where !chartsWindowsOutOfSight.contains(win.setId) {
                for id in chartsWindowSeenObserverOrder {
                    chartsWindowSeenObservers[id]?(win.setId, true)
                }
            }
            refreshNewlyVisibleObservers()
        }
    }

    private func deliver(_ version: UInt64, to id: UUID, isVisible: Bool) {
        observers[id]?.lastDeliveredVersion = version
        observers[id]?.wasVisible = isVisible
        observers[id]?.callback()
    }

    private static func frozenCopy(of quote: Quote) -> Quote {
        let frozenFeed: MarketDataFeedKind = quote.feedKind.isDelayed ? .delayedFrozen : .frozen
        return Quote(
            symbol: quote.symbol,
            last: quote.last,
            lastSize: quote.lastSize,
            bid: quote.bid,
            ask: quote.ask,
            bidSize: quote.bidSize,
            askSize: quote.askSize,
            open: quote.open,
            high: quote.high,
            low: quote.low,
            previousClose: quote.previousClose,
            regularClose: quote.regularClose,
            markPrice: quote.markPrice,
            vwap: quote.vwap,
            volume: quote.volume,
            averageVolume: quote.averageVolume,
            openInterest: quote.openInterest,
            week52High: quote.week52High,
            week52Low: quote.week52Low,
            historicalVolatility: quote.historicalVolatility,
            optionImpliedVolatility: quote.optionImpliedVolatility,
            shortableShares: quote.shortableShares,
            shortableLevel: quote.shortableLevel,
            borrowFeeRate: quote.borrowFeeRate,
            indicativeNAV: quote.indicativeNAV,
            greeks: quote.greeks,
            isHalted: quote.isHalted,
            tickDirection: 0,
            feedKind: frozenFeed,
            lastTradeTimestamp: quote.lastTradeTimestamp,
            optionVolumeToday: quote.optionVolumeToday,
            optionVolumeAverage: quote.optionVolumeAverage
        ).with(quote.extras)
    }

    private static func mapToLockKey(_ key: ShortcutKey) -> LockKey {
        switch key {
        case .character(let s):
            if let ch = s.first {
                return .character(ch)
            }
            return .modifiersOnly
        case .escape:
            return .escape
        case .return:
            return .enter
        case .space:
            return .space
        case .tab:
            return .tab
        case .delete:
            return .backspace
        case .forwardDelete:
            return .deleteForward
        case .arrowUp:
            return .arrowUp
        case .arrowDown:
            return .arrowDown
        case .arrowLeft, .arrowRight:
            return .modifiersOnly
        }
    }

    // MARK: - T16 Workspace View-Model State & Internal Hooks

    public var accountState: AccountWorkspaceState = AccountWorkspaceState()
    public var portfolioState: PortfolioWorkspaceState = PortfolioWorkspaceState()
    public var watchlistUIState: WatchlistUIState = WatchlistUIState()
    public var tradeChartState: TradeChartWorkspaceState = TradeChartWorkspaceState()
    internal var cachedTradeChartToolbar: (key: TradeToolbarCacheKey, model: TradeChartToolbarViewModel)?
    public var tradeDetailState: TradeDetailWorkspaceState = TradeDetailWorkspaceState()
    public var chartsGridState: ChartsGridWorkspaceState = ChartsGridWorkspaceState()

    internal var currentSimulationTick: Int {
        simulationTickCount
    }

    internal func notifyT16StateChanged() {
        bumpVersion()
    }

    internal func refreshT16UndoAndWatchlists() async {
        if let wl = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }) {
            watchlists = wl.lists
            selectedWatchlistId = wl.selectedListId
            watchlistArrangement = WatchlistArrangement(wl)
            chartsGridState.keepWindows(of: wl.lists)
        }
        await refreshUndoSnapshot()
        bumpVersion()
    }

    internal func setT16WhatIfOpenFlag(_ open: Bool) {
        isWhatIfOpen = open
    }

    internal func raiseT16GateAlert(_ gate: TradeActionGate) {
        raiseTradeGateDeniedAlert(gate)
    }

    internal func raiseT16GateAlert(_ reason: String, symbol: String? = nil) {
        raiseTradeGateDeniedAlert(reason: reason, symbol: symbol)
    }

    internal func registerT16Contract(_ contract: Contract) {
        registerContract(contract)
    }

    /// A draft that Keel filled in, with its prices on the contract's steps.
    private func onPriceSteps(_ draft: OrderDraft) -> OrderDraft {
        draft.onPriceSteps(rule: priceRule(of: draft.contract))
    }

    /// The step of the prices on a chart at `price`, as IBKR gave it.
    public func chartPriceStep(forSymbol symbol: String, at price: Double?) -> Double {
        guard let contract = chartContract(forSymbol: symbol) else { return 0.01 }
        return priceStep(of: contract, at: price)
    }

    public func priceStep(of contract: Contract, at price: Double?) -> Double {
        let step = OrderPriceGrid.increment(forPrice: price ?? 1, contract: contract, rule: priceRule(of: contract))
        return step > 0 ? step : 0.01
    }

    /// The price steps that IBKR sent for a contract; `nil` until it has.
    func priceRule(of contract: Contract) -> PriceIncrementRule? {
        (trading.facts[contract.id] ?? market.facts(contract).value)?.priceIncrementRule
    }

    internal func parkOrderDraftDirectly(_ draft: OrderDraft) {
        parkedOrderDraftsByKey[draft.contract.id] = onPriceSteps(draft)
        bumpVersion()
    }

    /// `isProposal`: Keel filled the order in. `kept`: the draft of the person that it goes on with, as it was kept.
    internal func activateT16OrderDraft(_ draft: OrderDraft, removeParkedKey: String?, isProposal: Bool = false, kept: OrderDraft? = nil) {
        if let key = removeParkedKey {
            parkedOrderDraftsByKey.removeValue(forKey: key)
        }
        // The window shows a review whose order is on its way: the draft is kept for later.
        guard !isReviewBeingSent else { return parkOrderDraftDirectly(draft) }
        let shown = onPriceSteps(draft)
        activeOrderDraft = shown
        isActiveOrderDraftTouched = true
        trading.openedOrder = isProposal || kept != nil ? OpenedOrder(shown: shown, kept: kept) : nil
        trading.contractFocusingPriceInTicket = nil
        isOrderReviewOpen = false
        overlays.sheet = SheetOverlay(id: "orderWindow")
        bumpVersion()
    }

    internal func replaceT16ActiveOrderDraft(_ draft: OrderDraft) {
        activeOrderDraft = draft
        isActiveOrderDraftTouched = true
        bumpVersion()
    }

    internal func clearT16ActiveOrderDraft() {
        activeOrderDraft = nil
        isActiveOrderDraftTouched = false
        isOrderReviewOpen = false
        if overlays.sheet?.id == "orderWindow" || overlays.sheet?.id == "review" {
            overlays.sheet = nil
        }
        bumpVersion()
    }

    internal func openT16Popover(
        _ id: String,
        anchor: OverlayAnchorRect? = nil,
        argument: String? = nil
    ) {
        guard !isLocked else { return }
        overlays.openMenuId = nil
        overlays.contextMenu = nil
        overlays.tooltip = nil
        overlays.popover = PopoverOverlay(id: id, anchor: anchor, argument: argument)
        bumpVersion()
    }

    internal func closeT16PopoverIfMatching(_ id: String) {
        guard overlays.popover?.id == id else { return }
        overlays.popover = nil
        bumpVersion()
    }

    internal func presentT16ConfirmationAlert(_ alert: ConfirmationAlertOverlay) {
        guard !isLocked else { return }
        overlays.openMenuId = nil
        overlays.contextMenu = nil
        overlays.popover = nil
        overlays.tooltip = nil
        overlays.confirmationAlert = alert
        bumpVersion()
    }

    internal func dismissT16ConfirmationAlert() {
        overlays.confirmationAlert = nil
        bumpVersion()
    }

    /// Random, so that two Macs never give one id to two alerts (`PLAN.md` A50).
    internal func makeNextT16AlertId() -> String { UUID().uuidString }

    // MARK: - T19: Alert Window, Notifications, Settings, and Lock Screen (`Workspace/`)

    /// The lock screen's stocks as `LockSymbolList` last gave them; read again by `refreshLockSymbols()`.
    public private(set) var lockSymbols: LockSymbolListSnapshot?

    public func openAlertWindow(_ request: AlertWindowRequest) {
        let act = LoggedAct(log, "open-alert-window"); defer { act.end() }
        openSheet("alertwin", argument: request.argument)
    }

    /// Closes the sheet with this id. Another sheet that is open by now stays.
    public func closeSheet(_ id: String) {
        let act = LoggedAct(log, "close-sheet", ["id": id]); defer { act.end() }
        guard overlays.sheet?.id == id, !isReviewBeingSent else { act.no("overlays.sheet?.id == id, !isReviewBeingSent"); return }
        overlays.sheet = nil
        bumpVersion()
    }

    public func closePopover() {
        let act = LoggedAct(log, "close-popover"); defer { act.end() }
        guard overlays.popover != nil else { act.no("overlays.popover != nil"); return }
        overlays.popover = nil
        bumpVersion()
    }

    /// The stock, ETF, or index behind a symbol, as IB, the positions or the orders have named it.
    public func equityOrIndexContract(forSymbol rawSymbol: String) -> Contract? {
        if let id = equityAndIndexContractIdsBySymbol[rawSymbol], let contract = contractsById[id] {
            return contract
        }
        let symbol = (try? Contract.normalizeUSSymbol(rawSymbol)) ?? rawSymbol.uppercased()
        if let id = equityAndIndexContractIdsBySymbol[symbol], let contract = contractsById[id] {
            return contract
        }
        return market.knownContract(symbol)
    }

    /// Keeps the contract of a symbol that IB found, so that the symbol is known from now on.
    public func rememberContract(_ contract: Contract) {
        registerContract(contract)
    }

    /// The quote of this moment, also while a past day is replayed: alerts watch the live market.
    public func liveQuote(for contract: Contract) -> Quote? {
        guard replayEngine.isReplaying else { return quote(for: contract) }
        let quote = liveQuotesByContractId[contract.id]
        return quote.map { market.marked(connectionState.isConnected ? $0 : Self.frozenCopy(of: $0), contractId: contract.id) }
    }

    /// Warnings from the positions held now: assignment, expiration, pin risk, and a position above a quarter of the account.
    public func positionRisks() -> [RiskAlert] {
        var stocks: [String: Quote] = [:]
        var options: [String: Quote] = [:]
        for position in livePositions {
            if position.contract.kind == .option {
                options[position.contract.id] = liveQuote(for: position.contract)
            }
            let symbol = position.contract.symbol
            if stocks[symbol] == nil {
                stocks[symbol] = equityOrIndexContract(forSymbol: symbol).flatMap { liveQuote(for: $0) }
            }
        }
        return OptionRiskEvaluator.evaluate(
            positions: livePositions,
            quotesBySymbol: stocks,
            optionQuotesByContractId: options,
            account: liveAccount,
            referenceTradeDate: SessionSchedule.usEquities.tradeDate(at: clock.now),
            now: clock.now
        )
    }

    /// Price of the working stop that would close the position in `symbol` (a long position when there is none).
    public func workingStopPrice(forSymbol symbol: String, position: Position?) -> Double? {
        let closingSide: OrderSide = (position?.quantity ?? 1) > 0 ? .sell : .buy
        return liveOpenOrders.lazy.compactMap { order -> Double? in
            let type = order.orderType.uppercased()
            guard order.contract.symbol == symbol, order.isOnShares,
                  order.side == closingSide, order.status.isWorking,
                  type.hasPrefix("STP") || type.hasPrefix("TRAIL") else {
                return nil
            }
            return order.trailStopPrice ?? order.auxPrice ?? order.limitPrice
        }.first
    }

    // MARK: Alerts with Undo

    /// The subject of a stored alert with today's position in it.
    public func currentAlertSubject(for subject: AlertSubject) -> AlertSubject {
        let held: Position?
        switch subject {
        case .symbol, .account: return subject
        case .stockPosition(let old): held = livePositions.first { $0.id == old.id }
        case .option(let contract, _): held = livePositions.first { $0.contract.holdingKey == contract.holdingKey }
        }
        return held.map(AlertSubject.forPosition) ?? subject
    }

    /// Adds an alert, or changes the one with `ruleId`, and leaves a note with Undo.
    ///
    /// A changed Repeat or note keeps the alert's record of today; another subject, condition, or hours starts afresh.
    @discardableResult
    public func saveAlert(
        editing ruleId: String? = nil,
        subject: AlertSubject,
        condition: AlertCondition,
        repeatRule: AlertRepeatRule,
        hours: AlertHoursChoice,
        note: String,
        context: AlertSubjectContext
    ) async throws -> AlertRule {
        let catalog = AlertKindCatalog.shared
        let allowIndex = settings.alertConfiguration.allowIndexAlerts
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }

        guard let old = ruleId.flatMap({ id in alertEngineState.rules.first { $0.id == id } }) else {
            let rule = try AlertRule(
                id: UUID().uuidString,
                subject: subject,
                condition: condition,
                summaryText: catalog.summaryText(for: condition.kind, parameters: condition.parameters, context: context),
                repeatRule: repeatRule,
                hours: hours,
                note: note,
                createdAt: clock.now,
                chartLevelPrice: catalog.chartLevelPrice(for: condition.kind, parameters: condition.parameters, context: context),
                allowIndexAlerts: allowIndex
            )
            let committed = try await addOrReplaceAlertRule(rule, tellOnFailure: false)
            let saved = committed ?? rule
            await recordAlertChange(label: "Add Alert", note: "Alert added: \(saved.summaryText).", from: nil, to: saved)
            return saved
        }

        let keepsSubject = subject.category == old.subject.category && subject.contract?.id == old.subject.contract?.id
        let keepsCondition = keepsSubject
            && condition.kind == old.condition.kind
            && condition.parameters.merging(old.condition.parameters) == condition.parameters
        // An alert that is already true when it is saved waits for the price to go back first (`addOrReplaceAlertRule`).
        let rule = try old.updatingFromEditor(
            subject: keepsSubject ? old.subject : subject,
            condition: keepsCondition ? old.condition : condition,
            repeatRule: repeatRule,
            hours: hours,
            note: note,
            context: context,
            allowIndexAlerts: allowIndex
        )
        let committed = try await addOrReplaceAlertRule(rule, tellOnFailure: false)
        let saved = committed ?? rule
        await recordAlertChange(label: "Change Alert", note: "Alert changed: \(saved.summaryText).", from: old, to: saved)
        return saved
    }

    /// Deletes an alert. Undo puts it back where it was. Its notifications, and all orders and fills, stay.
    public func deleteAlert(id: String) async throws(StorageError) {
        let act = LoggedAct(log, "delete-alert", ["id": id], canThrow: true); defer { act.end() }
        guard let index = alertEngineState.rules.firstIndex(where: { $0.id == id }) else {
            act.no("let index = alertEngineState.rules.firstIndex(where: { $0.id == id })")
            return
        }
        let rule = alertEngineState.rules[index]
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        try await replaceAlert(id: id, with: nil)
        await recordAlertChange(
            label: "Delete Alert",
            note: "Alert deleted: \(rule.summaryText).",
            from: rule,
            to: nil,
            index: index
        )
        act.done()
    }

    /// Pauses an alert or turns it back on. Turning on never sounds at once: a price beyond the level has to go back first.
    public func setAlertEnabled(id: String, _ isEnabled: Bool) async throws(StorageError) {
        let act = LoggedAct(log, "set-alert-enabled", ["id": id, "isEnabled": isEnabled], canThrow: true); defer { act.end() }
        guard let old = alertEngineState.rules.first(where: { $0.id == id }), old.isEnabled != isEnabled else { act.no("let old = alertEngineState.rules.first(where: { $0.id == id }), old.isEnabled != isEnab..."); return }
        let snapshot = makeCurrentAlertMarketSnapshot()
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let committed = try await commitAlertChange(id: id, tellOnFailure: true) { engine in
            guard let place = engine.rules.firstIndex(where: { $0.id == id }) else { return nil }
            let before = engine.rules[place]
            guard before.isEnabled != isEnabled else { return nil }
            engine = engine.togglingRule(id: id, isEnabled: isEnabled, snapshot: snapshot)
            let after = engine.rules[place]
            guard after != before else { return nil }
            return AlertChangePlan(old: before, proposed: after, index: place, needsDayExtremes: isEnabled)
        }
        guard let committed else { act.no("no change"); return }
        await recordAlertChange(label: isEnabled ? "Turn Alert On" : "Turn Alert Off", note: nil, from: old, to: committed)
        act.done()
    }

    /// `Not Again Today`: the alert stays on and is quiet until the next trading day.
    public func quietAlertForToday(id: String) async throws(StorageError) {
        let act = LoggedAct(log, "quiet-alert-for-today", ["id": id], canThrow: true); defer { act.end() }
        guard let old = alertEngineState.rules.first(where: { $0.id == id }) else { act.no("let old = alertEngineState.rules.first(where: { $0.id == id })"); return }
        let now = clock.now
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let committed = try await commitAlertChange(id: id, tellOnFailure: true) { engine in
            guard let place = engine.rules.firstIndex(where: { $0.id == id }) else { return nil }
            let before = engine.rules[place]
            engine = engine.applyingNotAgainToday(id: id, at: now)
            return AlertChangePlan(old: before, proposed: engine.rules[place], index: place)
        }
        guard let committed else { return }
        await recordAlertChange(label: "Not Again Today", note: nil, from: old, to: committed)
        act.done()
    }

    /// `Move Level…`: the same alert at another price, on again. Repeat, hours, note, and record stay.
    public func moveAlertLevel(id: String, to level: Double) async throws(StorageError) {
        let act = LoggedAct(log, "move-alert-level", ["id": id, "level": level], canThrow: true); defer { act.end() }
        guard let old = alertEngineState.rules.first(where: { $0.id == id }) else { act.no("let old = alertEngineState.rules.first(where: { $0.id == id })"); return }
        let price = alertMarketPrice(for: old)
        let snapshot = makeCurrentAlertMarketSnapshot()
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let committed = try await commitAlertChange(id: id, tellOnFailure: true) { engine in
            guard let place = engine.rules.firstIndex(where: { $0.id == id }) else { return nil }
            let before = engine.rules[place]
            engine = engine.movingLevel(id: id, to: level, currentPrice: price).takingSide(id: id, snapshot: snapshot)
            let after = engine.rules[place]
            guard after != before else { return nil }
            return AlertChangePlan(old: before, proposed: after, index: place)
        }
        guard let committed else { act.no("let moved = alertEngineState.rules.first(where: { $0.id == id }), moved != old"); return }
        await recordAlertChange(label: "Move Alert", note: "Alert moved: \(committed.summaryText).", from: old, to: committed)
        act.done()
    }

    /// The price an alert is measured against: the option's own for an option price, the stock's otherwise.
    public func alertMarketPrice(for rule: AlertRule) -> Double? {
        if case .option(let contract, _) = rule.subject, rule.condition.kind.watchesOptionContract {
            let quote = liveQuote(for: contract)
            return quote?.midpoint ?? quote?.last
        }
        return rule.subject.underlyingSymbol.flatMap { equityOrIndexContract(forSymbol: $0) }.flatMap { liveQuote(for: $0)?.last }
    }

    /// No sounds and no macOS notifications until this moment. Alerts keep watching and keep their record.
    public func setAlertsQuiet(_ mode: AlertDoNotDisturbMode) {
        let act = LoggedAct(log, "set-alerts-quiet", ["mode": String(describing: mode)]); defer { act.end() }
        alertEngineState = alertEngineState.settingDoNotDisturb(mode)
        bumpVersion()
    }

    /// The engine's state line of one alert, in English (shared by the Alerts list and the Alert preview, `A164`).
    public func alertStatusLine(for rule: AlertRule, snapshot: AlertMarketSnapshot? = nil) -> String {
        let resolvedSnapshot = snapshot ?? makeCurrentAlertMarketSnapshot()
        let line = AlertEvaluator.statusLine(
            for: rule,
            snapshot: resolvedSnapshot,
            fastMoveWindows: alertEngineState.fastMoveWindows,
            defaultQuietMinutes: settings.alertConfiguration.defaultQuietMinutes,
            disconnectedSince: lastDisconnectedAt
        )
        if isNotLookedUp(rule), !line.hasPrefix("Not watch") { return notLookedUpStatusNow }
        if rule.isEnabled, alertWatch.unwatchedWhileClosed.contains(rule.id), !line.hasPrefix("Not watch") {
            return Self.notWatchedWhileClosedStatus
        }
        // Only until there is a price: then the distance stands here, and the remark in the help (`alertRemark`).
        if line == "Watching" || line == "Waiting for live data", hasNoHistory(rule) { return Self.noHistoryStatus }
        // The price of an option has no distance to show: the remark stands beside the word that the alert is watched again.
        if line == "Watching", let remark = notCheckedStatus(rule) { return remark }
        // The engine says "Watching" also while the bars it measures on are missing.
        return line == "Watching" && !hasBars(for: rule) ? "Waiting for live data" : line
    }

    /// The engine's state line of every alert, in English, by alert id.
    public func alertStatusLines() -> [String: String] {
        let snapshot = makeCurrentAlertMarketSnapshot()
        return Dictionary(
            alertEngineState.rules.map { rule in
                (rule.id, alertStatusLine(for: rule, snapshot: snapshot))
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    // MARK: Bars for Alerts on Averages, Indicators, and Usual Volume

    /// The series that are kept up to date for alerts, with the contract each was asked for.
    private var alertBarFeeds: [AlertBarSeriesKey: Contract] = [:] {
        didSet { market.linesOfAlertBars = alertBarFeeds.count }
    }
    /// By symbol and minute of the day: the mean volume of that 5-minute bar on the earlier days of the series.
    private var usualSlotVolumes: [String: [Int: Double]] = [:]
    /// The contracts without a market data line, as the alerts know them.
    private var unwatchedContractIds: Set<String> = []
    private var isCheckingAlertLines = false
    private var nextAlertBarRequests: [AlertBarSeriesKey: Date] = [:]
    /// How often in a row IB refused them.
    private var alertBarRefusals: [AlertBarSeriesKey: Int] = [:]
    private var isFeedingAlerts = false

    /// Whether `feedAlertsWithBars()` has something to do.
    public var needsAlertBarChange: Bool {
        if !connectionState.isConnected {
            return !alertBarFeeds.isEmpty
        }
        let wanted = wantedAlertBars
        guard wanted.count == alertBarFeeds.count else { return true }
        return wanted.contains { alertBarFeeds[$0] == nil }
    }

    /// Asks IB for the bars that alerts on averages, indicators, and usual volume are measured on, and gives back the series
    /// no alert needs.
    ///
    /// The engine reads them from `liveBarsBySeries`; without them such an alert never comes true. A lost connection ends
    /// every series. A request that IB refuses is repeated after one minute, two, then every five.
    public func feedAlertsWithBars() async {
        guard !isFeedingAlerts, needsAlertBarChange else { return }
        isFeedingAlerts = true
        defer { isFeedingAlerts = false }
        if !connectionState.isConnected {
            nextAlertBarRequests.removeAll()
            alertBarRefusals.removeAll()
        }
        let wanted = connectionState.isConnected ? wantedAlertBars : []
        for (key, contract) in alertBarFeeds where !wanted.contains(key) {
            alertBarFeeds[key] = nil
            await broker.stopLiveBars(contract: contract, interval: key.interval, extendedHours: key.interval != .day1)
        }
        var hasNewBars = false
        for key in wanted where alertBarFeeds[key] == nil && nextAlertBarRequests[key].map({ clock.now >= $0 }) ?? true {
            guard let contract = equityOrIndexContract(forSymbol: key.symbol), let bars = try? await market.bars(
                ofDays: key.interval == .day1 ? 120 : 10,
                MarketBarSeriesKey(contract: contract, interval: key.interval, extendedHours: key.interval != .day1, isLive: true)
            ) else {
                let refusals = alertBarRefusals[key, default: 0]
                alertBarRefusals[key] = refusals + 1
                nextAlertBarRequests[key] = clock.now.addingTimeInterval(refusals == 0 ? 60 : refusals == 1 ? 120 : 300)
                continue
            }
            nextAlertBarRequests[key] = nil
            alertBarRefusals[key] = nil
            alertBarFeeds[key] = contract
            liveBarsBySeries[key] = bars
            if key.interval == .minute5 {
                usualSlotVolumes[key.symbol] = Self.meanSlotVolumes(of: bars, before: SessionSchedule.usEquities.tradeDate(at: clock.now))
            }
            hasNewBars = true
        }
        if hasNewBars {
            // An alert that waited for them takes its side now, without a sound.
            await runLiveAlertEvaluation()
            bumpVersion()
        }
    }

    private var wantedAlertBars: Set<AlertBarSeriesKey> {
        Set(alertEngineState.rules.filter(\.isEnabled).compactMap(Self.barSeries(for:)))
    }

    private static func barSeries(for rule: AlertRule) -> AlertBarSeriesKey? {
        guard let symbol = rule.subject.underlyingSymbol else { return nil }
        switch rule.condition.kind {
        case .movingAverage, .exponentialMovingAverage:
            return AlertBarSeriesKey(symbol: symbol, interval: .day1)
        case .rsi, .macd, .bollinger, .kdj, .usualFiveMinVolume:
            // Hours are put together from these, in the hours of the alert, as its preview does.
            return AlertBarSeriesKey(symbol: symbol, interval: .minute5)
        default:
            return nil
        }
    }

    private static func meanSlotVolumes(of bars: [Bar], before day: TradeDate) -> [Int: Double] {
        let earlier = bars.filter { SessionSchedule.usEquities.tradeDate(at: $0.timestamp) < day }
        return Dictionary(grouping: earlier) { EasternWallTime(date: $0.timestamp).minuteOfDay }.mapValues { slot in
            slot.reduce(0) { $0 + Double($1.volume) } / Double(slot.count)
        }
    }

    private func hasBars(for rule: AlertRule) -> Bool {
        Self.barSeries(for: rule).map { alertBarFeeds[$0] != nil } ?? true
    }

    internal func recordAlertChange(
        label: String,
        note: String?,
        origin: InlineNoteOrigin? = nil,
        from old: AlertRule?,
        to new: AlertRule?,
        index: Int? = nil
    ) async {
        guard let id = old?.id ?? new?.id else { return }
        let resolvedOrigin = origin ?? (overlays.popover?.id == NotificationsViewModel.popoverId ? .bell : .page)
        await undoStack.record(
            label: label,
            area: .alerts,
            noteText: note,
            origin: resolvedOrigin,
            undo: { [weak self] in try await self?.replaceAlert(id: id, with: old, insteadOf: new, at: index) },
            redo: { [weak self] in try await self?.replaceAlert(id: id, with: new, insteadOf: old, at: index) }
        )
        await refreshUndoSnapshot()
        bumpVersion()
    }

    /// Takes back or repeats the change from `replaced` to `rule`, puts the alert back at `index` when it is gone, or removes it when
    /// `rule` is `nil`.
    internal func replaceAlert(
        id: String, with rule: AlertRule?, insteadOf replaced: AlertRule? = nil, at index: Int? = nil
    ) async throws(StorageError) {
        if let rule { return try await restoreAlert(rule, insteadOf: replaced, at: index) }
        try await commitAlertChange(id: id, tellOnFailure: true) { engine in
            guard let place = engine.rules.firstIndex(where: { $0.id == id }) else { return nil }
            let removed = engine.rules.remove(at: place)
            return AlertChangePlan(old: removed, proposed: nil, index: place)
        }
    }

    // MARK: Notifications with Undo

    public func setNotificationRead(id: String, _ isRead: Bool) async {
        let act = LoggedAct(log, "set-notification-read", ["id": id, "isRead": isRead]); defer { act.end() }
        await act.attempt("mark read") { try await notificationStore.markRead(id: id, in: shownAccount, isRead: isRead) }
        if isRead {
            takeBackNotifications(ids: SystemNotificationIds.deliveredIdentifiers(forInAppId: id))
        }
        await refreshNotificationsAndUndoState()
        bumpVersion()
    }

    public func markAllNotificationsRead() async {
        let act = LoggedAct(log, "mark-all-notifications-read"); defer { act.end() }
        let unreadIds = notificationEntries.filter { $0.item.isUnread }.map(\.id)
        await act.attempt("mark all read") { try await notificationStore.markAllRead(in: shownAccount) }
        if !unreadIds.isEmpty {
            var deliveredIds = unreadIds.flatMap(SystemNotificationIds.deliveredIdentifiers(forInAppId:))
            deliveredIds.append("alert-coalesced-burst")
            takeBackNotifications(ids: deliveredIds)
        }
        await refreshNotificationsAndUndoState()
        bumpVersion()
    }

    /// Takes a notification off `Needs Action`, or puts it back.
    public func setNotificationHandled(id: String, _ isHandled: Bool) async {
        let act = LoggedAct(log, "set-notification-handled", ["id": id, "isHandled": isHandled]); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        await act.attempt("set handled") { try await notificationStore.setHandled(id: id, in: shownAccount, isHandled: isHandled) }
        if isHandled {
            takeBackNotifications(ids: SystemNotificationIds.deliveredIdentifiers(forInAppId: id))
        }
        await refreshNotificationsAndUndoState()
        bumpVersion()
    }

    /// Deletes the entry only: the fill, the order, or the alert it tells of is not touched.
    public func deleteNotification(id: String) async {
        let act = LoggedAct(log, "delete-notification", ["id": id]); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        await act.attempt("dismiss") { try await notificationStore.dismiss(id: id, in: shownAccount) }
        takeBackNotifications(ids: SystemNotificationIds.deliveredIdentifiers(forInAppId: id))
        await refreshNotificationsAndUndoState()
        bumpVersion()
    }

    // MARK: Tickets and Connection from a Notification

    /// `Fix and Send Again…` on a rejected order and `Place Again…` on a cancelled one: the ticket with that order's fields, for a
    /// combination the strategy builder with its legs. Nothing is sent.
    @discardableResult
    public func openOrderTicket(correcting order: Order) async -> Bool {
        let act = LoggedAct(log, "open-order-ticket", ["orderId": order.orderId]); defer { act.end() }
        guard !order.isCombo else {
            guard let again = StrategyAgain(order) else { return act.no("a leg the builder does not take") }
            return act.said(await openStrategy(again))
        }
        return act.said(await openOrderTicket(proposing: onPriceSteps(OrderDraft(correcting: order))))
    }

    /// `Fix and Send Again…` on a stop that never went live: a stop 2% beyond the market, for as many shares as the rejected
    /// order had. Without one that Keel can name, for the shares held.
    @discardableResult
    public func openReplacementStopTicket(symbol: String, rejected: RejectedStop? = nil) -> Bool {
        let act = LoggedAct(log, "open-replacement-stop-ticket", ["symbol": symbol]); defer { act.end() }
        guard let contract = equityOrIndexContract(forSymbol: symbol) else { return act.no("let contract = equityOrIndexContract(forSymbol: symbol)") }
        let held = livePositions.first { $0.contract.holdingKey == contract.holdingKey }?.quantity ?? 0
        let side: OrderSide = rejected?.side ?? (held < 0 ? .buy : .sell)
        let market = quote(for: contract)
        let price = side == .sell ? (market?.bid ?? market?.last).map { $0 * 0.98 } : (market?.ask ?? market?.last).map { $0 * 1.02 }
        return openTicket(with: OrderDraft(
            contract: contract,
            side: side,
            orderType: "STP",
            sizeMode: .shares,
            quantity: rejected?.quantity ?? (held == 0 ? 100 : abs(held.wholeShares)),
            stopPrice: price,
            tif: .gtc,
            isTouched: true
        ))
    }

    private func openTicket(with draft: OrderDraft) -> Bool {
        guard passesGate(for: draft.contract) else {
            return false
        }
        let id = draft.contract.id
        let replaced = activeOrderDraft?.contract.id == id ? activeOrderDraft : parkedOrderDraftsByKey[id]
        let stepped = onPriceSteps(draft)
        closeOrderWindowParkingDraft()
        registerContract(draft.contract)
        parkedOrderDraftsByKey.removeValue(forKey: id)
        activeOrderDraft = stepped
        isActiveOrderDraftTouched = true
        trading.openedOrder = OpenedOrder(shown: stepped)
        trading.contractFocusingPriceInTicket = nil
        openSheet("orderWindow")
        if let replaced, replaced != stepped {
            Task { @MainActor [weak self] in await self?.recordDiscard(of: replaced, redo: stepped) }
        }
        Task { @MainActor [weak self] in await self?.loadFacts(for: draft.contract) }
        return true
    }

    public func reconnectNow() async {
        let act = LoggedAct(log, "reconnect-now"); defer { act.end() }
        guard !connectionState.isConnected else { act.no("!connectionState.isConnected"); return }
        // The person's own word counts for the address that stands in Settings (`A120`).
        if hasOtherPlace { await connectToTypedAddress() } else { await connectWhereItWas(act) }
    }

    /// An attempt at the address in use.
    func connectWhereItWas(_ act: LoggedAct) async {
        if isAwaitingConnectionAfterReset {
            await connectAfterReset()
        } else if isAwaitingFirstConnection {
            await connect()
        } else if simulationControl != nil {
            await setSimulatedConnection(up: true)
        } else {
            await connectAgain(act)
        }
    }

    // MARK: Settings

    /// Writes one setting at once. `SettingsStore` leaves the note with Undo.
    public func changeSetting(_ change: SettingChange) async throws(StorageError) {
        let act = LoggedAct(log, "change-setting", ["change": String(describing: change)], canThrow: true); defer { act.end() }
        // H02: this stands in a file of its own, leaves no note with Undo, and may wait for IBKR.
        if case .viewOnly(let value) = change { return act.said(await changeGateway(.viewOnly(value))) ? act.done() : () }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let soundSwitchedOn = change.soundSwitchedOn(from: settings)
        let updated: KeelSettings
        switch change {
        case .viewOnly: return
        case .theme(let value): updated = try await settingsStore.setTheme(value)
        case .launchPage(let value): updated = try await settingsStore.setLaunchPage(value)
        case .language(let value): updated = try await settingsStore.setLanguage(value)
        case .timeZone(let value): updated = try await settingsStore.setTimeZone(value)
        case .timeFormat(let value): updated = try await settingsStore.setTimeFormat(value)
        case .candles(let value): updated = try await settingsStore.setCandleStyle(value)
        case .riseAndFall(let value): updated = try await settingsStore.setRiseAndFall(value)
        case .showMarketStrip(let value): updated = try await settingsStore.setShowMarketStrip(value)
        case .showMiniChart(let value): updated = try await settingsStore.setShowMarketStripMiniChart(value)
        case .tradingHours(let value): updated = try await settingsStore.setDefaultTradingHours(value)
        case .quantityMode(let value): updated = try await settingsStore.setDefaultQuantityMode(value)
        case .riskPerTrade(let value):
            guard let shownAccount else { return }
            updated = try await settingsStore.setRiskPerTrade(value, in: shownAccount)
        case .timeInForce(let value): updated = try await settingsStore.setDefaultTimeInForce(value)
        case .orderWording(let value): updated = try await settingsStore.setOrderWording(value)
        case .attachBracket(let value): updated = try await settingsStore.setAttachBracketByDefault(value)
        case .stopDistance(let value): updated = try await settingsStore.setDefaultBracketStopDistance(value)
        case .targetDistance(let value): updated = try await settingsStore.setDefaultBracketTargetDistance(value)
        case .stopType(let value): updated = try await settingsStore.setDefaultBracketStopType(value)
        case .macOSNotifications(let value):
            updated = try await settingsStore.setEnableMacOSNotifications(value)
            if value {
                effectsDesk.notify { [weak self] notifier in
                    self?.adoptPermission(await notifier.requestPermissionIfNeeded())
                }
            }
        case .channels(let kind, let flags): updated = try await settingsStore.setNotificationChannels(flags, for: kind)
        case .alerts(let value): updated = try await settingsStore.setAlertConfiguration(value)
        case .unlockMethod(let value): updated = try await settingsStore.setUnlockMethod(value)
        case .autoLock(let value): updated = try await settingsStore.setAutoLockTimeout(value)
        case .autoReconnect(let value): updated = try await settingsStore.setAutoReconnect(value)
        case .lockSound(let value): updated = try await settingsStore.setLockSoundEnabled(value)
        case .hideBalances(let value): updated = try await settingsStore.setHideBalancesInNotifications(value)
        }
        applyLoadedSettings(updated)
        if let soundSwitchedOn { effectsDesk.play(soundSwitchedOn) }
        await updateLock { try await $0.state() }
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    // MARK: Lock Screen Stocks

    public func refreshLockSymbols() async {
        guard let snapshot = (await log.attempt("read the lists") { try await lockSymbolList.snapshot() }), snapshot != lockSymbols else { return }
        lockSymbols = snapshot
        bumpVersion()
    }

    /// The contract behind a stock of the lock screen, also of one that no list holds.
    public func lockStockContract(forSymbol symbol: String) -> Contract? {
        if let contract = equityOrIndexContract(forSymbol: symbol) { return contract }
        guard let entry = lockSymbols?.allEntries.first(where: { $0.symbol == symbol }) else { return nil }
        return entry.kind == .etf
            ? try? .etf(entry.symbol, conId: entry.conId, name: entry.name, primaryExchange: entry.primaryExchange)
            : try? .stock(entry.symbol, conId: entry.conId, name: entry.name, primaryExchange: entry.primaryExchange)
    }

    public func selectLockSymbol(_ symbol: String?) async {
        let act = LoggedAct(log, "select-lock-symbol", ["symbol": symbol]); defer { act.end() }
        await act.attempt("select settings row") { try await lockSymbolList.selectSettingsRow(symbol) }
        await refreshLockSymbols()
    }

    public func addLockSymbol(_ entry: LockSymbolEntry) async throws(StorageError) {
        let act = LoggedAct(log, "add-lock-symbol", ["symbol": entry.symbol], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        _ = try await lockSymbolList.addSymbol(entry)
        await finishLockSymbolChange()
        act.done()
    }

    public func removeLockSymbol(_ symbol: String) async throws(StorageError) {
        let act = LoggedAct(log, "remove-lock-symbol", ["symbol": symbol], canThrow: true); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        _ = try await lockSymbolList.removeSymbol(symbol)
        await finishLockSymbolChange()
        act.done()
    }

    /// US stocks and ETFs that match a symbol or a company name, as IB finds them.
    public func searchLockSymbols(_ query: String) async throws -> [LockSymbolSearchMatch] {
        var found = try await broker.searchSymbols(query: query).compactMap { try? LockSymbolEntry(contract: $0.contract) }
        if simulationControl != nil {
            // The simulated market trades few symbols; the design's own search list stands in for IB's.
            found += LockSymbolList.canonicalSearchCatalog
        }
        return try await lockSymbolList.search(query, catalog: found)
    }

    private func finishLockSymbolChange() async {
        await refreshLockSymbols()
        await updateLock { try await $0.state() }
        await refreshUndoSnapshot()
        bumpVersion()
    }

    // MARK: Lock

    /// The state of the lock. A lock that gives none counts as closed.
    private func readLockState() async -> LockState {
        if isResettingKeel { return closedLockState() }
        return (await log.attempt("read the state of the lock") { try await lockManager.state() }) ?? closedLockState()
    }

    private func closedLockState() -> LockState {
        lockState.flatMap { $0.isLocked ? $0 : nil } ?? .closed(now: clock.now)
    }

    /// Runs one action on the lock and takes over its new state. An action that unlocks goes on straight into the app.
    @discardableResult
    public func updateLock(_ action: @MainActor (LockManager) async throws -> LockState) async -> LockState? {
        guard let updated = (await log.attempt("change the lock") { try await action(lockManager) }) else { return lockState }
        await adoptLockState(updated)
        return updated
    }

    /// Takes over a new state of the lock. The lock also sets in by itself, after the idle time, and then does what Lock Keel does.
    private func adoptLockState(_ updated: LockState) async {
        guard updated != lockState, !isResettingKeel else { return }
        let wasLocked = isLocked
        if !wasLocked && !updated.isLocked, let prev = lockState {
            // While unlocked, only clockDisplay rolling over on the hidden lock screen must not wake observers.
            let prevWithoutClock = LockState(
                isLocked: prev.isLocked, hasPIN: prev.hasPIN, lockReason: prev.lockReason,
                typedPinCount: prev.typedPinCount, cells: prev.cells, areCellsInert: prev.areCellsInert,
                isShaking: prev.isShaking, failedAttempts: prev.failedAttempts,
                remainingLockoutSeconds: prev.remainingLockoutSeconds, lockoutUntil: prev.lockoutUntil,
                isCapsLockOn: prev.isCapsLockOn, message: prev.message, showTouchIDButton: prev.showTouchIDButton,
                isTouchIDEnabled: prev.isTouchIDEnabled, isAuthenticatingBiometrics: prev.isAuthenticatingBiometrics,
                focusedControl: prev.focusedControl, activeSymbol: prev.activeSymbol,
                activeSymbolName: prev.activeSymbolName, isPickerMenuOpen: prev.isPickerMenuOpen,
                highlightedPickerIndex: prev.highlightedPickerIndex, pickerItems: prev.pickerItems,
                resetDialog: prev.resetDialog, clockDisplay: updated.clockDisplay,
                unlockMethod: prev.unlockMethod, autoLockTimeout: prev.autoLockTimeout,
                lockSoundEnabled: prev.lockSoundEnabled, isPINUnreadable: prev.isPINUnreadable
            )
            if prevWithoutClock == updated {
                lockState = updated
                return
            }
        }
        lockState = updated
        if wasLocked && !updated.isLocked {
            await completeWorkspaceUnlock()
        } else if !wasLocked && updated.isLocked {
            postPinKeyGuard.disarm()
            heldReturn.end()
            heldConfirmationAlertWhileLocked = overlays.confirmationAlert
            overlays.openMenuId = nil
            overlays.contextMenu = nil
            overlays.popover = nil
            overlays.tooltip = nil
            overlays.confirmationAlert = nil
            // An armed review must not return armed after unlocking; keep the typed draft in the order window.
            if isOrderReviewOpen && !isReviewBeingSent && trading.review?.review.isAnswerUnknown != true {
                if trading.review != nil {
                    cancelReview()
                } else {
                    isOrderReviewOpen = false
                }
            }
            if settings.lockSoundEnabled {
                effectsDesk.play(.lock)
            }
            await refreshNotificationsAndUndoState()
        }
        bumpVersion()
    }

    /// Sets the first PIN, or changes it after the current one is typed.
    public func changeLockPIN(current: String, new: String, confirmation: String) async throws(StorageError) {
        let act = LoggedAct(log, "change-lock-pin", canThrow: true); defer { act.end() }
        if lockState?.hasPIN == true {
            lockState = try await lockManager.changePIN(currentPIN: current, newPIN: new, confirmNewPIN: confirmation)
        } else {
            guard new == confirmation else {
                throw .validationFailed("The new PIN entries do not match.")
            }
            lockState = try await lockManager.setInitialPIN(new, lockImmediately: false)
            // Whatever language the note was written in: it asks for what is done now.
            let asked = SupportedLanguage.allCases.map { Localizer(language: $0).string("settings.pin.needed") }
            if let note = await undoStack.note(for: .settings), asked.contains(note.text) {
                await undoStack.dismissNote(in: .settings)
            }
        }
        await refreshUndoSnapshot()
        bumpVersion()
        act.done()
    }

    /// `Reset Keel`: settings, caches, logs, imported trades and the PIN go, and the connection with them; the account at IB
    /// stays. The lock screen goes last, when nothing of the account is behind it any more.
    public func resetKeelFromLock() async -> Bool {
        let act = LoggedAct(log, "reset-keel-from-lock"); defer { act.end() }
        guard !isResettingKeel else { return act.no("!isResettingKeel") }
        isResettingKeel = true
        let didReset = (await act.attempt("confirm reset keel") { try await lockManager.confirmResetKeel() }) == true
        if didReset {
            await forgetGatewayChoice()
            await beginAgainAfterReset()
        }
        isResettingKeel = false
        await adoptLockState(await readLockState())
        return didReset
    }

    // MARK: - T17 Space Quick Look (Peek) State & Internal Hooks

    public var peekState: PeekWorkspaceState = PeekWorkspaceState() {
        didSet {
            if !peekState.hasSameContent(as: oldValue) {
                cachedPeekPanelEntry = nil
            }
        }
    }

    /// Lightweight placement hook for active Peek title-bar drags so moving the card does not notify unrelated pages (`A235`).
    public var onPeekPlacementChanged: ((_ becameFloating: Bool) -> Void)?

    internal func setT17PeekOverlayFlags(
        isOpen: Bool,
        isFloating: Bool,
        isMoreMenuOpen: Bool
    ) {
        if !isOpen {
            cancelAndClearPeekNewsArticle()
        }
        overlays.isPeekOpen = isOpen
        overlays.isPeekFloating = isOpen && isFloating
        overlays.isPeekMoreMenuOpen = isOpen && isMoreMenuOpen
        bumpVersion()
    }

    internal func setT17PeekFloatingDuringDrag() {
        let becameFloating = !overlays.isPeekFloating
        overlays.isPeekFloating = overlays.isPeekOpen
        onPeekPlacementChanged?(becameFloating)
    }

    internal func setT17SelectionAndMulti(
        selection newSelection: WorkspaceSelection?,
        multiIds: [String]
    ) {
        clearAlertPreviewIntervalOverrideIfSelectionChanged(to: newSelection)
        peekState.pinnedPreviewSelection = nil
        selection = newSelection
        multiSelectedPositionIds = multiIds
        clearPeekNewsArticleIfTargetChanged()
        bumpVersion()
    }

    internal func setT17MultiSelectedPositionIds(_ ids: [String]) {
        multiSelectedPositionIds = ids
        bumpVersion()
    }

    internal func refreshT17NotificationsAndUndo() async {
        await refreshNotificationsAndUndoState()
        bumpVersion()
    }

    // MARK: - T27 MarketHub Integration

    private func configureT27MarketHubCallbacks() {
        market.onHistoryBack = { [weak self] in self?.historyIsBack() }
        market.onChange = { [weak self] in
            // Market data is collected like the numbers of the messages; a message that is being read is told when it was read.
            guard let self else { return }
            self.marketHubDidChange()
            guard !self.isProcessingBrokerEvent else { return }
            self.recordCollectedNumberChange()
        }
        market.isScanInSight = { [weak self] surface in
            guard let self, !self.isAppHidden else { return false }
            let window = "charts.window."
            guard surface.rawValue.hasPrefix(window) else { return self.isMainWindowSeen }
            return !self.chartsWindowsOutOfSight.contains(String(surface.rawValue.dropFirst(window.count)))
        }
        market.quoteWasReleased = { [weak self] in self?.quoteWasReleased($0) }
        wireHeldReturn()
        market.eventFlushHook = { [weak self] in
            await self?.flushBrokerEvents()
        }
    }

    private func startT27MarketHub() async {
        await market.start(attachEventStream: false)
        var initialContracts = livePositions.map(\.contract)
        initialContracts.append(contentsOf: liveOpenOrders.map(\.contract))
        initialContracts.append(contentsOf: liveCompletedOrders.map(\.order.contract))
        initialContracts.append(contentsOf: liveExecutions.map(\.contract))
        market.registerKnownContracts(initialContracts, asOf: clock.now)
        market.handle(.connectionChanged(connectionState))
    }

    private func stopT27MarketHub() async {
        await market.stop()
        await market.candles?.close()
    }

    private func forwardT27BrokerEvent(_ event: BrokerEvent) {
        market.handle(event)
    }

    // MARK: - A16 Live Effects, Layout Persistence, Clipboard Summary, & Graceful Quit

    private struct WorkspaceLayoutRecord: Sendable, Hashable, Codable {
        var schemaVersion: Int = 1
        var sidebarWidth: Int
        var portfolioDisplayMode: WorkspaceDisplayMode
        var tradeDisplayMode: WorkspaceDisplayMode
        var pinnedIntervals: [String]
        // A243: switch removed; ignored on read, written as `true` so older Keel (0.0.4) decodes the file cleanly.
        var showExtendedHours: Bool? = true
        var enabledMovingAverages: [Int]
        var showVolume: Bool
        var chartMode: ChartMode
        var chartsToolbarInterval: String
        // A186: lookback range chosen on Charts; optional so older Keel opens with `chartsToolbarInterval`.
        var chartsToolbarRange: String?
        var chartsIsIntervalSynced: Bool
        var chartsIsCrosshairSynced: Bool
        var chartsArrangeMode: GridArrangeMode
        // A30: a file from before has none of these.
        var chartsActiveSetId: String?
        var chartsIntervalsBySymbol: [String: String]?
        // A186: per-symbol lookback ranges on Charts; optional for older Keel.
        var chartsRangesBySymbol: [String: String]?
        var chartWindows: [ChartPopOutWindowState]?
        var chartWindowFrames: [String: OverlayAnchorRect]?
        var mainWindowFrame: OverlayAnchorRect?
        // A28
        var isQuickLookHintClosed: Bool?
        // G07: a name that this Keel does not know is passed over.
        var tradeInterval: String?
        // A157: lookback range chosen on Trade; optional so older Keel opens with `tradeInterval`.
        var tradeRange: String?
        // A186: interval and lookback range chosen on the Order Window chart; optional for older Keel.
        var orderChartInterval: String?
        var orderChartRange: String?
        var chainColumns: [String]?
        // A151: lower half height of Trade; an older file without it keeps the standard height.
        var tradeDetailHeight: Int?
        // A150: written once the former default sidebar width (264 -> 296) has migrated, so a user dragging back to 264 keeps it.
        var sidebarWidthMigrated: Bool?

        /// What of it goes along to another Mac (A50): not the places of windows, nor which set is on show.
        var personSettings: [PersonSetting: SettingValue] {
            let normCharts = ChartIntervalCatalog.normalizedChartSelection(interval: chartsToolbarInterval, range: chartsToolbarRange)
            let normOrder = ChartIntervalCatalog.normalizedChartSelection(interval: orderChartInterval, range: orderChartRange)
            return [
                .sidebarWidth: .number(Double(sidebarWidth)), .portfolioView: .text(portfolioDisplayMode.rawValue),
                .tradeView: .text(tradeDisplayMode.rawValue), .pinnedIntervals: .texts(ChartIntervalCatalog.normalizedPinnedIds(pinnedIntervals)),
                .movingAverages: .numbers(enabledMovingAverages.map(Double.init)),
                .showsVolume: .flag(showVolume), .chartMode: .text(chartMode.rawValue),
                .chartsInterval: .text(normCharts.intervalId),
                .chartsRange: .text(normCharts.rangeId?.rawValue ?? ""),
                .chartsSyncIntervals: .flag(chartsIsIntervalSynced), .chartsSyncCrosshair: .flag(chartsIsCrosshairSynced),
                .chartsArrangement: .text(chartsArrangeMode.rawValue),
                .chartsIntervalBySymbol: .table((chartsIntervalsBySymbol ?? [:]).mapValues { .text($0) }),
                .chartsRangeBySymbol: .table((chartsRangesBySymbol ?? [:]).mapValues { .text($0) }),
                .quickLookHintClosed: .flag(isQuickLookHintClosed ?? false),
                .chartInterval: .text(tradeInterval ?? ChartInstanceState().intervalId),
                .chartRange: .text(tradeRange ?? ""),
                .orderChartInterval: .text(normOrder.intervalId),
                .orderChartRange: .text(normOrder.rangeId?.rawValue ?? ""),
                .chainColumns: .texts(chainColumns ?? OptionChainViewModel.ordered(OptionChainColumn.defaultColumns).map(\.rawValue)),
                .tradeDetailHeight: .number(Double(KeelStore.clampTradeDetailHeight(tradeDetailHeight ?? KeelStore.defaultTradeDetailHeight)))
            ]
        }

        mutating func take(_ values: [PersonSetting: SettingValue]) {
            func flag(_ setting: PersonSetting, _ path: WritableKeyPath<Self, Bool>) {
                if case .flag(let flag)? = values[setting] { self[keyPath: path] = flag }
            }
            func choice<Choice: RawRepresentable<String>>(_ setting: PersonSetting, _ path: WritableKeyPath<Self, Choice>) {
                if case .text(let name)? = values[setting], let choice = Choice(rawValue: name) { self[keyPath: path] = choice }
            }
            if let width = values[.sidebarWidth]?.wholeNumber {
                sidebarWidth = WatchlistColumnLayout.clampSidebarWidth(width)
                sidebarWidthMigrated = true
            }
            choice(.portfolioView, \.portfolioDisplayMode)
            choice(.tradeView, \.tradeDisplayMode)
            if let intervals = values[.pinnedIntervals]?.texts {
                pinnedIntervals = ChartIntervalCatalog.normalizedPinnedIds(intervals)
            }
            if case .list(let averages)? = values[.movingAverages] {
                enabledMovingAverages = averages.compactMap(\.wholeNumber).filter { (1...1_000).contains($0) }
            }
            flag(.showsVolume, \.showVolume)
            choice(.chartMode, \.chartMode)
            if case .text(let range)? = values[.chartsRange] {
                let rawIv: String? = if case .text(let iv)? = values[.chartsInterval] { iv } else { chartsToolbarInterval }
                let norm = ChartIntervalCatalog.normalizedChartSelection(interval: rawIv, range: range.isEmpty ? "" : range)
                chartsToolbarInterval = norm.intervalId
                chartsToolbarRange = norm.rangeId?.rawValue
            } else if case .text(let iv)? = values[.chartsInterval] {
                let norm = ChartIntervalCatalog.normalizedChartSelection(interval: iv, range: nil)
                chartsToolbarInterval = norm.intervalId
                chartsToolbarRange = norm.rangeId?.rawValue
            }
            flag(.chartsSyncIntervals, \.chartsIsIntervalSynced)
            flag(.chartsSyncCrosshair, \.chartsIsCrosshairSynced)
            choice(.chartsArrangement, \.chartsArrangeMode)
            let incomingSymIvs: [String: String]? = if case .table(let table)? = values[.chartsIntervalBySymbol] {
                table.compactMapValues { if case .text(let name) = $0 { name } else { nil } }
            } else { nil }
            let incomingSymRanges: [String: String]? = if case .table(let table)? = values[.chartsRangeBySymbol] {
                table.compactMapValues { if case .text(let name) = $0 { name } else { nil } }
            } else { nil }
            if incomingSymIvs != nil || incomingSymRanges != nil {
                let rawIvs = incomingSymIvs ?? (chartsIntervalsBySymbol ?? [:])
                let rawRanges = incomingSymRanges ?? (incomingSymIvs != nil ? [:] : (chartsRangesBySymbol ?? [:]))
                var normIvs: [String: String] = [:]
                var normRanges: [String: String] = [:]
                let allSymbols = Set(rawIvs.keys).union(rawRanges.keys)
                for sym in allSymbols {
                    let rawR = incomingSymRanges != nil ? (rawRanges[sym] ?? "") : rawRanges[sym]
                    let norm = ChartIntervalCatalog.normalizedChartSelection(interval: rawIvs[sym], range: rawR)
                    normIvs[sym] = norm.intervalId
                    if let r = norm.rangeId { normRanges[sym] = r.rawValue }
                }
                chartsIntervalsBySymbol = normIvs
                chartsRangesBySymbol = normRanges.isEmpty ? nil : normRanges
            }
            if case .flag(let isClosed)? = values[.quickLookHintClosed] { isQuickLookHintClosed = isClosed ? true : nil }
            if case .text(let range)? = values[.chartRange] {
                tradeRange = range.isEmpty ? nil : range
            } else if case .text(let interval)? = values[.chartInterval] {
                tradeRange = nil
                tradeInterval = interval
            }
            if case .text(let interval)? = values[.chartInterval] { tradeInterval = interval }
            if case .text(let range)? = values[.orderChartRange] {
                let rawIv: String? = if case .text(let iv)? = values[.orderChartInterval] { iv } else { orderChartInterval }
                let norm = ChartIntervalCatalog.normalizedChartSelection(interval: rawIv, range: range.isEmpty ? "" : range)
                orderChartInterval = norm.intervalId
                orderChartRange = norm.rangeId?.rawValue
            } else if case .text(let iv)? = values[.orderChartInterval] {
                let norm = ChartIntervalCatalog.normalizedChartSelection(interval: iv, range: nil)
                orderChartInterval = norm.intervalId
                orderChartRange = norm.rangeId?.rawValue
            }
            if let columns = values[.chainColumns]?.texts { chainColumns = columns }
            if let detailH = values[.tradeDetailHeight]?.wholeNumber { tradeDetailHeight = KeelStore.clampTradeDetailHeight(detailH) }
        }
    }

    /// The layout as it is now, for the file of another Mac.
    var layoutSettings: [PersonSetting: SettingValue] { currentWorkspaceLayoutRecord().personSettings }

    static var firstLayoutSettings: [PersonSetting: SettingValue] { defaultWorkspaceLayoutRecord.personSettings }

    /// Takes over the layout of another Mac, or the one before an import, and writes it. Unlike a layout that changes while Keel is
    /// used, one that cannot be written is an error that the person hears of.
    func takeLayout(_ values: [PersonSetting: SettingValue]) async throws(StorageError) -> [PersonSetting: SettingValue] {
        await layoutWrite?.value
        var record = currentWorkspaceLayoutRecord()
        record.take(values)
        applyWorkspaceLayout(record)
        let taken = currentWorkspaceLayoutRecord()
        savedLayoutRecord = taken
        try await diskStore.writeJSON(taken, to: diskStore.layoutFileURL)
        await diskStore.noteLayout(taken.personSettings)
        return taken.personSettings
    }

    /// Reads the layout from its file again, which an undo has put back.
    func readLayoutAgain() async {
        await layoutWrite?.value
        applyWorkspaceLayout(Self.defaultWorkspaceLayoutRecord)
        await loadPersistedWorkspaceLayout()
    }

    private var savedLayoutRecord: WorkspaceLayoutRecord?
    private var layoutWrite: Task<Void, Never>?

    /// The frame of the main window on the screen; the app follows it (`PLAN.md` A30). Nothing that is drawn depends on it.
    public private(set) var mainWindowFrame: OverlayAnchorRect?

    public func rememberMainWindow(frame: OverlayAnchorRect) {
        guard mainWindowFrame != frame else { return }
        mainWindowFrame = frame
        scheduleWorkspaceLayoutSave()
    }

    /// A Keel before A124 had a line about the preview that a person could close. It is kept, so that a file for another Mac says the same as before.
    public private(set) var isQuickLookHintClosed = false

    /// The frame of the charts window of a set on the screen.
    public func rememberChartsWindow(setId: String, frame: OverlayAnchorRect) {
        guard chartsGridState.popOutScreenFrames[setId] != frame else { return }
        chartsGridState.popOutScreenFrames[setId] = frame
        scheduleWorkspaceLayoutSave()
    }

    private func currentWorkspaceLayoutRecord() -> WorkspaceLayoutRecord {
        WorkspaceLayoutRecord(
            sidebarWidth: WatchlistColumnLayout.clampSidebarWidth(watchlistUIState.sidebarWidth),
            portfolioDisplayMode: navigation.portfolioDisplayMode,
            tradeDisplayMode: navigation.tradeDisplayMode,
            pinnedIntervals: ChartIntervalCatalog.normalizedPinnedIds(tradeChartState.pinnedIntervals),
            showExtendedHours: true,
            enabledMovingAverages: tradeChartState.enabledMovingAverages,
            showVolume: tradeChartState.showVolume,
            chartMode: tradeChartState.chartMode,
            chartsToolbarInterval: chartsGridState.toolbarInterval.rawValue,
            chartsToolbarRange: chartsGridState.toolbarRange?.rawValue,
            chartsIsIntervalSynced: chartsGridState.isIntervalSynced,
            chartsIsCrosshairSynced: chartsGridState.isCrosshairSynced,
            chartsArrangeMode: chartsGridState.arrangeMode,
            chartsActiveSetId: chartsGridState.activeSetId,
            chartsIntervalsBySymbol: chartsGridState.perSymbolIntervals.mapValues(\.rawValue),
            chartsRangesBySymbol: chartsGridState.perSymbolRanges.isEmpty ? nil : chartsGridState.perSymbolRanges.mapValues(\.rawValue),
            chartWindows: chartsGridState.poppedOutWindows,
            chartWindowFrames: chartsGridState.popOutScreenFrames,
            mainWindowFrame: mainWindowFrame,
            isQuickLookHintClosed: isQuickLookHintClosed ? true : nil,
            tradeInterval: tradeChartState.instance().intervalId,
            tradeRange: tradeChartState.instance().rangeId?.rawValue,
            orderChartInterval: trading.orderChartIntervalId,
            orderChartRange: trading.orderChartRangeId?.rawValue,
            chainColumns: optionChainColumns.map(\.rawValue),
            tradeDetailHeight: Self.clampTradeDetailHeight(tradeDetailHeight),
            sidebarWidthMigrated: true
        )
    }

    private func loadPersistedWorkspaceLayout() async {
        let first = Self.defaultWorkspaceLayoutRecord
        let loaded = await log.attempt("read kept") { try await diskStore.readKept(
            WorkspaceLayoutRecord.self, at: diskStore.layoutFileURL, defaults: first, newestVersion: first.schemaVersion
        ) }
        if let loaded { applyWorkspaceLayout(loaded) }
        savedLayoutRecord = currentWorkspaceLayoutRecord()
    }

    private func applyWorkspaceLayout(_ loaded: WorkspaceLayoutRecord) {
        watchlistUIState.sidebarWidth = loaded.sidebarWidthMigrated == true
            ? WatchlistColumnLayout.clampSidebarWidth(loaded.sidebarWidth)
            : WatchlistColumnLayout.migratedSidebarWidth(loaded.sidebarWidth)
        navigation.portfolioDisplayMode = loaded.portfolioDisplayMode
        navigation.tradeDisplayMode = loaded.tradeDisplayMode
        tradeChartState.pinnedIntervals = ChartIntervalCatalog.normalizedPinnedIds(loaded.pinnedIntervals)
        tradeChartState.enabledMovingAverages = loaded.enabledMovingAverages.sorted()
        tradeChartState.showVolume = loaded.showVolume
        tradeChartState.chartMode = loaded.chartMode
        let chartsSelection = ChartIntervalCatalog.normalizedChartSelection(
            interval: loaded.chartsToolbarInterval,
            range: loaded.chartsToolbarRange
        )
        chartsGridState.toolbarInterval = ChartsGridInterval(rawValue: chartsSelection.intervalId) ?? .minute5
        chartsGridState.toolbarRange = chartsSelection.rangeId
        chartsGridState.isIntervalSynced = loaded.chartsIsIntervalSynced
        chartsGridState.isCrosshairSynced = loaded.chartsIsCrosshairSynced
        chartsGridState.arrangeMode = loaded.chartsArrangeMode
        let fresh = ChartsGridWorkspaceState()
        chartsGridState.activeSetId = loaded.chartsActiveSetId ?? fresh.activeSetId
        var loadedSymIvs: [String: ChartsGridInterval] = [:]
        var loadedSymRanges: [String: ChartRangeId] = [:]
        let rawSymIvs = loaded.chartsIntervalsBySymbol ?? [:]
        let rawSymRanges = loaded.chartsRangesBySymbol ?? [:]
        for sym in Set(rawSymIvs.keys).union(rawSymRanges.keys) {
            let norm = ChartIntervalCatalog.normalizedChartSelection(
                interval: rawSymIvs[sym],
                range: rawSymRanges[sym]
            )
            loadedSymIvs[sym] = ChartsGridInterval(rawValue: norm.intervalId) ?? .minute5
            if let r = norm.rangeId { loadedSymRanges[sym] = r }
        }
        chartsGridState.perSymbolIntervals = loadedSymIvs
        chartsGridState.perSymbolRanges = loadedSymRanges
        chartsGridState.poppedOutWindows = loaded.chartWindows ?? []
        chartsGridState.popOutScreenFrames = loaded.chartWindowFrames ?? [:]
        chartsGridState.rememberedPopOutFramesBySetId = Dictionary(
            uniqueKeysWithValues: chartsGridState.poppedOutWindows.map { ($0.setId, $0.frameRect) }
        )
        if let frame = loaded.mainWindowFrame { mainWindowFrame = frame }
        isQuickLookHintClosed = loaded.isQuickLookHintClosed ?? false
        var mainChart = tradeChartState.instance()
        let selection = ChartIntervalCatalog.normalizedChartSelection(
            interval: loaded.tradeInterval,
            range: loaded.tradeRange
        )
        mainChart.intervalId = selection.intervalId
        mainChart.rangeId = selection.rangeId
        tradeChartState.instancesById[ChartInstanceState.mainInstanceId] = mainChart
        let orderSelection = ChartIntervalCatalog.normalizedChartSelection(
            interval: loaded.orderChartInterval,
            range: loaded.orderChartRange
        )
        trading.orderChartIntervalId = orderSelection.intervalId
        trading.orderChartRangeId = orderSelection.rangeId
        optionChainColumns = OptionChainViewModel.ordered(
            loaded.chainColumns?.compactMap(OptionChainColumn.init(rawValue:)) ?? OptionChainColumn.defaultColumns
        )
        tradeDetailHeight = Self.clampTradeDetailHeight(loaded.tradeDetailHeight ?? Self.defaultTradeDetailHeight)
    }

    /// Standard, minimum, and persisted wish height for the lower half of `Trade` (`A151`).
    public nonisolated static let defaultTradeDetailHeight = 328
    /// The row with the tabs, the two heads above the rows and one whole row: 42 + 32 + 24 + 24.
    public nonisolated static let minTradeDetailHeight = 122
    /// The row with the tabs of the lower half of Trade (`A153`).
    public nonisolated static let tradeDetailTabsHeight = 42
    public nonisolated static let maxTradeDetailHeight = 2_400

    public nonisolated static func clampTradeDetailHeight(_ height: Int) -> Int {
        min(maxTradeDetailHeight, max(minTradeDetailHeight, height))
    }

    /// User's chosen wish height for the `Trade` lower half (`Book`, `News`, `Facts`, `Activity`), shared across symbols.
    public private(set) var tradeDetailHeight: Int = KeelStore.defaultTradeDetailHeight

    public func setTradeDetailHeight(_ rawHeight: Int) {
        let clamped = Self.clampTradeDetailHeight(rawHeight)
        guard tradeDetailHeight != clamped else { return }
        tradeDetailHeight = clamped
        scheduleWorkspaceLayoutSave()
        notifyT16StateChanged()
    }

    /// The columns of the option chain; its page follows them (`PLAN.md` G07).
    public private(set) var optionChainColumns = OptionChainViewModel.ordered(OptionChainColumn.defaultColumns)

    public func chooseOptionChainColumns(_ columns: [OptionChainColumn]) {
        let act = LoggedAct(log, "choose-option-chain-columns", ["columns": columns.map(\.rawValue).joined(separator: " ")]); defer { act.end() }
        let next = OptionChainViewModel.ordered(columns)
        guard next != optionChainColumns else { act.no("next != optionChainColumns"); return }
        optionChainColumns = next
        bumpVersion()
    }

    private static let defaultWorkspaceLayoutRecord = WorkspaceLayoutRecord(
        sidebarWidth: WatchlistColumnLayout.clampSidebarWidth(WatchlistUIState().sidebarWidth),
        portfolioDisplayMode: .list,
        tradeDisplayMode: .list,
        pinnedIntervals: TradeChartWorkspaceState().pinnedIntervals,
        showExtendedHours: true,
        enabledMovingAverages: TradeChartWorkspaceState().enabledMovingAverages,
        showVolume: TradeChartWorkspaceState().showVolume,
        chartMode: TradeChartWorkspaceState().chartMode,
        chartsToolbarInterval: ChartsGridWorkspaceState().toolbarInterval.rawValue,
        chartsToolbarRange: nil,
        chartsIsIntervalSynced: ChartsGridWorkspaceState().isIntervalSynced,
        chartsIsCrosshairSynced: ChartsGridWorkspaceState().isCrosshairSynced,
        chartsArrangeMode: ChartsGridWorkspaceState().arrangeMode,
        chartsActiveSetId: ChartsGridWorkspaceState().activeSetId,
        chartsIntervalsBySymbol: [:],
        chartsRangesBySymbol: nil,
        chartWindows: [],
        chartWindowFrames: [:],
        tradeInterval: ChartInstanceState().intervalId,
        tradeRange: ChartInstanceState().rangeId?.rawValue,
        orderChartInterval: "5m",
        orderChartRange: nil,
        chainColumns: OptionChainViewModel.ordered(OptionChainColumn.defaultColumns).map(\.rawValue),
        tradeDetailHeight: defaultTradeDetailHeight,
        sidebarWidthMigrated: true
    )

    private func persistWorkspaceLayoutIfModified() async {
        await layoutWrite?.value
        let record = currentWorkspaceLayoutRecord()
        let layoutExists = await diskStore.fileExists(at: diskStore.layoutFileURL)
        guard layoutExists || record != Self.defaultWorkspaceLayoutRecord else { return }
        await log.attempt("write a file") { try await diskStore.writeJSON(record, to: diskStore.layoutFileURL) }
        await diskStore.noteLayout(record.personSettings)
    }

    /// Persists the current UI layout record (`config/layout.json`) inside a tracked write scope so graceful quit finishes it.
    public func saveWorkspaceLayout() async {
        await layoutWrite?.value
        let record = currentWorkspaceLayoutRecord()
        savedLayoutRecord = record
        await log.attempt("write a file") { try await diskStore.writeJSON(record, to: diskStore.layoutFileURL) }
        await diskStore.noteLayout(record.personSettings)
    }

    /// Writes the layout when it is not the one on the disk, so that nothing is lost when Keel is ended without being asked.
    /// One write at a time: what changes meanwhile, as while a window is dragged, goes into the next one.
    internal func scheduleWorkspaceLayoutSave() {
        guard layoutWrite == nil, currentWorkspaceLayoutRecord() != savedLayoutRecord else { return }
        let disk = diskStore
        let token = disk.beginWriteScope()
        layoutWrite = Task { [weak self] in
            defer { disk.endWriteScope(token) }
            while let record = self?.currentWorkspaceLayoutRecord(), record != self?.savedLayoutRecord {
                self?.savedLayoutRecord = record
                await disk.log.attempt("write a file") { try await disk.writeJSON(record, to: disk.layoutFileURL) }
                await disk.noteLayout(record.personSettings)
            }
            self?.layoutWrite = nil
        }
    }

    /// Passively refreshes macOS notification authorization state (e.g. when returning to foreground after changing System Settings).
    public func refreshNotificationPermissionState() async {
        adoptPermission(await effects.notifier.permissionState())
    }

    private func adoptPermission(_ current: NotificationPermissionState) {
        guard current != notificationPermissionState else { return }
        notificationPermissionState = current
        bumpVersion()
    }

    /// The first notification makes macOS ask for permission; the market does not wait for the answer.
    private func postToMacOS(_ request: SystemNotificationRequest) {
        effectsDesk.notify { [weak self] notifier in
            await notifier.post(request)
            self?.adoptPermission(await notifier.permissionState())
        }
    }

    /// Notices of fills on Keel's own market stand in Notification Center until somebody takes them away, also beside a real account
    /// (`JN4-F5`). What it told of last stands in its folder until the next start on that market.
    private func takeBackNoticesOfTheDemo() async {
        let folder = diskStore.sampleDayDirectory
        guard await diskStore.fileExists(at: folder) else { return }
        await log.attempt("take back the notices of the simulated market") {
            let store = NotificationStore(diskStore: try DiskStore(rootDirectory: folder, clock: clock, log: diskStore.log))
            let ids = try await store.allIdentifiers()
            if !ids.isEmpty { takeBackNotifications(ids: ids.flatMap(SystemNotificationIds.deliveredIdentifiers(forInAppId:))) }
        }
    }

    private func takeBackNotifications(ids: [String]) {
        effectsDesk.notify { await $0.removeDelivered(ids: ids) }
    }

    /// The side of a copied order or fill: IB's short form in English, the word of the tables in Chinese.
    private func copiedSide(_ side: OrderSide, english buy: String, _ sell: String) -> String {
        guard localizer.language == .english else { return localizer.string(side == .buy ? "trade.buy" : "trade.sell") }
        return side == .buy ? buy : sell
    }

    /// Plain-text clipboard representation of the active workspace selection for `Edit › Copy` (`⌘C`) when no text input is selected.
    public func copyableSelectionText() -> String? {
        guard !isLocked else { return nil }
        if multiSelectedPositionIds.count > 1 {
            let lines = multiSelectedPositionIds.compactMap { pid -> String? in
                guard let pos = effectivePositions.first(where: { $0.id == pid }) else { return nil }
                return "\(explained(pos.contract.displayLabel)) \(KeelFormat.exact(pos.quantity, digits: 0...4, signed: true)) @ \(KeelFormat.price(pos.marketPrice, isOption: pos.contract.kind == .option))"
            }
            if !lines.isEmpty {
                return lines.joined(separator: "\n")
            }
        }
        switch selection {
        case .position(let id):
            if let pos = effectivePositions.first(where: { $0.id == id }) {
                return "\(explained(pos.contract.displayLabel)) \(KeelFormat.exact(pos.quantity, digits: 0...4, signed: true)) @ \(KeelFormat.price(pos.marketPrice, isOption: pos.contract.kind == .option))"
            }
            return id
        case .order(let id):
            if let ord = effectiveOpenOrders.first(where: { $0.id == id }) {
                let sideText = copiedSide(ord.side, english: "BUY", "SELL")
                if let px = ord.limitPrice ?? ord.auxPrice {
                    return "\(sideText) \(KeelFormat.quantity(ord.totalQuantity)) \(explained(ord.contract.displayLabel)) \(ord.orderType) \(KeelFormat.price(px, isOption: ord.contract.kind == .option))"
                }
                return "\(sideText) \(KeelFormat.quantity(ord.totalQuantity)) \(explained(ord.contract.displayLabel)) \(ord.orderType)"
            }
            return id
        case .fill(let id):
            if let fill = liveExecutions.first(where: { $0.id == id }) {
                let verb = copiedSide(fill.side, english: "BOT", "SLD")
                return "\(verb) \(KeelFormat.quantity(fill.quantity)) \(explained(fill.contract.displayLabel)) @ \(KeelFormat.price(fill.price, isOption: fill.contract.kind == .option))"
            }
            return id
        case .cancelledOrder(let id):
            if let comp = effectiveCompletedOrders.first(where: { $0.order.id == id }) {
                let sideText = copiedSide(comp.order.side, english: "BUY", "SELL")
                return "\(sideText) \(KeelFormat.quantity(comp.order.totalQuantity)) \(explained(comp.order.contract.displayLabel)) \(comp.order.orderType)"
            }
            return id
        case .alert(let id):
            if let rule = alertEngineState.rules.first(where: { $0.id == id }) {
                return engineText.alertSentence(rule)
            }
            return id
        case .notification(let id):
            if let entry = notificationEntries.first(where: { $0.id == id }) {
                let engine = engineText
                let item = asItIsNow(entry.item)
                let title = engine.title(of: item)
                let body = engine.body(of: item)
                return body.isEmpty ? title : "\(title)\n\(body)"
            }
            return id
        case .symbol(let sym), .index(let sym):
            if let q = equityOrIndexQuote(forSymbol: sym) {
                return "\(sym) \(KeelFormat.price(q.last))"
            }
            return sym
        case .trade(let id):
            return tradeHistory.trade(id).map(HistoryWords(localizer: localizer).sentence)
        case .tradeDay(let id), .timelineEvent(let id):
            return id
        case .none:
            return nil
        }
    }

    /// Waits up to `maxWait` (`2 s` by default per `PLAN.md` A16) on `clock` for all tracked disk writes to finish,
    /// returning `true` when every write finished within `maxWait` and `false` if the timeout capped the wait.
    @discardableResult
    public func waitForPendingWrites(maxWait: Duration = .seconds(2)) async -> Bool {
        let primaryDisk = diskStore
        let sampleDisk = sampleDayDiskStore
        let alertsDisk = hasAlertsOfItsOwn ? marketDisk.alerts : nil
        let activeClock = clock
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await primaryDisk.waitForPendingWrites()
                if let sampleDisk {
                    await sampleDisk.waitForPendingWrites()
                }
                await alertsDisk?.waitForPendingWrites()
                return true
            }
            group.addTask {
                do {
                    try await activeClock.sleep(for: maxWait)
                    return false
                } catch {
                    return true
                }
            }
            let finishedInTime = await group.next() ?? true
            group.cancelAll()
            return finishedInTime
        }
    }

    /// Waits up to `maxWait` for in-flight disk writes to finish and then cleanly disconnects `broker` and tears down background tasks (`PLAN.md` A16).
    @discardableResult
    public func waitForPendingWritesAndShutdown(maxWait: Duration = .seconds(2)) async -> Bool {
        let finishedInTime = await waitForPendingWrites(maxWait: maxWait)
        await shutdown()
        return finishedInTime
    }
}
