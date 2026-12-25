import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The page `History`: its view, the menu with the periods and the list of the statements, and what buttons, keys and menus do.
@MainActor
final class HistoryPageViewController: NSViewController {
    let store: KeelStore
    let historyView: HistoryView
    let statementsPopover: HistoryStatementsPopover
    let periodMenu: PageMenuOverlayView
    let accountMenu: PageMenuOverlayView
    private var observerToken: UUID?

    var theme: KeelTheme {
        didSet {
            historyView.theme = theme
            statementsPopover.theme = theme
            periodMenu.theme = theme
            accountMenu.theme = theme
        }
    }

    /// It has the keyboard when nothing else of the page has it.
    var mainView: NSView { historyView.table }

    init(store: KeelStore, theme: KeelTheme) {
        self.store = store
        self.theme = theme
        historyView = HistoryView(localizer: store.localizer, theme: theme)
        statementsPopover = HistoryStatementsPopover(theme: theme)
        periodMenu = PageMenuOverlayView(theme: theme)
        accountMenu = PageMenuOverlayView(theme: theme)
        super.init(nibName: nil, bundle: nil)
        connect()
        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return !store.isLocked && store.navigation.page == .history
        }) { [weak self] in
            self?.syncFromStore()
        }
        store.findOnPage = { [weak self] in
            guard let self, self.isOnShow, self.historyView.takeKeyboardToSearch() else { return false }
            if self.store.overlays.popover != nil { self.store.closePopover() }
            return true
        }
        syncFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func loadView() { view = historyView }

    var isOnShow: Bool { !store.isLocked && store.navigation.page == .history }

    func syncFromStore() {
        if isOnShow { historyView.show(store) }
        lookAtRows()
        syncPopovers()
    }

    func stop() {
        store.setHistoryRowsLookedAt(hovered: nil, selected: nil)
        if let observerToken { store.removeObserver(observerToken) }
        observerToken = nil
    }

    /// IB is asked about the symbols that somebody points at or has chosen, and about no others.
    private func lookAtRows() {
        guard isOnShow, let model = historyView.model, historyView.content == .trades else {
            return store.setHistoryRowsLookedAt(hovered: nil, selected: nil)
        }
        let selected = store.selection.flatMap { model.row(of: $0) == nil ? nil : $0 }
        let hovered = historyView.table.hoveredRow.flatMap { $0 < model.rowCount ? model.selection($0) : nil }
        let pointed = historyView.stocks.hoveredRow.flatMap { $0 < model.stocks.count ? model.stocks[$0].symbol : nil }
        store.setHistoryRowsLookedAt(hovered: hovered, selected: selected, stocks: [pointed, model.state.stock].compactMap(\.self))
    }

    // MARK: Commands

    private func connect() {
        let view = historyView, history = store.tradeHistory
        view.onImport = { [weak self] in self?.openImport() }
        view.onMakeCard = { [weak store] in Task { _ = await store?.dispatchCommand(.makeCard) } }
        view.onQuery = { history.setQuery($0) }
        view.onQueryInsteadOfStock = { history.setQueryInsteadOfStock($0) }
        view.onPeriod = { [weak self] in self?.choosePeriod($0) }
        view.onPeriodMenu = { [weak self] in self?.toggle(HistoryView.periodPopoverId, at: $0) }
        view.onAccount = { [weak self] in self?.chooseAccount($0) }
        view.onAccountMenu = { [weak self] in self?.toggle(HistoryView.accountPopoverId, at: $0) }
        view.onStatements = { [weak self] in self?.toggle(HistoryView.statementsPopoverId, at: $0) }
        view.onFirstDay = { history.chooseFirstDay($0) }
        view.onLastDay = { history.chooseLastDay($0) }
        view.markChip.onRemove = { history.mark(nil) }
        view.curve.onMark = { history.mark($0, isMoving: $1) }
        view.stockHead.onSort = { HistoryPageState.StockColumn(rawValue: $0).map { history.sort(stocksBy: $0) } }
        view.tradeHead.onSort = { HistoryPageState.TradeColumn(rawValue: $0).map { history.sort(tradesBy: $0) } }
        view.onDrop = { [weak self] in self?.importDropped($0) }
        view.onLayout = { [weak self] in self?.syncPopovers() }

        let isPreviewOpen = { [store] in store.overlays.isPeekOpen }
        view.stocks.isPreviewOpen = isPreviewOpen
        view.stocks.onSelect = { [weak self] in self?.chooseStock(at: $0) }
        view.stocks.onWalk = view.stocks.onSelect
        view.stocks.onOpen = { [weak self] row in self?.historyView.model?.stocks[row].symbol.map { self?.open($0) } }
        view.stocks.refusal = { [weak self] row in
            guard let self, let model = self.historyView.model, row < model.stocks.count else { return nil }
            return model.stocks[row].symbol.flatMap(self.store.refusal(ofStock:))
        }
        view.stocks.onHover = { [weak self] _ in self?.lookAtRows() }

        view.table.isPreviewOpen = isPreviewOpen
        view.table.onSelect = { [weak self] row in self?.selection(at: row).map { self?.store.setSelection($0) } }
        view.table.onWalk = { [weak self] row in self?.selection(at: row).map { self?.store.walkPortfolioList(to: $0) } }
        view.table.onOpen = { [weak self] row in
            guard let self, let selection = self.selection(at: row),
                  let stock = self.store.historyStock(of: selection) else { return }
            self.open(stock)
        }
        view.table.onMenu = { [weak self] row, point in self?.selection(at: row).map { self?.openMenu(of: $0, at: point) } }
        view.table.onHover = { [weak self] _ in self?.lookAtRows() }
        view.table.refusal = { [weak self] row in self?.selection(at: row).flatMap { self?.store.replayRefusal(of: $0) } }

        statementsPopover.onClose = { [store] in store.closePopover() }
        statementsPopover.onRemove = { [store] statement in
            store.closePopover()
            Task { @MainActor in await store.tradeHistory.remove(statement.statement) }
        }
        periodMenu.onDismiss = { [store] in store.closePopover() }
        periodMenu.onSelect = { [weak self] id in
            self?.store.closePopover()
            self?.choosePeriod(id)
        }
        accountMenu.onDismiss = { [store] in store.closePopover() }
        accountMenu.onSelect = { [weak self] id in
            self?.store.closePopover()
            self?.chooseAccount(id)
        }
    }

    private func selection(at row: Int) -> WorkspaceSelection? {
        historyView.model.flatMap { row < $0.rowCount ? $0.selection(row) : nil }
    }

    private func toggle(_ popover: String, at rect: CGRect) {
        store.togglePopover(popover, anchor: PageOverlaySupport.anchor(for: rect, of: historyView))
    }

    private func choosePeriod(_ id: String) {
        historyView.model?.choices.first { $0.id == id }.map { store.tradeHistory.choose($0.period) }
    }

    private func chooseAccount(_ id: String) {
        guard let number = try? AccountNumber(id) else { return }
        Task { @MainActor [history = store.tradeHistory] in await history.look(at: number) }
    }

    private func chooseStock(at row: Int) {
        guard let model = historyView.model, row < model.stocks.count else { return }
        store.tradeHistory.choose(stock: model.stocks[row].symbol)
    }

    private func openImport() {
        store.tradeHistory.beginImport()
        store.openSheet(ImportStatementSheet.sheetId)
    }

    /// A file dropped on the page is read at once. When it is the wrong one, the window opens and says so beside the step that helps.
    private func importDropped(_ file: URL) {
        Task { @MainActor [store] in
            let isIn = await store.tradeHistory.importFile(file)
            if !isIn, store.tradeHistory.problem != nil { store.openSheet(ImportStatementSheet.sheetId) }
        }
    }

    /// The stock on Trade, with its chart.
    private func open(_ symbol: String) {
        guard store.refusal(ofStock: symbol) == nil else { return }
        store.keyAnswers.answer { [store] in
            store.setDisplayMode(.list, for: .trade)
            await store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
        }
    }

    private func openMenu(of selection: WorkspaceSelection, at point: CGPoint) {
        let place = PageOverlaySupport.rootView(of: historyView).convert(point, from: historyView.table)
        guard let stock = store.historyStock(of: selection) else { return }
        store.presentContextMenu(
            ContextMenuOverlay(x: Double(place.x), y: Double(place.y), items: store.historyMenu(for: selection)),
            onSelect: { [weak self] item in
                guard let self else { return false }
                self.store.presentContextMenu(nil)
                switch item.id {
                case "ql-history": self.store.toggleQuickLook()
                case "replay-history": self.store.keyAnswers.answer { [store = self.store] in await store.replayTrade(selection) }
                case "chart-history": self.open(stock)
                case "only-history": self.store.tradeHistory.choose(stock: stock)
                case "all-history": self.store.tradeHistory.choose(stock: nil)
                default: return false
                }
                return true
            }
        )
    }

    // MARK: The Menu with the Periods and the List of the Statements

    private func syncPopovers() {
        let open = isOnShow && historyView.content == .trades ? store.overlays.popover : nil, root = PageOverlaySupport.rootView(of: historyView)
        func liveAnchor(for control: NSView) -> CGRect? {
            if !control.isHidden, control.bounds.width > 0, control.bounds.height > 0 {
                return root.convert(control.bounds, from: control)
            }
            return PageOverlaySupport.rect(of: open?.anchor)
        }
        if open?.id == HistoryView.periodPopoverId, let anchor = liveAnchor(for: historyView.periodButton), let model = historyView.model {
            periodMenu.show(rows: Self.rows(of: model), at: anchor, in: root)
        } else {
            periodMenu.hide()
        }
        let accounts = store.tradeHistory.accountViewModel(localizer: store.localizer).choices
        if open?.id == HistoryView.accountPopoverId, let anchor = liveAnchor(for: historyView.accountButton), !accounts.isEmpty {
            accountMenu.show(
                rows: accounts.map { .item(KeelMenuView.Item(id: $0.id, title: $0.title, isChecked: $0.isShown)) }, at: anchor, in: root
            )
        } else {
            accountMenu.hide()
        }
        if open?.id == HistoryView.statementsPopoverId, let anchor = liveAnchor(for: historyView.statementsButton), let model = historyView.model {
            statementsPopover.show(model.statements, localizer: store.localizer, at: anchor, in: root)
        } else if statementsPopover.superview != nil {
            statementsPopover.removeFromSuperview()
        }
    }

    private static func rows(of model: HistoryViewModel) -> [KeelMenuView.Row] {
        model.choices.flatMap { choice -> [KeelMenuView.Row] in
            let item = KeelMenuView.Row.item(KeelMenuView.Item(
                id: choice.id, title: choice.title, shortcutText: choice.result, isChecked: choice.isChosen
            ))
            return choice.beginsGroup ? [.separator, item] : [item]
        }
    }
}
