import Foundation
import KeelDomain
import KeelStorage

/// Top-level macOS menu bar sections in Apple HIG & `KG.menus` order (`LIQUID-GLASS-RULES.md` §8, `GLASS-KIT.md` §6).
public enum MenuSectionId: String, Sendable, Hashable, Codable, CaseIterable {
    case keel
    case file
    case edit
    case view
    case trade
    case window
    case help
    case simulate
}

/// macOS 27 Liquid Glass translucency slider simulation state (`Simulate` menu, `GLASS-KIT.md` §3 & §6).
public enum LiquidGlassLevel: String, Sendable, Hashable, Codable, CaseIterable {
    case clear
    case `default`
    case tinted
}

/// Complete command identifier set across `KG.menus`, `Simulate`, and `Q-Peek` (`GLASS-KIT.md` §6, `chrome.js`, `Q-Peek.src.html`).
public enum CommandId: String, Sendable, Hashable, Codable, CaseIterable {
    // Keel
    case about
    case checkForUpdates
    case settings
    case lock
    case hide
    case hideOthers
    case showAll
    case quit

    // File
    case search
    case addSymbol
    case newList
    case manageLists
    case popOut
    case export
    case importFromMac
    case closeWindow = "close"

    // Edit
    case undo
    case redo
    case cut
    case copy
    case paste
    case selectAll
    case find

    // View
    case portfolio
    case trade
    case charts
    case history
    case notifications
    case asList = "pkList"
    case asGallery = "pkGallery"
    case quickLook = "pkPeek"
    case sidebar
    case strip
    case appearance
    case themeAuto
    case themeLight
    case themeDark
    case switchTheme
    case vap
    case ma
    case hollow
    case details
    case timeline
    case toolbar
    case customize
    case fullScreen

    // Trade
    case buy
    case sell
    case stopTarget
    case closePos
    case cancelAll
    case chain
    case book
    case whatIf
    case alert
    case replayDay
    case prevDay
    case nextDay
    case today
    case reconnect

    // Window
    case minimize
    case zoom
    case onTop
    case mainWin
    case keelWin

    // Help
    case shortcuts
    case noteProblem
    case makeCard

    // Simulate
    case gClear
    case gDefault
    case gTinted
    case reduced
    case contrast
    case borders
    case motion
    case inactive
    case udSwap
    case connection
    case viewOnly
    case hold
    case tick
    case reset

    /// True for the commands that AppKit carries out itself (`Hide`, `Quit`, `Close Window`, `Full Screen`, `Minimize`, `Zoom` …): their
    /// menu items have AppKit's own selectors and no target, so macOS validates them and takes their keys (`GLASS-KIT.md` §6 `sys`).
    public var isSystemCommand: Bool {
        switch self {
        case .hide, .hideOthers, .showAll, .quit, .closeWindow, .fullScreen, .minimize, .zoom:
            return true
        default:
            return false
        }
    }

    /// What it opens or changes can be seen in the main window only.
    public var showsInMainWindow: Bool {
        switch self {
        case .search, .addSymbol, .newList, .manageLists, .find, .portfolio, .trade, .charts, .history, .notifications, .asList, .asGallery, .quickLook,
             .sidebar, .strip, .vap, .ma, .hollow, .details, .timeline, .toolbar, .buy, .sell, .stopTarget, .closePos, .cancelAll,
             .chain, .book, .whatIf, .alert, .replayDay, .prevDay, .nextDay, .today:
            return true
        default:
            return false
        }
    }

    /// Commands that remain available while a modal sheet or confirmation alert is open (`chrome.js` `FREE`).
    public var isAllowedDuringModalSheetOrAlert: Bool {
        switch self {
        case .lock, .about, .keelWin, .appearance, .themeAuto, .themeLight, .themeDark, .switchTheme,
             .cut, .copy, .paste, .selectAll:
            return true
        default:
            return false
        }
    }

    /// Order-mutating commands gated by `TradeActionGate` (`chrome.js` `GATED`).
    public var isOrderGatedCommand: Bool {
        switch self {
        case .buy, .sell, .stopTarget, .closePos, .cancelAll:
            return true
        default:
            return false
        }
    }

    /// Standard text-editing commands that yield to a focused text input (`chrome.js` `NATIVE`, `APP-KIT.md` §8).
    public var yieldsToFocusedTextInput: Bool {
        switch self {
        case .undo, .redo, .cut, .copy, .paste, .selectAll:
            return true
        default:
            return false
        }
    }
}

// MARK: - Keyboard Modifiers, Keys & Shortcuts

/// Keyboard modifier flags in Apple glyph order (`⌃⌥⇧⌘`).
public struct KeyModifiers: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let control = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let shift = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)

    public var glyphs: [String] {
        var list: [String] = []
        if contains(.control) { list.append("\u{2303}") }
        if contains(.option) { list.append("\u{2325}") }
        if contains(.shift) { list.append("\u{21E7}") }
        if contains(.command) { list.append("\u{2318}") }
        return list
    }
}

/// Platform-neutral key identifier used by `CommandRouter` without importing `AppKit`.
public enum ShortcutKey: Sendable, Hashable, Codable {
    case character(String)
    case escape
    case `return`
    case space
    case tab
    case delete
    case forwardDelete
    case arrowUp
    case arrowDown
    case arrowLeft
    case arrowRight

    public static func letter(_ ch: Character) -> ShortcutKey {
        .character(String(ch).uppercased())
    }

    public static func digit(_ n: Int) -> ShortcutKey {
        .character(String(n))
    }

    public static let comma = ShortcutKey.character(",")
    public static let questionMark = ShortcutKey.character("?")
    public static let slash = ShortcutKey.character("/")

    public var displayGlyph: String {
        switch self {
        case .character(let text): return text.uppercased()
        case .escape: return "Esc"
        case .return: return "\u{21A9}"
        case .space: return "Space"
        case .tab: return "\u{21E5}"
        case .delete: return "\u{232B}"
        case .forwardDelete: return "\u{2326}"
        case .arrowUp: return "\u{2191}"
        case .arrowDown: return "\u{2193}"
        case .arrowLeft: return "\u{2190}"
        case .arrowRight: return "\u{2192}"
        }
    }

    public var isPlainCharacter: Bool {
        if case .character = self { return true }
        return false
    }
}

/// Menu keyboard shortcut binding (`KG.keys`).
public struct KeyShortcut: Sendable, Hashable, Codable {
    public let key: ShortcutKey
    public let modifiers: KeyModifiers

    public init(key: ShortcutKey, modifiers: KeyModifiers = []) {
        let normalized = Self.normalize(key: key, modifiers: modifiers)
        self.key = normalized.key
        self.modifiers = normalized.modifiers
    }

    /// Individual modifier and key tokens (`['⇧', '⌘', 'L']`, `GLASS-KIT.md` §6 `KG.keys`).
    public var tokens: [String] {
        modifiers.glyphs + [key.displayGlyph]
    }

    /// Concatenated menu-bar shortcut string (`"⌃⌘S"`, `"⇧⌘L"`, `"⌥←"`, `"B"`, `"?"`).
    public var displayString: String {
        tokens.joined()
    }

    /// The same with the name of the space bar in the user's language: the one key that has a word in place of a sign.
    public func displayString(in localizer: Localizer) -> String {
        key == .space ? modifiers.glyphs.joined() + localizer.string("shortcuts.key.space") : displayString
    }

    /// True for unmodified single-key shortcuts (`B`, `S`, `A`, `?`), which must never fire while typing in a text field (`GLASS-KIT.md` §6).
    public var isSingleKeyWithoutCommandOrControl: Bool {
        !modifiers.contains(.command) && !modifiers.contains(.control) && !modifiers.contains(.option)
    }

    public func matches(_ event: KeyInputEvent) -> Bool {
        if event.isEditingText && isSingleKeyWithoutCommandOrControl {
            return false
        }
        let normalizedEvent = Self.normalize(key: event.key, modifiers: event.modifiers)
        return normalizedEvent.key == key && normalizedEvent.modifiers == modifiers
    }

    /// Normalizes shifted punctuation (`Shift + /` or `Shift + ?` -> `?` with no `.shift`, matching `keel-ui.js` `KU.combo`).
    internal static func normalize(key: ShortcutKey, modifiers: KeyModifiers) -> (key: ShortcutKey, modifiers: KeyModifiers) {
        var normKey = key
        var normMods = modifiers
        if case .character(let raw) = key {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed == " " || raw == " " {
                normKey = .space
            } else {
                let upper = trimmed.uppercased()
                let hasCmdCtrlOpt = normMods.contains(.command) || normMods.contains(.control) || normMods.contains(.option)
                if !hasCmdCtrlOpt && normMods.contains(.shift) && upper == "/" {
                    normKey = .questionMark
                    normMods.remove(.shift)
                } else if !hasCmdCtrlOpt && upper == "?" {
                    normKey = .questionMark
                    normMods.remove(.shift)
                } else {
                    normKey = .character(upper)
                }
            }
        }
        return (normKey, normMods)
    }
}

/// Incoming keyboard event routed through `CommandRouter` and `KeelStore` without `AppKit`.
public struct KeyInputEvent: Sendable, Hashable, Codable {
    public let key: ShortcutKey
    public let modifiers: KeyModifiers
    public let isEditingText: Bool
    public let isCapsLockOn: Bool
    public let isTimelineFocused: Bool
    public let isRepeat: Bool

    public init(
        key: ShortcutKey,
        modifiers: KeyModifiers = [],
        isEditingText: Bool = false,
        isCapsLockOn: Bool = false,
        isTimelineFocused: Bool = false,
        isRepeat: Bool = false
    ) {
        self.key = key
        self.modifiers = modifiers
        self.isEditingText = isEditingText
        self.isCapsLockOn = isCapsLockOn
        self.isTimelineFocused = isTimelineFocused
        self.isRepeat = isRepeat
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(ShortcutKey.self, forKey: .key)
        modifiers = try container.decode(KeyModifiers.self, forKey: .modifiers)
        isEditingText = try container.decode(Bool.self, forKey: .isEditingText)
        isCapsLockOn = try container.decode(Bool.self, forKey: .isCapsLockOn)
        isTimelineFocused = try container.decode(Bool.self, forKey: .isTimelineFocused)
        isRepeat = try container.decodeIfPresent(Bool.self, forKey: .isRepeat) ?? false
    }
}

// MARK: - Menu Model & Cheat Sheet (`KG.menus`, `KG.SHORTCUTS`)

/// Entry inside a `MenuSection` or submenu (`item`, `separator`, or `sectionHeader`).
public enum MenuEntry: Sendable, Hashable, Codable {
    case item(MenuCommandItem)
    case separator
    case header(String)
}

/// Typed menu command descriptor (`GLASS-KIT.md` §6).
public struct MenuCommandItem: Sendable, Hashable, Codable, Identifiable {
    public let id: CommandId
    public let title: String
    public let shortcut: KeyShortcut?
    public let isChecked: Bool?
    public let isEnabled: Bool
    public let isSystemCommand: Bool
    public let isDestructive: Bool
    public let disabledReason: String?
    public let submenu: [MenuEntry]?

    public init(
        id: CommandId,
        title: String,
        shortcut: KeyShortcut? = nil,
        isChecked: Bool? = nil,
        isEnabled: Bool = true,
        isSystemCommand: Bool? = nil,
        isDestructive: Bool = false,
        disabledReason: String? = nil,
        submenu: [MenuEntry]? = nil
    ) {
        self.id = id
        self.title = title
        self.shortcut = shortcut
        self.isChecked = isChecked
        self.isEnabled = isEnabled
        self.isSystemCommand = isSystemCommand ?? id.isSystemCommand
        self.isDestructive = isDestructive
        self.disabledReason = disabledReason
        self.submenu = submenu
    }

    public var isActionableForShortcut: Bool {
        isEnabled && !isSystemCommand && submenu == nil
    }
}

/// Top-level menu in the macOS menu bar (`Keel`, `File`, `Edit`, `View`, `Trade`, `Window`, `Help`, `Simulate`).
public struct MenuSection: Sendable, Hashable, Codable, Identifiable {
    public let id: MenuSectionId
    public let title: String
    public let isEnabled: Bool
    public let entries: [MenuEntry]

    public init(
        id: MenuSectionId,
        title: String,
        isEnabled: Bool = true,
        entries: [MenuEntry]
    ) {
        self.id = id
        self.title = title
        self.isEnabled = isEnabled
        self.entries = entries
    }
}

/// One row of the `Help › Keyboard Shortcuts` (`?`) cheat sheet (`KG.SHORTCUTS`).
public struct ShortcutCheatSheetRow: Sendable, Hashable, Codable {
    public let keys: String
    public let actionDescription: String

    public init(keys: String, actionDescription: String) {
        self.keys = keys
        self.actionDescription = actionDescription
    }
}

/// Grouped column section of `Help › Keyboard Shortcuts` (`?`).
public struct ShortcutCheatSheetGroup: Sendable, Hashable, Codable, Identifiable {
    public let title: String
    public let rows: [ShortcutCheatSheetRow]

    public init(title: String, rows: [ShortcutCheatSheetRow]) {
        self.title = title
        self.rows = rows
    }

    public var id: String { title }
}

// MARK: - Router Input State & Escape Priority Ladder

/// Complete state flags read by `CommandRouter.menus(for:localizer:)` (`KA.menuState`, `GLASS-KIT.md` §6).
public struct CommandMenuState: Sendable, Hashable, Codable {
    public var page: WorkspacePageId
    public var tradeSymbol: String
    /// The option of the selected row, which Buy and Sell name instead of the symbol.
    public var tradeOptionName: String?
    public var isTradeSymbolTradable: Bool
    public var canTradeSymbolCarryAlert: Bool
    public var displayMode: WorkspaceDisplayMode?
    public var isTradeChartListActive: Bool
    public var isQuickLookOpen: Bool
    public var isQuickLookPossible: Bool
    public var isReplaying: Bool
    public var isConnected: Bool
    /// Why there is nothing to connect to: nobody has typed an address (`A112`).
    public var whyNoReconnect: String?
    /// The Gateway answers and IBKR does not: there is nothing to connect to again.
    public var areServersAway = false
    public var isReadOnlyAPI: Bool
    public var holdPrices: Bool
    public var isSidebarVisible: Bool
    public var isMarketStripVisible: Bool
    public var areTradeDetailsVisible: Bool
    public var isReplayTimelineCollapsed: Bool
    public var isToolbarVisible: Bool
    public var isFullScreen: Bool
    public var isPopOutWindow: Bool
    public var keepOnTop: Bool
    public var hasAuxiliaryWindowOpen: Bool
    public var isModalSheetOrAlertOpen: Bool
    /// The order window shows a new order: Buy and Sell choose its side.
    public var isOrderFormOpen: Bool
    public var theme: AppearanceThemeChoice
    public var isResolvedLightAppearance: Bool
    public var glassLevel: LiquidGlassLevel
    public var reduceTransparency: Bool
    public var increaseContrast: Bool
    public var showBorders: Bool
    public var reduceMotion: Bool
    public var isWindowInactive: Bool
    public var riseAndFallSwapped: Bool
    public var hollowRisingCandles: Bool
    public var showVolumeProfile: Bool
    public var showMovingAverages: Bool
    public var undoLabel: String?
    public var redoLabel: String?
    public var hasPositionForSymbol: Bool
    public var hasWorkingOrders: Bool
    /// A stop works for the position that the menu Trade acts on.
    public var hasStopForPosition: Bool
    public var isLocked: Bool
    public var tradeGate: TradeActionGate
    /// Whether `Copy` has a selected row to copy. While text is being edited the text field answers instead.
    public var canCopySelection: Bool
    /// Whether the broker plays a market of its own: only then is there a menu Simulate.
    public var hasSimulation: Bool

    public init(
        page: WorkspacePageId = .portfolio,
        tradeSymbol: String = "NVDA",
        tradeOptionName: String? = nil,
        isTradeSymbolTradable: Bool = true,
        canTradeSymbolCarryAlert: Bool = true,
        displayMode: WorkspaceDisplayMode? = .list,
        isTradeChartListActive: Bool = false,
        isQuickLookOpen: Bool = false,
        isQuickLookPossible: Bool = true,
        isReplaying: Bool = false,
        isConnected: Bool = true,
        whyNoReconnect: String? = nil,
        isReadOnlyAPI: Bool = false,
        holdPrices: Bool = false,
        isSidebarVisible: Bool = true,
        isMarketStripVisible: Bool = true,
        areTradeDetailsVisible: Bool = true,
        isReplayTimelineCollapsed: Bool = false,
        isToolbarVisible: Bool = true,
        isFullScreen: Bool = false,
        isPopOutWindow: Bool = false,
        keepOnTop: Bool = false,
        hasAuxiliaryWindowOpen: Bool = false,
        isModalSheetOrAlertOpen: Bool = false,
        isOrderFormOpen: Bool = false,
        theme: AppearanceThemeChoice = .auto,
        isResolvedLightAppearance: Bool = false,
        glassLevel: LiquidGlassLevel = .default,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false,
        showBorders: Bool = false,
        reduceMotion: Bool = false,
        isWindowInactive: Bool = false,
        riseAndFallSwapped: Bool = false,
        hollowRisingCandles: Bool = true,
        showVolumeProfile: Bool = false,
        showMovingAverages: Bool = true,
        undoLabel: String? = nil,
        redoLabel: String? = nil,
        hasPositionForSymbol: Bool = true,
        hasWorkingOrders: Bool = true,
        hasStopForPosition: Bool = false,
        isLocked: Bool = false,
        tradeGate: TradeActionGate = .allowed,
        canCopySelection: Bool = true,
        hasSimulation: Bool = false
    ) {
        self.page = page
        self.tradeSymbol = tradeSymbol
        self.tradeOptionName = tradeOptionName
        self.isTradeSymbolTradable = isTradeSymbolTradable
        self.canTradeSymbolCarryAlert = canTradeSymbolCarryAlert
        self.displayMode = displayMode
        self.isTradeChartListActive = isTradeChartListActive
        self.isQuickLookOpen = isQuickLookOpen
        self.isQuickLookPossible = isQuickLookPossible
        self.isReplaying = isReplaying
        self.isConnected = isConnected
        self.whyNoReconnect = whyNoReconnect
        self.isReadOnlyAPI = isReadOnlyAPI
        self.holdPrices = holdPrices
        self.isSidebarVisible = isSidebarVisible
        self.isMarketStripVisible = isMarketStripVisible
        self.areTradeDetailsVisible = areTradeDetailsVisible
        self.isReplayTimelineCollapsed = isReplayTimelineCollapsed
        self.isToolbarVisible = isToolbarVisible
        self.isFullScreen = isFullScreen
        self.isPopOutWindow = isPopOutWindow
        self.keepOnTop = keepOnTop
        self.hasAuxiliaryWindowOpen = hasAuxiliaryWindowOpen
        self.isModalSheetOrAlertOpen = isModalSheetOrAlertOpen
        self.isOrderFormOpen = isOrderFormOpen
        self.theme = theme
        self.isResolvedLightAppearance = isResolvedLightAppearance
        self.glassLevel = glassLevel
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.showBorders = showBorders
        self.reduceMotion = reduceMotion
        self.isWindowInactive = isWindowInactive
        self.riseAndFallSwapped = riseAndFallSwapped
        self.hollowRisingCandles = hollowRisingCandles
        self.showVolumeProfile = showVolumeProfile
        self.showMovingAverages = showMovingAverages
        self.undoLabel = undoLabel
        self.redoLabel = redoLabel
        self.hasPositionForSymbol = hasPositionForSymbol
        self.hasWorkingOrders = hasWorkingOrders
        self.hasStopForPosition = hasStopForPosition
        self.isLocked = isLocked
        self.tradeGate = tradeGate
        self.canCopySelection = canCopySelection
        self.hasSimulation = hasSimulation
    }
}

/// Ordered state snapshot evaluated by the innermost-first `Escape` ladder (`chrome.js` `KA.esc`, `Q-Peek.src.html`, `timeline.js`).
public struct EscapeStackSnapshot: Sendable, Hashable, Codable {
    public var hasTooltip: Bool
    public var hasOpenMenuOrContextMenu: Bool
    public var openPopoverId: String?
    public var hasConfirmationAlert: Bool
    public var isLocked: Bool
    public var hasOpenOrderReview: Bool
    public var openSheetId: String?
    public var openAuxiliaryWindowId: String?
    public var isTextInputFocused: Bool
    public var activeTransientToolId: String?
    public var isReplayPlaying: Bool
    public var isPeekMoreMenuOpen: Bool
    public var isPeekNewsArticleOpen: Bool
    public var isPeekOpen: Bool
    public var hasSelection: Bool

    public init(
        hasTooltip: Bool = false,
        hasOpenMenuOrContextMenu: Bool = false,
        openPopoverId: String? = nil,
        hasConfirmationAlert: Bool = false,
        isLocked: Bool = false,
        hasOpenOrderReview: Bool = false,
        openSheetId: String? = nil,
        openAuxiliaryWindowId: String? = nil,
        isTextInputFocused: Bool = false,
        activeTransientToolId: String? = nil,
        isReplayPlaying: Bool = false,
        isPeekMoreMenuOpen: Bool = false,
        isPeekNewsArticleOpen: Bool = false,
        isPeekOpen: Bool = false,
        hasSelection: Bool = false
    ) {
        self.hasTooltip = hasTooltip
        self.hasOpenMenuOrContextMenu = hasOpenMenuOrContextMenu
        self.openPopoverId = openPopoverId
        self.hasConfirmationAlert = hasConfirmationAlert
        self.isLocked = isLocked
        self.hasOpenOrderReview = hasOpenOrderReview
        self.openSheetId = openSheetId
        self.openAuxiliaryWindowId = openAuxiliaryWindowId
        self.isTextInputFocused = isTextInputFocused
        self.activeTransientToolId = activeTransientToolId
        self.isReplayPlaying = isReplayPlaying
        self.isPeekMoreMenuOpen = isPeekMoreMenuOpen
        self.isPeekNewsArticleOpen = isPeekNewsArticleOpen
        self.isPeekOpen = isPeekOpen
        self.hasSelection = hasSelection
    }
}

/// Exact single-rung action resolved when pressing `Escape` (`APP-KIT.md` §8, `chrome.js` `KA.esc`).
public enum EscapeOutcome: Sendable, Hashable, Codable {
    case dismissedTooltip
    case closedMenu
    case closedPopover(id: String)
    case cancelledAlert
    case blockedByLock
    case cancelledOrderReview
    case closedSheet(id: String)
    case closedAuxiliaryWindow(id: String)
    case blurredTextField
    case clearedTransientTool(id: String)
    case stoppedReplayPlayback
    case closedPeekMoreMenu
    case closedPeekNewsArticle
    case closedPeekPanel
    case clearedSelection
    case none

    public var wasHandled: Bool {
        switch self {
        case .none, .blockedByLock:
            return false
        default:
            return true
        }
    }
}

/// Result of routing a `KeyInputEvent` through `KeelStore` / `CommandRouter`.
public enum KeyDispatchOutcome: Sendable, Hashable {
    case executedCommand(CommandId)
    case handledEscape(EscapeOutcome)
    case handledByAlertDefault
    case handledByOrderReviewConfirm
    case handledByLock(LockKeyOutcome)
    case handledByTimeline
    case handledByPeek
    case yieldedToTextInput
    case ignored

    public var wasHandled: Bool {
        switch self {
        case .ignored, .yieldedToTextInput:
            return false
        case .handledEscape(let esc):
            return esc.wasHandled
        default:
            return true
        }
    }
}

// MARK: - CommandRouter (`KG.menus`, `KG.match`, `KG.find`, `KG.flat`, `KA.esc`)

/// Pure, deterministic menu model builder, keyboard-shortcut matcher, cheat-sheet generator, and `Escape` priority resolver (`GLASS-KIT.md` §6, `chrome.js`).
public enum CommandRouter: Sendable {
    /// Builds the menu bar (`Keel`, `File`, `Edit`, `View`, `Trade`, `Window`, `Help`, and `Simulate` with the simulated broker).
    public static func menus(
        for state: CommandMenuState,
        localizer: Localizer = .english
    ) -> [MenuSection] {
        let L = localizer

        func applyGuards(_ item: MenuCommandItem) -> MenuCommandItem {
            var enabled = item.isEnabled
            var reason = item.disabledReason
            let belongsToOrderForm = state.isOrderFormOpen && [.buy, .sell].contains(item.id)
            if state.isModalSheetOrAlertOpen && !item.id.isAllowedDuringModalSheetOrAlert && !belongsToOrderForm {
                enabled = false
            }
            if !state.tradeGate.isAllowed && item.id.isOrderGatedCommand {
                enabled = false
                reason = state.tradeGate.reason
            }
            if let sub = item.submenu {
                let mappedSub = sub.map { entry -> MenuEntry in
                    if case .item(let child) = entry {
                        return .item(applyGuards(child))
                    }
                    return entry
                }
                return MenuCommandItem(
                    id: item.id,
                    title: item.title,
                    shortcut: item.shortcut,
                    isChecked: item.isChecked,
                    isEnabled: enabled,
                    isSystemCommand: item.isSystemCommand,
                    isDestructive: item.isDestructive,
                    disabledReason: reason,
                    submenu: mappedSub
                )
            }
            return MenuCommandItem(
                id: item.id,
                title: item.title,
                shortcut: item.shortcut,
                isChecked: item.isChecked,
                isEnabled: enabled,
                isSystemCommand: item.isSystemCommand,
                isDestructive: item.isDestructive,
                disabledReason: reason
            )
        }

        func mapEntries(_ raw: [MenuEntry]) -> [MenuEntry] {
            raw.map { entry in
                if case .item(let item) = entry {
                    return .item(applyGuards(item))
                }
                return entry
            }
        }

        // While locked (`LOCK-SPEC.md`, `chrome.js` line 23): Keel keeps only Lock Keel and Quit Keel; all other menus are dimmed and empty.
        if state.isLocked {
            let lockedKeelEntries: [MenuEntry] = [
                .item(MenuCommandItem(
                    id: .lock,
                    title: L.string("menu.item.lock"),
                    shortcut: KeyShortcut(key: .letter("L"), modifiers: [.command]),
                    isEnabled: false
                )),
                .item(MenuCommandItem(
                    id: .quit,
                    title: L.string("menu.item.quit"),
                    shortcut: KeyShortcut(key: .letter("Q"), modifiers: [.command]),
                    isEnabled: true,
                    isSystemCommand: true
                ))
            ]
            return [
                MenuSection(id: .keel, title: L.string("menu.keel"), isEnabled: true, entries: lockedKeelEntries),
                MenuSection(id: .file, title: L.string("menu.file"), isEnabled: false, entries: []),
                MenuSection(id: .edit, title: L.string("menu.edit"), isEnabled: false, entries: []),
                MenuSection(id: .view, title: L.string("menu.view"), isEnabled: false, entries: []),
                MenuSection(id: .trade, title: L.string("menu.trade"), isEnabled: false, entries: []),
                MenuSection(id: .window, title: L.string("menu.window"), isEnabled: false, entries: []),
                MenuSection(id: .help, title: L.string("menu.help"), isEnabled: false, entries: [])
            ] + (state.hasSimulation ? [MenuSection(id: .simulate, title: L.string("menu.simulate"), isEnabled: false, entries: [])] : [])
        }

        let keelSection = MenuSection(
            id: .keel,
            title: L.string("menu.keel"),
            entries: mapEntries([
                .item(MenuCommandItem(id: .about, title: L.string("menu.item.about"))),
                .item(MenuCommandItem(id: .checkForUpdates, title: L.string("menu.item.checkForUpdates"))),
                .separator,
                .item(MenuCommandItem(
                    id: .settings,
                    title: L.string("menu.item.settings"),
                    shortcut: KeyShortcut(key: .comma, modifiers: [.command])
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .lock,
                    title: L.string("menu.item.lock"),
                    shortcut: KeyShortcut(key: .letter("L"), modifiers: [.command])
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .hide,
                    title: L.string("menu.item.hide"),
                    shortcut: KeyShortcut(key: .letter("H"), modifiers: [.command]),
                    isSystemCommand: true
                )),
                .item(MenuCommandItem(
                    id: .hideOthers,
                    title: L.string("menu.item.hideOthers"),
                    shortcut: KeyShortcut(key: .letter("H"), modifiers: [.option, .command]),
                    isSystemCommand: true
                )),
                .item(MenuCommandItem(
                    id: .showAll,
                    title: L.string("menu.item.showAll"),
                    isSystemCommand: true
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .quit,
                    title: L.string("menu.item.quit"),
                    shortcut: KeyShortcut(key: .letter("Q"), modifiers: [.command]),
                    isSystemCommand: true
                ))
            ])
        )

        // What belongs to a chart is dimmed on the pages without one.
        let showsChart = state.page == .trade || state.page == .charts
        let fileSection = MenuSection(
            id: .file,
            title: L.string("menu.file"),
            entries: mapEntries([
                .item(MenuCommandItem(
                    id: .search,
                    title: L.string("menu.item.search"),
                    shortcut: KeyShortcut(key: .letter("K"), modifiers: [.command])
                )),
                .item(MenuCommandItem(
                    id: .addSymbol,
                    title: L.string("menu.item.addSymbol"),
                    shortcut: KeyShortcut(key: .letter("A"))
                )),
                .separator,
                .item(MenuCommandItem(id: .newList, title: L.string("menu.item.newList"))),
                .item(MenuCommandItem(id: .manageLists, title: L.string("menu.item.manageLists"))),
                .separator,
                .item(MenuCommandItem(id: .popOut, title: L.string("menu.item.popOut"))),
                .item(MenuCommandItem(
                    id: .makeCard,
                    title: L.string("cards.menu"),
                    shortcut: KeyShortcut(key: .letter("K"), modifiers: [.shift, .command])
                )),
                .item(MenuCommandItem(id: .export, title: L.string("menu.item.exportForMac"))),
                .item(MenuCommandItem(id: .importFromMac, title: L.string("menu.item.importFromMac"))),
                .separator,
                .item(MenuCommandItem(
                    id: .closeWindow,
                    title: L.string("menu.item.closeWindow"),
                    shortcut: KeyShortcut(key: .letter("W"), modifiers: [.command]),
                    isSystemCommand: true
                ))
            ])
        )

        let undoTitle: String
        if let label = state.undoLabel, !label.isEmpty {
            undoTitle = L.format("menu.item.undoNamed", label)
        } else {
            undoTitle = L.string("menu.item.undo")
        }
        let redoTitle: String
        if let label = state.redoLabel, !label.isEmpty {
            redoTitle = L.format("menu.item.redoNamed", label)
        } else {
            redoTitle = L.string("menu.item.redo")
        }

        let editSection = MenuSection(
            id: .edit,
            title: L.string("menu.edit"),
            entries: mapEntries([
                .item(MenuCommandItem(
                    id: .undo,
                    title: undoTitle,
                    shortcut: KeyShortcut(key: .letter("Z"), modifiers: [.command]),
                    isEnabled: state.undoLabel != nil
                )),
                .item(MenuCommandItem(
                    id: .redo,
                    title: redoTitle,
                    shortcut: KeyShortcut(key: .letter("Z"), modifiers: [.shift, .command]),
                    isEnabled: state.redoLabel != nil
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .cut,
                    title: L.string("menu.item.cut"),
                    shortcut: KeyShortcut(key: .letter("X"), modifiers: [.command])
                )),
                .item(MenuCommandItem(
                    id: .copy,
                    title: L.string("menu.item.copy"),
                    shortcut: KeyShortcut(key: .letter("C"), modifiers: [.command]),
                    isEnabled: state.canCopySelection
                )),
                .item(MenuCommandItem(
                    id: .paste,
                    title: L.string("menu.item.paste"),
                    shortcut: KeyShortcut(key: .letter("V"), modifiers: [.command])
                )),
                .item(MenuCommandItem(
                    id: .selectAll,
                    title: L.string("menu.item.selectAll"),
                    shortcut: KeyShortcut(key: .letter("A"), modifiers: [.command])
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .find,
                    title: L.string("menu.item.find"),
                    shortcut: KeyShortcut(key: .letter("F"), modifiers: [.command])
                ))
            ])
        )

        let appearanceSubmenu: [MenuEntry] = [
            .item(MenuCommandItem(
                id: .themeAuto,
                title: L.string("menu.item.themeAuto"),
                isChecked: state.theme == .auto
            )),
            .item(MenuCommandItem(
                id: .themeLight,
                title: L.string("menu.item.themeLight"),
                isChecked: state.theme == .light
            )),
            .item(MenuCommandItem(
                id: .themeDark,
                title: L.string("menu.item.themeDark"),
                isChecked: state.theme == .dark
            )),
            .separator,
            .item(MenuCommandItem(
                id: .switchTheme,
                title: L.string(state.isResolvedLightAppearance ? "menu.item.switchToDark" : "menu.item.switchToLight"),
                shortcut: KeyShortcut(key: .letter("L"), modifiers: [.shift, .command])
            ))
        ]

        let hasListGalleryModes = (state.displayMode != nil)
        let noGallery = state.page == .history ? L.string("history.noGallery") : nil
        let viewSection = MenuSection(
            id: .view,
            title: L.string("menu.view"),
            entries: mapEntries([
                .item(MenuCommandItem(
                    id: .portfolio,
                    title: L.string("page.portfolio"),
                    shortcut: KeyShortcut(key: .digit(1), modifiers: [.command]),
                    isChecked: state.page == .portfolio
                )),
                .item(MenuCommandItem(
                    id: .trade,
                    title: L.string("page.trade"),
                    shortcut: KeyShortcut(key: .digit(2), modifiers: [.command]),
                    isChecked: state.page == .trade
                )),
                .item(MenuCommandItem(
                    id: .charts,
                    title: L.string("page.charts"),
                    shortcut: KeyShortcut(key: .digit(3), modifiers: [.command]),
                    isChecked: state.page == .charts
                )),
                .item(MenuCommandItem(
                    id: .history,
                    title: L.string("page.history"),
                    shortcut: KeyShortcut(key: .digit(4), modifiers: [.command]),
                    isChecked: state.page == .history
                )),
                .item(MenuCommandItem(
                    id: .notifications,
                    title: L.string("page.notifications"),
                    shortcut: KeyShortcut(key: .letter("N"), modifiers: [.shift, .command]),
                    isChecked: state.page == .notifications
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .asList,
                    title: L.string("menu.item.asList"),
                    shortcut: KeyShortcut(key: .digit(1), modifiers: [.option, .command]),
                    isChecked: state.displayMode == .list,
                    isEnabled: hasListGalleryModes,
                    disabledReason: noGallery
                )),
                .item(MenuCommandItem(
                    id: .asGallery,
                    title: L.string("menu.item.asGallery"),
                    shortcut: KeyShortcut(key: .digit(2), modifiers: [.option, .command]),
                    isChecked: state.displayMode == .gallery,
                    isEnabled: hasListGalleryModes,
                    disabledReason: noGallery
                )),
                .item(MenuCommandItem(
                    id: .quickLook,
                    title: L.string(state.isQuickLookOpen ? "menu.item.closeQuickLook" : "menu.item.quickLook"),
                    shortcut: KeyShortcut(key: .letter("Y"), modifiers: [.command]),
                    isEnabled: state.isQuickLookPossible
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .sidebar,
                    title: L.string(state.isSidebarVisible ? "menu.item.hideSidebar" : "menu.item.showSidebar"),
                    shortcut: KeyShortcut(key: .letter("S"), modifiers: [.control, .command])
                )),
                .item(MenuCommandItem(
                    id: .strip,
                    title: L.string(state.isMarketStripVisible ? "menu.item.hideMarketStrip" : "menu.item.showMarketStrip")
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .appearance,
                    title: L.string("menu.item.appearance"),
                    submenu: appearanceSubmenu
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .vap,
                    title: L.string("menu.item.volumeAtPrice"),
                    isChecked: state.showVolumeProfile,
                    isEnabled: showsChart
                )),
                .item(MenuCommandItem(
                    id: .ma,
                    title: L.string("menu.item.movingAverages"),
                    isChecked: state.showMovingAverages,
                    isEnabled: showsChart
                )),
                .item(MenuCommandItem(
                    id: .hollow,
                    title: L.string("menu.item.hollowRisingCandles"),
                    isChecked: state.hollowRisingCandles,
                    isEnabled: showsChart
                )),
                .item(MenuCommandItem(
                    id: .details,
                    title: L.string(state.areTradeDetailsVisible ? "menu.item.hideDetails" : "menu.item.showDetails"),
                    shortcut: KeyShortcut(key: .letter("Y"), modifiers: [.shift, .command]),
                    isEnabled: state.isTradeChartListActive
                )),
                .item(MenuCommandItem(
                    id: .timeline,
                    title: L.string(state.isReplayTimelineCollapsed ? "menu.item.expandTimeline" : "menu.item.collapseTimeline"),
                    shortcut: KeyShortcut(key: .letter("R"), modifiers: [.shift, .command]),
                    isEnabled: state.isTradeChartListActive
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .toolbar,
                    title: L.string(state.isToolbarVisible ? "menu.item.hideToolbar" : "menu.item.showToolbar"),
                    shortcut: KeyShortcut(key: .letter("T"), modifiers: [.option, .command])
                )),
                .item(MenuCommandItem(id: .customize, title: L.string("menu.item.customizeToolbar"), isEnabled: false)),
                .separator,
                .item(MenuCommandItem(
                    id: .fullScreen,
                    title: L.string(state.isFullScreen ? "menu.item.exitFullScreen" : "menu.item.enterFullScreen"),
                    shortcut: KeyShortcut(key: .letter("F"), modifiers: [.control, .command]),
                    isSystemCommand: true
                ))
            ])
        )

        let phraseBook = PhraseBook(localizer: L)
        let sym = state.tradeSymbol
        let indexWhy = state.isTradeSymbolTradable ? nil : phraseBook.indexNotTradable
        let alertWhy = state.canTradeSymbolCarryAlert ? nil : phraseBook.indexNoAlerts

        let tradeSection = MenuSection(
            id: .trade,
            title: L.string("menu.trade"),
            entries: mapEntries([
                .item(MenuCommandItem(
                    id: .buy,
                    title: L.format("menu.item.buySymbol", state.tradeOptionName ?? sym),
                    shortcut: KeyShortcut(key: .letter("B")),
                    isEnabled: state.isTradeSymbolTradable,
                    disabledReason: indexWhy
                )),
                .item(MenuCommandItem(
                    id: .sell,
                    title: L.format("menu.item.sellSymbol", state.tradeOptionName ?? sym),
                    shortcut: KeyShortcut(key: .letter("S")),
                    isEnabled: state.isTradeSymbolTradable,
                    disabledReason: indexWhy
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .stopTarget,
                    title: L.string(state.hasStopForPosition ? "menu.item.modifyStop" : "menu.item.addStop"),
                    isEnabled: state.hasPositionForSymbol && state.isTradeSymbolTradable
                )),
                .item(MenuCommandItem(
                    id: .closePos,
                    title: L.string("menu.item.closePosition"),
                    isEnabled: state.hasPositionForSymbol && state.isTradeSymbolTradable
                )),
                .item(MenuCommandItem(
                    id: .cancelAll,
                    title: L.string("menu.item.cancelAllOrders"),
                    isEnabled: state.hasWorkingOrders,
                    isDestructive: true
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .chain,
                    title: L.string("menu.item.optionChain"),
                    shortcut: KeyShortcut(key: .letter("O"), modifiers: [.command]),
                    isEnabled: state.isTradeSymbolTradable,
                    disabledReason: indexWhy
                )),
                .item(MenuCommandItem(id: .book, title: L.string("menu.item.depthAndTimeAndSales"))),
                .item(MenuCommandItem(
                    id: .whatIf,
                    title: L.string("menu.item.whatIf"),
                    isEnabled: !state.isReplaying,
                    disabledReason: state.isReplaying ? L.string("account.whatIfReplayBlocked") : nil
                )),
                .item(MenuCommandItem(
                    id: .alert,
                    title: L.string("menu.item.addAlert"),
                    shortcut: KeyShortcut(key: .letter("A"), modifiers: [.option, .command]),
                    isEnabled: state.canTradeSymbolCarryAlert,
                    disabledReason: alertWhy
                )),
                .separator,
                .item(MenuCommandItem(id: .replayDay, title: L.string("menu.item.replayDay"))),
                .item(MenuCommandItem(
                    id: .prevDay,
                    title: L.string("menu.item.previousTradingDay"),
                    shortcut: KeyShortcut(key: .arrowLeft, modifiers: [.option]),
                    isEnabled: showsChart
                )),
                .item(MenuCommandItem(
                    id: .nextDay,
                    title: L.string("menu.item.nextTradingDay"),
                    shortcut: KeyShortcut(key: .arrowRight, modifiers: [.option]),
                    isEnabled: state.isReplaying
                )),
                .item(MenuCommandItem(
                    id: .today,
                    title: L.string("menu.item.backToToday"),
                    isEnabled: state.isReplaying
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .reconnect,
                    title: L.string("menu.item.reconnect"),
                    isEnabled: !state.isConnected && !state.areServersAway && state.whyNoReconnect == nil,
                    disabledReason: state.whyNoReconnect
                ))
            ])
        )

        let windowSection = MenuSection(
            id: .window,
            title: L.string("menu.window"),
            entries: mapEntries([
                .item(MenuCommandItem(
                    id: .minimize,
                    title: L.string("menu.item.minimize"),
                    shortcut: KeyShortcut(key: .letter("M"), modifiers: [.command]),
                    isSystemCommand: true
                )),
                .item(MenuCommandItem(
                    id: .zoom,
                    title: L.string("menu.item.zoom"),
                    isSystemCommand: true
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .onTop,
                    title: L.string("menu.item.keepOnTop"),
                    isChecked: state.keepOnTop,
                    isEnabled: state.isPopOutWindow
                )),
                .item(MenuCommandItem(
                    id: .mainWin,
                    title: L.string("menu.item.backToMainWindow"),
                    isEnabled: state.hasAuxiliaryWindowOpen || state.isPopOutWindow
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .keelWin,
                    title: L.string("menu.item.keelWindow"),
                    isChecked: !state.hasAuxiliaryWindowOpen && !state.isPopOutWindow
                ))
            ])
        )

        let helpSection = MenuSection(
            id: .help,
            title: L.string("menu.help"),
            entries: mapEntries([
                .item(MenuCommandItem(
                    id: .shortcuts,
                    title: L.string("menu.item.keyboardShortcuts"),
                    shortcut: KeyShortcut(key: .questionMark)
                )),
                .item(MenuCommandItem(id: .noteProblem, title: L.string("menu.item.noteProblem")))
            ])
        )

        let simulateSection = MenuSection(
            id: .simulate,
            title: L.string("menu.simulate"),
            entries: mapEntries([
                .header(L.string("menu.header.liquidGlass")),
                .item(MenuCommandItem(
                    id: .gClear,
                    title: L.string("menu.item.glassClear"),
                    isChecked: state.glassLevel == .clear
                )),
                .item(MenuCommandItem(
                    id: .gDefault,
                    title: L.string("menu.item.glassDefault"),
                    isChecked: state.glassLevel == .default
                )),
                .item(MenuCommandItem(
                    id: .gTinted,
                    title: L.string("menu.item.glassTinted"),
                    isChecked: state.glassLevel == .tinted
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .reduced,
                    title: L.string("menu.item.reduceTransparency"),
                    isChecked: state.reduceTransparency
                )),
                .item(MenuCommandItem(
                    id: .contrast,
                    title: L.string("menu.item.increaseContrast"),
                    isChecked: state.increaseContrast
                )),
                .item(MenuCommandItem(
                    id: .borders,
                    title: L.string("menu.item.showBorders"),
                    isChecked: state.showBorders
                )),
                .item(MenuCommandItem(
                    id: .motion,
                    title: L.string("menu.item.reduceMotion"),
                    isChecked: state.reduceMotion
                )),
                .item(MenuCommandItem(
                    id: .inactive,
                    title: L.string("menu.item.inactiveWindow"),
                    isChecked: state.isWindowInactive
                )),
                .item(MenuCommandItem(
                    id: .udSwap,
                    title: L.string("menu.item.redUpGreenDown"),
                    isChecked: state.riseAndFallSwapped
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .connection,
                    title: L.string(state.isConnected ? "menu.item.loseConnection" : "menu.item.restoreConnection"),
                    shortcut: KeyShortcut(key: .letter("D"), modifiers: [.shift, .command])
                )),
                .item(MenuCommandItem(
                    id: .viewOnly,
                    title: L.string("menu.item.readOnlyAPI"),
                    isChecked: state.isReadOnlyAPI
                )),
                .item(MenuCommandItem(
                    id: .hold,
                    title: L.string("menu.item.holdPrices"),
                    isChecked: state.holdPrices
                )),
                .item(MenuCommandItem(
                    id: .tick,
                    title: L.string("menu.item.nextPriceTick")
                )),
                .separator,
                .item(MenuCommandItem(
                    id: .reset,
                    title: L.string("menu.item.resetDemo")
                ))
            ])
        )

        return [
            keelSection,
            fileSection,
            editSection,
            viewSection,
            tradeSection,
            windowSection,
            helpSection
        ] + (state.hasSimulation ? [simulateSection] : [])
    }

    /// Flattens every menu command item (including nested submenus) with its owning top-level `MenuSectionId` (`KG.flat`).
    public static func flatCommands(in menus: [MenuSection]) -> [(section: MenuSectionId, item: MenuCommandItem)] {
        var output: [(section: MenuSectionId, item: MenuCommandItem)] = []
        func collect(from entries: [MenuEntry], sectionId: MenuSectionId) {
            for entry in entries {
                if case .item(let item) = entry {
                    output.append((sectionId, item))
                    if let sub = item.submenu {
                        collect(from: sub, sectionId: sectionId)
                    }
                }
            }
        }
        for section in menus {
            collect(from: section.entries, sectionId: section.id)
        }
        return output
    }

    /// Finds a specific command item by `CommandId` anywhere in `menus` (`KG.find`).
    public static func find(_ id: CommandId, in menus: [MenuSection]) -> MenuCommandItem? {
        flatCommands(in: menus).first(where: { $0.item.id == id })?.item
    }

    /// Shortcut text for `id` read directly from `menus`, so the search panel cannot disagree with the menu bar.
    public static func shortcutDisplay(
        for id: CommandId,
        in menus: [MenuSection],
        localizer: Localizer = .english
    ) -> String? {
        find(id, in: menus)?.shortcut?.displayString(in: localizer)
    }

    /// Matches a keyboard event against all currently enabled, non-system menu shortcuts (`KG.match`).
    ///
    /// Guarantees the invariant of `GLASS-KIT.md` §2: `"the shortcut a menu shows is the shortcut that works"`.
    public static func match(_ event: KeyInputEvent, in menus: [MenuSection]) -> CommandId? {
        for (sectionId, item) in flatCommands(in: menus) {
            guard let section = menus.first(where: { $0.id == sectionId }), section.isEnabled else {
                continue
            }
            guard item.isActionableForShortcut, let shortcut = item.shortcut else {
                continue
            }
            if shortcut.matches(event) {
                return item.id
            }
        }
        return nil
    }

    /// Evaluates the single-step `Escape` priority stack from innermost transient surface to selection (`chrome.js` `KA.esc`, `Q-Peek.src.html`, `timeline.js`).
    public static func evaluateEscape(_ stack: EscapeStackSnapshot) -> EscapeOutcome {
        if stack.hasTooltip {
            return .dismissedTooltip
        }
        if stack.hasOpenMenuOrContextMenu {
            return .closedMenu
        }
        if let popId = stack.openPopoverId {
            return .closedPopover(id: popId)
        }
        if stack.hasConfirmationAlert {
            return .cancelledAlert
        }
        if stack.isLocked {
            return .blockedByLock
        }
        if stack.hasOpenOrderReview {
            return .cancelledOrderReview
        }
        if let sheetId = stack.openSheetId {
            return .closedSheet(id: sheetId)
        }
        if let auxId = stack.openAuxiliaryWindowId {
            return .closedAuxiliaryWindow(id: auxId)
        }
        if stack.isTextInputFocused {
            return .blurredTextField
        }
        if let toolId = stack.activeTransientToolId {
            return .clearedTransientTool(id: toolId)
        }
        if stack.isReplayPlaying {
            return .stoppedReplayPlayback
        }
        if stack.isPeekOpen && stack.isPeekMoreMenuOpen {
            return .closedPeekMoreMenu
        }
        if stack.isPeekOpen && stack.isPeekNewsArticleOpen {
            return .closedPeekNewsArticle
        }
        if stack.isPeekOpen {
            return .closedPeekPanel
        }
        if stack.hasSelection {
            return .clearedSelection
        }
        return .none
    }

    /// Generates the grouped `Help › Keyboard Shortcuts` (`?`) cheat-sheet sections from `menus` plus pointer/preview interactions (`KG.SHORTCUTS`).
    public static func shortcutCheatSheet(
        from menus: [MenuSection],
        localizer: Localizer = .english
    ) -> [ShortcutCheatSheetGroup] {
        func row(_ keys: String, _ text: String) -> ShortcutCheatSheetRow {
            ShortcutCheatSheetRow(keys: keys, actionDescription: localizer.string(text))
        }
        var groups: [ShortcutCheatSheetGroup] = []
        for section in menus where section.id != .simulate {
            var rows: [ShortcutCheatSheetRow] = []
            func appendRows(from entries: [MenuEntry]) {
                for entry in entries {
                    if case .item(let item) = entry {
                        if let shortcut = item.shortcut {
                            rows.append(
                                ShortcutCheatSheetRow(
                                    keys: shortcut.displayString(in: localizer),
                                    actionDescription: item.title
                                )
                            )
                        }
                        if let sub = item.submenu {
                            appendRows(from: sub)
                        }
                    }
                }
            }
            appendRows(from: section.entries)
            if !rows.isEmpty {
                groups.append(ShortcutCheatSheetGroup(title: section.title, rows: rows))
            }
            // After Edit, where the first column has room: with the keys of the lists the last column is taller than the window.
            if section.id == .edit {
                groups.append(ShortcutCheatSheetGroup(title: localizer.string("shortcuts.group.search"), rows: [
                    row("\u{2191} \u{2193}", "shortcuts.search.move"),
                    row("\u{23CE}", "shortcuts.search.open")
                ]))
            }
        }

        groups.append(
            ShortcutCheatSheetGroup(
                title: localizer.string("shortcuts.group.pointer"),
                rows: [
                    ShortcutCheatSheetRow(
                        keys: localizer.string("shortcuts.key.doubleClick"), actionDescription: localizer.string("shortcuts.pointer.doubleClick")
                    ),
                    ShortcutCheatSheetRow(
                        keys: localizer.string("shortcuts.key.rightClick"), actionDescription: localizer.string("shortcuts.pointer.rightClick")
                    ),
                    ShortcutCheatSheetRow(keys: localizer.string("shortcuts.key.drag"), actionDescription: localizer.string("shortcuts.pointer.drag")),
                    ShortcutCheatSheetRow(keys: localizer.string("shortcuts.key.space"), actionDescription: localizer.string("shortcuts.pointer.space")),
                    row("\u{2190} \u{2192}", "shortcuts.pointer.stepReplay"),
                    row("\u{21E7}\u{2190} \u{21E7}\u{2192}", "shortcuts.pointer.stepReplayHour"),
                    row("Esc", "shortcuts.pointer.escape")
                ]
            )
        )
        groups.append(ShortcutCheatSheetGroup(title: localizer.string("shortcuts.group.lists"), rows: [
            row("\u{2191} \u{2193}", "shortcuts.lists.move"),
            row("\u{2190} \u{2192}", "shortcuts.lists.step"),
            row("\u{23CE}", "shortcuts.lists.open"),
            row(localizer.string("shortcuts.key.space"), "shortcuts.lists.quickLook"),
            row("\u{2325}\u{2191} \u{2325}\u{2193}", "shortcuts.pointer.reorder"),
            row("\u{232B}", "shortcuts.lists.remove")
        ]))
        groups.append(ShortcutCheatSheetGroup(title: localizer.string("shortcuts.group.orderTicket"), rows: [
            row("\u{23CE}", "shortcuts.ticket.review")
        ]))
        groups.append(ShortcutCheatSheetGroup(title: localizer.string("shortcuts.group.chain"), rows: [
            row("\u{2190} \u{2192}", "shortcuts.chain.expiration")
        ]))
        groups.append(ShortcutCheatSheetGroup(title: localizer.string("page.charts"), rows: [
            row("\u{2190} \u{2192} \u{2191} \u{2193}", "shortcuts.charts.lens")
        ]))
        groups.append(ShortcutCheatSheetGroup(title: localizer.string("shortcuts.group.notifications"), rows: [
            row("\u{2191} \u{2193}", "shortcuts.notifications.move"),
            row("\u{23CE}", "shortcuts.notifications.main"),
            row("U", "shortcuts.notifications.read"),
            row("\u{232B}", "shortcuts.notifications.delete")
        ]))
        return groups
    }
}
