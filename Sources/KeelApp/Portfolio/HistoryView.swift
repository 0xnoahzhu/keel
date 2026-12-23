import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The tab `History` of Portfolio: the imported trades by month or by trade date, and the way to import more (`PLAN.md` A42,
/// `design/mockup-src/app/parts/portfolio.html`). On an earlier day the other tabs show their one sentence here as well.
@MainActor
final class HistoryView: KeelFlippedView, KeelThemeable {
    /// What the page shows below its tabs.
    enum Content: Equatable {
        case trades
        case gallery
        /// Nothing is imported.
        case empty
        case unreadable
        /// The database is being read for the first time.
        case nothingYet
        /// Positions, orders and fills of an earlier day, which IB does not keep.
        case pastDay
        /// Keel has not been connected yet, or not since a reset: nobody knows the account.
        case notConnected
    }

    static let statementsPopoverId = "history.statements"

    var theme: KeelTheme {
        didSet {
            for part in [tabBar, search, importButton, periodButton, emptyButton] as [any KeelThemeable] { part.theme = theme }
            noteBar?.theme = theme
            lookedAtBar?.theme = theme
            table.theme = theme
            gallery.theme = theme
            listScroll.applyKeelTheme(theme)
            galleryScroll.applyKeelTheme(theme)
            needsDisplay = true
        }
    }

    var onSelectTab: ((PortfolioTabId) -> Void)?
    var onImport: (() -> Void)?
    /// The button in the middle of the page before a connection.
    var onStatements: ((CGRect) -> Void)?
    var onQuery: ((String) -> Void)?
    var onCloseNote: (() -> Void)?
    var onUndoNote: ((Int) -> Void)?
    /// The button of a note about trades of another account.
    var onShowAccount: ((AccountNumber) -> Void)?
    var onStopLooking: (() -> Void)?
    var onDrop: ((URL) -> Void)?
    /// A trade of the list or of a tile, with its point in this view.
    var onMenu: ((RecordedTrade.ID, CGPoint) -> Void)?
    /// The trade under the pointer.
    var onHover: ((RecordedTrade.ID?) -> Void)?

    let tabBar: KeelTabBar
    let search: KeelSearchField
    let importButton: KeelButton
    let emptyButton: KeelButton
    let periodButton: KeelPullDownButton
    let table = HistoryTableView()
    let gallery = HistoryGalleryView()
    let listScroll = NSScrollView()
    let galleryScroll = NSScrollView()
    private(set) var noteBar: KeelNoteBarView?
    private(set) var lookedAtBar: KeelNoteBarView?
    private(set) var content = Content.nothingYet
    private(set) var model: HistoryViewModel?
    private var localizer: Localizer
    private var note: HistoryNoteViewModel?
    private var lookedAt: LookedAtAccountViewModel?
    private var isReading = false
    private var revision = -1
    private var shownKey: (Int, String, SupportedLanguage)?
    private var isFileOver = false { didSet { needsDisplay = true } }
    private var sumRect = CGRect.zero
    private var headRect = CGRect.zero
    private var bodyRect = CGRect.zero

    var mainView: NSView { content == .gallery ? gallery : table }

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        tabBar = KeelTabBar(tabs: [], theme: theme)
        search = KeelSearchField(theme: theme)
        importButton = KeelButton(title: "", size: .small, theme: theme)
        emptyButton = KeelButton(title: "", role: .primary, size: .medium, theme: theme)
        periodButton = KeelPullDownButton(title: "", style: .plain, size: .small, theme: theme)
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        for (scroll, document) in [(listScroll, table), (galleryScroll, gallery)] as [(NSScrollView, NSView)] {
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            scroll.hasVerticalScroller = true
            scroll.hasHorizontalScroller = scroll === listScroll
            scroll.autohidesScrollers = true
            scroll.scrollerStyle = .overlay
            scroll.documentView = document
            addSubview(scroll)
        }
        for part in [tabBar, search, importButton, periodButton, emptyButton] as [NSView] { addSubview(part) }
        table.theme = theme
        gallery.theme = theme
        tabBar.onSelectTab = { [weak self] id in PortfolioTabId(rawValue: id).map { self?.onSelectTab?($0) } }
        search.onTextChanged = { [weak self] in self?.onQuery?($0) }
        search.onCancel = { [weak self] in self?.clearSearch() }
        search.onSubmit = { [weak self] _ in self?.mainView.takeKeyboard() }
        search.onMoveInResults = { [weak self] step in
            guard let self, step > 0 else { return false }
            self.mainView.takeKeyboard()
            return true
        }
        importButton.onAction = { [weak self] in self?.onImport?() }
        emptyButton.onAction = { [weak self] in self?.onImport?() }
        periodButton.onPress = { [weak self] _ in
            guard let self else { return }
            self.onStatements?(self.periodButton.frame)
        }
        table.onMenu = { [weak self] id, point in
            guard let self else { return }
            self.onMenu?(id, self.convert(point, from: self.table))
        }
        gallery.onMenu = { [weak self] id, point in
            guard let self else { return }
            self.onMenu?(id, self.convert(point, from: self.gallery))
        }
        table.onHover = { [weak self] in self?.onHover?($0) }
        listScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification, object: listScroll.contentView)
        StatementDrop.register(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// The heads go along with the columns, and what stands at the edge of what is in sight stays there.
    @objc private func didScroll() {
        needsDisplay = true
        table.needsDisplay = true
    }

    /// Esc in the field: first the text goes, then the keyboard goes back to the list.
    private func clearSearch() {
        if !search.text.isEmpty {
            search.text = ""
            onQuery?("")
        } else {
            mainView.takeKeyboard()
        }
    }

    // MARK: Contents

    func show(_ portfolio: PortfolioViewModel, of store: KeelStore) {
        let history = store.tradeHistory
        localizer = store.localizer
        tabBar.setAccessibilityLabel(localizer.string("page.portfolio"))
        setAccessibilityLabel(localizer.string("portfolio.tab.history"))
        tabBar.tabs = portfolio.tabs.map { KeelTabItem(id: $0.id.rawValue, title: $0.title, countText: $0.countText) }
        tabBar.selectedTabId = portfolio.activeTab.rawValue

        guard portfolio.activeTab == .history else {
            note = nil
            lookedAt = nil
            isReading = false
            return finish(portfolio.isNotConnectedYet ? .notConnected : .pastDay)
        }
        let model = history.viewModel(localizer: localizer)
        self.model = model
        note = history.noteViewModel(localizer: localizer)
        lookedAt = history.lookedAtViewModel(localizer: localizer)
        isReading = history.isReading
        search.placeholder = localizer.string("history.search")
        search.setAccessibilityLabel(localizer.string("history.search.label"))
        if search.text != history.query { search.text = history.query }
        importButton.title = localizer.string("import.button")
        emptyButton.title = localizer.string("import.button")
        periodButton.title = model.periodText
        periodButton.toolTip = localizer.string("history.statements.tip")
        periodButton.setAccessibilityLabel("\(localizer.string("history.statements.tip")), \(model.periodText)")
        periodButton.setAccessibilityExpanded(store.overlays.popover?.id == Self.statementsPopoverId)

        let isNew = shownKey.map { $0 != (history.revision, history.query, localizer.language) } ?? true
        shownKey = (history.revision, history.query, localizer.language)
        var selected: RecordedTrade.ID?
        if case .trade(let id)? = store.selection { selected = id }
        table.refusal = { [weak store] in store?.replayRefusal(of: $0) }
        table.show(model, isNew: isNew, selected: selected)
        let selectionMoved = gallery.selectedId != selected
        gallery.show(model, isNew: isNew, selected: selected, currentYear: EasternWallTime(date: store.clock.now).calendarDate.year)
        table.needsDisplay = true

        if history.shown.isUnreadable {
            finish(.unreadable)
        } else if history.revision == 0 {
            finish(.nothingYet)
        } else if model.hasNothing {
            finish(.empty)
        } else {
            finish(portfolio.displayMode == .gallery ? .gallery : .trades)
        }
        if content == .gallery, selectionMoved || isNew { revealTile() }
    }

    private func finish(_ next: Content) {
        content = next
        let hasTrades = next == .trades || next == .gallery
        search.hide(!hasTrades)
        importButton.isHidden = !hasTrades
        emptyButton.isHidden = next != .empty
        periodButton.isHidden = next != .trades || model?.statements.isEmpty != false
        listScroll.hide(next != .trades || model?.trades.isEmpty != false)
        galleryScroll.hide(next != .gallery || model?.trades.isEmpty != false)
        syncLookedAtBar()
        syncNoteBar()
        needsLayout = true
        needsDisplay = true
    }

    /// Whose statements these are, as long as they are not those of the account on show.
    private func syncLookedAtBar() {
        guard let lookedAt else {
            lookedAtBar?.removeFromSuperview()
            lookedAtBar = nil
            return
        }
        let model = KeelNoteBarModel(
            text: lookedAt.text, leadingSymbolName: "eye", actionTitle: lookedAt.backTitle,
            dismissAccessibilityLabel: lookedAt.backTitle, showsDismissButton: false
        )
        if let lookedAtBar {
            lookedAtBar.model = model
        } else {
            let bar = KeelNoteBarView(model: model, theme: theme, onAction: { [weak self] in self?.onStopLooking?() })
            addSubview(bar)
            lookedAtBar = bar
        }
    }

    private func syncNoteBar() {
        let model: KeelNoteBarModel? = if isReading {
            KeelNoteBarModel(
                text: localizer.string("import.reading"), dismissAccessibilityLabel: localizer.string("history.note.hide"), showsDismissButton: false
            )
        } else {
            note.map { note in
                KeelNoteBarModel(
                    text: note.text, tone: note.isProblem ? .error : .neutral, leadingSymbolName: note.isProblem ? nil : "checkmark",
                    undoTitle: note.undo == nil ? nil : localizer.string("phrase.undo"),
                    actionTitle: note.account == nil ? nil : localizer.string("history.note.goThere"),
                    dismissAccessibilityLabel: localizer.string("history.note.hide"), showsDismissButton: true
                )
            }
        }
        guard let model else {
            noteBar?.removeFromSuperview()
            noteBar = nil
            return
        }
        if let noteBar {
            noteBar.model = model
        } else {
            let bar = KeelNoteBarView(
                model: model, theme: theme,
                onUndo: { [weak self] in self?.note?.undo.map { self?.onUndoNote?($0) } },
                onAction: { [weak self] in self?.note?.account.map { self?.onShowAccount?($0) } },
                onDismiss: { [weak self] in self?.onCloseNote?() }
            )
            addSubview(bar)
            noteBar = bar
        }
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let edge: CGFloat = 14, barHeight: CGFloat = 36, end = bounds.width - edge
        var x = edge + 4, y: CGFloat = 0
        var tabs = tabBar.intrinsicContentSize
        tabs.width = min(tabs.width, max(0, bounds.width - 2 * x))
        tabBar.frame = CGRect(x: x, y: (barHeight - tabs.height) / 2, width: tabs.width, height: tabs.height)
        x = tabBar.frame.maxX + 18
        // Beside the docked preview, what does not fit goes into the next row.
        func place(_ part: NSView, width: CGFloat, height: CGFloat) {
            if x + width > end, x > edge + 4 {
                x = edge + 4
                y += barHeight - 6
            }
            part.frame = CGRect(x: x, y: y + (barHeight - height) / 2, width: width, height: height)
            x += width + 8
        }
        if !search.isHidden {
            place(search, width: KeelTypography.columnWidth(112), height: 22)
            let button = importButton.intrinsicContentSize
            place(importButton, width: button.width, height: button.height)
        }
        y += barHeight

        for bar in [lookedAtBar, noteBar].compactMap(\.self) {
            let width = bounds.width - (edge + 6) * 2, height = bar.preferredHeight(forWidth: width)
            bar.frame = CGRect(x: edge + 6, y: y + 4, width: width, height: height)
            y += height + 10
        }
        let period = periodButton.intrinsicContentSize
        if content == .trades {
            sumRect = CGRect(x: edge + 8, y: y, width: max(0, bounds.width - (edge + 8) * 2), height: 30)
            periodButton.frame = CGRect(x: end - 4 - period.width, y: y + (30 - period.height) / 2, width: period.width, height: period.height)
            headRect = CGRect(x: edge, y: y + 30, width: bounds.width - edge * 2, height: 28)
            y += 58
        }
        bodyRect = CGRect(x: edge, y: y, width: max(0, bounds.width - edge * 2), height: max(0, bounds.height - y))
        listScroll.frame = bodyRect
        galleryScroll.frame = bodyRect
        if content == .trades {
            // Whether a scroll bar takes room is known only when the rows are there.
            for _ in 0..<2 {
                table.fit(width: listScroll.contentSize.width)
                listScroll.tile()
            }
        } else if content == .gallery {
            galleryScroll.fitDocument { self.gallery.layOut(width: $0) }
        }
        let button = emptyButton.intrinsicContentSize
        emptyButton.frame = CGRect(
            x: (bodyRect.midX - button.width / 2).rounded(), y: PageMessage.top(in: messageRect, hasButton: true) + 62,
            width: button.width, height: button.height
        )
    }

    private var messageRect: CGRect { CGRect(x: 0, y: bodyRect.minY, width: bounds.width, height: bodyRect.height) }

    private func revealTile() {
        layoutSubtreeIfNeeded()
        if let frame = gallery.selectedFrame { gallery.scrollToVisible(frame.insetBy(dx: 0, dy: -8)) }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
        switch content {
        case .nothingYet: break
        case .pastDay: message("portfolio.past.title", "portfolio.past.text", hasButton: false)
        case .notConnected: message("start.portfolio.title", "start.portfolio.text", hasButton: false)
        case .unreadable: message("history.unreadable.title", "history.unreadable.text", hasButton: false)
        case .empty: message("history.empty.title", "history.empty.text", hasButton: true)
        case .gallery, .trades:
            if content == .trades, let model { drawHead(model) }
            if let text = model?.noMatchText {
                KeelTypography.drawSingleLine(
                    text, in: CGRect(x: bodyRect.minX + 8, y: bodyRect.minY + 8, width: bodyRect.width - 16, height: 22),
                    font: KeelTypography.font(.body, tabularDigits: false), color: theme.muted, alignment: .left
                )
            }
        }
        if isFileOver {
            let area = CGRect(x: 8, y: 36, width: bounds.width - 16, height: max(0, bounds.height - 44))
            KeelDrawing.strokeRoundedRect(area, radius: 10, lineWidth: 2, color: theme.tint)
        }
    }

    /// What is only drawn: the message of an empty page, the sum above the list, and that no trade fits the search.
    override func accessibilityChildren() -> [Any]? {
        func words(_ title: String, _ text: String) -> (String, CGRect) { ("\(localizer.string(title)). \(localizer.string(text))", messageRect) }
        let texts: [(String, CGRect)] = switch content {
        case .nothingYet: []
        case .pastDay: [words("portfolio.past.title", "portfolio.past.text")]
        case .notConnected: [words("start.portfolio.title", "start.portfolio.text")]
        case .unreadable: [words("history.unreadable.title", "history.unreadable.text")]
        case .empty: [words("history.empty.title", "history.empty.text")]
        case .gallery, .trades:
            [
                content == .trades ? model.map { ([$0.total.countText, $0.total.realizedText, $0.total.commissionText].compactMap(\.self).joined(separator: ", "), sumRect) } : nil,
                model?.noMatchText.map { ($0, CGRect(x: bodyRect.minX, y: bodyRect.minY, width: bodyRect.width, height: 30)) }
            ].compactMap(\.self)
        }
        return texts.map { PageAccessibilityElement.make(label: $0.0, rect: $0.1, in: self) } + (super.accessibilityChildren() ?? [])
    }

    private func message(_ title: String, _ text: String, hasButton: Bool) {
        PageMessage.draw(title: localizer.string(title), text: localizer.string(text), in: messageRect, hasButton: hasButton, theme: theme)
    }

    private func drawHead(_ model: HistoryViewModel) {
        let room = periodButton.isHidden ? sumRect.width : periodButton.frame.minX - 8 - sumRect.minX
        HistorySumLine.draw(title: nil, heading: model.total, in: CGRect(x: sumRect.minX, y: sumRect.minY, width: room, height: sumRect.height), theme: theme)

        NSGraphicsContext.saveGraphicsState()
        headRect.clip()
        let start = headRect.minX - listScroll.contentView.bounds.minX
        for column in table.columns.frames {
            guard let title = column.kind.title else { continue }
            let cell = CGRect(x: start + column.x, y: headRect.minY, width: column.width, height: headRect.height)
            KeelTypography.drawSingleLine(
                localizer.string(title), in: cell.insetBy(dx: 5, dy: 0), font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.muted, alignment: column.kind.isNumber ? .right : .left
            )
            theme.line.setFill()
            CGRect(x: cell.minX, y: cell.midY - 7, width: 1, height: 14).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        theme.line.setFill()
        CGRect(x: headRect.minX, y: headRect.maxY - 1, width: headRect.width, height: 1).fill()
    }

    // MARK: A File from Finder

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        isFileOver = content != .pastDay && content != .notConnected && content != .unreadable && !isReading && StatementDrop.file(of: sender) != nil
        return isFileOver ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { isFileOver ? .copy : [] }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { isFileOver = false }

    override func draggingEnded(_ sender: any NSDraggingInfo) { isFileOver = false }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isFileOver, let file = StatementDrop.file(of: sender) else { return false }
        isFileOver = false
        onDrop?(file)
        return true
    }
}
