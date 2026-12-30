import Foundation
import KeelDomain
import KeelStorage

// MARK: - Which Thing the Preview Shows

/// The page, and what of it was in front, when something was selected.
struct SelectionPlace: Equatable {
    let page: WorkspacePageId
    /// The tab of Portfolio.
    let tab: PortfolioTabId?
    /// The symbol of the Trade page.
    let symbol: String?
}

/// One rule for all pages (`PLAN.md` A40): the page in front and its tab decide. What is selected there is shown; a selection of
/// another page or tab does not count, and then it is what the page itself shows: the notification of the reading column,
/// the symbol of Trade, the tile of Charts, a row of the tab of Portfolio.
extension KeelStore {
    var placeInFront: SelectionPlace {
        SelectionPlace(
            page: navigation.page,
            tab: navigation.page == .portfolio ? portfolioState.activeTab : nil,
            symbol: navigation.page == .trade ? navigation.activeSymbol : nil
        )
    }

    /// What the preview is about, and where its arrow keys go on from.
    var previewSelection: WorkspaceSelection? {
        if let selection, countsInFront(selection) { return selection }
        if overlays.isPeekOpen, let pinned = peekState.pinnedPreviewSelection { return pinned }
        return selectionOfPageInFront
    }

    private func countsInFront(_ selection: WorkspaceSelection) -> Bool {
        if isBellPreviewActive && selection == bellPreviewContext?.selection { return true }
        let isMadeHere = selectionPlace == placeInFront
        switch navigation.page {
        case .notifications:
            // A row of the list is what the reading column shows.
            switch selection {
            case .alert, .index, .symbol: return isMadeHere
            default: return false
            }
        case .trade:
            switch selection {
            case .symbol, .index, .tradeDay: return isMadeHere
            // Its line in the chart and its row in the details are marked, wherever it was selected.
            case .order, .fill, .cancelledOrder, .alert, .notification, .trade:
                return symbolOfSelection(selection) == navigation.activeSymbol
            case .position, .timelineEvent: return false
            }
        case .charts:
            switch selection {
            case .symbol, .index, .tradeDay: return isMadeHere
            case .order, .fill, .cancelledOrder, .alert, .notification, .trade:
                return isMadeHere && symbolOfSelection(selection) == navigation.activeSymbol
            case .position, .timelineEvent: return false
            }
        case .portfolio, .history:
            guard isMadeHere else { return isRowInFront(selection) }
            return isOnRecord(selection) || departedSelection?.selection == selection
        }
    }

    /// What the page in front shows when nothing of it is selected.
    private var selectionOfPageInFront: WorkspaceSelection? {
        switch navigation.page {
        case .notifications: shownNotificationEntry.map { .notification(id: $0.id) }
        case .trade: selection(ofSymbol: navigation.activeSymbol)
        case .charts: selection(ofSymbol: chartsGridState.selectedTileSymbol ?? navigation.activeSymbol)
        case .portfolio, .history: rowInFront(like: selection)
        }
    }

    /// What the page in front marks with a ring or as its chosen row: the keys and the menu Trade are about this and nothing else
    /// (A122). What was selected on another page, or stands in a row that is not on show, is not it. On Portfolio and History
    /// nothing is marked then; the other pages have a symbol or a notification of their own.
    var markedSelection: WorkspaceSelection? {
        let hasRows = navigation.page == .portfolio || navigation.page == .history
        if let selection, countsInFront(selection), !(hasRows && isHiddenRow(selection)) { return selection }
        return hasRows ? nil : selectionOfPageInFront
    }

    /// The symbol that a list or a grid of symbols marks. Nil: the page marks something else, or nothing.
    public var markedSymbol: String? {
        switch markedSelection {
        case .symbol(let symbol)?, .index(let symbol)?: symbol
        default: nil
        }
    }

    /// The symbol that the keys act on, for something marked. Empty: a day with trades in several stocks names none.
    func symbolOfKeys(for marked: WorkspaceSelection) -> String? {
        guard case .tradeDay(let id) = marked, let date = peekTradeDate(from: id) else { return symbolOfSelection(marked) }
        let ofDay = resolvedAllExecutionsForPeek().filter { SessionSchedule.usEquities.tradeDate(at: $0.timestamp) == date }
        let symbols = Set(ofDay.map(\.contract.symbol))
        return symbols.count == 1 ? symbols.first : ""
    }

    private func selection(ofSymbol symbol: String) -> WorkspaceSelection {
        isPeekIndex(symbol) ? .index(symbol) : .symbol(symbol)
    }

    /// With the preview open the preview stays valid (`PANEL.md` R3); opening with Space selects the previewed row,
    /// while switching page or tab clears the table row selection without re-selecting a row on the new page/tab (`A225`).
    func settlePreviewSelection(isOpening: Bool = false) {
        guard overlays.isPeekOpen || isOpening else { return }
        guard isPreviewPossible else { return closePeek() }
        let hasRows = navigation.page == .portfolio || navigation.page == .history
        if isOpening {
            var shown = previewSelection
            if hasRows, let selection, shown == selection, isHiddenRow(selection) {
                shown = rowInFront(like: selection)
            }
            if shown == selection {
                if hasRows { rememberSelectionPlace() }
            } else {
                setT17SelectionAndMulti(selection: shown, multiIds: [])
            }
        } else if hasRows {
            if let selection, isHiddenRow(selection) {
                clearRowSelectionIfNeeded()
            }
        }
    }

    // MARK: Rows of Portfolio and of History

    /// The rows of the tab, or its tiles, in their order.
    private var rowsInFront: [WorkspaceSelection] {
        navigation.page == .history ? tradeHistory.rowSelections(localizer: localizer) :
        navigation.portfolioDisplayMode == .gallery ? currentGalleryTileEntries().map(\.selection) : currentPortfolioRowsForPeek()
    }

    private func isRowInFront(_ selection: WorkspaceSelection) -> Bool {
        if navigation.page == .history { return tradeHistory.viewModel(localizer: localizer).row(of: selection) != nil }
        switch (selection, portfolioState.activeTab) {
        case (.position, .positions), (.order, .orders), (.fill, .orders), (.cancelledOrder, .orders), (.fill, .filled),
             (.tradeDay, .filled), (.cancelledOrder, .cancelled):
            break
        default:
            return false
        }
        guard navigation.portfolioDisplayMode == .gallery else { return currentPortfolioRowsForPeek().contains(selection) }
        let tile = selectionAsPeekTile(selection)
        return currentGalleryTileEntries().contains { $0.memberSelections.contains(tile) }
    }

    /// A row that a filter, a range or the other view hides. What became of a selected order or position is no row of its tab.
    func isHiddenRow(_ selection: WorkspaceSelection) -> Bool {
        if isBellPreviewActive && selection == bellPreviewContext?.selection { return false }
        switch selection {
        case .position, .order, .fill, .cancelledOrder, .tradeDay, .trade:
            return !isRowInFront(selection) && followedSelection != selection && departedSelection?.selection != selection
        case .symbol, .index, .alert, .notification, .timelineEvent:
            return false
        }
    }

    /// The row of the day or the symbol that was looked at, else that of the page's symbol, else the first one.
    private func rowInFront(like selection: WorkspaceSelection?) -> WorkspaceSelection? {
        let rows = rowsInFront
        if case .tradeDay(let id)? = selection, let date = peekTradeDate(from: id) {
            let fills = resolvedAllExecutionsForPeek().filter { SessionSchedule.usEquities.tradeDate(at: $0.timestamp) == date }
            if let row = fills.lazy.map({ WorkspaceSelection.fill(id: $0.id) }).first(where: rows.contains) { return row }
        }
        let symbols = [selection.flatMap(symbolOfSelection), peekState.pinnedPreviewSelection.flatMap(symbolOfSelection), navigation.activeSymbol].compactMap(\.self)
        if navigation.page == .portfolio, navigation.portfolioDisplayMode == .gallery {
            let tiles = currentGalleryTileEntries()
            return (symbols.lazy.compactMap { symbol in tiles.first { $0.symbols.contains(symbol) } }.first ?? tiles.first)?.selection
        }
        return symbols.lazy.compactMap { symbol in rows.first { self.symbolOfSelection($0) == symbol } }.first ?? rows.first
    }

    /// The thing is in the lists of the moment that is shown: in a replay an order of today is not there yet.
    private func isOnRecord(_ selection: WorkspaceSelection) -> Bool {
        switch selection {
        case .position, .order, .fill, .cancelledOrder: symbolOfSelection(selection) != nil
        case .trade(let id): tradeHistory.trade(id) != nil
        case .alert(let id): alertEngineState.rules.contains { $0.id == id }
        case .timelineEvent: false
        case .symbol, .index, .notification, .tradeDay: true
        }
    }
}
