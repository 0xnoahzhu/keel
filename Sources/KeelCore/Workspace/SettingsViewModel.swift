import Foundation
import KeelDomain
import KeelStorage

// MARK: - Changes

/// One setting of the six panes with its new value. `KeelStore.changeSetting` writes it at once and leaves a note with Undo.
public enum SettingChange: Sendable, Hashable {
    case theme(AppearanceThemeChoice)
    case launchPage(LaunchPageChoice)
    case language(AppLanguageChoice)
    case timeZone(TimeZoneChoice)
    case timeFormat(TimeFormatChoice)
    case candles(CandleStyleChoice)
    case riseAndFall(RiseAndFallColorChoice)
    case showMarketStrip(Bool)
    case showMiniChart(Bool)
    case tradingHours(TradingHoursChoice)
    case quantityMode(OrderSizeMode)
    case riskPerTrade(Double)
    case timeInForce(TimeInForce)
    case orderWording(OrderWordingChoice)
    case attachBracket(Bool)
    case stopDistance(String)
    case targetDistance(String)
    case stopType(BracketStopTypeChoice)
    case macOSNotifications(Bool)
    case channels(NotificationPreferenceKind, NotificationChannelFlags)
    case alerts(AlertEngineConfiguration)
    case unlockMethod(UnlockMethodChoice)
    case autoLock(AutoLockTimeoutChoice)
    case lockSound(Bool)
    case hideBalances(Bool)
    // A94
    case autoReconnect(Bool)
    // H02: Keel's own switch; it stands in `config/gateway.json`.
    case viewOnly(Bool)
}

// MARK: - Presentation Values

/// One choice of a segmented control or a pop-up.
public struct SettingsOption: Sendable, Hashable {
    public let title: String
    public let isSelected: Bool
    public let change: SettingChange
    /// Optional right-aligned muted label in a pop-up menu (e.g. `"UTC+8"` in Time zone).
    public let trailing: String?

    public init(title: String, isSelected: Bool, change: SettingChange, trailing: String? = nil) {
        self.title = title
        self.isSelected = isSelected
        self.change = change
        self.trailing = trailing
    }
}

public struct SettingsToggle: Sendable, Hashable {
    public let isOn: Bool
    /// What a click changes, or `nil` for a switch that only shows a state.
    public let change: SettingChange?
    /// Why the switch is dimmed.
    public let offReason: String?
}

/// The settings that are typed.
public enum SettingsField: String, Sendable, Hashable, CaseIterable {
    case riskPerTrade
    case stopDistance
    case targetDistance
    // H02
    case gatewayHost
    case gatewayPort
    case gatewayClientId

    /// The address of the Gateway: nobody else sees it, in a picture either.
    public var isPrivate: Bool { self == .gatewayHost || self == .gatewayPort }

    public var isOfGateway: Bool { isPrivate || self == .gatewayClientId }
}

public struct SettingsFieldState: Sendable, Hashable {
    public let field: SettingsField
    public let text: String
    public let isValid: Bool
}

public struct SettingsMeter: Sendable, Hashable {
    /// Filled part of the bar, 0 to 1.
    public let fraction: Double
    public let band: DataBudgetLevelBand
}

public enum SettingsCommand: String, Sendable, Hashable {
    case changePIN
    case clearCandles
    case exportForMac
    case importFromMac
    case showLog
    /// Connects to what stands in the fields of the address (`A112`, `A120`).
    case connect
}

public struct SettingsButton: Sendable, Hashable {
    /// The state left of the button, such as `Set · six characters`.
    public let text: String
    public let title: String
    public let command: SettingsCommand
    public let offReason: String?
}

public enum SettingsControl: Sendable, Hashable {
    case segments([SettingsOption])
    case popUp([SettingsOption])
    case toggle(SettingsToggle)
    case field(SettingsFieldState)
    /// A value that is read, not set here.
    case info(String)
    case meter(SettingsMeter)
    case button(SettingsButton)
    /// A sentence on a line of its own.
    case statement
    /// Where the connection stands, and `Connect`.
    case connection(SettingsConnection)
}

/// The one line of the connection (`A120`): at its left the state, at its right `Connect`, or that it stands.
public struct SettingsConnection: Sendable, Hashable {
    /// What IB Gateway is signed in to; nil while the line is a sentence.
    public let login: SettingsLogin?
    /// "Connected" beside the green dot; nil while there is the button.
    public let connectedText: String?
    public let connectTitle: String
    /// Why `Connect` is dimmed.
    public let offReason: String?
    /// The help names the address: a picture that somebody else may see leaves it out.
    public let isHelpPrivate: Bool
}

/// The tag and the numbers that stand after "Signed in to" (`design/r13/ACCOUNT.md`).
public struct SettingsLogin: Sendable, Hashable {
    /// PAPER or LIVE.
    public let modeText: String
    public let isLive: Bool
    public let numbers: String
}

public struct SettingsRow: Sendable, Hashable, Identifiable {
    public let id: String
    public let label: String
    public let help: String?
    public let control: SettingsControl
    /// The help that stood here before and comes back: its height stays, so that nothing below moves meanwhile.
    public var roomFor: String?
    /// What an empty field shows.
    public var placeholder = ""
}

/// One chip of the market strip's symbols.
public struct MarketStripChip: Sendable, Hashable, Identifiable {
    public var id: String { symbol }
    public let symbol: String
    public let accessibilityLabel: String
    public let removeTooltip: String
    /// The chip that Tab reaches.
    public let isTabStop: Bool
    public let isLifted: Bool
}

/// The box with the market strip's symbols: chips to drag, and a button that opens the search for one more.
public struct MarketStripEditor: Sendable, Hashable {
    public let countText: String
    public let hint: String
    public let chips: [MarketStripChip]
    public let addTitle: String
    /// Why `Add…` is dimmed.
    public let addOffReason: String?
    /// The search stands open below the button.
    public let isSearchOpen: Bool
}

public enum NotificationChannel: String, Sendable, Hashable, CaseIterable {
    case inKeel
    case macOS
    case sound
}

public struct NotificationMatrixCell: Sendable, Hashable {
    public let channel: NotificationChannel
    public let isOn: Bool
    public let change: SettingChange?
    public let offReason: String?
    public let accessibilityLabel: String
}

public struct NotificationMatrixRow: Sendable, Hashable, Identifiable {
    public let id: NotificationPreferenceKind
    public let title: String
    public let cells: [NotificationMatrixCell]
}

public enum SettingsSectionContent: Sendable, Hashable {
    case rows([SettingsRow])
    /// The three pictures Auto, Light and Dark.
    case appearance([SettingsOption], help: String)
    case marketStrip(MarketStripEditor)
    case notificationMatrix(columns: [String], rows: [NotificationMatrixRow])
    /// Drawn from `SettingsViewModel.lockStocks`.
    case lockScreenStocks
    /// The `About` pane with version, update status, release highlights, GitHub link, and copyright (`A192`).
    case about(AboutPagePresentation)
}

public struct SettingsSection: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let content: SettingsSectionContent
}

public struct SettingsPaneRow: Sendable, Hashable, Identifiable {
    public let id: SettingsPane
    public let title: String
    public let isSelected: Bool
}

/// The question and the form of `Change PIN…`. The typed PINs stay in the secure fields and are only passed on.
public struct PINChangeForm: Sendable, Hashable {
    public let title: String
    public let explanation: String
    /// False for the first PIN.
    public let asksCurrentPIN: Bool
    public let currentTitle: String
    public let newTitle: String
    public let repeatTitle: String
    public let submitTitle: String
    public let cancelTitle: String
    public var message: String?
    /// The last try had the wrong current PIN: the keyboard goes back to it.
    public internal(set) var isCurrentPINWrong = false
}

/// Where the keyboard goes after a key in the market strip's symbols.
public enum MarketStripKeyOutcome: Sendable, Hashable {
    case ignored
    case focusChip(String)
    case focusAdd
}

// MARK: - Dragging the Market Strip's Chips

/// Places the chips of the market strip in lines and finds where a dragged chip would land.
public struct MarketStripChipLayout: Sendable, Hashable {
    public static let gap: Double = 6
    /// A chip let go this far outside its box goes back to its place.
    public static let releaseMargin: Double = 48

    public let widths: [Double]
    public let height: Double
    public let availableWidth: Double

    public init(widths: [Double], height: Double, availableWidth: Double) {
        self.widths = widths
        self.height = height
        self.availableWidth = availableWidth
    }

    /// The leading top corner of each chip, by its index in `widths`, when the chips stand in `order`.
    public func positions(order: [Int]) -> [ChartPoint] {
        var places = Array(repeating: ChartPoint(x: 0, y: 0), count: widths.count)
        var x = 0.0
        var line = 0
        for index in order {
            if x > 0, x + widths[index] > availableWidth + 0.5 {
                x = 0
                line += 1
            }
            places[index] = ChartPoint(x: x, y: Double(line) * (height + Self.gap))
            x += widths[index] + Self.gap
        }
        return places
    }

    static func order(count: Int, moving from: Int, to: Int) -> [Int] {
        var order = Array(0..<count)
        order.insert(order.remove(at: from), at: to)
        return order
    }

    /// The place nearest to the chip `from` after it was dragged by `dx`, `dy`. A line above or below counts more than a step aside.
    public func target(from: Int, dx: Double, dy: Double) -> Int {
        guard widths.indices.contains(from) else { return from }
        let start = positions(order: Array(widths.indices))[from]
        var best = (index: from, distance: Double.infinity)
        for candidate in widths.indices {
            let place = positions(order: Self.order(count: widths.count, moving: from, to: candidate))[from]
            let distance = hypot(start.x + dx - place.x, (start.y + dy - place.y) * 1.5)
            if distance < best.distance {
                best = (candidate, distance)
            }
        }
        return best.index
    }

    /// How far each chip moves aside while the chip `from` is held over the place `to`.
    public func offsets(from: Int, to: Int) -> [ChartPoint] {
        let base = positions(order: Array(widths.indices))
        let next = positions(order: Self.order(count: widths.count, moving: from, to: to))
        return zip(base, next).map { ChartPoint(x: $1.x - $0.x, y: $1.y - $0.y) }
    }

    /// True while the pointer is so far outside the box that letting go puts the chip back.
    public static func isOutside(pointer: ChartPoint, box: ChartBox) -> Bool {
        pointer.x < box.minX - releaseMargin || pointer.x > box.maxX + releaseMargin
            || pointer.y < box.minY - releaseMargin || pointer.y > box.maxY + releaseMargin
    }
}

public struct MarketStripDrag: Sendable, Hashable {
    public let from: Int
    public let to: Int
    /// Letting go now puts the chip back.
    public let isOutside: Bool
}

/// Runs only the last of a row of searches: each new one starts the wait again.
@MainActor
final class DelayedSearch {
    private var task: Task<Void, Never>?

    func start(after delay: Duration, clock: any KeelClock, _ search: @escaping @MainActor () async -> Void) {
        task?.cancel()
        task = Task {
            try? await clock.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await search()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    deinit {
        task?.cancel()
    }
}

// MARK: - Settings Window

/// State and presentation of the Settings window: six panes of groups and rows (`FEATURE-SPEC.md` §1 and §8, `settings.js`).
///
/// Every control writes one setting at once and leaves a note with Undo; there is no Save button.
@MainActor
public final class SettingsViewModel {
    public static let width: Double = 720
    public static let height: Double = 520
    public static let windowId = "settings"
    /// The keyboard is in `Host` when the pane opens (`A112`).
    public static let gatewayHostFocusTarget = "gateway.host"
    static let searchDelay: Duration = .milliseconds(LockSymbolList.searchDebounceMilliseconds)

    public let store: KeelStore
    /// The group `Lock Screen Stocks` with its list and its search.
    public let lockStocks: LockStocksViewModel
    public var onChange: (@MainActor () -> Void)?

    /// The search behind `Add…` of the market strip.
    public private(set) lazy var stripSearch = makeStripSearch()
    public private(set) var stripDrag: MarketStripDrag?
    public private(set) var focusedStripSymbol: String?
    public private(set) var pinForm: PINChangeForm?

    private var drafts: [SettingsField: String] = [:]
    private var hasWalkedHere = false
    /// The bytes of the kept candles, and when they were counted.
    private var candleSize: Int?
    private var candleSizeAsked: Date?
    /// The account the risk per trade is being typed for. After a change of the account the text is of nobody (`A49`).
    private var riskDraftAccount: AccountNumber?

    private func draft(_ field: SettingsField) -> String? {
        field == .riskPerTrade && riskDraftAccount != store.shownAccount ? nil : drafts[field]
    }
    /// What `logs/` holds, and when it was counted (`A52`).
    private var logUsage: LogUsage?
    private var logUsageAsked: Date?
    /// Shows a folder in Finder. The window sets it.
    public var showFolder: (URL) -> Bool = { _ in false }

    private let overrideLocalizer: Localizer?
    private let measureDiskOnRead: Bool

    public convenience init(store: KeelStore) {
        self.init(store: store, overrideLocalizer: nil, measureDiskOnRead: true)
    }

    private init(store: KeelStore, overrideLocalizer: Localizer?, measureDiskOnRead: Bool) {
        self.store = store
        self.overrideLocalizer = overrideLocalizer
        self.measureDiskOnRead = measureDiskOnRead
        lockStocks = LockStocksViewModel(store: store, refreshOnInit: measureDiskOnRead)
        if measureDiskOnRead {
            lockStocks.onChange = { [weak self] in self?.onChange?() }
        }
    }

    private var localizer: Localizer { overrideLocalizer ?? store.localizer }
    private var phraseBook: PhraseBook { overrideLocalizer.map { PhraseBook(localizer: $0) } ?? store.phraseBook }
    private var engineText: EngineText { overrideLocalizer.map { EngineText(localizer: $0, now: store.clock.now) } ?? store.engineText }
    private var settings: KeelSettings { store.settings }

    private func text(_ key: String, _ values: [String: String] = [:]) -> String {
        localizer.slotted("settings.\(key)", values)
    }

    // MARK: Panes

    public var pane: SettingsPane {
        guard let window = store.auxiliaryWindow(Self.windowId) else { return .general }
        return window.settingsPane ?? .general
    }

    public var title: String { store.phraseBook.settingsPaneTitle(pane) }

    /// The row whose field has the keyboard when the pane opens; most openings ask for none.
    public var rowForKeyboard: String? {
        let asked = store.auxiliaryWindow(Self.windowId)?.focusTarget
        return asked == Self.gatewayHostFocusTarget ? asked : nil
    }

    /// Without an address there is one thing to do in Connection: the pane opens with the keyboard in `Host` (`A120`). Whoever walks the panes
    /// with the arrow keys keeps them.
    public var opensInHost: Bool { pane == .connection && store.lacksGatewayAddress && !hasWalkedHere }

    public var panes: [SettingsPaneRow] {
        SettingsPane.allCases.map { pane in
            SettingsPaneRow(id: pane, title: store.phraseBook.settingsPaneTitle(pane), isSelected: pane == self.pane)
        }
    }

    public func choosePane(_ next: SettingsPane, byArrow: Bool = false) {
        guard next != pane else { return }
        hasWalkedHere = byArrow
        drafts.removeAll()
        pinForm = nil
        store.heldReturn.end()
        closeSearch()
        store.openSettings(pane: next)
        onChange?()
    }

    /// Up and Down walk the panes while nothing is typed.
    public func handleKey(_ event: KeyInputEvent) -> Bool {
        guard !event.isEditingText, event.modifiers.isEmpty, event.key == .arrowUp || event.key == .arrowDown else {
            return false
        }
        let all = SettingsPane.allCases
        let index = (all.firstIndex(of: pane) ?? 0) + (event.key == .arrowDown ? 1 : -1)
        if all.indices.contains(index) {
            choosePane(all[index], byArrow: true)
        }
        return true
    }

    /// Somebody wanted to lock Keel without a PIN: that stands at the button that sets one (A124).
    private var isPINAskedFor: Bool {
        guard store.lockState?.hasPIN != true, let note = store.undoSnapshot.note(for: .settings) else { return false }
        return SupportedLanguage.allCases.contains { Localizer(language: $0).string("settings.pin.needed") == note.text }
    }

    // MARK: Sections

    /// The groups of the pane.
    public var sections: [SettingsSection] {
        sections(for: pane)
    }

    /// The groups of `targetPane` as currently visible in `store`.
    public func sections(for targetPane: SettingsPane) -> [SettingsSection] {
        switch targetPane {
        case .general: generalSections
        case .trading: tradingSections
        case .notifications: notificationSections
        case .privacyAndSecurity: privacySections
        case .connection: connectionSections
        case .dataBudget: budgetSections
        case .about: aboutSections
        }
    }

    /// Sections of `targetPane` in `localizer`, built by the same code that draws the pane,
    /// without opening Settings, counting candles or logs, or touching the Gateway (`A163`).
    public static func indexSections(
        for targetPane: SettingsPane,
        store: KeelStore,
        localizer: Localizer
    ) -> [SettingsSection] {
        SettingsViewModel(store: store, overrideLocalizer: localizer, measureDiskOnRead: false).sections(for: targetPane)
    }

    private func section(_ id: String, _ rows: [SettingsRow]) -> SettingsSection {
        SettingsSection(id: id, title: text("group.\(id)"), content: .rows(rows))
    }

    private func row(_ id: String, _ control: SettingsControl, help: String? = nil) -> SettingsRow {
        SettingsRow(id: id, label: text(id), help: help, control: control)
    }

    private func toggle(_ isOn: Bool, _ change: (Bool) -> SettingChange) -> SettingsControl {
        .toggle(SettingsToggle(isOn: isOn, change: change(!isOn), offReason: nil))
    }

    private func options<Value: Equatable>(
        _ values: [Value],
        selected: Value,
        title: (Value) -> String,
        change: (Value) -> SettingChange
    ) -> [SettingsOption] {
        values.map { SettingsOption(title: title($0), isSelected: $0 == selected, change: change($0)) }
    }

    /// Writes a choice or a switch.
    public func perform(_ change: SettingChange) async {
        await store.log.attempt("change setting") { try await store.changeSetting(change) }
        onChange?()
    }

    // MARK: General

    private var generalSections: [SettingsSection] {
        let themeHelp: String
        switch settings.theme {
        case .auto: themeHelp = text("theme.auto.help")
        case .light: themeHelp = text("theme.light.help")
        case .dark: themeHelp = text("theme.dark.help")
        }
        return [
            SettingsSection(
                id: "theme",
                title: text("theme"),
                content: .appearance(
                    options(
                        AppearanceThemeChoice.allCases, selected: settings.theme, title: { text("theme.\($0.rawValue)") }
                    ) { .theme($0) },
                    help: themeHelp
                )
            ),
            section("startup", [
                row("launch", .popUp(options(
                    LaunchPageChoice.allCases, selected: settings.launchPage, title: launchPageTitle
                ) { .launchPage($0) }))
            ]),
            section("display", [
                row("language", .popUp(options(
                    AppLanguageChoice.allCases, selected: settings.language, title: languageTitle
                ) { .language($0) })),
                row("timeZone", .popUp(TimeZoneChoice.allCases.map { choice in
                    let previewClock = ShownClock(zone: choice, format: localizer.clock.format, systemTimeZone: store.systemTimeZone)
                    return SettingsOption(
                        title: localizer.timeZoneOptionTitle(choice, systemTimeZone: store.systemTimeZone),
                        isSelected: choice == settings.timeZone,
                        change: .timeZone(choice),
                        trailing: previewClock.offsetLabel(at: store.clock.now)
                    )
                })),
                row("timeFormat", .segments(options(
                    TimeFormatChoice.allCases, selected: settings.timeFormat, title: localizer.timeFormatTitle
                ) { .timeFormat($0) })),
                row("candles", .popUp(options(
                    CandleStyleChoice.allCases, selected: settings.candleStyle, title: { text("candles.\($0.rawValue)") }
                ) { .candles($0) })),
                row("riseFall", .segments(options(
                    RiseAndFallColorChoice.allCases, selected: settings.riseAndFall, title: { text("riseFall.\($0.rawValue)") }
                ) { .riseAndFall($0) }))
            ]),
            section("strip", [
                row("strip.show", toggle(settings.showMarketStrip) { .showMarketStrip($0) }),
                row("strip.mini", toggle(settings.showMarketStripMiniChart) { .showMiniChart($0) }, help: text("strip.mini.help"))
            ]),
            SettingsSection(
                id: "strip.symbols",
                title: text("strip.symbols"),
                content: .marketStrip(marketStrip)
            ),
            section("anotherMac", [
                row("mac.export", .button(SettingsButton(text: "", title: text("mac.export.button"), command: .exportForMac, offReason: nil)),
                    help: text("mac.export.detail")),
                row("mac.import", .button(SettingsButton(text: "", title: text("mac.import.button"), command: .importFromMac, offReason: nil)),
                    help: text("mac.import.detail"))
            ])
        ]
    }

    private func launchPageTitle(_ choice: LaunchPageChoice) -> String {
        switch choice {
        case .portfolio: return localizer.string("page.portfolio")
        case .trade: return localizer.string("page.trade")
        case .lastPage: return text("launch.last")
        }
    }

    /// A language is named in its own words.
    private func languageTitle(_ choice: AppLanguageChoice) -> String {
        choice == .system ? text("language.system") : choice.nativeDisplayName
    }

    // MARK: Market Strip Symbols

    private var stripSymbols: [String] { settings.marketStripSymbols }

    private var stripTabStop: String? {
        focusedStripSymbol.flatMap { stripSymbols.contains($0) ? $0 : nil } ?? stripSymbols.first
    }

    public var marketStrip: MarketStripEditor {
        let symbols = stripSymbols
        return MarketStripEditor(
            countText: text("strip.count", [
                "n": KeelFormat.integer(symbols.count),
                "max": KeelFormat.integer(KeelSettings.maxMarketStripSymbols)
            ]),
            hint: text("strip.drag"),
            chips: symbols.enumerated().map { index, symbol in
                MarketStripChip(
                    symbol: symbol,
                    accessibilityLabel: store.accessibilityLabels.marketStripChipLabel(
                        symbol: symbol, zeroBasedIndex: index, totalCount: symbols.count
                    ),
                    removeTooltip: text("strip.remove.tip", ["sym": symbol]),
                    isTabStop: symbol == stripTabStop,
                    isLifted: stripDrag?.from == index
                )
            },
            addTitle: localizer.string("symbolSearch.strip.add"),
            addOffReason: measureDiskOnRead ? stripSearch.offReason : nil,
            isSearchOpen: measureDiskOnRead ? stripSearch.isOpen : false
        )
    }

    /// The search that stands open, of the strip or of the lock screen's stocks.
    public var openSearch: SymbolSearchViewModel? { [stripSearch, lockStocks.search].first(where: \.isOpen) }

    /// Closes it; true when one was open.
    @discardableResult
    public func closeSearch() -> Bool {
        guard let openSearch else { return false }
        openSearch.close()
        return true
    }

    private func makeStripSearch() -> SymbolSearchViewModel {
        let store = store
        let search = SymbolSearchViewModel(store: store, place: SymbolSearchPlace(
            field: .marketStrip,
            words: "symbolSearch.strip",
            offReason: { [weak self] in
                guard let self else { return nil }
                if !store.connectionState.isConnected { return text("lock.offline") }
                return stripSymbols.count >= KeelSettings.maxMarketStripSymbols
                    ? text("strip.full", ["n": KeelFormat.integer(KeelSettings.maxMarketStripSymbols)]) : nil
            },
            isThere: { store.settings.marketStripSymbols.contains($0) },
            suggested: { FoundSymbol.forStrip + store.heldSymbols },
            known: { store.knownSymbol($0) },
            find: { try await store.findSymbols($0) },
            add: { [weak self] found in
                if let contract = found.contract { store.rememberContract(contract) }
                guard (await store.log.attempt("add market strip symbol") { try await store.addMarketStripSymbol(found.symbol) }) != nil else { return false }
                self?.focusedStripSymbol = found.symbol
                return true
            },
            staysOpen: true
        ))
        search.onChange = { [weak self] in self?.onChange?() }
        return search
    }

    /// The ✕ of a chip.
    public func removeStripSymbol(_ symbol: String) async {
        await store.log.attempt("remove market strip symbol") { try await store.removeMarketStripSymbol(symbol) }
        onChange?()
    }

    public func focusStripSymbol(_ symbol: String) {
        guard focusedStripSymbol != symbol else { return }
        focusedStripSymbol = symbol
        onChange?()
    }

    /// Keys on a chip: Left and Right go to its neighbor, with Command they move the chip, Delete removes it.
    public func handleStripKey(_ event: KeyInputEvent, on symbol: String) async -> MarketStripKeyOutcome {
        guard let index = stripSymbols.firstIndex(of: symbol) else { return .ignored }
        let step = event.key == .arrowRight ? 1 : -1
        switch (event.key, event.modifiers) {
        case (.arrowLeft, []), (.arrowRight, []):
            let next = index + step
            let focused = stripSymbols.indices.contains(next) ? stripSymbols[next] : symbol
            focusStripSymbol(focused)
            return .focusChip(focused)
        case (.arrowLeft, .command), (.arrowRight, .command):
            await store.log.attempt("move market strip symbol") { try await store.moveMarketStripSymbol(symbol, by: step) }
            focusedStripSymbol = symbol
            onChange?()
            return .focusChip(symbol)
        case (.delete, []), (.forwardDelete, []):
            let rest = stripSymbols
            await removeStripSymbol(symbol)
            guard rest.count > 1 else { return .focusAdd }
            let next = index + 1 < rest.count ? rest[index + 1] : rest[index - 1]
            focusStripSymbol(next)
            return .focusChip(next)
        default:
            return .ignored
        }
    }

    /// Lifts a chip and follows the pointer: `layout` measured the chips when the press began.
    public func dragStripChip(from: Int, dx: Double, dy: Double, layout: MarketStripChipLayout, isOutside: Bool) {
        guard stripSymbols.indices.contains(from) else { return }
        let target = isOutside ? from : min(layout.target(from: from, dx: dx, dy: dy), stripSymbols.count - 1)
        let drag = MarketStripDrag(from: from, to: target, isOutside: isOutside)
        guard drag != stripDrag else { return }
        stripDrag = drag
        onChange?()
    }

    /// Lets the chip go: it takes its new place, or goes back when it was far outside. One drop is one step for Undo.
    public func dropStripChip() async {
        let act = LoggedAct(store.log, "drop-strip-chip"); defer { act.end() }
        guard let drag = stripDrag else { act.no("no chip is dragged"); return }
        stripDrag = nil
        if stripSymbols.indices.contains(drag.from) {
            focusedStripSymbol = stripSymbols[drag.from]
        }
        if !drag.isOutside, drag.from != drag.to {
            await act.attempt("reorder market strip symbol") { try await store.reorderMarketStripSymbol(fromIndex: drag.from, toIndex: drag.to) }
        } else {
            act.no(drag.isOutside ? "it was dropped outside" : "it is where it was")
        }
        onChange?()
    }

    /// Esc during a drag.
    public func cancelStripDrag() {
        guard stripDrag != nil else { return }
        stripDrag = nil
        onChange?()
    }

    // MARK: Trading

    private var tradingSections: [SettingsSection] {
        [
            section("orders", [
                row("hours", .segments(options(
                    TradingHoursChoice.allowedDefaultChoices,
                    selected: settings.defaultTradingHours,
                    title: phraseBook.tradingHoursLabel
                ) { .tradingHours($0) }), help: text("hours.help")),
                row("quantity", .segments(options(
                    OrderSizeMode.allCases, selected: settings.defaultQuantityMode, title: { text("quantity.\($0.rawValue)") }
                ) { .quantityMode($0) })),
                row("risk", .field(fieldState(.riskPerTrade)), help: text("risk.help")),
                row("tif", .popUp(options(
                    [.day, .gtc], selected: settings.defaultTimeInForce, title: { text("tif.\($0 == .day ? "day" : "gtc")") }
                ) { .timeInForce($0) })),
                row("wording", .segments(options(
                    OrderWordingChoice.allCases, selected: settings.orderWording, title: { text("wording.\($0.rawValue)") }
                ) { .orderWording($0) }), help: text("wording.\(settings.orderWording.rawValue).help"))
            ]),
            section("review", [
                row("review.always", .statement, help: text("review.always.help")),
                row("review.arms", .info(text("review.arms.value", [
                    "n": KeelFormat.decimal(settings.confirmArmingDelaySeconds, decimals: 1)
                ])))
            ]),
            section("bracket", [
                row("bracket.attach", toggle(settings.attachBracketByDefault) { .attachBracket($0) }),
                row("bracket.stop", .field(fieldState(.stopDistance)), help: text("bracket.stop.help")),
                row("bracket.target", .field(fieldState(.targetDistance)), help: text("bracket.target.help")),
                row("bracket.stopType", .popUp(options(
                    BracketStopTypeChoice.allCases,
                    selected: settings.defaultBracketStopType,
                    title: { text("bracket.stopType.\($0 == .stop ? "stop" : "stopLimit")") }
                ) { .stopType($0) }), help: text("bracket.stopType.help"))
            ])
        ]
    }

    // MARK: Typed Settings

    private func storedText(_ field: SettingsField) -> String {
        switch field {
        case .riskPerTrade:
            let amount = settings.riskPerTrade(in: store.shownAccount)
            return KeelFormat.decimal(amount, decimals: amount.rounded() == amount ? 0 : 2)
        case .stopDistance: return KeelSettings.distanceLabel(settings.defaultBracketStopDistance)
        case .targetDistance: return KeelSettings.distanceLabel(settings.defaultBracketTargetDistance)
        case .gatewayHost: return store.gatewayChoice.host
        case .gatewayPort: return store.gatewayChoice.port.map(String.init) ?? ""
        case .gatewayClientId: return String(store.gatewayChoice.clientId)
        }
    }

    public func fieldState(_ field: SettingsField) -> SettingsFieldState {
        guard let draft = draft(field) else {
            return SettingsFieldState(field: field, text: storedText(field), isValid: true)
        }
        // Typed and taken out again, an address that nobody had typed is missing, not wrong.
        let isMissing = field.isPrivate && draft.isEmpty && storedText(field).isEmpty
        let isValid = isMissing || change(for: field, text: draft) != nil || Self.gatewayChange(for: field, text: draft) != nil
        return SettingsFieldState(field: field, text: draft, isValid: isValid)
    }

    private static func gatewayChange(for field: SettingsField, text: String) -> GatewayChange? {
        switch field {
        case .gatewayHost: GatewayChoice.host(typed: text).map { .host($0) }
        case .gatewayPort: GatewayChoice.port(typed: text).map { .port($0) }
        case .gatewayClientId: GatewayChoice.clientId(typed: text).map { .clientId($0) }
        case .riskPerTrade, .stopDistance, .targetDistance: nil
        }
    }

    /// The change that a typed text makes, or `nil` when it cannot be read.
    private func change(for field: SettingsField, text: String) -> SettingChange? {
        let typed = text.trimmingCharacters(in: .whitespaces)
        switch field {
        case .riskPerTrade:
            guard typed.wholeMatch(of: /[0-9][0-9,]*(\.[0-9]+)?/) != nil,
                  let amount = Double(typed.replacingOccurrences(of: ",", with: "")), amount > 0 else {
                return nil
            }
            return .riskPerTrade(amount)
        case .stopDistance:
            return Self.distance(typed, allowsMultiple: false).map { .stopDistance($0) }
        case .targetDistance:
            return Self.distance(typed, allowsMultiple: true).map { .targetDistance($0) }
        case .gatewayHost, .gatewayPort, .gatewayClientId:
            return nil
        }
    }

    /// `2%`, `$1.50`, and for a target also `2R`: twice the stop distance. A number alone is dollars, and dollars are stored so.
    private static func distance(_ text: String, allowsMultiple: Bool) -> String? {
        guard let match = text.wholeMatch(of: /(\$ ?)?([0-9]+(?:\.[0-9]+)?) ?(%|[Rr])?/), (Double(match.2) ?? 0) > 0 else { return nil }
        let unit = match.3?.uppercased() ?? ""
        guard match.1 == nil || unit.isEmpty, allowsMultiple || unit != "R" else { return nil }
        return match.2 + unit
    }

    public func typeField(_ field: SettingsField, _ text: String) {
        drafts[field] = text
        if field == .riskPerTrade { riskDraftAccount = store.shownAccount }
        onChange?()
    }

    /// Esc in a field with a wrong entry: the old one is back. `false` when there was none.
    public func takeBackWrongEntry(_ field: SettingsField) -> Bool {
        guard field.isOfGateway, !fieldState(field).isValid else { return false }
        LoggedAct(store.log, "take-back-setting-field", ["field": String(describing: field)]).end()
        drafts[field] = nil
        onChange?()
        return true
    }

    /// Return in the field, or leaving it: writes a readable value. What cannot be read is put back, but for the place of the Gateway.
    public func commitField(_ field: SettingsField) async {
        let act = LoggedAct(store.log, "commit-setting-field", ["field": String(describing: field)]); defer { act.end() }
        let typed = draft(field)
        // A wrong address stays with its reason until it is changed, or Esc gives the old one back.
        if let typed, field.isOfGateway, typed != storedText(field), Self.gatewayChange(for: field, text: typed) == nil {
            act.no("the value cannot be read")
            return
        }
        guard let draft = typed else { act.no("nothing was typed"); return }
        // The text of an address stands until it is written: `Connect` beside it would be dimmed for a moment, and the click lost (`A120`).
        if !field.isOfGateway { drafts[field] = nil }
        defer { if field.isOfGateway, drafts[field] == draft { drafts[field] = nil; onChange?() } }
        if let change = change(for: field, text: draft) {
            await act.attempt("change setting") { try await store.changeSetting(change) }
        } else if let change = Self.gatewayChange(for: field, text: draft) {
            _ = act.said(await store.changeGateway(change))
        } else {
            act.no("the value cannot be read")
        }
        onChange?()
    }

    // MARK: Notifications

    private var notificationSections: [SettingsSection] {
        let deniedHelp = store.notificationPermissionState == .denied ? text("macOS.denied.help") : nil
        return [
            SettingsSection(
                id: "notify",
                title: text("group.notify"),
                content: .notificationMatrix(
                    columns: NotificationChannel.allCases.map { text("notify.column.\($0.rawValue)") },
                    rows: NotificationPreferenceKind.allCases.map(matrixRow)
                )
            ),
            section("alerts", alertRows),
            section("macOS", [
                row("macOS.send", toggle(settings.enableMacOSNotifications) { .macOSNotifications($0) }, help: deniedHelp),
                row("macOS.hideBalances", toggle(settings.hideBalancesInNotifications) { .hideBalances($0) }, help: text("macOS.hideBalances.help")),
                row("macOS.kept", .info(localizer.counted(
                    settings.notificationRetentionDays, one: "settings.macOS.kept.one", many: "settings.macOS.kept.many"
                )))
            ])
        ]
    }

    private func matrixRow(_ kind: NotificationPreferenceKind) -> NotificationMatrixRow {
        let flags = settings.channels(for: kind)
        let title = text("notify.\(kind.rawValue)")
        return NotificationMatrixRow(id: kind, title: title, cells: NotificationChannel.allCases.map { channel in
            var changed = flags
            let isOn: Bool
            var offReason: String?
            switch channel {
            case .inKeel:
                isOn = flags.inKeel
                changed = NotificationChannelFlags(inKeel: !flags.inKeel, macOS: flags.macOS, sound: flags.sound)
                offReason = kind == .connection ? text("notify.connection.fixed") : nil
            case .macOS:
                isOn = flags.macOS
                changed = NotificationChannelFlags(inKeel: flags.inKeel, macOS: !flags.macOS, sound: flags.sound)
                offReason = settings.enableMacOSNotifications ? nil : text("notify.macOS.off")
            case .sound:
                isOn = flags.sound
                changed = NotificationChannelFlags(inKeel: flags.inKeel, macOS: flags.macOS, sound: !flags.sound)
            }
            return NotificationMatrixCell(
                channel: channel,
                isOn: isOn,
                change: offReason == nil ? .channels(kind, changed) : nil,
                offReason: offReason,
                accessibilityLabel: text("notify.label.\(channel.rawValue)", ["kind": title])
            )
        })
    }

    static let quietMinuteChoices = [1, 5, 10, 15, 30]

    /// What a new alert starts with, and how alerts speak up.
    private var alertRows: [SettingsRow] {
        let current = settings.alertConfiguration
        let texts = AlertTexts(engine: engineText)
        func changing(_ edit: (inout AlertEngineConfiguration) -> Void) -> SettingChange {
            var next = current
            edit(&next)
            return .alerts(next)
        }
        let minutes = Set(Self.quietMinuteChoices + [current.defaultQuietMinutes]).sorted()
        return [
            row("alerts.repeat", .popUp(options(
                AlertRepeatRule.allCases, selected: current.defaultRepeatRule, title: texts.repeatTitle
            ) { rule in changing { $0.defaultRepeatRule = rule } }),
                help: texts.repeatHint(current.defaultRepeatRule, quietMinutes: current.defaultQuietMinutes)),
            row("alerts.hours", .popUp(options(
                AlertHoursChoice.standardChoices, selected: current.defaultHours, title: texts.hoursTitle
            ) { hours in changing { $0.defaultHours = hours } }),
                help: texts.hoursSubtitle(current.defaultHours)),
            row("alerts.quiet", .popUp(options(minutes, selected: current.defaultQuietMinutes, title: { minutes in
                localizer.counted(minutes, one: "settings.alerts.quiet.one", many: "settings.alerts.quiet.many")
            }) { minutes in changing { $0.defaultQuietMinutes = minutes } }),
                help: text("alerts.quiet.help")),
            row("alerts.locked", toggle(!current.redactLockedNotifications) { shows in
                changing { $0.redactLockedNotifications = !shows }
            }),
            row("alerts.index", toggle(current.allowIndexAlerts) { allows in changing { $0.allowIndexAlerts = allows } }),
            row("alerts.focus", .toggle(SettingsToggle(
                isOn: current.letAlertsThroughFocus,
                change: store.canAlertsPassFocus ? changing { $0.letAlertsThroughFocus = !current.letAlertsThroughFocus } : nil,
                offReason: store.canAlertsPassFocus ? nil : text("alerts.focus.unsigned")
            )), help: text(store.canAlertsPassFocus ? "alerts.focus.help" : "alerts.focus.unsigned")),
            row("alerts.missed", toggle(current.scanMissedWhileClosed) { scans in
                changing { $0.scanMissedWhileClosed = scans }
            })
        ]
    }

    // MARK: Privacy and Security

    private var privacySections: [SettingsSection] {
        let hasPIN = store.lockState?.hasPIN ?? false
        return [
            section("unlock", [
                row("unlock.with", .segments(options(
                    UnlockMethodChoice.allCases, selected: settings.unlockMethod, title: { text("unlock.with.\($0.rawValue)") }
                ) { .unlockMethod($0) })),
                row("pin", .button(SettingsButton(
                    text: text(hasPIN ? "pin.set" : "pin.none"),
                    title: text(hasPIN ? "pin.change" : "pin.setUp"),
                    command: .changePIN,
                    offReason: nil
                )), help: isPINAskedFor ? localizer.string("settings.pin.neededHere") : nil),
                row("autoLock", .popUp(options(
                    AutoLockTimeoutChoice.allCases, selected: settings.autoLockTimeout, title: { text("autoLock.\($0.rawValue)") }
                ) { .autoLock($0) })),
                row("lockSound", toggle(settings.lockSoundEnabled) { .lockSound($0) })
            ]),
            SettingsSection(
                id: "lockStocks",
                title: text("group.lockStocks"),
                content: .lockScreenStocks
            ),
            section("aboutLock", [
                row("aboutLock.text", .statement, help: text("aboutLock.text.help"))
            ])
        ]
    }

    /// `Change PIN…`, or `Set PIN…` as long as there is none.
    public func beginPINChange() {
        let act = LoggedAct(store.log, "begin-pin-change"); defer { act.end() }
        let hasPIN = store.lockState?.hasPIN ?? false
        pinForm = PINChangeForm(
            title: text(hasPIN ? "pin.ask" : "pin.askFirst"),
            explanation: text(hasPIN ? "pin.ask.text" : "pin.askFirst.text"),
            asksCurrentPIN: hasPIN,
            currentTitle: text("pin.current"),
            newTitle: text("pin.new"),
            repeatTitle: text("pin.repeat"),
            submitTitle: text(hasPIN ? "pin.submit" : "pin.submitFirst"),
            cancelTitle: text("cancel"),
            message: nil
        )
        onChange?()
    }

    public func cancelPINChange() {
        // Closing Settings asks for this too, with or without a form.
        if pinForm != nil { LoggedAct(store.log, "cancel-pin-change").end() }
        pinForm = nil
        onChange?()
    }

    /// Checks the three entries and changes the PIN. The form stays open with a message when something is wrong.
    @discardableResult
    public func submitPIN(current: String, new: String, confirmation: String) async -> Bool {
        let act = LoggedAct(store.log, "submit-pin"); defer { act.end() }
        guard pinForm != nil else { return act.no("the form is closed") }
        pinForm?.isCurrentPINWrong = false
        if new.count != LockManager.pinLength || new.contains(where: \.isWhitespace) {
            pinForm?.message = text("pin.format")
            act.no("not six characters")
        } else if new != confirmation {
            pinForm?.message = text("pin.mismatch")
            act.no("the two entries differ")
        } else {
            do {
                try await store.changeLockPIN(current: current, new: new, confirmation: confirmation)
                pinForm = nil
            } catch {
                let isWrongPIN = error == .validationFailed("Incorrect PIN")
                pinForm?.isCurrentPINWrong = isWrongPIN
                pinForm?.message = isWrongPIN ? localizer.string("lock.message.incorrect") : text("pin.format")
                act.no(isWrongPIN ? "the current one is wrong" : "it could not be kept")
            }
        }
        onChange?()
        return pinForm == nil
    }

    // MARK: Connection

    private var connectionSections: [SettingsSection] {
        let info = store.gatewayInfo
        let isConnected = store.connectionState.isConnected
        // The one of IB Gateway; Keel's own switch stands above, under the address.
        let isReadOnly = store.readOnlyReasons.contains(.gateway)
        var gateway: [SettingsRow] = []
        if let info, !info.gatewayVersionLabel.isEmpty {
            gateway.append(row(
                "gateway.version",
                .info(info.gatewayVersionLabel),
                help: info.serverVersion >= Self.comboPreviewServerVersion ? text("gateway.version.help") : nil
            ))
        }
        // Whether the Gateway takes orders, nobody has said before the first connection.
        if info != nil {
            gateway.append(row(
                "gateway.readOnly",
                .info(text(isReadOnly ? "gateway.readOnly.on" : "gateway.readOnly.off")),
                help: isReadOnly ? text("gateway.readOnly.on.help")
                    : store.isReadOnlyAPI ? nil : text("gateway.readOnly.off.help")
            ))
        }
        if let count = info?.unreadMessages, count > 0 {
            gateway.append(row("gateway.unread", .info(KeelFormat.integer(count)), help: text("gateway.unread.help")))
        }
        if let minute = info?.nightlyRestartMinuteET {
            // A Gateway gives its time without saying whose it is (`A96`); convert only when Keel knows it is ET (`TIME.md`).
            let hasZone = info?.nightlyRestartLabel?.hasSuffix("ET") != false
            let today = EasternWallTime(date: store.clock.now).calendarDate
            if hasZone {
                if localizer.clock.isDefault {
                    let time = KeelFormat.timeOfDay(minute: minute)
                    gateway.append(row(
                        "gateway.restart",
                        .info(text("gateway.restart.value", ["t": time])),
                        help: text("gateway.restart.help", ["t": time])
                    ))
                } else {
                    let zoned = localizer.formattedTimeWithZone(easternCalendarDate: today, minuteET: minute)
                    gateway.append(row(
                        "gateway.restart",
                        .info(zoned),
                        help: text("gateway.restart.help", ["t": zoned])
                    ))
                }
            } else {
                let time = KeelFormat.timeOfDay(minute: minute)
                gateway.append(row(
                    "gateway.restart",
                    .info(time),
                    help: text("gateway.restart.help.asGiven", ["t": time])
                ))
            }
        }
        return [
            // The title of the page says it already (`A201`).
            SettingsSection(id: "address", title: "", content: .rows(addressRows)), section("connecting", connectingRows),
            section("gateway", gateway + farmRows(info, isConnected: isConnected))
        ]
    }

    // MARK: The Line of the Connection

    private func fieldText(_ field: SettingsField) -> String {
        (draft(field) ?? storedText(field)).trimmingCharacters(in: .whitespaces)
    }

    /// The address that stands in the fields, also in one that still has the keyboard; `nil` while a part is missing or wrong.
    private var typedPlace: GatewayPlace? {
        guard let host = GatewayChoice.host(typed: fieldText(.gatewayHost)), let port = GatewayChoice.port(typed: fieldText(.gatewayPort)),
              let clientId = GatewayChoice.clientId(typed: fieldText(.gatewayClientId)) else { return nil }
        return GatewayPlace(host: host, port: port, clientId: clientId)
    }

    /// Why `Connect` cannot be pressed.
    private var connectOffReason: String? {
        guard store.isOnGateway, typedPlace == nil else { return nil }
        if fieldText(.gatewayHost).isEmpty || fieldText(.gatewayPort).isEmpty { return text("connect.typeFirst") }
        let wrong: [(SettingsField, String)] = [(.gatewayHost, "gateway.host"), (.gatewayPort, "gateway.port"), (.gatewayClientId, "gateway.client")]
        return wrong.first { !fieldState($0.0).isValid }.map { text("\($0.1).wrong") } ?? text("connect.typeFirst")
    }

    private var connectionRow: SettingsRow {
        let isConnected = store.connectionState.isConnected
        // The fields say where Keel is connected, or was refused.
        let isSame = !store.isOnGateway || typedPlace != nil && typedPlace == store.gatewayPlaceInUse
        let place = typedPlace.map { ["host": $0.host, "port": String($0.port)] }
        func line(_ label: String, _ help: String, off: String? = nil, isPrivate: Bool = false) -> SettingsRow {
            SettingsRow(id: "gateway.signedIn", label: label, help: help, control: .connection(SettingsConnection(
                login: nil, connectedText: nil, connectTitle: localizer.string("start.connect"), offReason: off, isHelpPrivate: isPrivate
            )))
        }
        if isConnected, isSame, let shown = store.shownAccount {
            let numbers = store.accountsOfLogin.isEmpty ? [shown] : store.accountsOfLogin
            return row("gateway.signedIn", .connection(SettingsConnection(
                login: SettingsLogin(
                    modeText: store.modeText(of: shown), isLive: shown.mode == .live,
                    numbers: numbers.map(\.masked).joined(separator: localizer.string("history.listComma"))
                ),
                connectedText: text("data.farms.connected"), connectTitle: localizer.string("start.connect"), offReason: nil, isHelpPrivate: false
            )), help: text("gateway.follows"))
        }
        let lostAt = store.isAwaitingFirstConnection ? nil : store.lastDisconnectedAt.map { localizer.formattedTime(of: $0, seconds: true) }
        let label = isConnected ? text("gateway.former") : lostAt.map { text("connection.down", ["t": $0]) } ?? localizer.string("start.notConnected")
        if let off = connectOffReason { return line(label, store.gatewayAddressAsked, off: off) }
        if let place, !isSame { return line(label, text("connect.where", place), isPrivate: true) }
        if let place, store.isTryingToConnect { return line(text("connect.trying"), text("connect.trying.where", place), isPrivate: true) }
        // IBKR's servers come back by themselves: no attempt helps (`A99`).
        if store.areServersAway || store.isWithoutServersFromStart {
            let away = store.sentence(for: .serversAway)
            return line(lostAt.map { localizer.format("outage.serversAway", $0) } ?? label, away, off: away)
        }
        return line(label, store.whyNotConnected(isInSettings: true) ?? text("gateway.follows"))
    }

    /// Where IB Gateway is, and whether Keel is connected to it (`A112`, `A120`).
    private var addressRows: [SettingsRow] {
        [
            gatewayField("gateway.host", .gatewayHost, help: text("gateway.host.help")),
            gatewayField("gateway.port", .gatewayPort, help: text("gateway.port.help")),
            connectionRow
        ] + (store.isGatewayChoiceUnsaved ? [row("market.unsaved", .statement, help: text("market.unsaved.help"))] : [])
    }

    /// How Keel works with it (`H02`).
    private var connectingRows: [SettingsRow] {
        [
            row("gateway.reconnect", toggle(settings.autoReconnect) { .autoReconnect($0) }, help: text("gateway.reconnect.help")),
            row("market.viewOnly", .toggle(SettingsToggle(
                isOn: store.gatewayChoice.isReadOnly || store.isForcedToRead,
                change: store.isForcedToRead ? nil : .viewOnly(!store.gatewayChoice.isReadOnly),
                offReason: store.isForcedToRead ? text("market.viewOnly.forced") : nil
            )), help: text(store.isForcedToRead ? "market.viewOnly.forced" : "market.viewOnly.help")),
            gatewayField("gateway.client", .gatewayClientId, help: text("gateway.client.help"))
        ]
    }

    /// `Connect`: takes what stands in the fields, also in one that was not left, and goes there.
    private func connect() async {
        let act = LoggedAct(store.log, "press-connect"); defer { act.end() }
        if connectOffReason != nil { act.no("the address is not whole"); return }
        let wanted = typedPlace
        for field in [SettingsField.gatewayHost, .gatewayPort, .gatewayClientId] where drafts[field] != nil { await commitField(field) }
        // Not written, the line below says so. Keel does not go to the former address instead.
        guard !store.isOnGateway || store.gatewayChoice.place == wanted else { act.no("the address was not kept"); return }
        await store.connectToTypedAddress()
        onChange?()
    }

    /// Return in a field. In those of the address it presses `Connect`, or goes to the part that is missing, which is returned.
    @discardableResult
    public func returnPressed(in field: SettingsField) async -> SettingsField? {
        guard field.isOfGateway else {
            await commitField(field)
            return nil
        }
        if let missing = [SettingsField.gatewayHost, .gatewayPort].first(where: { $0 != field && fieldText($0).isEmpty }), fieldState(field).isValid {
            await commitField(field)
            return missing
        }
        await connect()
        return nil
    }

    /// While what is typed cannot be taken, the line below says what can.
    private func gatewayField(_ id: String, _ field: SettingsField, help: String? = nil) -> SettingsRow {
        let state = fieldState(field)
        let wrong = text("\(id).wrong")
        var made = row(id, .field(state), help: state.isValid ? help : wrong)
        // The rows below stay where they are while somebody types.
        made.roomFor = state.isValid ? wrong : help
        made.placeholder = field == .gatewayHost ? "127.0.0.1" : field == .gatewayPort ? "4002" : ""
        return made
    }

    /// Below this server version IB gives no preview for a combination.
    static let comboPreviewServerVersion = 228

    /// The farms that answer Keel. What IBKR sends for the subscriptions of the login stands in Data Budget.
    private func farmRows(_ info: GatewayInfoSnapshot?, isConnected: Bool) -> [SettingsRow] {
        guard let info else {
            return [row("data.farms", .info(localizer.string("toolbar.notConnected")))]
        }
        let broken = info.farms.filter { $0.connectivity == .broken }.map(\.name)
        let farms: String
        if !isConnected {
            farms = text("data.farms.broken")
        } else if broken.isEmpty {
            farms = text("data.farms.connected")
        } else {
            farms = text("data.farms.brokenNamed", ["names": localizer.list(broken)])
        }
        let isPaused = store.dataBudget.isPausedByCompetingSession
        return [row("data.farms", .info(farms), help: text(isPaused ? "data.farms.paused" : "data.farms.help"))]
    }

    /// Runs the button of a row.
    public func perform(_ command: SettingsCommand) async {
        switch command {
        case .changePIN: beginPINChange()
        case .clearCandles:
            await store.log.attempt("clear the candles") { try await store.market.candles?.clear() }
            candleSizeAsked = nil
            await countCandles()
        case .connect: await connect()
        case .exportForMac: store.anotherMac.openExport()
        case .importFromMac: store.anotherMac.chooseFile()
        case .showLog:
            let folder = store.diskStore.logsDirectory
            store.log.write(.do, "show-log", ["result": showFolder(folder) ? "done" : "refused"])
        }
    }

    // MARK: Data Budget

    private func countCandles() async {
        let now = store.clock.now
        if let asked = candleSizeAsked, abs(now.timeIntervalSince(asked)) < 10 { return }
        candleSizeAsked = now
        let size = await store.log.attempt("measure the candles") { try await store.market.candles?.size() }
        guard size != candleSize else { return }
        candleSize = size
        onChange?()
    }

    private var candlesRow: SettingsRow {
        if measureDiskOnRead { Task { await countCandles() } }
        let bytes = candleSize ?? 0
        let size = bytes > 0 ? KeelFormat.decimal(max(0.1, Double(bytes) / 1_000_000), decimals: 1) : "0"
        return row("candles.size", .button(SettingsButton(
            text: text("candles.used", ["n": size, "max": KeelFormat.integer(CandleStore.defaultLimit / 1_000_000)]),
            title: text("candles.clear"),
            command: .clearCandles,
            offReason: bytes > 0 ? nil : text("candles.none")
        )))
    }

    private func countLog() async {
        let now = store.clock.now
        if let asked = logUsageAsked, abs(now.timeIntervalSince(asked)) < 10 { return }
        logUsageAsked = now
        let usage = await store.diskStore.logUsage()
        guard usage != logUsage else { return }
        logUsage = usage
        onChange?()
    }

    /// `Log`: its size, its days, and the way to its folder.
    private var logRow: SettingsRow {
        if measureDiskOnRead { Task { await countLog() } }
        let usage = logUsage ?? LogUsage(bytes: 0, days: 0)
        let size = usage.bytes > 0 ? KeelFormat.decimal(max(0.1, Double(usage.bytes) / 1_000_000), decimals: 1) : "0"
        return row("log", .button(SettingsButton(
            text: text(usage.days == 0 ? "log.used.none" : usage.days == 1 ? "log.used.day" : "log.used", ["n": size, "days": KeelFormat.integer(usage.days)]),
            title: text("log.show"),
            command: .showLog,
            offReason: usage.days > 0 ? nil : text("log.none")
        )), help: text("log.help"))
    }

    /// Which books are open, and what one more does to them.
    private func depthHelp(_ budget: BrokerDataBudget) -> String {
        let open = budget.depthSubscribedSymbols
        if open.isEmpty { return text("budget.depth.none") }
        let isFull = budget.depthLinesUsed >= budget.depthLinesLimit
        return text(isFull ? "budget.depth.full" : "budget.depth.open", ["names": localizer.list(open)])
    }

    // MARK: Your Market Data

    /// What IBKR has answered since Keel connected, and nothing else (`A120`): nobody is told of a subscription that was not asked about.
    private var marketDataRows: [SettingsRow] {
        let info = store.connectionState.isConnected ? store.gatewayInfo : nil
        let seen = info?.dataSeen ?? BrokerDataSeen()
        func value(_ permission: BrokerMarketDataPermission) -> String {
            switch permission {
            case .streaming: text("marketData.live")
            case .unknown: text(info == nil ? "marketData.notConnected" : "marketData.notAsked")
            default: phraseBook.permissionLabel(permission)
            }
        }
        let indexes = Set(seen.liveIndexes + seen.delayedIndexes + seen.refusedIndexes)
        let delayedStocks = (info?.delayedSymbols ?? []).filter { !indexes.contains($0) && !Contract.isBuiltInIndex($0) }
        let stocks = info?.usEquitiesPermission ?? .unknown, options = info?.usOptionsPermission ?? .unknown
        let withoutIndexes = seen.delayedIndexes + seen.refusedIndexes
        let isPaused = stocks == .competingSessionPaused
        let index: BrokerMarketDataPermission = info == nil ? .unknown : isPaused ? .competingSessionPaused : !seen.liveIndexes.isEmpty ? .streaming
            : !seen.delayedIndexes.isEmpty ? .delayed : !seen.refusedIndexes.isEmpty ? .unsubscribed : .unknown
        let isBookMissing = seen.isDepthRefused || !seen.missingDepthVenues.isEmpty
        let book = info == nil ? text("marketData.notConnected") : !seen.depthVenues.isEmpty ? localizer.list(seen.depthVenues)
            : text(isBookMissing ? "marketData.none" : "marketData.notAsked")
        return [
            // One exchange can be paid for and another not: the delayed ones are named.
            row("marketData.stocks", .info(value(stocks)), help: stocks == .streaming && !delayedStocks.isEmpty
                ? text("marketData.stocks.delayed", ["names": localizer.list(delayedStocks)])
                : info != nil && stocks == .unknown ? text("marketData.stocks.ask") : nil),
            row("marketData.options", .info(value(options)), help: info != nil && options == .unknown ? text("marketData.options.ask") : nil),
            row("marketData.indexes", .info(value(index)), help: !isPaused && !withoutIndexes.isEmpty
                ? text("marketData.withoutSubscription", ["names": localizer.list(withoutIndexes)])
                : info != nil && index == .unknown ? text("marketData.indexes.ask") : nil),
            row("marketData.depth", .info(book), help: !seen.missingDepthVenues.isEmpty
                ? text("marketData.depth.missing", ["names": localizer.list(seen.missingDepthVenues)])
                : info != nil && seen.depthVenues.isEmpty ? text(isBookMissing ? "marketData.depth.refused" : "marketData.depth.ask") : nil)
        ]
    }

    private var budgetSections: [SettingsSection] {
        let budget = store.dataBudget
        func meter(_ id: String, words: String? = nil, used: Int, limit: Int) -> SettingsRow {
            SettingsRow(
                id: "budget.\(id)",
                label: text("budget.\(words ?? id)", ["n": KeelFormat.integer(used), "max": KeelFormat.integer(limit)]),
                help: id == "depth" ? depthHelp(budget) : text("budget.\(id).help"),
                control: .meter(SettingsMeter(
                    fraction: limit > 0 ? min(1, Double(used) / Double(limit)) : 0,
                    band: DataBudgetTelemetry.band(used: used, limit: limit)
                ))
            )
        }
        return [
            section("marketData", marketDataRows),
            section("budget", [
                meter("lines", used: budget.marketDataLinesUsed, limit: budget.marketDataLinesLimit),
                meter("depth", used: budget.depthLinesUsed, limit: budget.depthLinesLimit),
                meter("ticks", used: budget.tickByTickStreamsUsed, limit: budget.tickByTickStreamsLimit),
                meter("scanners", used: budget.scannersUsed, limit: budget.scannersLimit),
                // IBKR counts the small candles only; the simulated market counts all of them.
                meter("history", words: store.isDemo ? nil : "history.small", used: budget.historyRequestsLast10Min, limit: budget.historyRequestsPer10MinLimit)
            ]),
            section("onThisMac", [candlesRow, logRow])
        ]
    }

    // MARK: About

    public var aboutPresentation: AboutPagePresentation {
        store.releaseUpdate.presentation(
            localizer: localizer,
            unsentOrderDraftCount: store.unsentOrderDraftCount
        )
    }

    public func pressAboutPrimaryAction() {
        store.releaseUpdate.pressPrimaryAction()
        onChange?()
    }

    public func openAllVersionsOnGitHub() {
        store.releaseUpdate.openAllVersions()
    }

    private var aboutSections: [SettingsSection] {
        [
            SettingsSection(
                id: "about",
                title: "",
                content: .about(aboutPresentation)
            )
        ]
    }
}

// MARK: - Lock Screen Stocks

/// One stock that the person added for the lock screen.
public struct LockStockRow: Sendable, Hashable, Identifiable {
    public var id: String { symbol }
    public let symbol: String
    public let name: String
    public let exchange: String
    public let isSelected: Bool
}

/// The group `Lock Screen Stocks` in Settings › Privacy and Security: the built-in stocks, the person's own list, and the
/// search behind its plus button (`LOCK-SYMBOLS.md`, `locklist.js`).
@MainActor
public final class LockStocksViewModel {
    public let store: KeelStore
    public var onChange: (@MainActor () -> Void)?

    /// The search behind the plus button.
    public private(set) lazy var search = makeSearch()
    /// A stock was added, and the search has closed.
    public var onAdded: (@MainActor () -> Void)?
    /// The search was closed without one.
    public var onSearchLeft: (@MainActor () -> Void)?

    public convenience init(store: KeelStore) {
        self.init(store: store, refreshOnInit: true)
    }

    init(store: KeelStore, refreshOnInit: Bool) {
        self.store = store
        if refreshOnInit {
            Task { [weak self] in await self?.refresh() }
        }
    }

    private var localizer: Localizer { store.localizer }

    private func text(_ key: String, _ values: [String: String] = [:]) -> String {
        localizer.slotted("settings.lock.\(key)", values)
    }

    /// Reads the list again: when Settings opens, and after Undo.
    public func refresh() async {
        await store.refreshLockSymbols()
        onChange?()
    }

    private var isConnected: Bool { store.connectionState.isConnected }
    private var ownSymbols: [LockSymbolEntry] { store.lockSymbols?.userSymbols ?? [] }
    private var isFull: Bool { ownSymbols.count >= LockSymbolList.maxUserSymbols }

    private var selected: String? {
        store.lockSymbols?.selectedSettingsSymbol.flatMap { symbol in
            ownSymbols.contains { $0.symbol == symbol } ? symbol : nil
        }
    }

    // MARK: List

    public var builtInTitle: String { text("builtIn") }
    public var builtInText: String { localizer.list(builtIn.map(\.symbol)) }
    public var builtInTooltip: String { builtIn.map { "\($0.symbol) \($0.name)" }.joined(separator: " \u{00B7} ") }
    private var builtIn: [LockSymbolEntry] { store.lockSymbols?.builtInSymbols ?? LockSymbolList.builtInSymbols }

    public var ownTitle: String { text("own") }
    public var emptyText: String { text("empty") }
    public var footer: String { text("foot") }

    public var rows: [LockStockRow] {
        ownSymbols.map {
            LockStockRow(symbol: $0.symbol, name: $0.name, exchange: $0.primaryExchange, isSelected: $0.symbol == selected)
        }
    }

    public var countText: String { text("count", counts) }
    public var countAccessibilityLabel: String { text("count.label", counts) }

    private var counts: [String: String] {
        ["n": KeelFormat.integer(ownSymbols.count), "max": KeelFormat.integer(LockSymbolList.maxUserSymbols)]
    }

    public var canAdd: Bool { isConnected && !isFull }
    public var addTooltip: String { text("add.tip") }
    public var canRemove: Bool { selected != nil }
    public var removeTooltip: String { selected.map { text("remove.tip", ["sym": $0]) } ?? text("remove.none") }

    /// Why the plus is dimmed, as a line under the list. A lost connection comes first.
    public var line: String? {
        if !isConnected { return text("offline") }
        return isFull ? text("full") : nil
    }

    public func select(_ symbol: String) async {
        await store.selectLockSymbol(symbol)
        onChange?()
    }

    /// The minus button. It works without a connection too.
    public func removeSelected() async {
        guard let selected else { return }
        await store.log.attempt("remove lock symbol") { try await store.removeLockSymbol(selected) }
        onChange?()
    }

    /// Keys of the list: Up and Down select, Delete removes.
    public func handleListKey(_ event: KeyInputEvent) async -> Bool {
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .arrowDown, .arrowUp:
            let symbols = ownSymbols.map(\.symbol)
            guard !symbols.isEmpty else { return true }
            let step = event.key == .arrowDown ? 1 : -1
            let index = selected.flatMap(symbols.firstIndex).map { $0 + step } ?? (step > 0 ? 0 : symbols.count - 1)
            await select(symbols[min(max(index, 0), symbols.count - 1)])
        case .delete, .forwardDelete:
            await removeSelected()
        default:
            return false
        }
        return true
    }

    // MARK: Search

    public var isSearchOpen: Bool { search.isOpen }
    public func openSearch() { search.open() }
    public func closeSearch() { search.close() }

    private func makeSearch() -> SymbolSearchViewModel {
        let store = store
        let made = SymbolSearchViewModel(store: store, place: SymbolSearchPlace(
            field: .lockStocks,
            words: "symbolSearch.lock",
            offReason: { [weak self] in self?.line },
            isThere: { [weak self] symbol in self?.builtIn.contains { $0.symbol == symbol } == true || self?.ownSymbols.contains { $0.symbol == symbol } == true },
            suggested: { store.heldSymbols.filter { $0.kind != .index } + store.listedStocks },
            find: { query in
                try await store.searchLockSymbols(query).map { match in
                    FoundSymbol(symbol: match.symbol, name: match.name, kind: match.entry.kind, exchange: match.entry.primaryExchange, conId: match.entry.conId)
                }
            },
            add: { found in
                // A suggestion that Keel has not met yet: IBKR says which stock it is.
                let entry: LockSymbolEntry? = if let known = try? found.lockEntry { known } else {
                    await store.log.attempt("search lock symbols") { try await store.searchLockSymbols(found.symbol) }?.first { $0.symbol == found.symbol }?.entry
                }
                guard let entry, (await store.log.attempt("add lock symbol") { try await store.addLockSymbol(entry) }) != nil else { return false }
                await store.selectLockSymbol(entry.symbol)
                return true
            }
        ))
        made.onChange = { [weak self] in self?.onChange?() }
        made.onClosed = { [weak self] hasAdded in if hasAdded { self?.onAdded?() } else { self?.onSearchLeft?() } }
        return made
    }
}
