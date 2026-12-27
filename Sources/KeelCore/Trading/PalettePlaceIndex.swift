import Foundation
import KeelDomain
import KeelStorage

/// Where a non-symbol row of the toolbar search goes (`SEARCH.md` §2, `A163`).
///
/// The search goes to places and does nothing: there is no case for an order, a cancel, a lock, a connection action or any
/// setting mutation.
public enum PalettePlace: Sendable, Hashable {
    case page(WorkspacePageId)
    case portfolioTab(PortfolioTabId)
    case keyboardShortcuts
    case settings
    case settingsPane(SettingsPane)
    case setting(pane: SettingsPane, targetId: String)
}

/// One indexed destination (page, Portfolio tab, auxiliary window, Settings pane or single setting) ready for matching in both languages.
public struct PaletteIndexedPlace: Sendable, Hashable, Identifiable {
    public enum Category: Sendable, Hashable {
        /// Pages, Portfolio tabs, Notifications, Keyboard Shortcuts and Settings (`Go To`).
        case place
        /// Settings panes and individual settings (`Settings` / `More Settings`).
        case setting
    }

    public let id: String
    public let place: PalettePlace
    public let category: Category
    /// 0 = top-level page / shortcuts / settings, 1 = Portfolio tab, 2 = Settings pane, 3 = single setting.
    public let kindRank: Int
    /// Primary display name in the active interface language.
    public let title: String
    /// Full display name when `title` is a short search name; `nil` otherwise.
    public let fullTitle: String?
    /// Muted path behind `title` (`"Portfolio"`, `"Settings › General"`), or `nil`.
    public let subtitle: String?
    /// Shortcut from the menu bar table (`"⌘1"`, `"⇧⌘N"`, `"?"`, `"⌘,"`), or `nil`.
    public let shortcutText: String?
    /// Shown under `Go To` when the search field is empty (`Portfolio`, `Trade`, `Charts`, `History`, `Settings`).
    public let isInEmptyGoTo: Bool
    /// Lowercased English and Chinese names (display + full) matched in tier 2 (and inside-word tier 4).
    public let searchNames: [String]
    /// Lowercased English and Chinese extra words from the small hand-kept table, matched in tier 4.
    public let extraWords: [String]
    /// Stable tie-break order matching the UI order of pages, panes and rows.
    public let orderIndex: Int

    public init(
        id: String,
        place: PalettePlace,
        category: Category,
        kindRank: Int,
        title: String,
        fullTitle: String? = nil,
        subtitle: String? = nil,
        shortcutText: String? = nil,
        isInEmptyGoTo: Bool = false,
        searchNames: [String],
        extraWords: [String] = [],
        orderIndex: Int
    ) {
        self.id = id
        self.place = place
        self.category = category
        self.kindRank = kindRank
        self.title = title
        self.fullTitle = fullTitle
        self.subtitle = subtitle
        self.shortcutText = shortcutText
        self.isInEmptyGoTo = isInEmptyGoTo
        self.searchNames = searchNames
        self.extraWords = extraWords
        self.orderIndex = orderIndex
    }
}

/// Builds the search index of pages, tabs, auxiliary windows and settings (`SEARCH.md` §2, `A163`).
///
/// Settings are read directly from `SettingsViewModel.indexSections(for:store:localizer:)` — the same code that draws
/// every pane — without opening Settings, counting candles/logs, or talking to the Gateway. Only two small hand-kept
/// tables stand here: `shortNameKeys` (for the few rows whose name does not fit beside their pane at 420 pt or carries
/// live budget numbers) and `extraWordKeysForPanes` / `extraWordKeysForRows` (extra words in English and Chinese).
public enum PalettePlaceIndex {
    /// Small hand-kept table of short search names (target id -> `Localizable.strings` key).
    /// Every row still matches by its full name too.
    public static let shortNameKeys: [String: String] = [
        "review.always": "palette.short.review.always",
        "notify.margin": "palette.short.notify.margin",
        "alerts.locked": "palette.short.alerts.locked",
        "alerts.missed": "palette.short.alerts.missed",
        "macOS.send": "palette.short.macOS.send",
        "macOS.hideBalances": "palette.short.macOS.hideBalances",
        "aboutLock.text": "palette.short.aboutLock.text",
        "budget.lines": "palette.short.budget.lines",
        "budget.depth": "palette.short.budget.depth",
        "budget.ticks": "palette.short.budget.ticks",
        "budget.scanners": "palette.short.budget.scanners",
        "budget.history": "palette.short.budget.history"
    ]

    /// Small hand-kept table of extra search words for Settings panes (pane -> `Localizable.strings` key).
    public static let extraWordKeysForPanes: [SettingsPane: String] = [
        .notifications: "palette.extra.pane.notifications",
        .privacyAndSecurity: "palette.extra.pane.privacy",
        .connection: "palette.extra.pane.connection",
        .dataBudget: "palette.extra.pane.budget",
        .about: "palette.extra.pane.about"
    ]

    /// Small hand-kept table of extra search words for individual Settings rows (target id -> `Localizable.strings` key).
    public static let extraWordKeysForRows: [String: String] = [
        "theme": "palette.extra.theme",
        "language": "palette.extra.language",
        "timeZone": "palette.extra.timeZone",
        "timeFormat": "palette.extra.timeFormat",
        "candles": "palette.extra.candles",
        "riseFall": "palette.extra.riseFall",
        "strip.symbols": "palette.extra.strip.symbols",
        "mac.export": "palette.extra.mac.export",
        "mac.import": "palette.extra.mac.import",
        "hours": "palette.extra.hours",
        "risk": "palette.extra.risk",
        "tif": "palette.extra.tif",
        "bracket.attach": "palette.extra.bracket.attach",
        "notify": "palette.extra.notify",
        "alerts.quiet": "palette.extra.alerts.quiet",
        "alerts.focus": "palette.extra.alerts.focus",
        "unlock.with": "palette.extra.unlock.with",
        "pin": "palette.extra.pin",
        "autoLock": "palette.extra.autoLock",
        "lockSound": "palette.extra.lockSound",
        "lockStocks": "palette.extra.lockStocks",
        "gateway.host": "palette.extra.gateway.host",
        "gateway.port": "palette.extra.gateway.port",
        "market.viewOnly": "palette.extra.market.viewOnly",
        "candles.size": "palette.extra.candles.size",
        "log": "palette.extra.log"
    ]

    /// Builds the full index (pages, tabs, shortcuts, Settings, all 6 panes and all visible settings rows) from `store`.
    @MainActor
    public static func build(store: KeelStore) -> [PaletteIndexedPlace] {
        let localizer = store.localizer
        let menus = store.isLocked
            ? CommandRouter.menus(for: CommandMenuState(), localizer: localizer)
            : store.menus()
        var entries: [PaletteIndexedPlace] = []
        var seenIds = Set<String>()
        func appendUnique(_ entry: PaletteIndexedPlace) {
            guard seenIds.insert(entry.id).inserted else { return }
            entries.append(entry)
        }
        for entry in topLevelPlaces(localizer: localizer, menus: menus) {
            appendUnique(entry)
        }
        var order = entries.count

        let en = Localizer(language: .english)
        let zh = Localizer(language: .simplifiedChinese)
        let activePB = PhraseBook(localizer: localizer)
        let enPB = PhraseBook(localizer: en)
        let zhPB = PhraseBook(localizer: zh)
        let settingsWord = localizer.string("window.settings")

        for pane in SettingsPane.allCases {
            let activePaneTitle = activePB.settingsPaneTitle(pane)
            let enPaneTitle = enPB.settingsPaneTitle(pane)
            let zhPaneTitle = zhPB.settingsPaneTitle(pane)
            let panePath = localizer.format("palette.settingsPath", settingsWord, activePaneTitle)
            let paneExtra = extraWords(forKey: extraWordKeysForPanes[pane], en: en, zh: zh)

            appendUnique(PaletteIndexedPlace(
                id: "place-pane-\(pane.rawValue)",
                place: .settingsPane(pane),
                category: .setting,
                kindRank: 2,
                title: panePath,
                subtitle: nil,
                shortcutText: nil,
                isInEmptyGoTo: false,
                searchNames: normalizedNames([enPaneTitle, zhPaneTitle]),
                extraWords: paneExtra,
                orderIndex: order
            ))
            order = entries.count

            let enSections = SettingsViewModel.indexSections(for: pane, store: store, localizer: en)
            let zhSections = SettingsViewModel.indexSections(for: pane, store: store, localizer: zh)
            let enItems = extractRows(from: enSections)
            let zhById = Dictionary(extractRows(from: zhSections).map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })

            for item in enItems {
                let enFull = item.label
                let zhFull = zhById[item.id] ?? enFull
                let displayEn: String
                let displayZh: String
                let fullTitle: String?
                if let shortKey = shortNameKeys[item.id] {
                    displayEn = en.string(shortKey)
                    displayZh = zh.string(shortKey)
                    let activeFull = localizer.language == .english ? enFull : zhFull
                    let activeShort = localizer.language == .english ? displayEn : displayZh
                    fullTitle = activeFull != activeShort ? activeFull : nil
                } else {
                    displayEn = enFull
                    displayZh = zhFull
                    fullTitle = nil
                }
                let title = localizer.language == .english ? displayEn : displayZh
                appendUnique(PaletteIndexedPlace(
                    id: "place-setting-\(pane.rawValue)-\(item.id)",
                    place: .setting(pane: pane, targetId: item.id),
                    category: .setting,
                    kindRank: 3,
                    title: title,
                    fullTitle: fullTitle,
                    subtitle: panePath,
                    shortcutText: nil,
                    isInEmptyGoTo: false,
                    searchNames: normalizedNames([displayEn, enFull, displayZh, zhFull]),
                    extraWords: extraWords(forKey: extraWordKeysForRows[item.id], en: en, zh: zh),
                    orderIndex: order
                ))
                order = entries.count
            }
        }
        return entries
    }

    /// Lightweight index of top-level places and Settings panes for standalone tests that construct `PaletteEnvironment` without a `KeelStore`.
    public static func staticPlaces(localizer: Localizer = .english) -> [PaletteIndexedPlace] {
        let menus = CommandRouter.menus(for: CommandMenuState(), localizer: localizer)
        var entries = topLevelPlaces(localizer: localizer, menus: menus)
        var order = entries.count

        let en = Localizer(language: .english)
        let zh = Localizer(language: .simplifiedChinese)
        let activePB = PhraseBook(localizer: localizer)
        let enPB = PhraseBook(localizer: en)
        let zhPB = PhraseBook(localizer: zh)
        let settingsWord = localizer.string("window.settings")

        for pane in SettingsPane.allCases {
            let activePaneTitle = activePB.settingsPaneTitle(pane)
            let panePath = localizer.format("palette.settingsPath", settingsWord, activePaneTitle)
            entries.append(PaletteIndexedPlace(
                id: "place-pane-\(pane.rawValue)",
                place: .settingsPane(pane),
                category: .setting,
                kindRank: 2,
                title: panePath,
                searchNames: normalizedNames([enPB.settingsPaneTitle(pane), zhPB.settingsPaneTitle(pane)]),
                extraWords: extraWords(forKey: extraWordKeysForPanes[pane], en: en, zh: zh),
                orderIndex: order
            ))
            order += 1
        }
        return entries
    }

    // MARK: - Helpers

    private static func topLevelPlaces(localizer: Localizer, menus: [MenuSection]) -> [PaletteIndexedPlace] {
        let en = Localizer(language: .english)
        let zh = Localizer(language: .simplifiedChinese)
        let activePB = PhraseBook(localizer: localizer)
        let enPB = PhraseBook(localizer: en)
        let zhPB = PhraseBook(localizer: zh)

        func shortcut(_ command: CommandId) -> String? {
            CommandRouter.shortcutDisplay(for: command, in: menus, localizer: localizer)
        }

        var list: [PaletteIndexedPlace] = []
        var order = 0
        func add(
            id: String,
            place: PalettePlace,
            kindRank: Int,
            title: String,
            subtitle: String? = nil,
            shortcutText: String? = nil,
            isInEmptyGoTo: Bool = false,
            enName: String,
            zhName: String
        ) {
            list.append(PaletteIndexedPlace(
                id: id,
                place: place,
                category: .place,
                kindRank: kindRank,
                title: title,
                subtitle: subtitle,
                shortcutText: shortcutText,
                isInEmptyGoTo: isInEmptyGoTo,
                searchNames: normalizedNames([enName, zhName]),
                extraWords: [],
                orderIndex: order
            ))
            order += 1
        }

        // Main pages (in sidebar & empty Go To order)
        let mainPages: [(WorkspacePageId, CommandId)] = [
            (.portfolio, .portfolio),
            (.trade, .trade),
            (.charts, .charts),
            (.history, .history)
        ]
        for (page, command) in mainPages {
            add(
                id: "place-page-\(page.rawValue)",
                place: .page(page),
                kindRank: 0,
                title: activePB.pageTitle(page),
                shortcutText: shortcut(command),
                isInEmptyGoTo: true,
                enName: enPB.pageTitle(page),
                zhName: zhPB.pageTitle(page)
            )
        }

        // Settings (5th item of empty Go To)
        add(
            id: "place-settings",
            place: .settings,
            kindRank: 0,
            title: localizer.string("window.settings"),
            shortcutText: shortcut(.settings),
            isInEmptyGoTo: true,
            enName: en.string("window.settings"),
            zhName: zh.string("window.settings")
        )

        // Portfolio tabs
        let portfolioName = activePB.pageTitle(.portfolio)
        let tabs: [(PortfolioTabId, String)] = [
            (.positions, "portfolio.tab.positions"),
            (.orders, "portfolio.tab.orders"),
            (.filled, "portfolio.tab.filled"),
            (.cancelled, "portfolio.tab.cancelled")
        ]
        for (tab, key) in tabs {
            add(
                id: "place-tab-\(tab.rawValue)",
                place: .portfolioTab(tab),
                kindRank: 1,
                title: localizer.string(key),
                subtitle: portfolioName,
                enName: en.string(key),
                zhName: zh.string(key)
            )
        }

        // Notifications page & Keyboard Shortcuts window
        add(
            id: "place-page-\(WorkspacePageId.notifications.rawValue)",
            place: .page(.notifications),
            kindRank: 0,
            title: activePB.pageTitle(.notifications),
            shortcutText: shortcut(.notifications),
            enName: enPB.pageTitle(.notifications),
            zhName: zhPB.pageTitle(.notifications)
        )
        add(
            id: "place-shortcuts",
            place: .keyboardShortcuts,
            kindRank: 0,
            title: localizer.string("menu.item.keyboardShortcuts"),
            shortcutText: shortcut(.shortcuts),
            enName: en.string("menu.item.keyboardShortcuts"),
            zhName: zh.string("menu.item.keyboardShortcuts")
        )

        return list
    }

    /// Reads the visible setting items from `sections` (no group titles of `.rows`, no help texts, no choice values).
    public static func extractRows(from sections: [SettingsSection]) -> [(id: String, label: String)] {
        var result: [(id: String, label: String)] = []
        for section in sections {
            switch section.content {
            case .rows(let rows):
                for row in rows {
                    result.append((id: row.id, label: row.label))
                }
            case .appearance:
                result.append((id: section.id, label: section.title))
            case .marketStrip:
                result.append((id: section.id, label: section.title))
            case .lockScreenStocks:
                result.append((id: section.id, label: section.title))
            case .notificationMatrix(_, let rows):
                result.append((id: section.id, label: section.title))
                for matrixRow in rows {
                    result.append((id: "notify.\(matrixRow.id.rawValue)", label: matrixRow.title))
                }
            case .about:
                break
            }
        }
        return result
    }

    private static func normalizedNames(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in raw {
            let clean = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !clean.isEmpty, seen.insert(clean).inserted {
                out.append(clean)
            }
        }
        return out
    }

    private static func extraWords(forKey key: String?, en: Localizer, zh: Localizer) -> [String] {
        guard let key else { return [] }
        var seen = Set<String>()
        var out: [String] = []
        for loc in [en, zh] {
            for piece in loc.string(key).split(whereSeparator: { $0 == "," || $0 == "\u{FF0C}" }) {
                let clean = piece.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !clean.isEmpty, seen.insert(clean).inserted {
                    out.append(clean)
                }
            }
        }
        return out
    }
}
