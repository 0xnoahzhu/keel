import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI
import UniformTypeIdentifiers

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

    private let cardView: SettingsWindowCardView
    private var observerToken: UUID?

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

        vm.onChange = { [weak self] in
            self?.cardView.reloadFromViewModel()
        }
        struct SettingsStoreKey: Equatable {
            let aux: AuxiliaryWindowOverlay?
            let settings: KeelSettings
            let connection: BrokerConnectionState
            let gateway: GatewayInfoSnapshot?
            let budget: BrokerDataBudget?
            let lockState: LockState?
            let lockSymbols: LockSymbolListSnapshot?
            let note: InlineNote?
            let notificationPermission: NotificationPermissionState
            let isReadOnlyAPI: Bool
            let lastDisconnectedAt: Date?
            let accountId: String?
            let accountMode: String?
        }
        var lastStoreKey: SettingsStoreKey?
        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return !store.isLocked && store.auxiliaryWindow("settings") != nil
        }, restsWithMainWindow: false) { [weak self] in
            guard let self else { return }
            let s = self.store
            let key = SettingsStoreKey(
                aux: s.auxiliaryWindow("settings"),
                settings: s.settings,
                connection: s.connectionState,
                gateway: s.gatewayInfo,
                budget: self.viewModel.pane == .dataBudget ? s.dataBudget : nil,
                lockState: s.lockState,
                lockSymbols: s.lockSymbols,
                note: s.undoSnapshot.note(for: .settings),
                notificationPermission: s.notificationPermissionState,
                isReadOnlyAPI: s.isReadOnlyAPI,
                lastDisconnectedAt: s.lastDisconnectedAt,
                accountId: s.liveAccount?.accountId,
                accountMode: s.liveAccount?.mode.rawValue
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

    public func reloadFromViewModel() {
        store.viewModelBuildCount &+= 1
        cardView.reloadFromViewModel()
    }

    /// Scrolls the active pane's form to the bottom (used e.g. by `settings-general-strip` to reveal the Market Strip editor).
    public func scrollToBottom() {
        cardView.scrollToBottom()
    }

    /// Scrolls a named section (`"strip.symbols"`, `"lockStocks"`, etc.) into view inside the active Settings pane.
    public func scrollToSection(id: String) {
        cardView.scrollToSection(id: id)
    }

    /// Imports an IB Flex XML or Activity CSV statement string directly (`Connection` pane).
    public func importStatementContent(_ content: String) async {
        await viewModel.importStatement(content)
    }
}

// MARK: - Settings Card Container (`720 × 520`)

@MainActor
private final class SettingsWindowCardView: KeelFlippedView, KeelThemeable, AuxiliaryCard {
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
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            sidebarView.theme = theme
            noteBarView?.theme = theme
            formDocumentView.applyKeelTheme(theme)
            searchPopoverView?.theme = theme
            searchPopoverContent?.theme = theme
            popUpMenuOverlay?.theme = theme
            changePinSheet?.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    var onUserActivity: (() -> Void)?

    private let sidebarView: SettingsSidebarView
    private let scrollView = NSScrollView()
    private let formDocumentView = KeelFlippedView()

    private var noteBarView: KeelNoteBarView?
    private(set) var marketStripReorderView: MarketStripReorderView?
    private(set) var lockScreenStocksView: LockScreenStocksView?
    private(set) var changePinSheet: ChangePinSheet?

    private var searchPopoverHost: PopoverCatcherView?
    private var searchPopoverView: KeelPopoverView?
    private var searchPopoverContent: LockStocksSearchPopoverContentView?

    private var popUpMenuHost: PopoverCatcherView?
    private var popUpMenuOverlay: KeelMenuView?

    private var sectionFramesById: [String: CGRect] = [:]
    private var renderedPane: SettingsPane?

    init(viewModel: SettingsViewModel, theme: KeelTheme) {
        self.viewModel = viewModel
        self.theme = theme
        self.sidebarView = SettingsSidebarView(theme: theme)
        super.init(frame: CGRect(origin: .zero, size: SettingsWindowController.preferredWindowSize))
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        sidebarView.onClose = { [weak self] in
            guard let self else { return }
            self.onUserActivity?()
            self.viewModel.lockStocks.closeSearch()
            self.viewModel.cancelPINChange()
            self.viewModel.store.closeAuxiliaryWindow("settings")
        }
        sidebarView.onSelectPane = { [weak self] pane in
            guard let self else { return }
            self.onUserActivity?()
            self.dismissPopUpMenu()
            self.viewModel.choosePane(pane)
        }
        addSubview(sidebarView)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = formDocumentView
        addSubview(scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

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

        // 1. Sync inline Undo note bar
        if let note = viewModel.note {
            let model = KeelNoteBarModel(
                text: note.text,
                tone: .neutral,
                undoTitle: note.undoTitle,
                dismissAccessibilityLabel: viewModel.store.phraseBook.dismiss
            )
            if let existing = noteBarView {
                existing.model = model
                existing.theme = theme
            } else {
                let bar = KeelNoteBarView(
                    model: model,
                    theme: theme,
                    onUndo: { [weak self] in
                        guard let self else { return }
                        self.onUserActivity?()
                        Task { @MainActor in
                            await self.viewModel.undoNote()
                        }
                    },
                    onDismiss: { [weak self] in
                        guard let self else { return }
                        self.onUserActivity?()
                        Task { @MainActor in
                            await self.viewModel.store.dismissInlineNote(in: .settings)
                        }
                    }
                )
                addSubview(bar, positioned: .above, relativeTo: scrollView)
                noteBarView = bar
            }
        } else {
            noteBarView?.removeFromSuperview()
            noteBarView = nil
        }

        // 2. Rebuild active pane sections & restore scroll position before placing overlays
        let paneChanged = (renderedPane != viewModel.pane)
        renderedPane = viewModel.pane
        let savedScrollY = paneChanged ? 0 : scrollView.contentView.bounds.origin.y
        rebuildFormSections()

        needsLayout = true
        layoutSubtreeIfNeeded()
        if !paneChanged && savedScrollY > 0 {
            let maxScroll = max(0, formDocumentView.bounds.height - scrollView.contentView.bounds.height)
            scrollView.contentView.scroll(to: CGPoint(x: 0, y: min(savedScrollY, maxScroll)))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        // 3. Sync Lock Screen Stocks `+` search popover (after layout + scroll restoration)
        syncLockStocksSearchPopover()

        // 4. Sync `Change PIN…` sheet
        syncChangePinSheet()

        needsDisplay = true
    }

    private func rebuildFormSections() {
        for sub in formDocumentView.subviews {
            sub.removeFromSuperview()
        }
        marketStripReorderView = nil
        lockScreenStocksView = nil
        sectionFramesById.removeAll()

        let sidebarW: CGFloat = 200
        let mainW = max(320, bounds.width - sidebarW)
        let cardW = mainW - 40
        let cardX: CGFloat = 20
        var y: CGFloat = 4

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let sections = viewModel.sections

        for section in sections {
            let sectionStartY = y
            let showsGroupHeader: Bool
            if case .marketStrip = section.content {
                showsGroupHeader = false
            } else {
                showsGroupHeader = !section.title.isEmpty
            }

            if showsGroupHeader {
                y += (sectionStartY <= 6) ? 2 : 10
                let headerLabel = SectionTitleView(title: section.title, theme: theme)
                headerLabel.frame = CGRect(x: cardX + 10, y: y, width: cardW - 20, height: 15)
                formDocumentView.addSubview(headerLabel)
                y += 19
            } else if sectionStartY > 6 {
                y += 10
            }

            switch section.content {
            case .appearance(let options, let help):
                let appCard = AppearancePreviewSectionView(
                    options: options,
                    helpText: help,
                    theme: theme,
                    onSelect: { [weak self] change in
                        guard let self else { return }
                        self.onUserActivity?()
                        Task { @MainActor in
                            await self.viewModel.perform(change)
                        }
                    }
                )
                let h = appCard.preferredHeight(forWidth: cardW)
                appCard.frame = CGRect(x: cardX, y: y, width: cardW, height: h)
                formDocumentView.addSubview(appCard)
                y += h

            case .rows(let rows):
                let groupCard = SettingsRowsGroupCardView(
                    rows: rows,
                    isHighlighted: section.isHighlighted,
                    viewModel: viewModel,
                    theme: theme,
                    onUserActivity: { [weak self] in self?.onUserActivity?() },
                    onOpenPopUpMenu: { [weak self] options, anchorInForm in
                        guard let self else { return }
                        let inCard = self.formDocumentView.convert(anchorInForm, to: self)
                        self.presentPopUpMenu(options: options, at: inCard)
                    },
                    onImportFileRequested: { [weak self] in
                        self?.promptStatementImportIfInteractive()
                    }
                )
                let h = groupCard.preferredHeight(forWidth: cardW)
                groupCard.frame = CGRect(x: cardX, y: y, width: cardW, height: h)
                formDocumentView.addSubview(groupCard)
                y += h

            case .marketStrip:
                let stripView = MarketStripReorderView(
                    viewModel: viewModel,
                    sectionTitle: section.title,
                    isHighlightedSection: section.isHighlighted,
                    theme: theme
                )
                stripView.onUserActivity = { [weak self] in self?.onUserActivity?() }
                let h = stripView.preferredHeight(forWidth: cardW)
                stripView.frame = CGRect(x: cardX, y: y, width: cardW, height: h)
                formDocumentView.addSubview(stripView)
                marketStripReorderView = stripView
                y += h

            case .notificationMatrix(let columns, let rows):
                let matrixCard = NotificationMatrixCardView(
                    columns: columns,
                    rows: rows,
                    theme: theme,
                    onToggle: { [weak self] change in
                        guard let self else { return }
                        self.onUserActivity?()
                        Task { @MainActor in
                            await self.viewModel.perform(change)
                        }
                    }
                )
                let h = matrixCard.preferredHeight(forWidth: cardW)
                matrixCard.frame = CGRect(x: cardX, y: y, width: cardW, height: h)
                formDocumentView.addSubview(matrixCard)
                y += h

            case .lockScreenStocks:
                let stocksView = LockScreenStocksView(viewModel: viewModel.lockStocks, theme: theme)
                stocksView.onUserActivity = { [weak self] in self?.onUserActivity?() }
                stocksView.onOpenAddPopover = { [weak self] _ in
                    self?.syncLockStocksSearchPopover()
                }
                let h = stocksView.preferredHeight(forWidth: cardW)
                stocksView.frame = CGRect(x: cardX, y: y, width: cardW, height: h)
                formDocumentView.addSubview(stocksView)
                lockScreenStocksView = stocksView
                y += h
            }

            sectionFramesById[section.id] = CGRect(x: cardX, y: sectionStartY, width: cardW, height: y - sectionStartY)
            _ = isRTL
        }

        y += 28
        formDocumentView.frame = CGRect(x: 0, y: 0, width: mainW, height: max(y, scrollView.bounds.height))
    }

    private func syncLockStocksSearchPopover() {
        guard viewModel.pane == .privacyAndSecurity,
              viewModel.lockStocks.isSearchOpen,
              let stocksView = lockScreenStocksView else {
            searchPopoverHost?.removeFromSuperview()
            searchPopoverHost = nil
            searchPopoverView = nil
            searchPopoverContent = nil
            return
        }

        if let content = searchPopoverContent, let pop = searchPopoverView, let host = searchPopoverHost {
            content.reloadFromViewModel()
            host.frame = bounds
            let anchor = stocksView.plusButtonAnchor(in: self)
            _ = pop.place(
                at: anchor,
                bodySize: content.preferredBodySize,
                preferredSide: .bottom,
                alignment: .start,
                bounds: bounds.insetBy(dx: 8, dy: 8)
            )
            return
        }

        let content = LockStocksSearchPopoverContentView(viewModel: viewModel.lockStocks, theme: theme)
        content.onUserActivity = { [weak self] in self?.onUserActivity?() }
        let pop = KeelPopoverView(
            contentView: content,
            contentInsets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10),
            theme: theme,
            onCancel: { [weak self] in
                self?.viewModel.lockStocks.closeSearch()
            }
        )
        let host = PopoverCatcherView(overlayView: pop) { [weak self] in
            self?.viewModel.lockStocks.closeSearch()
        }
        host.frame = bounds
        addSubview(host)
        let anchor = stocksView.plusButtonAnchor(in: self)
        _ = pop.place(
            at: anchor,
            bodySize: content.preferredBodySize,
            preferredSide: .bottom,
            alignment: .start,
            bounds: bounds.insetBy(dx: 8, dy: 8)
        )
        searchPopoverHost = host
        searchPopoverView = pop
        searchPopoverContent = content
        window?.makeFirstResponder(content.searchField)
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

    private func presentPopUpMenu(options: [SettingsOption], at anchor: CGRect) {
        dismissPopUpMenu()
        let rows: [KeelMenuView.Row] = options.enumerated().map { idx, opt in
            .item(
                KeelMenuView.Item(
                    id: "opt-\(idx)",
                    title: opt.title,
                    isChecked: opt.isSelected
                )
            )
        }
        let selectedRow = options.firstIndex(where: \.isSelected)
        let menu = KeelMenuView(
            rows: rows,
            highlightedRowIndex: selectedRow,
            theme: theme,
            onSelectItem: { [weak self] itemId in
                guard let self else { return }
                self.dismissPopUpMenu()
                if let idxStr = itemId.split(separator: "-").last,
                   let idx = Int(idxStr),
                   options.indices.contains(idx) {
                    self.onUserActivity?()
                    Task { @MainActor in
                        await self.viewModel.perform(options[idx].change)
                    }
                }
            }
        )
        let host = PopoverCatcherView(overlayView: menu) { [weak self] in
            self?.dismissPopUpMenu()
        }
        host.frame = bounds
        let size = menu.intrinsicContentSize
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: size,
            preferredSide: .bottom,
            alignment: .end,
            gap: 2,
            bounds: bounds.insetBy(dx: 8, dy: 8)
        )
        menu.frame = placed.frame
        addSubview(host)
        popUpMenuHost = host
        popUpMenuOverlay = menu
    }

    private func dismissPopUpMenu() {
        popUpMenuHost?.removeFromSuperview()
        popUpMenuHost = nil
        popUpMenuOverlay = nil
    }

    private func promptStatementImportIfInteractive() {
        guard window != nil, !OffscreenRenderer.isRenderingOffscreen else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.xml, .commaSeparatedText, .plainText]
        if panel.runModal() == .OK,
           let url = panel.url,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            Task { @MainActor in
                await self.viewModel.importStatement(content)
            }
        }
    }

    override func layout() {
        super.layout()
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let sidebarW: CGFloat = 200
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let mainX: CGFloat = isRTL ? 1 : sidebarW
        let mainW = max(0, rect.width - sidebarW - 1)

        sidebarView.frame = isRTL
            ? CGRect(x: rect.width - sidebarW, y: 1, width: sidebarW - 1, height: rect.height - 2)
            : CGRect(x: 1, y: 1, width: sidebarW - 1, height: rect.height - 2)

        var contentY: CGFloat = 44
        if let noteBarView {
            noteBarView.frame = CGRect(x: mainX + 20, y: contentY, width: max(0, mainW - 40), height: 28)
            contentY += 34
        }

        scrollView.frame = CGRect(
            x: mainX,
            y: contentY,
            width: mainW,
            height: max(0, rect.height - contentY - 2)
        )

        if abs(formDocumentView.bounds.width - mainW) > 0.5 {
            rebuildFormSections()
        }

        if let host = searchPopoverHost, let pop = searchPopoverView, let content = searchPopoverContent, let stocks = lockScreenStocksView {
            stocks.layoutSubtreeIfNeeded()
            host.frame = rect
            let anchor = stocks.plusButtonAnchor(in: self)
            _ = pop.place(
                at: anchor,
                bodySize: content.preferredBodySize,
                preferredSide: .bottom,
                alignment: .start,
                bounds: rect.insetBy(dx: 8, dy: 8)
            )
        }
        popUpMenuHost?.frame = rect
        changePinSheet?.frame = rect
    }

    override func mouseDown(with event: NSEvent) {
        onUserActivity?()
    }

    override func scrollWheel(with event: NSEvent) {
        onUserActivity?()
        super.scrollWheel(with: event)
    }

    override func keyDown(with event: NSEvent) {
        onUserActivity?()
        if popUpMenuHost != nil, event.keyCode == 53 {
            dismissPopUpMenu()
            return
        }
        if viewModel.lockStocks.isSearchOpen, let keyInput = MainWindowController.convertKeyEvent(event, in: window) {
            Task { @MainActor in
                _ = await self.viewModel.lockStocks.handleSearchKey(keyInput)
            }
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
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let sideRect = isRTL
            ? CGRect(x: rect.width - sidebarW, y: 0, width: sidebarW, height: rect.height)
            : CGRect(x: 0, y: 0, width: sidebarW, height: rect.height)
        theme.sidebarBackground.setFill()
        sideRect.fill()

        let dividerX = isRTL ? (rect.width - sidebarW + 0.5) : (sidebarW - 0.5)
        let div = NSBezierPath()
        div.lineWidth = 1.0
        div.move(to: CGPoint(x: dividerX, y: 0))
        div.line(to: CGPoint(x: dividerX, y: rect.height))
        theme.line.setStroke()
        div.stroke()

        let mainX: CGFloat = isRTL ? 0 : sidebarW
        let mainW = max(0, rect.width - sidebarW)
        let titleRect = CGRect(x: mainX + 20, y: 16, width: max(0, mainW - 40), height: 22)
        KeelTypography.drawSingleLine(
            viewModel.title,
            in: titleRect,
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.text,
            alignment: isRTL ? .right : .left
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
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onClose: (() -> Void)?
    var onSelectPane: ((SettingsPane) -> Void)?

    private var hoveredPane: SettingsPane?
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var closeControlsRect: CGRect {
        CGRect(x: 16, y: 16, width: 66, height: 20)
    }

    private func rowRect(at index: Int) -> CGRect {
        let y: CGFloat = 51 + CGFloat(index) * 32
        return CGRect(x: 9, y: y, width: max(0, bounds.width - 18), height: 30)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = panes.indices.first(where: { rowRect(at: $0).contains(pt) }).map { panes[$0].id }
        if hit != hoveredPane {
            hoveredPane = hit
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredPane = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !isInOwnWindow, closeControlsRect.contains(pt) {
            onClose?()
            return
        }
        if let idx = panes.indices.first(where: { rowRect(at: $0).contains(pt) }) {
            onSelectPane?(panes[idx].id)
        }
    }

    private static func symbolName(for pane: SettingsPane) -> String {
        switch pane {
        case .general: return "gearshape"
        case .trading: return "dollarsign"
        case .notifications: return "bell"
        case .privacyAndSecurity: return "lock"
        case .connection: return "link"
        case .dataBudget: return "slider.horizontal.3"
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Active auxiliary window traffic lights (`18, 18`)
        let trafficColors = isInOwnWindow ? [] : [
            KeelTheme.srgb(0xF2, 0x5C, 0x54),
            KeelTheme.srgb(0xFC, 0xBE, 0x1D),
            KeelTheme.srgb(0x28, 0xC1, 0x3C)
        ]
        for (idx, dx) in ([18, 41, 64] as [CGFloat]).enumerated() where idx < trafficColors.count {
            KeelDrawing.fillRoundedRect(
                CGRect(x: dx, y: 18, width: 14, height: 14),
                radius: 7,
                color: trafficColors[idx]
            )
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        for (idx, pane) in panes.enumerated() {
            let rRect = rowRect(at: idx)
            if pane.isSelected {
                KeelDrawing.fillRoundedRect(rRect, radius: 7.5, color: theme.selectedRowOverlay)
            } else if hoveredPane == pane.id {
                KeelDrawing.fillRoundedRect(rRect, radius: 7.5, color: theme.hoverOverlay)
            }

            let iconBox = isRTL
                ? CGRect(x: rRect.maxX - 25, y: rRect.midY - 7.5, width: 15, height: 15)
                : CGRect(x: rRect.minX + 9, y: rRect.midY - 7.5, width: 15, height: 15)
            KeelDrawing.drawSymbol(
                named: Self.symbolName(for: pane.id),
                in: iconBox,
                pointSize: 13,
                weight: .medium,
                color: theme.accent
            )

            let textRect = isRTL
                ? CGRect(x: rRect.minX + 8, y: rRect.minY, width: max(0, iconBox.minX - 8 - (rRect.minX + 8)), height: rRect.height)
                : CGRect(x: iconBox.maxX + 9, y: rRect.minY, width: max(0, rRect.maxX - 8 - (iconBox.maxX + 9)), height: rRect.height)
            KeelTypography.drawSingleLine(
                pane.title,
                in: textRect,
                font: KeelTypography.systemFont(ofSize: 13, weight: pane.isSelected ? .semibold : .regular, tabularDigits: false),
                color: theme.text,
                alignment: isRTL ? .right : .left
            )
        }
    }
}

// MARK: - Section Subviews (`Appearance`, `Rows`, `Notification Matrix`)

@MainActor
private final class SectionTitleView: KeelFlippedView, KeelThemeable {
    let title: String
    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    init(title: String, theme: KeelTheme) {
        self.title = title
        self.theme = theme
        super.init(frame: .zero)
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
            alignment: theme.layoutDirection == .rightToLeft ? .right : .left
        )
    }
}

/// `Auto | Light | Dark` miniature window-preview chooser at the top of `Settings › General` (`settings.css` `.sg-prevs`).
@MainActor
private final class AppearancePreviewSectionView: KeelFlippedView, KeelThemeable {
    let options: [SettingsOption]
    let helpText: String
    let onSelect: (SettingChange) -> Void

    var theme: KeelTheme {
        didSet { needsDisplay = true }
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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        _ = width
        return 114
    }

    private func cardSlotRect(at index: Int) -> CGRect {
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let slotW: CGFloat = 76
        let gap: CGFloat = 18
        let x = isRTL
            ? (bounds.width - 14 - slotW - CGFloat(index) * (slotW + gap))
            : (14 + CGFloat(index) * (slotW + gap))
        return CGRect(x: x, y: 12, width: slotW, height: 70)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = options.indices.first(where: { cardSlotRect(at: $0).contains(pt) }) {
            onSelect(options[idx].change)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let r = KeelMetrics.cardCornerRadius
        KeelDrawing.fillRoundedRect(rect, radius: r, color: theme.panel)
        KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 0.75, color: theme.line)

        for (idx, opt) in options.enumerated() {
            let slot = cardSlotRect(at: idx)
            let thumb = CGRect(x: slot.minX, y: slot.minY, width: 76, height: 50)

            NSGraphicsContext.saveGraphicsState()
            let clip = NSBezierPath(roundedRect: thumb, xRadius: 7, yRadius: 7)
            clip.addClip()

            switch opt.change {
            case .theme(.light):
                KeelTheme.srgb(0xF5, 0xF5, 0xF7).setFill()
                thumb.fill()
                drawPreviewChrome(in: thumb, blockColor: KeelTheme.srgb(0xDC, 0xDC, 0xE1))
            case .theme(.dark):
                KeelTheme.srgb(0x1E, 0x1E, 0x20).setFill()
                thumb.fill()
                drawPreviewChrome(in: thumb, blockColor: KeelTheme.srgb(0x3A, 0x3A, 0x3F))
            default:
                KeelTheme.srgb(0xF5, 0xF5, 0xF7).setFill()
                CGRect(x: thumb.minX, y: thumb.minY, width: thumb.width * 0.5, height: thumb.height).fill()
                KeelTheme.srgb(0x1E, 0x1E, 0x20).setFill()
                CGRect(x: thumb.midX, y: thumb.minY, width: thumb.width * 0.5, height: thumb.height).fill()
                drawPreviewChrome(in: thumb, blockColor: KeelTheme.srgb(0x80, 0x80, 0x88, alpha: 0.55))
            }
            NSGraphicsContext.restoreGraphicsState()

            if opt.isSelected {
                KeelDrawing.strokeRoundedRect(thumb.insetBy(dx: -2, dy: -2), radius: 9, lineWidth: 2.0, color: theme.tint)
            } else {
                KeelDrawing.strokeRoundedRect(thumb, radius: 7, lineWidth: 1.0, color: theme.line)
            }

            KeelTypography.drawSingleLine(
                opt.title,
                in: CGRect(x: slot.minX - 6, y: thumb.maxY + 4, width: slot.width + 12, height: 15),
                font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.text,
                alignment: .center
            )
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        KeelTypography.drawSingleLine(
            helpText,
            in: CGRect(x: 14, y: 90, width: max(0, rect.width - 28), height: 14),
            font: KeelTypography.font(.subheadline, tabularDigits: false),
            color: theme.muted,
            alignment: isRTL ? .right : .left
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
private final class SettingsRowsGroupCardView: KeelFlippedView, KeelThemeable {
    let rows: [SettingsRow]
    let isHighlighted: Bool
    let viewModel: SettingsViewModel
    let onUserActivity: () -> Void
    let onOpenPopUpMenu: ([SettingsOption], CGRect) -> Void
    let onImportFileRequested: () -> Void

    var theme: KeelTheme {
        didSet {
            if theme.isWindowInactive {
                var active = theme
                active.isWindowInactive = false
                theme = active
                return
            }
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            for entry in rowControls {
                entry.primaryView?.applyKeelTheme(theme)
            }
            needsLayout = true
            needsDisplay = true
        }
    }

    private struct RowLayoutEntry {
        let row: SettingsRow
        let primaryView: NSView?
        let secondaryInfoText: String?
        var rowFrame: CGRect = .zero
    }

    private var rowControls: [RowLayoutEntry] = []

    init(
        rows: [SettingsRow],
        isHighlighted: Bool,
        viewModel: SettingsViewModel,
        theme: KeelTheme,
        onUserActivity: @escaping () -> Void,
        onOpenPopUpMenu: @escaping ([SettingsOption], CGRect) -> Void,
        onImportFileRequested: @escaping () -> Void
    ) {
        self.rows = rows
        self.isHighlighted = isHighlighted
        self.viewModel = viewModel
        self.theme = theme
        self.onUserActivity = onUserActivity
        self.onOpenPopUpMenu = onOpenPopUpMenu
        self.onImportFileRequested = onImportFileRequested
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        buildRowControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func buildRowControls() {
        for row in rows {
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
                    size: .small,
                    accessibilityLabel: row.label,
                    theme: theme,
                    onSelect: { [weak self] selectedId in
                        guard let self, let idx = Int(selectedId), options.indices.contains(idx) else { return }
                        self.onUserActivity()
                        Task { @MainActor in
                            await self.viewModel.perform(options[idx].change)
                        }
                    }
                )
                addSubview(seg)
                controlView = seg

            case .popUp(let options):
                let menuOptions = options.enumerated().map { idx, opt in
                    KeelMenuChoiceOption(id: "\(idx)", title: opt.title)
                }
                let selectedIdx = options.firstIndex(where: \.isSelected).map(String.init)
                let pop = KeelPopUpButton(
                    options: menuOptions,
                    selectedId: selectedIdx,
                    style: .plainFormRow,
                    size: .medium,
                    accessibilityLabel: row.label,
                    theme: theme,
                    onSelect: { [weak self] selectedId in
                        guard let self, let idx = Int(selectedId), options.indices.contains(idx) else { return }
                        self.onUserActivity()
                        Task { @MainActor in
                            await self.viewModel.perform(options[idx].change)
                        }
                    }
                )
                pop.onOpenCustomMenu = { [weak self, weak pop] _ in
                    guard let self, let pop else { return }
                    self.onUserActivity()
                    self.onOpenPopUpMenu(options, pop.frame)
                }
                addSubview(pop)
                controlView = pop

            case .toggle(let toggle):
                let sw = KeelSwitch(
                    isOn: toggle.isOn,
                    accessibilityLabel: row.label,
                    isEnabled: toggle.change != nil,
                    theme: theme,
                    onToggle: { [weak self] _ in
                        guard let self, let change = toggle.change else { return }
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
                    errorText: fieldState.isValid ? nil : " ",
                    accessibilityLabel: row.label,
                    size: .small,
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
                            await self.viewModel.commitField(fieldState.field)
                        }
                    }
                )
                addSubview(tf)
                controlView = tf

            case .info(let text):
                trailingText = text

            case .meter(let meter):
                let tone: KeelMeterTone
                switch meter.band {
                case .normal: tone = .normal
                case .warning: tone = .warning
                case .critical: tone = .critical
                }
                let meterView = KeelMeterView(
                    value: meter.fraction * 100.0,
                    maximum: 100.0,
                    tone: tone,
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
                    size: .small,
                    isEnabled: spec.offReason == nil,
                    disabledReason: spec.offReason,
                    theme: theme,
                    onAction: { [weak self] in
                        guard let self else { return }
                        self.onUserActivity()
                        if spec.command == .importStatement {
                            self.onImportFileRequested()
                        } else {
                            Task { @MainActor in
                                await self.viewModel.perform(spec.command)
                            }
                        }
                    }
                )
                addSubview(btn)
                controlView = btn

            case .statement:
                break
            }

            rowControls.append(RowLayoutEntry(row: row, primaryView: controlView, secondaryInfoText: trailingText))
        }
    }

    private func controlWidth(for entry: RowLayoutEntry) -> CGFloat {
        guard let v = entry.primaryView else { return 0 }
        switch entry.row.control {
        case .field(let fs):
            return fs.field == .flexQueryId ? 110 : 96
        case .meter:
            return 120
        case .toggle:
            return KeelMetrics.switchSize.width
        default:
            return v.intrinsicContentSize.width
        }
    }

    private func computeRowRects(forWidth totalW: CGFloat) -> [CGRect] {
        var y: CGFloat = 0
        var rects: [CGRect] = []

        for entry in rowControls {
            let ctlW = controlWidth(for: entry)
            var trailReserve = ctlW > 0 ? (ctlW + 16) : 0
            if let sec = entry.secondaryInfoText, !sec.isEmpty {
                let secW = KeelTypography.measureSingleLine(sec, font: KeelTypography.font(.body)).width
                trailReserve += secW + (ctlW > 0 ? 10 : 16)
            }
            if case .statement = entry.row.control {
                trailReserve = 0
            }

            let textAvailW = max(120, totalW - 24 - trailReserve)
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
            if let help = entry.row.help, !help.isEmpty {
                let helpAttrs = KeelTypography.attributes(
                    style: .subheadline,
                    color: theme.muted,
                    tabularDigits: true,
                    lineBreakMode: .byWordWrapping
                )
                helpH = 3 + ceil((help as NSString).boundingRect(
                    with: CGSize(width: textAvailW, height: 120),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: helpAttrs
                ).height)
            }

            let rowH = max(38, 10 + labelH + helpH + 10)
            rects.append(CGRect(x: 0, y: y, width: totalW, height: rowH))
            y += rowH
        }
        return rects
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        computeRowRects(forWidth: width).last?.maxY ?? 0
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        guard w > 0 else { return }
        let rects = computeRowRects(forWidth: w)
        let isRTL = (theme.layoutDirection == .rightToLeft)

        for idx in rowControls.indices where idx < rects.count {
            rowControls[idx].rowFrame = rects[idx]
            if let ctl = rowControls[idx].primaryView {
                let cw = controlWidth(for: rowControls[idx])
                let ch: CGFloat
                switch rowControls[idx].row.control {
                case .meter: ch = 8
                case .toggle: ch = 20
                case .field: ch = KeelControlSize.small.height
                default: ch = ctl.intrinsicContentSize.height
                }
                let cx = isRTL ? 12 : (w - 12 - cw)
                let cy = rects[idx].midY - ch * 0.5
                ctl.frame = CGRect(x: cx, y: cy, width: cw, height: ch)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let r = KeelMetrics.cardCornerRadius
        KeelDrawing.fillRoundedRect(rect, radius: r, color: theme.panel)
        if isHighlighted {
            KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 2.0, color: theme.tint)
        } else {
            KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 0.75, color: theme.line)
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let align: NSTextAlignment = isRTL ? .right : .left

        for (idx, entry) in rowControls.enumerated() {
            let rRect = entry.rowFrame
            if idx > 0 {
                let sep = NSBezierPath()
                sep.lineWidth = 1.0
                sep.move(to: CGPoint(x: 10, y: rRect.minY + 0.5))
                sep.line(to: CGPoint(x: rect.width - 10, y: rRect.minY + 0.5))
                theme.separator.setStroke()
                sep.stroke()
            }

            let ctlW = controlWidth(for: entry)
            var trailingLimitX: CGFloat = isRTL ? (12 + (ctlW > 0 ? ctlW + 8 : 0)) : (rect.width - 12 - (ctlW > 0 ? ctlW + 8 : 0))

            if let secText = entry.secondaryInfoText, !secText.isEmpty {
                let secFont = KeelTypography.font(.body)
                let secW = ceil(KeelTypography.measureSingleLine(secText, font: secFont).width) + 2
                let secRect: CGRect
                if isRTL {
                    secRect = CGRect(x: trailingLimitX, y: rRect.minY, width: secW, height: rRect.height)
                    trailingLimitX = secRect.maxX + 10
                } else {
                    secRect = CGRect(x: trailingLimitX - secW, y: rRect.minY, width: secW, height: rRect.height)
                    trailingLimitX = secRect.minX - 10
                }
                KeelTypography.drawSingleLine(secText, in: secRect, font: secFont, color: theme.muted, alignment: isRTL ? .left : .right)
            }

            let textX: CGFloat = isRTL ? trailingLimitX : 12
            let textW: CGFloat = isRTL ? max(0, rect.width - 12 - trailingLimitX) : max(0, trailingLimitX - 12)
            let isStatement = (entry.row.control == .statement)

            if let help = entry.row.help, !help.isEmpty {
                let usedLabelH = KeelTypography.drawWrapped(
                    entry.row.label,
                    in: CGRect(x: textX, y: rRect.minY + 9, width: textW, height: rRect.height - 16),
                    style: .body,
                    color: theme.text,
                    emphasized: isStatement,
                    alignment: align
                )
                KeelTypography.drawWrapped(
                    help,
                    in: CGRect(x: textX, y: rRect.minY + 9 + usedLabelH + 2, width: textW, height: max(14, rRect.height - usedLabelH - 14)),
                    style: .subheadline,
                    color: theme.muted,
                    alignment: align
                )
            } else {
                KeelTypography.drawSingleLine(
                    entry.row.label,
                    in: CGRect(x: textX, y: rRect.minY, width: textW, height: rRect.height),
                    font: KeelTypography.font(.body, emphasized: isStatement),
                    color: theme.text,
                    alignment: align
                )
            }
        }
    }
}

/// Three-column `In Keel | macOS | Sound` notification matrix card in `Settings › Notifications` (`settings.html` `.sg-mh`/`.sg-mc`).
@MainActor
private final class NotificationMatrixCardView: KeelFlippedView, KeelThemeable {
    let columns: [String]
    let rows: [NotificationMatrixRow]
    let onToggle: (SettingChange) -> Void

    var theme: KeelTheme {
        didSet {
            if theme.isWindowInactive {
                var active = theme
                active.isWindowInactive = false
                theme = active
                return
            }
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            for rowSwitches in switchMatrix {
                for sw in rowSwitches { sw.theme = theme }
            }
            needsLayout = true
            needsDisplay = true
        }
    }

    private var switchMatrix: [[KeelSwitch]] = []
    private var rowFrames: [CGRect] = []
    private let headerHeight: CGFloat = 28
    private let colWidth: CGFloat = 64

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
        userInterfaceLayoutDirection = theme.appKitLayoutDirection

        for row in rows {
            var switches: [KeelSwitch] = []
            for cell in row.cells {
                let sw = KeelSwitch(
                    isOn: cell.isOn,
                    accessibilityLabel: cell.accessibilityLabel,
                    isEnabled: cell.change != nil,
                    theme: theme,
                    onToggle: { _ in
                        if let change = cell.change {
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

    private func computeRowFrames(forWidth width: CGFloat) -> [CGRect] {
        let colsTotalW = colWidth * CGFloat(max(1, columns.count)) + 16
        let labelW = max(120, width - colsTotalW - 16)
        let attrs = KeelTypography.attributes(style: .body, color: theme.text, tabularDigits: false, lineBreakMode: .byWordWrapping)
        var y = headerHeight
        var frames: [CGRect] = []
        for row in rows {
            let h = ceil((row.title as NSString).boundingRect(
                with: CGSize(width: labelW, height: 80),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            ).height)
            let rowH = max(36, h + 18)
            frames.append(CGRect(x: 0, y: y, width: width, height: rowH))
            y += rowH
        }
        return frames
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        computeRowFrames(forWidth: width).last?.maxY ?? headerHeight
    }

    private func columnCenterX(colIndex: Int, totalWidth: CGFloat) -> CGFloat {
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let count = CGFloat(columns.count)
        if isRTL {
            return 8 + (CGFloat(colIndex) + 0.5) * colWidth
        } else {
            return totalWidth - 8 - (count - CGFloat(colIndex) - 0.5) * colWidth
        }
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

        let r = KeelMetrics.cardCornerRadius
        KeelDrawing.fillRoundedRect(rect, radius: r, color: theme.panel)
        KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 0.75, color: theme.line)

        let colFont = KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        for (cIdx, colTitle) in columns.enumerated() {
            let cx = columnCenterX(colIndex: cIdx, totalWidth: rect.width)
            KeelTypography.drawSingleLine(
                colTitle,
                in: CGRect(x: cx - colWidth * 0.5, y: 6, width: colWidth, height: 18),
                font: colFont,
                color: theme.glassSecondaryInk,
                alignment: .center
            )
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let colsTotalW = colWidth * CGFloat(columns.count) + 12
        for (rIdx, row) in rows.enumerated() where rIdx < rowFrames.count {
            let rRect = rowFrames[rIdx]
            let sep = NSBezierPath()
            sep.lineWidth = 1.0
            sep.move(to: CGPoint(x: 10, y: rRect.minY + 0.5))
            sep.line(to: CGPoint(x: rect.width - 10, y: rRect.minY + 0.5))
            theme.separator.setStroke()
            sep.stroke()

            let labelRect: CGRect = isRTL
                ? CGRect(x: colsTotalW, y: rRect.minY + 9, width: max(0, rect.width - 12 - colsTotalW), height: rRect.height - 16)
                : CGRect(x: 12, y: rRect.minY + 9, width: max(0, rect.width - 16 - colsTotalW), height: rRect.height - 16)
            if rRect.height <= 38 {
                KeelTypography.drawSingleLine(
                    row.title,
                    in: CGRect(x: labelRect.minX, y: rRect.minY, width: labelRect.width, height: rRect.height),
                    font: KeelTypography.font(.body, tabularDigits: false),
                    color: theme.text,
                    alignment: isRTL ? .right : .left
                )
            } else {
                KeelTypography.drawWrapped(
                    row.title,
                    in: labelRect,
                    style: .body,
                    color: theme.text,
                    alignment: isRTL ? .right : .left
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
