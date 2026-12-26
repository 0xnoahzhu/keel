import Foundation
import KeelDomain
import KeelStorage

/// One row shown in the bell popover (`A170`).
public enum BellPopoverRow: Sendable, Hashable {
    case notification(id: String)
    case alert(id: String)
    case risk(id: String, positionId: String)
}

/// The bell list from which the preview was opened (`A170`), so Up/Down walk the bell's visible list
/// and Space reopens the same preview on any page until something else on the page is chosen.
public struct BellPreviewContext: Sendable, Equatable {
    public let tab: NotificationPopoverTab
    public let filter: NotificationPopoverFilter
    public let alertSymbol: String?
    public var activeRow: BellPopoverRow
    public var selection: WorkspaceSelection

    public init(
        tab: NotificationPopoverTab,
        filter: NotificationPopoverFilter,
        alertSymbol: String?,
        activeRow: BellPopoverRow,
        selection: WorkspaceSelection
    ) {
        self.tab = tab
        self.filter = filter
        self.alertSymbol = alertSymbol
        self.activeRow = activeRow
        self.selection = selection
    }
}

extension KeelStore {
    /// One function saying what preview a notification leads to (`A170`).
    /// On the Notifications page every notification has a preview; the bell only leaves out connection and Keel notices
    /// using the existing `NotificationPopoverFilter.trading` partition (no second list of kinds).
    public static func previewSelection(for item: NotificationItem, inBell: Bool) -> WorkspaceSelection? {
        if inBell && !NotificationPopoverFilter.trading.matches(item) {
            return nil
        }
        return .notification(id: item.id)
    }

    /// One function saying what preview a row of the bell leads to, or `nil` when the row has no preview (`A170`).
    public func previewSelection(for row: BellPopoverRow, inBell: Bool = true) -> WorkspaceSelection? {
        switch row {
        case .notification(let id):
            guard let entry = effectiveNotificationEntries.first(where: { $0.id == id }) else { return nil }
            return Self.previewSelection(for: entry.item, inBell: inBell)
        case .alert(let id):
            guard alertEngineState.rules.contains(where: { $0.id == id }) else { return nil }
            return .alert(id: id)
        case .risk(_, let positionId):
            guard effectivePositions.contains(where: { $0.id == positionId }) else { return nil }
            return .position(id: positionId)
        }
    }

    /// True while the current selection is still the row opened from the bell on the same page, tab, and symbol (`A170`).
    public var isBellPreviewActive: Bool {
        guard let ctx = bellPreviewContext,
              selection == ctx.selection,
              selectionPlace == placeInFront,
              previewSelection(for: ctx.activeRow, inBell: true) == ctx.selection else {
            return false
        }
        return true
    }

    /// Notifications in the exact day-bucket visual order shown by the bell's Notifications list.
    func bellVisibleNotificationEntries(filter: NotificationPopoverFilter) -> [StoredNotificationEntry] {
        let filtered = effectiveNotificationEntries.filter { filter.matches($0.item) }
        let byDay = Dictionary(grouping: filtered) { NotificationDayBucket.bucket(for: $0.item.timestamp, relativeTo: clock.now) }
        return NotificationDayBucket.allCases.flatMap { byDay[$0] ?? [] }
    }

    /// Visible rows of the bell's Alerts tab (alerts first, then risks under From Your Positions) for `alertSymbol`.
    func bellVisibleAlertTabRows(alertSymbol: String?) -> [BellPopoverRow] {
        let alerts = alertEngineState.rules
            .filter { alertSymbol == nil || $0.subject.underlyingSymbol == alertSymbol }
            .map { BellPopoverRow.alert(id: $0.id) }
        let risks = positionRisks()
            .filter { alertSymbol == nil || $0.underlyingSymbol == alertSymbol }
            .map { BellPopoverRow.risk(id: $0.id, positionId: $0.positionId) }
        return alerts + risks
    }

    /// The previewable rows of the bell list as it was shown when the preview opened, skipping rows without a preview (`A170`).
    func bellPreviewItems(for context: BellPreviewContext) -> [(row: BellPopoverRow, selection: WorkspaceSelection)] {
        let rows: [BellPopoverRow]
        switch context.tab {
        case .notifications:
            rows = bellVisibleNotificationEntries(filter: context.filter).map { .notification(id: $0.id) }
        case .alerts:
            rows = bellVisibleAlertTabRows(alertSymbol: context.alertSymbol)
        }
        return rows.compactMap { row in
            guard let target = previewSelection(for: row, inBell: true) else { return nil }
            return (row: row, selection: target)
        }
    }

    /// Closes the bell and opens the preview of `row` in one atomic state change (`A170`).
    /// Never marks anything read or handled and never alters the page behind.
    @discardableResult
    public func openPeekFromBell(
        row: BellPopoverRow,
        tab: NotificationPopoverTab,
        filter: NotificationPopoverFilter,
        alertSymbol: String?
    ) -> Bool {
        let act = LoggedAct(log, "open-peek-from-bell", ["tab": String(describing: tab)]); defer { act.end() }
        guard !isLocked,
              overlays.popover?.id == NotificationsViewModel.popoverId,
              overlays.sheet == nil,
              overlays.auxiliaryWindow == nil,
              overlays.confirmationAlert == nil,
              overlays.contextMenu == nil,
              overlays.openMenuId == nil,
              !isOrderReviewOpen,
              !isReviewBeingSent else {
            return act.no("blocked by modal or overlay")
        }
        guard let target = previewSelection(for: row, inBell: true) else {
            return act.no("row has no preview in bell")
        }

        let riskId: String? = {
            if case .risk(let id, _) = row { return id }
            return nil
        }()
        let context = BellPreviewContext(
            tab: tab,
            filter: filter,
            alertSymbol: alertSymbol,
            activeRow: row,
            selection: target
        )
        let keepFloating = overlays.isPeekOpen && overlays.isPeekFloating
        peekState.previewedOptionContract = nil
        peekState.isPreviewOfChain = false
        if !keepFloating {
            peekState.floatingOrigin = nil
            peekState.dragSessionStartOrigin = nil
        }
        clearAlertPreviewIntervalOverrideIfSelectionChanged(to: target)
        applyBellPreviewSelection(target, context: context, selectedRiskId: riskId, clearMulti: true)
        closePopoverAndOpenPeek(isFloating: keepFloating)
        return true
    }

    /// Walks up or down through the bell's visible previewable list (`A170`), leaving unread notifications unread
    /// and the page behind unchanged.
    func stepBellPreviewSequence(delta: Int) -> Bool {
        guard var ctx = bellPreviewContext else { return false }
        let items = bellPreviewItems(for: ctx)
        guard !items.isEmpty else { return false }

        let currentIdx = items.firstIndex { $0.row == ctx.activeRow }
            ?? items.firstIndex { $0.selection == ctx.selection }
        let nextItem: (row: BellPopoverRow, selection: WorkspaceSelection)
        if let idx = currentIdx {
            let nextIdx = idx + delta
            guard items.indices.contains(nextIdx) else { return true }
            nextItem = items[nextIdx]
        } else {
            nextItem = delta >= 0 ? items[0] : items[items.count - 1]
        }

        ctx.activeRow = nextItem.row
        ctx.selection = nextItem.selection
        let riskId: String? = {
            if case .risk(let id, _) = nextItem.row { return id }
            return nil
        }()
        peekState.previewedOptionContract = nil
        clearAlertPreviewIntervalOverrideIfSelectionChanged(to: nextItem.selection)
        applyBellPreviewSelection(nextItem.selection, context: ctx, selectedRiskId: riskId, clearMulti: false)
        bumpVersion()
        return true
    }

    /// When the selected alert in a bell preview is deleted, advances along the bell's Alerts list (including risks),
    /// or closes Peek if no previewable row remains (`A170`).
    func followDeletedAlertInBellPreview(previousRules: [AlertRule], deletedId: String) -> Bool {
        guard var ctx = bellPreviewContext, ctx.tab == .alerts else { return false }
        let survivingIds = Set(alertEngineState.rules.map(\.id))
        let previousAlerts = previousRules.filter { ctx.alertSymbol == nil || $0.subject.underlyingSymbol == ctx.alertSymbol }

        let nextRule: AlertRule? = {
            guard let idx = previousAlerts.firstIndex(where: { $0.id == deletedId }) else {
                return previousAlerts.first { survivingIds.contains($0.id) }
            }
            if let after = previousAlerts[(idx + 1)...].first(where: { survivingIds.contains($0.id) }) {
                return after
            }
            if idx > 0, let before = previousAlerts[..<idx].reversed().first(where: { survivingIds.contains($0.id) }) {
                return before
            }
            return nil
        }()

        if let nextRule {
            let nextRow = BellPopoverRow.alert(id: nextRule.id)
            let nextSel = WorkspaceSelection.alert(id: nextRule.id)
            ctx.activeRow = nextRow
            ctx.selection = nextSel
            alertPreviewIntervalOverride = nil
            applyBellPreviewSelection(nextSel, context: ctx, selectedRiskId: nil, clearMulti: false)
            cachedPeekPanelEntry = nil
            if overlays.isPeekOpen {
                _ = updatePeekMarketNeeds()
            }
            return true
        }

        let remainingRisks = positionRisks()
            .filter { ctx.alertSymbol == nil || $0.underlyingSymbol == ctx.alertSymbol }
            .compactMap { risk -> (row: BellPopoverRow, selection: WorkspaceSelection)? in
                let row = BellPopoverRow.risk(id: risk.id, positionId: risk.positionId)
                guard let sel = previewSelection(for: row, inBell: true) else { return nil }
                return (row: row, selection: sel)
            }
        if let firstRisk = remainingRisks.first {
            let riskId: String? = {
                if case .risk(let id, _) = firstRisk.row { return id }
                return nil
            }()
            ctx.activeRow = firstRisk.row
            ctx.selection = firstRisk.selection
            alertPreviewIntervalOverride = nil
            applyBellPreviewSelection(firstRisk.selection, context: ctx, selectedRiskId: riskId, clearMulti: false)
            cachedPeekPanelEntry = nil
            if overlays.isPeekOpen {
                _ = updatePeekMarketNeeds()
            }
            return true
        }

        alertPreviewIntervalOverride = nil
        if overlays.isPeekOpen {
            closePeek()
        }
        setSelection(nil)
        cachedPeekPanelEntry = nil
        return true
    }
}
