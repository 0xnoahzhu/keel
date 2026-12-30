import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Six-pane `Settings` auxiliary window (`⌘,`, `720 × 520`; `PLAN.md` A09, `GLASS-KIT.md` R7, `settings.html`/`settings.css`/`settings.js`).
///
/// Renders all six panes (`General`, `Trading`, `Notifications`, `Privacy and Security`, `Connection`, `Data Budget`),
/// writes every setting immediately with an inline `Undo` note bar (`RULES.md` Rule 17), never opens an on-screen
/// `NSWindow` during headless tests or `--snapshot` runs (`RULES.md` Rule 15), and marks the main window inactive
/// while open (`GLASS-KIT.md` R7).
@MainActor
public final class SettingsWindowController: NSWindowController {
    public static let preferredWindowSize = CGSize(
        width: SettingsViewModel.width,
        height: SettingsViewModel.height
    )

    public let store: KeelStore
    public let viewModel: SettingsViewModel
    public let embeddedCardView: NSView
    var card: any AuxiliaryCard { cardView }

    /// No custom pop-up overlay remains in Settings (`A161`: native `NSMenu` handles dismissal).
    @discardableResult
    func dismissPopUpMenu() -> Bool { false }

    public var theme: KeelTheme {
        didSet {
            var activeWindowTheme = theme
            activeWindowTheme.isWindowInactive = false
            cardView.theme = activeWindowTheme
        }
    }

    public var onUserActivity: (() -> Void)? {
        didSet { cardView.onUserActivity = onUserActivity }
    }

    let cardView: SettingsWindowCardView
    private var observerToken: UUID?
    private var aboutMidnightTask: Task<Void, Never>?
    private var scheduledAboutMidnight: (clock: ShownClock, wakeAt: Date)?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let vm = SettingsViewModel(store: store)
        self.viewModel = vm
        var activeTheme = theme
        activeTheme.isWindowInactive = false
        let card = SettingsWindowCardView(viewModel: vm, theme: activeTheme)
        self.cardView = card
        self.embeddedCardView = card
        super.init(window: nil)

        vm.showFolder = { NSWorkspace.shared.open($0) }
        vm.onChange = { [weak self] in
            self?.cardView.reloadFromViewModel()
            self?.syncAboutMidnightTimer()
        }
        struct SettingsStoreKey: Equatable {
            let aux: AuxiliaryWindowOverlay?
            let settings: KeelSettings
            let localizer: Localizer
            let systemTimeZoneId: String
            let connection: BrokerConnectionState
            let gateway: GatewayInfoSnapshot?
            let budget: BrokerDataBudget?
            let lockState: LockState?
            let lockSymbols: LockSymbolListSnapshot?
            let note: InlineNote?
            let notificationPermission: NotificationPermissionState
            let isReadOnlyAPI: Bool
            let lastDisconnectedAt: Date?
            let account: AccountNumber?
            let login: [AccountNumber]
            // H02
            let choice: GatewayChoice
            let isChoiceUnsaved: Bool
            let isAtFormerAddress: Bool
            let isTryingToConnect: Bool
            let firstConnection: FirstConnection?
            // A163
            let highlight: SettingsRowHighlight?
            // A192
            let releaseUpdateState: ReleaseUpdateState
            let releaseWillCloseOnUpdate: Bool
            let releaseCheckDay: TradeDate
            let unsentOrderDraftCount: Int
        }
        var lastStoreKey: SettingsStoreKey?
        observerToken = store.addObserver(isVisible: { [weak self, weak store, weak card] in
            guard let store else { return false }
            let visible = !store.isLocked && store.auxiliaryWindow("settings") != nil
            if !visible {
                card?.clearSidebarHover()
                self?.cancelAboutMidnightTimer()
            } else {
                self?.syncAboutMidnightTimer()
            }
            return visible
        }, restsWithMainWindow: false) { [weak self] in
            guard let self else { return }
            let s = self.store
            let key = SettingsStoreKey(
                aux: s.auxiliaryWindow("settings"),
                settings: s.settings,
                localizer: s.localizer,
                systemTimeZoneId: s.systemTimeZone.identifier,
                connection: s.connectionState,
                gateway: s.gatewayInfo,
                budget: self.viewModel.pane == .dataBudget ? s.dataBudget : nil,
                lockState: s.lockState,
                lockSymbols: s.lockSymbols,
                note: s.undoSnapshot.note(for: .settings),
                notificationPermission: s.notificationPermissionState,
                isReadOnlyAPI: s.isReadOnlyAPI,
                lastDisconnectedAt: s.lastDisconnectedAt,
                account: s.shownAccount,
                login: s.accountDesk.login,
                choice: s.gatewayChoice,
                isChoiceUnsaved: s.isGatewayChoiceUnsaved,
                isAtFormerAddress: s.isConnectedToFormerAddress,
                isTryingToConnect: s.isTryingToConnect,
                firstConnection: s.firstConnection,
                highlight: s.settingsHighlightRequest,
                releaseUpdateState: s.releaseUpdate.state,
                releaseWillCloseOnUpdate: s.releaseUpdate.willCloseOnUpdate,
                releaseCheckDay: s.localizer.clock.wallTime(of: s.clock.now).date,
                unsentOrderDraftCount: s.unsentOrderDraftCount
            )
            guard key != lastStoreKey else { return }
            lastStoreKey = key
            self.reloadFromViewModel()
        }
        card.reloadFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var marketStripReorderView: MarketStripReorderView? {
        cardView.marketStripReorderView
    }

    public var lockScreenStocksView: LockScreenStocksView? {
        cardView.lockScreenStocksView
    }

    public var changePinSheet: ChangePinSheet? {
        cardView.changePinSheet
    }

    internal var aboutView: SettingsAboutView? {
        cardView.aboutView
    }

    /// The popover of the plus button, while it stands in a window of its own.
    var searchPopoverWindow: SettingsPopoverWindow? { cardView.searchPopoverWindow }

    /// A test says yes here, where no window comes on the screen.
    func opensPopoversInWindows(_ isSo: Bool) { cardView.opensPopoversInWindows = isSo }

    public func reloadFromViewModel() {
        store.viewModelBuildCount &+= 1
        cardView.reloadFromViewModel()
        syncAboutMidnightTimer()
    }

    /// Cancels any scheduled chosen-zone midnight refresh for `Settings › About` (`A192`).
    public func cancelAboutMidnightTimer() {
        aboutMidnightTask?.cancel()
        aboutMidnightTask = nil
        scheduledAboutMidnight = nil
    }

    private var shouldTrackAboutMidnight: Bool {
        guard !OffscreenRenderer.isRenderingOffscreen,
              !store.isLocked,
              store.auxiliaryWindow("settings") != nil,
              viewModel.pane == .about else {
            return false
        }
        switch store.releaseUpdate.state {
        case .idle(let lastCheckedAt):
            return lastCheckedAt != nil
        case .upToDate:
            return true
        case .checking, .available, .offline, .downloading, .ready, .reopening, .refused:
            return false
        }
    }

    private func syncAboutMidnightTimer() {
        guard shouldTrackAboutMidnight else {
            cancelAboutMidnightTimer()
            return
        }
        let shownClock = store.localizer.clock
        let now = store.clock.now
        let nextDay = shownClock.wallTime(of: now).date.addingCalendarDays(1)
        let candidate = shownClock.date(from: LocalWallTime(date: nextDay, minuteOfDay: 0, second: 0))
        let wakeAt = candidate.timeIntervalSince(now) > 0.001 ? candidate : now.addingTimeInterval(60)
        if let existing = scheduledAboutMidnight,
           aboutMidnightTask != nil,
           existing.clock == shownClock,
           existing.wakeAt == wakeAt {
            return
        }
        cancelAboutMidnightTimer()
        scheduledAboutMidnight = (shownClock, wakeAt)
        let clock = store.clock
        aboutMidnightTask = Task { @MainActor [weak self] in
            do {
                try await clock.sleep(until: wakeAt)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.aboutMidnightTask = nil
            self.scheduledAboutMidnight = nil
            self.reloadFromViewModel()
        }
    }

    /// Scrolls the active pane's form to the bottom (used e.g. by `settings-general-strip` to reveal the Market Strip editor).
    public func scrollToBottom() {
        cardView.scrollToBottom()
    }

    /// Scrolls a named section (`"strip.symbols"`, `"lockStocks"`, etc.) into view inside the active Settings pane.
    public func scrollToSection(id: String) {
        cardView.scrollToSection(id: id)
    }

    /// Setting currently lit up in grey after opening from toolbar search (`A163`).
    public var activeHighlightedSettingId: String? {
        cardView.activeHighlightedSettingId
    }

    /// Current opacity (0...1) of the grey row highlight (`A163`).
    public var activeHighlightOpacity: CGFloat {
        cardView.activeHighlightOpacity
    }

    /// Frame of `targetId` in the Settings document and the current scroll viewport (`A163`).
    public func visibleRowRect(forTargetId targetId: String) -> (row: CGRect, viewport: CGRect)? {
        cardView.visibleRowRect(forTargetId: targetId)
    }
}

// MARK: - Settings Card Container (`720 × 520`)

@MainActor
final class SettingsWindowCardView: KeelFlippedView, KeelThemeable, AuxiliaryCard {
    var isInOwnWindow = false {
        didSet {
            sidebarView.isInOwnWindow = isInOwnWindow
            needsDisplay = true
        }
    }

    let viewModel: SettingsViewModel

    var theme: KeelTheme {
        didSet {
            if theme.isWindowInactive {
                var active = theme
                active.isWindowInactive = false
                theme = active
                return
            }
            sidebarView.theme = theme
            formDocumentView.applyKeelTheme(theme)
            searchPopoverView?.theme = theme
            searchPopoverContent?.theme = theme
            changePinSheet?.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    var onUserActivity: (() -> Void)?

    private let sidebarView: SettingsSidebarView
    private let scrollView = KeelScrollView()
    private let formDocumentView = KeelFlippedView()

    private(set) var marketStripReorderView: MarketStripReorderView?
    private(set) var lockScreenStocksView: LockScreenStocksView?
    private(set) var changePinSheet: ChangePinSheet?
    private(set) var aboutView: SettingsAboutView?

    /// In the opened app Settings is a window on the screen; pictures and most tests keep everything inside the card.
    var opensPopoversInWindows: Bool?
    private(set) var searchPopoverWindow: SettingsPopoverWindow?
    private var searchPopoverHost: PopoverCatcherView?
    private(set) var searchPopoverView: KeelPopoverView?
    private var searchPopoverContent: SymbolSearchPopoverContentView?

    private var sectionFramesById: [String: CGRect] = [:]
    private var sectionViews: [String: NSView] = [:]
    private var renderedPane: SettingsPane?

    private var lastHandledHighlightToken: UUID?
    private(set) var activeHighlightedSettingId: String?
    private(set) var activeHighlightOpacity: CGFloat = 0
    private var highlightTask: Task<Void, Never>?

    init(viewModel: SettingsViewModel, theme: KeelTheme) {
        self.viewModel = viewModel
        self.theme = theme
        self.sidebarView = SettingsSidebarView(theme: theme)
        super.init(frame: CGRect(origin: .zero, size: SettingsWindowController.preferredWindowSize))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        sidebarView.onClose = { [weak self] in
            guard let self else { return }
            self.sidebarView.clearHover()
            self.onUserActivity?()
            self.viewModel.closeSearch()
            self.viewModel.cancelPINChange()
            self.viewModel.store.closeAuxiliaryWindow("settings")
        }
        sidebarView.onSelectPane = { [weak self] pane in
            guard let self else { return }
            self.onUserActivity?()
            self.viewModel.choosePane(pane)
        }
        addSubview(sidebarView)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        // Over the page: a bar that takes room of its own would make every group narrower.
        scrollView.borderType = .noBorder
        scrollView.documentView = formDocumentView
        addSubview(scrollView)
        // Up and Down walk the panes, Tab goes to the controls. Every change builds the pane anew; its field keeps the keyboard.
        takesKeyboard(first: { [weak self] in self?.fieldAskedFor ?? self })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

    /// The row that whoever opened the pane wants the keyboard in, once (`A112`).
    private var rowGivenKeyboard: String?

    private var fieldAskedFor: NSView? {
        guard let row = viewModel.rowForKeyboard ?? (viewModel.opensInHost ? SettingsViewModel.gatewayHostFocusTarget : nil) else { return nil }
        return sectionViews.values.lazy.compactMap { ($0 as? SettingsRowsGroupCardView)?.control(ofRow: row) }.first
    }

    private func giveKeyboardToRowAskedFor(isNewPane: Bool) {
        // Once, when the pane opens: later the keyboard is where the person has put it.
        let asked = viewModel.rowForKeyboard ?? (isNewPane && viewModel.opensInHost ? SettingsViewModel.gatewayHostFocusTarget : nil)
        guard asked != rowGivenKeyboard else { return }
        rowGivenKeyboard = asked
        if asked != nil { fieldAskedFor?.takeKeyboard() }
    }

    func scrollToBottom() {
        layoutSubtreeIfNeeded()
        let docH = formDocumentView.bounds.height
        let visH = scrollView.contentView.bounds.height
        let targetY = max(0, docH - visH)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: targetY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func scrollToSection(id: String) {
        layoutSubtreeIfNeeded()
        guard let rect = sectionFramesById[id] else { return }
        let docH = formDocumentView.bounds.height
        let visH = scrollView.contentView.bounds.height
        let targetY = min(max(0, docH - visH), max(0, rect.maxY - visH + 16))
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: targetY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func reloadFromViewModel() {
        setAccessibilityLabel(viewModel.title)
        sidebarView.panes = viewModel.panes
        sidebarView.setAccessibilityLabel(viewModel.store.localizer.string("window.settings"))

        // 2. Rebuild active pane sections & restore scroll position before placing overlays
        let paneChanged = (renderedPane != viewModel.pane)
        renderedPane = viewModel.pane
        let savedScrollY = paneChanged ? 0 : scrollView.contentView.bounds.origin.y
        rebuildFormSections()

        needsLayout = true
        layoutSubtreeIfNeeded()
        // Another pane begins at its beginning, however far the last one was scrolled.
        if paneChanged || savedScrollY > 0 {
            let maxScroll = max(0, formDocumentView.bounds.height - scrollView.contentView.bounds.height)
            scrollView.contentView.scroll(to: CGPoint(x: 0, y: min(savedScrollY, maxScroll)))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        // 3. Sync the search popover of the strip or of the lock screen's stocks (after layout + scroll restoration)
        syncSearchPopover()

        // 4. Sync `Change PIN…` sheet
        syncChangePinSheet()
        giveKeyboardToRowAskedFor(isNewPane: paneChanged)

        // 5. Scroll to and briefly highlight a single setting opened from toolbar search (`A163`)
        if let req = viewModel.store.settingsHighlightRequest, req.pane == viewModel.pane {
            if req.token != lastHandledHighlightToken {
                lastHandledHighlightToken = req.token
                scrollAndHighlightSetting(targetId: req.targetId)
            } else {
                applyHighlightToSectionViews()
            }
        } else {
            if activeHighlightedSettingId != nil { clearSearchHighlight() }
        }

        needsDisplay = true
    }

    private func targetRectInDocument(for targetId: String) -> CGRect? {
        for view in sectionViews.values {
            if let rowsCard = view as? SettingsRowsGroupCardView, let local = rowsCard.rowRect(forId: targetId) {
                return rowsCard.convert(local, to: formDocumentView)
            }
            if let matrixCard = view as? NotificationMatrixCardView, let local = matrixCard.rowRect(forId: targetId) {
                return matrixCard.convert(local, to: formDocumentView)
            }
        }
        return sectionViews[targetId]?.frame
    }

    func visibleRowRect(forTargetId targetId: String) -> (row: CGRect, viewport: CGRect)? {
        layoutSubtreeIfNeeded()
        guard let docRect = targetRectInDocument(for: targetId) else { return nil }
        return (docRect, scrollView.contentView.bounds)
    }

    private func scrollAndHighlightSetting(targetId: String) {
        layoutSubtreeIfNeeded()
        guard let rowRect = targetRectInDocument(for: targetId) else { return }
        let docH = formDocumentView.bounds.height
        let visH = scrollView.contentView.bounds.height
        let maxScroll = max(0, docH - visH)
        let scrollRect: CGRect
        if let wholeSection = sectionFramesById[targetId], wholeSection.height <= visH - 16 {
            scrollRect = wholeSection
        } else {
            scrollRect = rowRect
        }
        let targetY: CGFloat
        if scrollRect.height > visH - 16 {
            targetY = min(maxScroll, max(0, scrollRect.minY - 8))
        } else {
            targetY = min(maxScroll, max(0, scrollRect.midY - visH * 0.5))
        }
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: targetY))
        scrollView.reflectScrolledClipView(scrollView.contentView)

        highlightTask?.cancel()
        activeHighlightedSettingId = targetId
        activeHighlightOpacity = 1.0
        applyHighlightToSectionViews()

        guard !OffscreenRenderer.isRenderingOffscreen else { return }
        let clock = viewModel.store.clock
        let reduceMotion = theme.reduceMotion
        highlightTask = Task { @MainActor [weak self] in
            if reduceMotion {
                try? await clock.sleep(for: .milliseconds(1000))
                guard !Task.isCancelled, let self else { return }
                self.clearSearchHighlight()
            } else {
                try? await clock.sleep(for: .milliseconds(650))
                let steps = 15
                for step in 1...steps {
                    try? await clock.sleep(for: .milliseconds(30))
                    guard !Task.isCancelled, let self else { return }
                    self.activeHighlightOpacity = CGFloat(steps - step) / CGFloat(steps)
                    self.applyHighlightToSectionViews()
                }
                guard !Task.isCancelled, let self else { return }
                self.clearSearchHighlight()
            }
        }
    }

    private func clearSearchHighlight() {
        highlightTask?.cancel()
        highlightTask = nil
        activeHighlightedSettingId = nil
        activeHighlightOpacity = 0
        applyHighlightToSectionViews()
    }

    private func applyHighlightToSectionViews() {
        let target = activeHighlightedSettingId
        let alpha = activeHighlightOpacity
        for (key, view) in sectionViews {
            if let appearance = view as? AppearancePreviewSectionView {
                appearance.searchHighlightAlpha = (key == target) ? alpha : 0
            } else if let strip = view as? MarketStripReorderView {
                strip.searchHighlightAlpha = (key == target) ? alpha : 0
            } else if let stocks = view as? LockScreenStocksView {
                stocks.searchHighlightAlpha = (key == target) ? alpha : 0
            } else if let rowsCard = view as? SettingsRowsGroupCardView {
                rowsCard.setSearchHighlight(rowId: target, alpha: alpha)
            } else if let matrixCard = view as? NotificationMatrixCardView {
                matrixCard.setSearchHighlight(targetId: target, sectionId: key, alpha: alpha)
            }
        }
    }

    /// Lays out the groups of the pane. A group keeps its view, and with it the press, the drag and the keyboard that are in
    /// it, as long as the pane shows it: a changed value goes into the view that is there.
    private func rebuildFormSections() {
        let formerViews = sectionViews
        sectionViews.removeAll()
        marketStripReorderView = nil
        lockScreenStocksView = nil
        aboutView = nil
        sectionFramesById.removeAll()

        let sidebarW: CGFloat = 200
        let mainW = max(320, scrollView.frame.width > 0 ? scrollView.contentSize.width : bounds.width - sidebarW)
        let cardW = mainW - 40
        let cardX: CGFloat = 20
        var y: CGFloat = 0
        var shown: [NSView] = []

        for section in viewModel.sections {
            let sectionStartY = y
            let showsGroupHeader: Bool
            if case .marketStrip = section.content {
                showsGroupHeader = false
            } else {
                showsGroupHeader = !section.title.isEmpty
            }

            if showsGroupHeader {
                y += 10
                let headerKey = "title:\(section.id)"
                let headerLabel = (formerViews[headerKey] as? SectionTitleView) ?? SectionTitleView(title: section.title, theme: theme)
                headerLabel.title = section.title
                headerLabel.frame = CGRect(x: cardX, y: y, width: cardW, height: 14)
                sectionViews[headerKey] = headerLabel
                shown.append(headerLabel)
                y += 20
            } else if sectionStartY > 0 {
                y += 10
            }

            let card = sectionView(for: section, reusing: formerViews[section.id])
            let h = card.preferredHeight(forWidth: cardW)
            card.frame = CGRect(x: cardX, y: y, width: cardW, height: h)
            sectionViews[section.id] = card
            shown.append(card)
            y += h

            sectionFramesById[section.id] = CGRect(x: cardX, y: sectionStartY, width: cardW, height: y - sectionStartY)
        }

        if !formDocumentView.subviews.elementsEqual(shown, by: ===) {
            formDocumentView.subviews = shown
        }
        // Room for the note over the foot: the last row can always be scrolled free of it (A111).
        y += 48
        formDocumentView.frame = CGRect(x: 0, y: 0, width: mainW, height: max(y, scrollView.bounds.height))
        // The scroll bar may have come or gone.
        scrollView.tile()
        needsLayout = true
    }

    private func sectionView(for section: SettingsSection, reusing former: NSView?) -> any SettingsSectionCard {
        switch section.content {
        case .appearance(let options, let help):
            if let card = former as? AppearancePreviewSectionView {
                card.options = options
                card.helpText = help
                card.setAccessibilityLabel(section.title)
                return card
            }
            let card = AppearancePreviewSectionView(
                options: options,
                helpText: help,
                theme: theme,
                onSelect: { [weak self] change in self?.perform(change) }
            )
            card.setAccessibilityLabel(section.title)
            return card

        case .rows(let rows):
            if let card = former as? SettingsRowsGroupCardView, card.take(rows: rows) {
                return card
            }
            return SettingsRowsGroupCardView(
                rows: rows,
                viewModel: viewModel,
                theme: theme,
                onUserActivity: { [weak self] in self?.onUserActivity?() }
            )

        case .marketStrip:
            let stripView: MarketStripReorderView
            if let kept = former as? MarketStripReorderView {
                kept.reload(sectionTitle: section.title)
                stripView = kept
            } else {
                stripView = MarketStripReorderView(
                    viewModel: viewModel,
                    sectionTitle: section.title,
                    theme: theme
                )
                stripView.onUserActivity = { [weak self] in self?.onUserActivity?() }
                stripView.onOpenSearch = { [weak self] in self?.syncSearchPopover() }
            }
            marketStripReorderView = stripView
            return stripView

        case .notificationMatrix(let columns, let rows):
            if let card = former as? NotificationMatrixCardView, card.take(columns: columns, rows: rows) {
                return card
            }
            return NotificationMatrixCardView(
                columns: columns,
                rows: rows,
                theme: theme,
                onToggle: { [weak self] change in self?.perform(change) }
            )

        case .lockScreenStocks:
            let stocksView: LockScreenStocksView
            if let kept = former as? LockScreenStocksView {
                kept.reloadFromViewModel()
                stocksView = kept
            } else {
                stocksView = LockScreenStocksView(viewModel: viewModel.lockStocks, theme: theme)
                stocksView.onUserActivity = { [weak self] in self?.onUserActivity?() }
                stocksView.onOpenAddPopover = { [weak self] _ in
                    self?.syncSearchPopover()
                }
            }
            lockScreenStocksView = stocksView
            return stocksView

        case .about(let presentation):
            let view: SettingsAboutView
            if let kept = former as? SettingsAboutView {
                kept.apply(presentation)
                view = kept
            } else {
                view = SettingsAboutView(
                    model: presentation,
                    theme: theme,
                    onPrimaryAction: { [weak self] in
                        self?.viewModel.pressAboutPrimaryAction()
                    },
                    onOpenAllVersions: { [weak self] in
                        self?.viewModel.openAllVersionsOnGitHub()
                    }
                )
                view.onUserActivity = { [weak self] in self?.onUserActivity?() }
            }
            aboutView = view
            return view
        }
    }

    private func perform(_ change: SettingChange) {
        onUserActivity?()
        Task { @MainActor in
            await viewModel.perform(change)
        }
    }

    /// The button that the open search belongs to, in this card.
    private var searchAnchor: CGRect? {
        if viewModel.pane == .general, viewModel.stripSearch.isOpen { return marketStripReorderView?.addButtonAnchor(in: self) }
        if viewModel.pane == .privacyAndSecurity, viewModel.lockStocks.isSearchOpen { return lockScreenStocksView?.plusButtonAnchor(in: self) }
        return nil
    }

    private func syncSearchPopover() {
        guard let search = viewModel.openSearch, let anchor = searchAnchor else {
            searchPopoverWindow?.dismiss()
            searchPopoverWindow = nil
            searchPopoverHost?.removeFromSuperview()
            searchPopoverHost = nil
            searchPopoverView = nil
            searchPopoverContent = nil
            return
        }

        if let content = searchPopoverContent {
            content.reloadFromViewModel()
            placeSearchPopover(at: anchor)
            return
        }

        let content = SymbolSearchPopoverContentView(viewModel: search, theme: theme)
        content.onUserActivity = { [weak self] in self?.onUserActivity?() }
        // The stock that was added is selected in the list, where Delete takes it out again.
        viewModel.lockStocks.onAdded = { [weak self] in self?.lockScreenStocksView?.listBoxView.takeKeyboard() }
        viewModel.lockStocks.onSearchLeft = { [weak self] in self?.lockScreenStocksView?.plusButton.takeKeyboard() }
        // Closed, the button has the keyboard again; when the strip is full by now, its chips have it.
        viewModel.stripSearch.onClosed = { [weak self] _ in
            guard let strip = self?.marketStripReorderView else { return }
            if strip.addButton.isEnabled { strip.addButton.takeKeyboard() } else { strip.takeKeyboard() }
        }
        let pop = KeelPopoverView(
            contentView: content,
            contentInsets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10),
            theme: theme,
            onCancel: { [weak search] in search?.close() }
        )
        pop.setAccessibilityLabel(search.title)
        // In a window of its own the popover has the whole screen; the card below it still hears the click that closes it.
        let window = opensPopoversInWindows ?? (isInOwnWindow && AuxiliaryWindowHost.canPresentWindows()) ? window : nil
        let host = PopoverCatcherView(overlayView: window == nil ? pop : NSView()) { [weak search] in search?.close() }
        addSubview(host)
        searchPopoverHost = host
        searchPopoverView = pop
        searchPopoverContent = content
        searchPopoverWindow = window.map { window in
            SettingsPopoverWindow(popover: pop, of: window) { [weak search] in search?.close() }
        }
        placeSearchPopover(at: anchor)
    }

    private func placeSearchPopover(at anchor: CGRect) {
        guard let content = searchPopoverContent, let pop = searchPopoverView else { return }
        searchPopoverHost?.frame = bounds
        if let searchPopoverWindow {
            searchPopoverWindow.place(at: anchor, bodySize: content.preferredBodySize, in: self)
        } else {
            _ = pop.place(
                at: anchor, bodySize: content.preferredBodySize, preferredSide: .bottom, alignment: .start, bounds: bounds.insetBy(dx: 8, dy: 8)
            )
        }
    }

    private func syncChangePinSheet() {
        guard let form = viewModel.pinForm else {
            changePinSheet?.removeFromSuperview()
            changePinSheet = nil
            return
        }
        if let existing = changePinSheet {
            existing.form = form
            existing.theme = theme
            existing.frame = bounds
        } else {
            let sheet = ChangePinSheet(viewModel: viewModel, form: form, theme: theme)
            sheet.onUserActivity = { [weak self] in self?.onUserActivity?() }
            sheet.frame = bounds
            addSubview(sheet)
            changePinSheet = sheet
        }
    }

    func clearSidebarHover() {
        sidebarView.clearHover()
    }

    override func layout() {
        super.layout()
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let sidebarW: CGFloat = 200
        let mainX: CGFloat = sidebarW
        let mainW = max(0, rect.width - sidebarW)

        sidebarView.frame = CGRect(x: 1, y: 1, width: sidebarW - 1, height: rect.height - 2)

        let contentY: CGFloat = 42

        scrollView.frame = CGRect(
            x: mainX,
            y: contentY,
            width: mainW,
            height: max(0, rect.height - contentY)
        )

        for _ in 0..<2 where abs(formDocumentView.bounds.width - max(320, scrollView.contentSize.width)) > 0.5 {
            rebuildFormSections()
        }

        if searchPopoverContent != nil {
            for box in [lockScreenStocksView, marketStripReorderView] as [NSView?] { box?.layoutSubtreeIfNeeded() }
            if let searchAnchor { placeSearchPopover(at: searchAnchor) }
        }
        changePinSheet?.frame = rect
    }

    override func mouseDown(with event: NSEvent) {
        onUserActivity?()
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        onUserActivity?()
        super.scrollWheel(with: event)
    }

    override func keyDown(with event: NSEvent) {
        onUserActivity?()
        if let search = viewModel.openSearch, let keyInput = MainWindowController.convertKeyEvent(event, in: window) {
            answer(event, in: viewModel.store.keyAnswers) { await search.handleKey(keyInput) }
            return
        }
        if let keyInput = MainWindowController.convertKeyEvent(event, in: window),
           viewModel.handleKey(keyInput) {
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let r = isInOwnWindow ? 0 : KeelMetrics.windowCornerRadius
        NSGraphicsContext.saveGraphicsState()
        let clipPath = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
        clipPath.addClip()

        theme.background.setFill()
        rect.fill()

        let sidebarW: CGFloat = 200
        let sideRect = CGRect(x: 0, y: 0, width: sidebarW, height: rect.height)
        theme.sidebarBackground.setFill()
        sideRect.fill()

        theme.line.setFill()
        CGRect(x: sidebarW - 0.5, y: 0, width: 0.5, height: rect.height).fill()

        let mainX: CGFloat = sidebarW
        let mainW = max(0, rect.width - sidebarW)
        let titleH = KeelTextStyle.title2.lineHeight
        let titleRect = CGRect(x: mainX + 20, y: (KeelMetrics.toolbarHeight - titleH) * 0.5, width: max(0, mainW - 40), height: titleH)
        KeelTypography.drawSingleLine(
            viewModel.title,
            in: titleRect,
            font: PanelLook.titleFont,
            color: theme.text,
            alignment: .left
        )

        NSGraphicsContext.restoreGraphicsState()
        if !isInOwnWindow {
            KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 1.0, color: theme.line)
        }
    }
}

// MARK: - Settings Left Sidebar (`200 pt`)

@MainActor
private final class SettingsSidebarView: KeelFlippedView, KeelThemeable {
    var isInOwnWindow = false { didSet { needsDisplay = true } }
    var panes: [SettingsPaneRow] = [] {
        didSet {
            if let idx = hoveredPaneIndex, !panes.indices.contains(idx) {
                hoveredPaneIndex = nil
            }
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onClose: (() -> Void)?
    var onSelectPane: ((SettingsPane) -> Void)?

    private var hoveredPaneIndex: Int?
    private var trackingAreaRef: NSTrackingArea?
    private var closeObserver: (any NSObjectProtocol)?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard clearHover else { return }
            self?.clearHover()
        }
    }

    isolated deinit {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }

    func clearHover() {
        guard hoveredPaneIndex != nil else { return }
        hoveredPaneIndex = nil
        needsDisplay = true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
        if newWindow == nil { clearHover() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.clearHover() }
            }
        } else {
            clearHover()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func updateHover(for event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let next = panes.indices.first(where: { rowRect(at: $0).contains(pt) })
        guard next != hoveredPaneIndex else { return }
        hoveredPaneIndex = next
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(for: event)
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(for: event)
    }

    override func mouseExited(with event: NSEvent) {
        clearHover()
    }

    /// The panes are drawn; VoiceOver gets one element for each.
    override func accessibilityChildren() -> [Any]? {
        panes.enumerated().map { index, pane in
            KeelChoiceElement.make(label: pane.title, rect: rowRect(at: index), in: self, isSelected: pane.isSelected) { [weak self] in
                self?.onSelectPane?(pane.id)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var closeControlsRect: CGRect {
        CGRect(x: 16, y: 16, width: 66, height: 20)
    }

    private func rowRect(at index: Int) -> CGRect {
        let y: CGFloat = 51 + CGFloat(index) * 34
        return CGRect(x: 9, y: y, width: max(0, bounds.width - 19), height: 32)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !isInOwnWindow, closeControlsRect.contains(pt) {
            onClose?()
            return
        }
        if let idx = panes.indices.first(where: { rowRect(at: $0).contains(pt) }) {
            onSelectPane?(panes[idx].id)
            return
        }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        if !isInOwnWindow {
            PanelLook.drawCloseButton(at: CGPoint(
                x: WindowHeadChrome.closeButtonOrigin.x - frame.minX,
                y: WindowHeadChrome.closeButtonOrigin.y - frame.minY
            ))
        }

        for (idx, pane) in panes.enumerated() {
            let rRect = rowRect(at: idx)
            if pane.isSelected {
                KeelDrawing.fillRoundedRect(rRect, radius: 7.5, color: theme.selectedRowOverlay)
            } else if hoveredPaneIndex == idx {
                KeelDrawing.fillRoundedRect(rRect, radius: 7.5, color: theme.hoverOverlay)
            }

            let iconBox = CGRect(x: rRect.minX + 9, y: rRect.midY - 10, width: 20, height: 20)
            KeelDrawing.drawIcon(pane.id.icon, box: 20, in: iconBox, color: theme.accent)

            let textRect = CGRect(x: iconBox.maxX + 7.5, y: rRect.minY, width: max(0, rRect.maxX - 8 - (iconBox.maxX + 7.5)), height: rRect.height)
            KeelTypography.drawSingleLine(
                pane.title,
                in: textRect,
                font: KeelTypography.systemFont(ofSize: 13, weight: pane.isSelected ? .semibold : .regular, tabularDigits: false),
                color: theme.text,
                alignment: .left
            )
        }
    }
}

// MARK: - Section Subviews (`Appearance`, `Rows`, `Notification Matrix`)

/// The view of one group of a pane.
@MainActor
protocol SettingsSectionCard: NSView {
    func preferredHeight(forWidth width: CGFloat) -> CGFloat
}

extension MarketStripReorderView: SettingsSectionCard {}
extension LockScreenStocksView: SettingsSectionCard {}

@MainActor
private final class SectionTitleView: KeelFlippedView, KeelThemeable {
    var title: String {
        didSet {
            setAccessibilityLabel(title)
            needsDisplay = true
        }
    }
    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    init(title: String, theme: KeelTheme) {
        self.title = title
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            title,
            in: bounds,
            font: KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .left
        )
    }
}

/// `Auto | Light | Dark` miniature window-preview chooser at the top of `Settings › General` (`settings.css` `.sg-prevs`).
@MainActor
private final class AppearancePreviewSectionView: KeelFlippedView, KeelThemeable, SettingsSectionCard {
    var options: [SettingsOption] {
        didSet { needsDisplay = true }
    }
    var helpText: String {
        didSet { needsDisplay = true }
    }
    let onSelect: (SettingChange) -> Void

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }
    var searchHighlightAlpha: CGFloat = 0 {
        didSet { if searchHighlightAlpha != oldValue { needsDisplay = true } }
    }

    init(
        options: [SettingsOption],
        helpText: String,
        theme: KeelTheme,
        onSelect: @escaping (SettingChange) -> Void
    ) {
        self.options = options
        self.helpText = helpText
        self.theme = theme
        self.onSelect = onSelect
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func accessibilityChildren() -> [Any]? {
        options.enumerated().map { index, option in
            KeelChoiceElement.make(label: option.title, rect: cardSlotRect(at: index), in: self, isSelected: option.isSelected) { [weak self] in
                self?.onSelect(option.change)
            }
        } + [KeelChoiceElement.text(helpText, rect: helpRect(forWidth: bounds.width), in: self)]
    }

    private func helpHeight(forWidth width: CGFloat) -> CGFloat {
        let availW = max(120, width - 28)
        let attrs = KeelTypography.attributes(style: .subheadline, color: theme.muted, tabularDigits: false, lineBreakMode: .byWordWrapping)
        return max(14, PanelLook.height(of: helpText, attributes: attrs, width: availW))
    }

    private func helpRect(forWidth width: CGFloat) -> CGRect {
        CGRect(x: 14, y: 90, width: max(0, width - 28), height: helpHeight(forWidth: width))
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        max(116, 90 + helpHeight(forWidth: width) + 12)
    }

    private func cardSlotRect(at index: Int) -> CGRect {
        let slotW: CGFloat = 76
        let gap: CGFloat = 18
        let x = 14 + CGFloat(index) * (slotW + gap)
        return CGRect(x: x, y: 12, width: slotW, height: 70)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = options.indices.first(where: { cardSlotRect(at: $0).contains(pt) }) {
            onSelect(options[idx].change)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        PanelLook.drawBox(rect, theme: theme)
        if searchHighlightAlpha > 0 {
            KeelDrawing.fillRoundedRect(rect, radius: PanelLook.boxRadius, color: theme.selectedRowOverlay.faded(by: searchHighlightAlpha))
        }

        for (idx, opt) in options.enumerated() {
            let slot = cardSlotRect(at: idx)
            let thumb = CGRect(x: slot.minX, y: slot.minY, width: 76, height: 50)

            NSGraphicsContext.saveGraphicsState()
            let clip = NSBezierPath(roundedRect: thumb, xRadius: 7, yRadius: 7)
            clip.addClip()

            switch opt.change {
            case .theme(.light):
                KeelTheme.srgb(0xF4, 0xF6, 0xF4).setFill()
                thumb.fill()
                drawPreviewChrome(in: thumb, blockColor: KeelTheme.srgb(0xDC, 0xE0, 0xDC))
            case .theme(.dark):
                KeelTheme.srgb(0x16, 0x16, 0x1C).setFill()
                thumb.fill()
                drawPreviewChrome(in: thumb, blockColor: KeelTheme.srgb(0x32, 0x32, 0x3B))
            default:
                KeelTheme.srgb(0xF4, 0xF6, 0xF4).setFill()
                thumb.fill()
                // The edge between light and dark leans, 20 degrees from upright.
                let lean = thumb.height * 0.5 * tan(20 * .pi / 180)
                let dark = NSBezierPath()
                dark.move(to: CGPoint(x: thumb.midX + lean, y: thumb.minY))
                dark.line(to: CGPoint(x: thumb.maxX, y: thumb.minY))
                dark.line(to: CGPoint(x: thumb.maxX, y: thumb.maxY))
                dark.line(to: CGPoint(x: thumb.midX - lean, y: thumb.maxY))
                dark.close()
                KeelTheme.srgb(0x16, 0x16, 0x1C).setFill()
                dark.fill()
                drawPreviewChrome(in: thumb, blockColor: KeelTheme.srgb(0x80, 0x80, 0x88, alpha: 0.55))
            }
            NSGraphicsContext.restoreGraphicsState()

            if opt.isSelected {
                KeelDrawing.strokeRoundedRect(thumb.insetBy(dx: -2, dy: -2), radius: 9, lineWidth: 2.0, color: theme.panel)
                KeelDrawing.strokeRoundedRect(thumb.insetBy(dx: -4, dy: -4), radius: 11, lineWidth: 2.0, color: theme.tint)
            } else {
                KeelDrawing.strokeRoundedRect(thumb.insetBy(dx: -1, dy: -1), radius: 8, lineWidth: 1.0, color: theme.line)
            }

            KeelTypography.drawSingleLine(
                opt.title,
                in: CGRect(x: slot.minX - 6, y: thumb.maxY + 5, width: slot.width + 12, height: 15),
                font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.text,
                alignment: .center
            )
        }

        KeelTypography.drawWrapped(
            helpText,
            in: helpRect(forWidth: rect.width),
            style: .subheadline,
            color: theme.muted,
            alignment: .left
        )
    }

    private func drawPreviewChrome(in thumb: CGRect, blockColor: NSColor) {
        KeelDrawing.fillRoundedRect(CGRect(x: thumb.minX, y: thumb.minY, width: 22, height: thumb.height), radius: 2, color: blockColor)
        KeelDrawing.fillRoundedRect(CGRect(x: thumb.minX + 28, y: thumb.minY + 8, width: 40, height: 5), radius: 2, color: blockColor)
        KeelDrawing.fillRoundedRect(CGRect(x: thumb.minX + 28, y: thumb.minY + 18, width: 30, height: 22), radius: 2, color: blockColor)
    }
}

/// Standard grouped rows card (`gbox` > `form-row`) rendering `segments`, `popUp`, `toggle`, `field`, `info`, `meter`, `button`, and `statement`.
@MainActor
private final class SettingsRowsGroupCardView: KeelFlippedView, KeelThemeable, KeelChoiceSurface, SettingsSectionCard {
    private(set) var rows: [SettingsRow]
    let viewModel: SettingsViewModel
    let onUserActivity: () -> Void

    override var mouseDownCanMoveWindow: Bool { false }

    var theme: KeelTheme {
        didSet {
            if theme.isWindowInactive {
                var active = theme
                active.isWindowInactive = false
                theme = active
                return
            }
            let childTheme = theme.onChoiceSurface
            for entry in rowControls {
                entry.primaryView?.applyKeelTheme(childTheme)
            }
            needsLayout = true
            needsDisplay = true
        }
    }

    private struct RowLayoutEntry {
        var row: SettingsRow
        let primaryView: NSView?
        var secondaryInfoText: String?
        var rowFrame: CGRect = .zero
    }

    private var rowControls: [RowLayoutEntry] = []
    private var highlightedRowId: String?
    private var highlightAlpha: CGFloat = 0

    func setSearchHighlight(rowId: String?, alpha: CGFloat) {
        let matchesHere = rowId.map { id in rows.contains { $0.id == id } } ?? false
        let nextId = matchesHere && alpha > 0 ? rowId : nil
        let nextAlpha = nextId != nil ? alpha : 0
        guard nextId != highlightedRowId || nextAlpha != highlightAlpha else { return }
        highlightedRowId = nextId
        highlightAlpha = nextAlpha
        needsDisplay = true
    }

    func rowRect(forId id: String) -> CGRect? {
        layoutSubtreeIfNeeded()
        return rowControls.first { $0.row.id == id }?.rowFrame
    }

    /// Return in Host leads to Port while that is empty.
    private func takeKeyboard(in field: SettingsField) {
        rowControls.first { if case .field(let state) = $0.row.control { state.field == field } else { false } }?.primaryView?.takeKeyboard()
    }

    func control(ofRow id: String) -> NSView? { rowControls.first { $0.row.id == id }?.primaryView }

    init(
        rows: [SettingsRow],
        viewModel: SettingsViewModel,
        theme: KeelTheme,
        onUserActivity: @escaping () -> Void
    ) {
        self.rows = rows
        self.viewModel = viewModel
        self.theme = theme.onChoiceSurface
        self.onUserActivity = onUserActivity
        super.init(frame: .zero)
        buildRowControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Puts new values into the controls that are there. False when the rows are other rows, which need controls of their own.
    func take(rows newRows: [SettingsRow]) -> Bool {
        guard rows.elementsEqual(newRows, by: Self.keepsControl) else { return false }
        guard rows != newRows else { return true }
        rows = newRows
        for (idx, row) in newRows.enumerated() where rowControls[idx].row != row {
            rowControls[idx].row = row
            update(&rowControls[idx])
        }
        needsLayout = true
        needsDisplay = true
        return true
    }

    private static func keepsControl(_ old: SettingsRow, _ new: SettingsRow) -> Bool {
        // The line of the connection is there in every state: the fields above it keep the keyboard.
        if old.id == new.id, case .connection = old.control, case .connection = new.control { return true }
        guard old.id == new.id, old.label == new.label else { return false }
        switch (old.control, new.control) {
        case (.segments, .segments), (.popUp, .popUp), (.toggle, .toggle), (.info, .info), (.meter, .meter),
             (.button, .button), (.statement, .statement):
            return true
        case (.field(let former), .field(let next)):
            return former.field == next.field
        default:
            return false
        }
    }

    /// A button says its own title: the line it stands in is its help.
    private static func spokenHelp(_ row: SettingsRow) -> String? {
        if case .button = row.control { [row.label, row.help].compactMap(\.self).joined(separator: " ") } else { row.help }
    }

    /// Esc puts the old value back only where a wrong one stands; otherwise it closes the window, as always.
    private func takesBack(_ state: SettingsFieldState) -> (() -> Void)? {
        guard state.field.isOfGateway, !state.isValid else { return nil }
        return { [weak self] in _ = self?.viewModel.takeBackWrongEntry(state.field) }
    }

    private func update(_ entry: inout RowLayoutEntry) {
        entry.primaryView?.setAccessibilityHelp(Self.spokenHelp(entry.row))
        switch entry.row.control {
        case .segments(let options):
            let control = entry.primaryView as? KeelSegmentedControl
            control?.segments = options.enumerated().map { KeelSegmentItem(id: "\($0.offset)", title: $0.element.title) }
            control?.selectedId = options.firstIndex(where: \.isSelected).map(String.init)
        case .popUp(let options):
            let control = entry.primaryView as? KeelPopUpButton
            control?.options = options.enumerated().map {
                KeelMenuChoiceOption(id: "\($0.offset)", title: $0.element.title, trailingText: $0.element.trailing)
            }
            control?.selectedId = options.firstIndex(where: \.isSelected).map(String.init)
        case .toggle(let toggle):
            let control = entry.primaryView as? KeelSwitch
            control?.isOn = toggle.isOn
            control?.isEnabled = toggle.change != nil
            control?.toolTip = toggle.offReason
        case .field(let state):
            let control = entry.primaryView as? KeelTextField
            control?.text = state.text
            control?.errorText = state.isValid ? nil : " "
            control?.onCancel = takesBack(state)
        case .info(let text):
            entry.secondaryInfoText = text
        case .meter(let meter):
            let control = entry.primaryView as? KeelMeterView
            control?.value = meter.fraction * 100.0
            control?.tone = Self.tone(of: meter)
        case .button(let spec):
            entry.secondaryInfoText = spec.text.isEmpty ? nil : spec.text
            let control = entry.primaryView as? KeelButton
            control?.title = spec.title
            control?.isEnabled = spec.offReason == nil
            control?.disabledReason = spec.offReason
        case .statement:
            break
        case .connection(let connection):
            (entry.primaryView as? SettingsConnectionView)?.show(connection, row: entry.row)
        }
    }

    private static func tone(of meter: SettingsMeter) -> KeelMeterTone {
        switch meter.band {
        case .normal: .normal
        case .warning: .warning
        case .critical: .critical
        }
    }

    /// The options that row `index` shows now.
    private func options(ofRow index: Int) -> [SettingsOption] {
        switch rows[index].control {
        case .segments(let options), .popUp(let options): options
        default: []
        }
    }

    private func choose(_ optionId: String, inRow index: Int) {
        let options = options(ofRow: index)
        guard let choice = Int(optionId), options.indices.contains(choice) else { return }
        onUserActivity()
        Task { @MainActor in
            await viewModel.perform(options[choice].change)
        }
    }

    private func buildRowControls() {
        for (rowIndex, row) in rows.enumerated() {
            var controlView: NSView?
            var trailingText: String?

            switch row.control {
            case .segments(let options):
                let segItems = options.enumerated().map { idx, opt in
                    KeelSegmentItem(id: "\(idx)", title: opt.title)
                }
                let selectedIdx = options.firstIndex(where: \.isSelected).map(String.init)
                let seg = KeelSegmentedControl(
                    segments: segItems,
                    selectedId: selectedIdx,
                    visualStyle: .content,
                    size: .medium,
                    accessibilityLabel: row.label,
                    theme: theme,
                    onSelect: { [weak self] selectedId in self?.choose(selectedId, inRow: rowIndex) }
                )
                addSubview(seg)
                controlView = seg

            case .popUp(let options):
                let menuOptions = options.enumerated().map { idx, opt in
                    KeelMenuChoiceOption(id: "\(idx)", title: opt.title, trailingText: opt.trailing)
                }
                let selectedIdx = options.firstIndex(where: \.isSelected).map(String.init)
                let pop = KeelPopUpButton(
                    options: menuOptions,
                    selectedId: selectedIdx,
                    style: .plainFormRow,
                    size: .medium,
                    accessibilityLabel: row.label,
                    theme: theme,
                    onSelect: { [weak self] selectedId in self?.choose(selectedId, inRow: rowIndex) }
                )
                addSubview(pop)
                controlView = pop

            case .toggle(let toggle):
                let sw = KeelSwitch(
                    isOn: toggle.isOn,
                    accessibilityLabel: row.label,
                    isEnabled: toggle.change != nil,
                    theme: theme,
                    onToggle: { [weak self] _ in
                        guard let self, case .toggle(let toggle) = self.rows[rowIndex].control, let change = toggle.change else { return }
                        self.onUserActivity()
                        Task { @MainActor in
                            await self.viewModel.perform(change)
                        }
                    }
                )
                if let why = toggle.offReason, !why.isEmpty {
                    sw.toolTip = why
                }
                addSubview(sw)
                controlView = sw

            case .field(let fieldState):
                let tf = KeelTextField(
                    text: fieldState.text,
                    placeholder: row.placeholder,
                    errorText: fieldState.isValid ? nil : " ",
                    accessibilityLabel: row.label,
                    size: .medium,
                    alignment: .right,
                    theme: theme,
                    onTextChanged: { [weak self] text in
                        self?.onUserActivity()
                        self?.viewModel.typeField(fieldState.field, text)
                    },
                    onCommit: { [weak self] _ in
                        guard let self else { return }
                        self.onUserActivity()
                        Task { @MainActor in
                            let next = await self.viewModel.returnPressed(in: fieldState.field)
                            if let next { self.takeKeyboard(in: next) }
                        }
                    }
                )
                tf.usesFiguresFont = (fieldState.field != .gatewayHost)
                tf.onLeave = { [weak self] _ in
                    Task { @MainActor in await self?.viewModel.commitField(fieldState.field) }
                }
                tf.isPrivate = fieldState.field.isPrivate
                tf.onCancel = takesBack(fieldState)
                addSubview(tf)
                controlView = tf

            case .info(let text):
                trailingText = text

            case .meter(let meter):
                let meterView = KeelMeterView(
                    value: meter.fraction * 100.0,
                    maximum: 100.0,
                    tone: Self.tone(of: meter),
                    accessibilityLabel: row.label,
                    theme: theme
                )
                addSubview(meterView)
                controlView = meterView

            case .button(let spec):
                trailingText = spec.text.isEmpty ? nil : spec.text
                let btn = KeelButton(
                    title: spec.title,
                    role: .standard,
                    size: .medium,
                    isEnabled: spec.offReason == nil,
                    disabledReason: spec.offReason,
                    theme: theme,
                    onAction: { [weak self] in
                        guard let self, case .button(let spec) = self.rows[rowIndex].control else { return }
                        self.onUserActivity()
                        Task { @MainActor in
                            await self.viewModel.perform(spec.command)
                        }
                    }
                )
                addSubview(btn)
                controlView = btn

            case .statement:
                break

            case .connection(let connection):
                let view = SettingsConnectionView(theme: theme) { [weak self] in
                    guard let self else { return }
                    self.onUserActivity()
                    Task { @MainActor in await self.viewModel.perform(.connect) }
                }
                view.show(connection, row: row)
                addSubview(view)
                controlView = view
            }

            controlView?.setAccessibilityHelp(Self.spokenHelp(row))
            rowControls.append(RowLayoutEntry(row: row, primaryView: controlView, secondaryInfoText: trailingText))
        }
    }

    /// A control says its line by itself. A line without one, or with a value beside it, is drawn, and read here.
    override func accessibilityChildren() -> [Any]? {
        rowControls.flatMap { entry -> [Any] in
            var spoken: [Any] = []
            let isStatement = entry.row.control == .statement
            if entry.primaryView == nil || entry.secondaryInfoText != nil {
                spoken.append(KeelChoiceElement.text(
                    entry.row.label,
                    value: isStatement ? entry.row.help : entry.secondaryInfoText,
                    help: isStatement ? nil : entry.row.help,
                    rect: entry.rowFrame,
                    in: self
                ))
            }
            return spoken + NSAccessibility.unignoredChildren(from: entry.primaryView.map { [$0] } ?? [])
        }
    }

    private func controlWidth(for entry: RowLayoutEntry) -> CGFloat {
        guard let v = entry.primaryView else { return 0 }
        switch entry.row.control {
        case .field(let state):
            switch state.field {
            case .gatewayHost: return 200
            case .riskPerTrade: return 100
            default: return 100
            }
        case .meter:
            return 120
        case .toggle:
            return KeelMetrics.switchSize.width
        case .connection:
            return (v as? SettingsConnectionView)?.trailingWidth ?? 0
        default:
            return v.intrinsicContentSize.width
        }
    }

    private func controlHeight(for entry: RowLayoutEntry) -> CGFloat {
        guard let view = entry.primaryView else { return 0 }
        switch entry.row.control {
        case .meter: return 8
        case .toggle: return 20
        case .field, .connection, .popUp: return KeelControlSize.medium.height
        default: return view.intrinsicContentSize.height
        }
    }

    private func computeRowRects(forWidth totalW: CGFloat) -> [CGRect] {
        var y: CGFloat = 0
        var rects: [CGRect] = []

        for entry in rowControls {
            let ctlW = controlWidth(for: entry)
            var trailReserve = ctlW > 0 ? (ctlW + 10) : 0
            if let sec = entry.secondaryInfoText, !sec.isEmpty {
                let secW = KeelTypography.measureSingleLine(sec, font: KeelTypography.font(.body)).width
                trailReserve += ceil(secW) + 2 + (ctlW > 0 ? 8 : 10)
            }
            if case .statement = entry.row.control {
                trailReserve = 0
            }

            let textAvailW = max(120, totalW - 20 - trailReserve)
            let labelAttrs = KeelTypography.attributes(
                style: .body,
                color: theme.text,
                emphasized: entry.row.control == .statement,
                tabularDigits: true,
                lineBreakMode: .byWordWrapping
            )
            let labelH = ceil((entry.row.label as NSString).boundingRect(
                with: CGSize(width: textAvailW, height: 120),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: labelAttrs
            ).height)

            var helpH: CGFloat = 0
            for help in [entry.row.help, entry.row.roomFor] {
                guard let help, !help.isEmpty else { continue }
                let helpAttrs = KeelTypography.attributes(
                    style: .subheadline,
                    color: theme.muted,
                    emphasized: entry.row.control == .statement,
                    tabularDigits: true,
                    lineBreakMode: .byWordWrapping
                )
                helpH = max(helpH, 2 + ceil((help as NSString).boundingRect(
                    with: CGSize(width: textAvailW, height: 120),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: helpAttrs
                ).height))
            }

            // Eight points above and below what is taller, the texts or the control, and a line between two rows.
            let rowH = max(36, 16 + labelH + helpH, 16 + controlHeight(for: entry))
            rects.append(CGRect(x: 0, y: y, width: totalW, height: rowH))
            y += rowH + 1
        }
        return rects
    }

    private static func isConnection(_ entry: RowLayoutEntry) -> Bool {
        if case .connection = entry.row.control { true } else { false }
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        computeRowRects(forWidth: width).last?.maxY ?? 0
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        guard w > 0 else { return }
        let rects = computeRowRects(forWidth: w)

        for idx in rowControls.indices where idx < rects.count {
            rowControls[idx].rowFrame = rects[idx]
            if let ctl = rowControls[idx].primaryView {
                let cw = controlWidth(for: rowControls[idx])
                let ch = controlHeight(for: rowControls[idx])
                let cx = w - 10 - cw
                let cy = rects[idx].midY - ch * 0.5
                ctl.frame = CGRect(x: cx, y: cy, width: cw, height: ch)
                // It draws its whole line.
                if Self.isConnection(rowControls[idx]) { ctl.frame = rects[idx].insetBy(dx: 10, dy: 0) }
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        PanelLook.drawBox(rect, theme: theme)

        if highlightAlpha > 0, let highlightedRowId, let hit = rowControls.first(where: { $0.row.id == highlightedRowId }) {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect, xRadius: PanelLook.boxRadius, yRadius: PanelLook.boxRadius).addClip()
            theme.selectedRowOverlay.faded(by: highlightAlpha).setFill()
            hit.rowFrame.fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        for (idx, entry) in rowControls.enumerated() {
            let rRect = entry.rowFrame
            if idx > 0 {
                PanelLook.drawSeparator(atY: rRect.minY - 1, width: rect.width, theme: theme)
            }

            if Self.isConnection(entry) { continue }
            let ctlW = controlWidth(for: entry)
            // A value stands nearer to its button than a label does.
            let gap: CGFloat = (entry.secondaryInfoText ?? "").isEmpty ? 8 : 6
            var trailingLimitX: CGFloat = rect.width - 10 - (ctlW > 0 ? ctlW + gap : 0)

            if let secText = entry.secondaryInfoText, !secText.isEmpty {
                let secFont = PeekStageBuilder.isFigureText(secText)
                    ? KeelTypography.figures(.body)
                    : KeelTypography.font(.body, tabularDigits: false)
                let secW = ceil(KeelTypography.measureSingleLine(secText, font: secFont).width) + 2
                let secRect: CGRect
                secRect = CGRect(x: trailingLimitX - secW, y: rRect.minY, width: secW, height: rRect.height)
                trailingLimitX = secRect.minX - 10
                KeelTypography.drawSingleLine(secText, in: secRect, font: secFont, color: theme.muted, alignment: .right)
            }

            let textX: CGFloat = 10
            let textW: CGFloat = max(0, trailingLimitX - 10)
            let isStatement = (entry.row.control == .statement)

            if let help = entry.row.help, !help.isEmpty {
                // Between the lines above and below, also when the control beside it is the taller of the two.
                let texts = CGRect(x: textX, y: rRect.minY + 8, width: textW, height: rRect.height - 16)
                let usedLabelH = KeelTypography.drawWrapped(
                    entry.row.label,
                    in: texts,
                    style: .body,
                    color: theme.text,
                    emphasized: isStatement,
                    alignment: .left
                )
                KeelTypography.drawWrapped(
                    help,
                    in: CGRect(x: textX, y: texts.minY + usedLabelH + 1, width: textW, height: max(14, rRect.height - usedLabelH - 10)),
                    style: .subheadline,
                    color: theme.muted,
                    emphasized: isStatement,
                    alignment: .left
                )
            } else {
                KeelTypography.drawSingleLine(
                    entry.row.label,
                    in: CGRect(x: textX, y: rRect.minY, width: textW, height: rRect.height),
                    font: KeelTypography.font(.body, emphasized: isStatement),
                    color: theme.text,
                    alignment: .left
                )
            }
        }
    }
}

/// Three-column `In Keel | macOS | Sound` notification matrix card in `Settings › Notifications` (`settings.html` `.sg-mh`/`.sg-mc`).
@MainActor
private final class NotificationMatrixCardView: KeelFlippedView, KeelThemeable, SettingsSectionCard {
    let columns: [String]
    private(set) var rows: [NotificationMatrixRow]
    let onToggle: (SettingChange) -> Void

    override var mouseDownCanMoveWindow: Bool { false }

    var theme: KeelTheme {
        didSet {
            if theme.isWindowInactive {
                var active = theme
                active.isWindowInactive = false
                theme = active
                return
            }
            for rowSwitches in switchMatrix {
                for sw in rowSwitches { sw.theme = theme }
            }
            needsLayout = true
            needsDisplay = true
        }
    }

    private var switchMatrix: [[KeelSwitch]] = []
    private var rowFrames: [CGRect] = []
    private var highlightedRowId: String?
    private var highlightWholeCard = false
    private var highlightAlpha: CGFloat = 0
    private let headerHeight: CGFloat = 26
    private let colWidth: CGFloat = 64
    private let colGap: CGFloat = 10

    func setSearchHighlight(targetId: String?, sectionId: String, alpha: CGFloat) {
        let whole = (targetId == sectionId) && alpha > 0
        let rowMatch = (!whole && alpha > 0) ? targetId.flatMap { id in
            rows.contains { "notify.\($0.id.rawValue)" == id } ? id : nil
        } : nil
        let nextAlpha = (whole || rowMatch != nil) ? alpha : 0
        guard whole != highlightWholeCard || rowMatch != highlightedRowId || nextAlpha != highlightAlpha else { return }
        highlightWholeCard = whole
        highlightedRowId = rowMatch
        highlightAlpha = nextAlpha
        needsDisplay = true
    }

    func rowRect(forId id: String) -> CGRect? {
        layoutSubtreeIfNeeded()
        guard let idx = rows.firstIndex(where: { "notify.\($0.id.rawValue)" == id }), idx < rowFrames.count else { return nil }
        return rowFrames[idx]
    }

    init(
        columns: [String],
        rows: [NotificationMatrixRow],
        theme: KeelTheme,
        onToggle: @escaping (SettingChange) -> Void
    ) {
        self.columns = columns
        self.rows = rows
        self.theme = theme
        self.onToggle = onToggle
        super.init(frame: .zero)

        for (rowIndex, row) in rows.enumerated() {
            var switches: [KeelSwitch] = []
            for (cellIndex, cell) in row.cells.enumerated() {
                let sw = KeelSwitch(
                    isOn: cell.isOn,
                    accessibilityLabel: cell.accessibilityLabel,
                    isEnabled: cell.change != nil,
                    theme: theme,
                    onToggle: { [weak self] _ in
                        if let change = self?.rows[rowIndex].cells[cellIndex].change {
                            onToggle(change)
                        }
                    }
                )
                if let why = cell.offReason, !why.isEmpty {
                    sw.toolTip = why
                }
                addSubview(sw)
                switches.append(sw)
            }
            switchMatrix.append(switches)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Puts new states into the switches that are there. False when the rows or columns are others.
    func take(columns newColumns: [String], rows newRows: [NotificationMatrixRow]) -> Bool {
        let keepsSwitches = columns == newColumns && rows.elementsEqual(newRows) {
            $0.id == $1.id && $0.title == $1.title
                && $0.cells.map(\.accessibilityLabel) == $1.cells.map(\.accessibilityLabel)
        }
        guard keepsSwitches else { return false }
        guard rows != newRows else { return true }
        rows = newRows
        for (switches, row) in zip(switchMatrix, newRows) {
            for (toggle, cell) in zip(switches, row.cells) {
                toggle.isOn = cell.isOn
                toggle.isEnabled = cell.change != nil
                toggle.toolTip = cell.offReason
            }
        }
        return true
    }

    /// The columns with the space before each of them.
    private var columnsWidth: CGFloat { (colWidth + colGap) * CGFloat(max(1, columns.count)) }

    private func computeRowFrames(forWidth width: CGFloat) -> [CGRect] {
        let labelW = max(120, width - 20 - columnsWidth)
        let attrs = KeelTypography.attributes(style: .body, color: theme.text, tabularDigits: false, lineBreakMode: .byWordWrapping)
        var y = headerHeight + 1
        var frames: [CGRect] = []
        for row in rows {
            let h = ceil((row.title as NSString).boundingRect(
                with: CGSize(width: labelW, height: 80),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            ).height)
            let rowH = max(36, h + 16)
            frames.append(CGRect(x: 0, y: y, width: width, height: rowH))
            y += rowH + 1
        }
        return frames
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        computeRowFrames(forWidth: width).last?.maxY ?? headerHeight
    }

    private func columnCenterX(colIndex: Int, totalWidth: CGFloat) -> CGFloat {
        let count = CGFloat(columns.count)
        return totalWidth - 10 - (count - CGFloat(colIndex) - 1) * (colWidth + colGap) - colWidth * 0.5
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        guard w > 0 else { return }
        rowFrames = computeRowFrames(forWidth: w)
        let swW = KeelMetrics.switchSize.width
        for (rIdx, switches) in switchMatrix.enumerated() where rIdx < rowFrames.count {
            let rRect = rowFrames[rIdx]
            for (cIdx, sw) in switches.enumerated() {
                let cx = columnCenterX(colIndex: cIdx, totalWidth: w)
                sw.frame = CGRect(x: (cx - swW * 0.5).rounded(), y: rRect.midY - 10, width: swW, height: 20)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        PanelLook.drawBox(rect, theme: theme)

        if highlightAlpha > 0 {
            if highlightWholeCard {
                KeelDrawing.fillRoundedRect(rect, radius: PanelLook.boxRadius, color: theme.selectedRowOverlay.faded(by: highlightAlpha))
            } else if let highlightedRowId,
                      let idx = rows.firstIndex(where: { "notify.\($0.id.rawValue)" == highlightedRowId }),
                      idx < rowFrames.count {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: rect, xRadius: PanelLook.boxRadius, yRadius: PanelLook.boxRadius).addClip()
                theme.selectedRowOverlay.faded(by: highlightAlpha).setFill()
                rowFrames[idx].fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }

        let colFont = KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        for (cIdx, colTitle) in columns.enumerated() {
            let cx = columnCenterX(colIndex: cIdx, totalWidth: rect.width)
            KeelTypography.drawSingleLine(
                colTitle,
                in: CGRect(x: cx - colWidth * 0.5, y: 7, width: colWidth, height: 16),
                font: colFont,
                color: theme.muted,
                alignment: .center
            )
        }

        for (rIdx, row) in rows.enumerated() where rIdx < rowFrames.count {
            let rRect = rowFrames[rIdx]
            PanelLook.drawSeparator(atY: rRect.minY - 1, width: rect.width, theme: theme)

            let labelRect = CGRect(x: 10, y: rRect.minY + 8, width: max(0, rect.width - 20 - columnsWidth), height: rRect.height - 16)
            if rRect.height <= 36 {
                KeelTypography.drawSingleLine(
                    row.title,
                    in: CGRect(x: labelRect.minX, y: rRect.minY, width: labelRect.width, height: rRect.height),
                    font: KeelTypography.font(.body, tabularDigits: false),
                    color: theme.text,
                    alignment: .left
                )
            } else {
                KeelTypography.drawWrapped(
                    row.title,
                    in: labelRect,
                    style: .body,
                    color: theme.text,
                    alignment: .left
                )
            }
        }
    }
}

@MainActor
private final class PopoverCatcherView: KeelFlippedView {
    let overlayView: NSView
    let onDismissOutside: () -> Void

    init(overlayView: NSView, onDismissOutside: @escaping () -> Void) {
        self.overlayView = overlayView
        self.onDismissOutside = onDismissOutside
        super.init(frame: .zero)
        addSubview(overlayView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !overlayView.frame.contains(pt) {
            onDismissOutside()
        }
    }
}
