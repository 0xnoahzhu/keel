import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// History as a part of the Portfolio page: its view, its popover, and what their buttons, keys and menus do.
@MainActor
final class HistoryPart {
    let store: KeelStore
    let view: HistoryView
    let popover: HistoryStatementsPopover

    var theme: KeelTheme {
        didSet {
            view.theme = theme
            popover.theme = theme
        }
    }

    init(store: KeelStore, theme: KeelTheme) {
        self.store = store
        self.theme = theme
        view = HistoryView(localizer: store.localizer, theme: theme)
        popover = HistoryStatementsPopover(theme: theme)
        view.isHidden = true
        connect()
    }

    /// True when this part is on show in the place of the lists and tiles of the account.
    func sync(_ portfolio: PortfolioViewModel) -> Bool {
        let isShown = portfolio.activeTab == .history || !portfolio.isAccountKnown || portfolio.isNotConnectedYet
        view.hide(!isShown)
        if isShown { view.show(portfolio, of: store) }
        lookAt(hovered: view.table.hoveredTrade)
        return isShown
    }

    func stop() { store.setHistoryRowsLookedAt(hovered: nil, selected: nil) }

    /// IB is asked about the symbols that somebody points at or has chosen, and about no others.
    private func lookAt(hovered: RecordedTrade.ID?) {
        guard !view.isHidden, view.model != nil, view.content == .trades || view.content == .gallery else {
            return store.setHistoryRowsLookedAt(hovered: nil, selected: nil)
        }
        var selected: RecordedTrade.ID?
        if case .trade(let id)? = store.selection { selected = id }
        store.setHistoryRowsLookedAt(hovered: hovered, selected: selected)
    }

    // MARK: Commands

    private func connect() {
        view.onSelectTab = { [store] in store.selectPortfolioTab($0) }
        view.onImport = { [weak self] in self?.openImport() }
        view.onQuery = { [store] in store.tradeHistory.setQuery($0) }
        view.onCloseNote = { [store] in store.tradeHistory.closeNote() }
        view.onShowAccount = { [store] in store.chooseAccount($0, forHistory: true) }
        view.onStopLooking = { [store] in Task { @MainActor in await store.lookAtHistory(of: nil) } }
        view.onUndoNote = { [store] entry in Task { @MainActor in _ = await store.performUndo(entryId: entry) } }
        view.onDrop = { [weak self] in self?.importDropped($0) }
        view.onHover = { [weak self] in self?.lookAt(hovered: $0) }
        view.onMenu = { [weak self] in self?.openMenu(of: $0, at: $1) }
        view.onStatements = { [weak self] rect in
            guard let self else { return }
            self.store.togglePopover(HistoryView.statementsPopoverId, anchor: PageOverlaySupport.anchor(for: rect, of: self.view))
        }

        let isPreviewOpen = { [store] in store.overlays.isPeekOpen }
        let table = view.table, gallery = view.gallery
        table.isPreviewOpen = isPreviewOpen
        gallery.isPreviewOpen = isPreviewOpen
        table.onSelect = { [store] in store.setSelection(.trade($0)) }
        gallery.onSelect = table.onSelect
        table.onWalk = { [store] in store.walkPortfolioList(to: .trade($0)) }
        gallery.onWalk = { [store] direction, columns in
            store.keyAnswers.answer { _ = await store.walkPortfolioGallery(direction: direction, columnsCount: columns) }
        }
        table.onOpen = { [weak self] in self?.openSymbol(of: $0) }
        gallery.onOpen = table.onOpen
        table.onReplay = { [weak self] in self?.replay($0) }

        popover.onClose = { [store] in store.closePopover() }
        popover.onRemove = { [store] statement in
            store.closePopover()
            Task { @MainActor in await store.tradeHistory.remove(statement.statement) }
        }
    }

    private func openImport() {
        store.tradeHistory.beginImport()
        store.openSheet(ImportStatementSheet.sheetId)
    }

    /// A file dropped on the list is read at once. When it is the wrong one, the window opens and says so beside the step that helps.
    private func importDropped(_ file: URL) {
        Task { @MainActor [store] in
            let isIn = await store.tradeHistory.importFile(file)
            if !isIn, store.tradeHistory.problem != nil { store.openSheet(ImportStatementSheet.sheetId) }
        }
    }

    private func openSymbol(of id: RecordedTrade.ID) {
        guard let symbol = store.tradeHistory.trade(id)?.contract.symbol, store.replayRefusal(of: id) == nil else { return }
        store.keyAnswers.answer { [store] in await store.selectSymbol(symbol, page: .trade, tradeSubView: .chart) }
    }

    private func replay(_ id: RecordedTrade.ID) {
        store.keyAnswers.answer { [store] in await store.replayTrade(id) }
    }

    private func openMenu(of id: RecordedTrade.ID, at point: CGPoint) {
        let root = PageOverlaySupport.rootView(of: view)
        let place = root.convert(point, from: view)
        guard let symbol = store.tradeHistory.trade(id)?.contract.symbol else { return }
        store.presentContextMenu(
            ContextMenuOverlay(x: Double(place.x), y: Double(place.y), items: store.historyMenu(for: id)),
            onSelect: { [weak self] item in
                guard let self else { return false }
                self.store.presentContextMenu(nil)
                switch item.id {
                case "ql-history": self.store.toggleQuickLook()
                case "replay-history": self.replay(id)
                case "chart-history":
                    self.store.keyAnswers.answer { [store = self.store] in
                        store.setDisplayMode(.list, for: .trade)
                        await store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
                    }
                case "only-history": self.store.tradeHistory.setQuery(symbol)
                case "all-history": self.store.tradeHistory.setQuery("")
                default: return false
                }
                return true
            }
        )
    }

    // MARK: Popover

    func syncPopover(in root: NSView) {
        let open = store.isLocked || store.navigation.page != .portfolio ? nil : store.overlays.popover
        guard open?.id == HistoryView.statementsPopoverId, let model = view.model, view.content == .trades,
              let anchor = PageOverlaySupport.rect(of: open?.anchor) else {
            if popover.superview != nil { popover.removeFromSuperview() }
            return
        }
        popover.show(model.statements, localizer: store.localizer, at: anchor, in: root)
    }
}
